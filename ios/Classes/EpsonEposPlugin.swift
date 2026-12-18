import Flutter
import UIKit

/// iOS implementation of the `epson_epos` channel. Mirrors the Android plugin:
/// same method names, same JSON response shape (`type`, `success`, `message`, `content`).
public class EpsonEposPlugin: NSObject, FlutterPlugin {

  /// All printer I/O runs here, one job at a time. Never the main queue: jobs block
  /// waiting for SDK callbacks, which the SDK delivers on the main queue.
  private let printerQueue = DispatchQueue(label: "com.tlt.epson_epos.printer")

  // Discovery state: main queue only (the collector is thread-safe).
  private let collector = DiscoveryCollector()
  private var pendingDiscovery: (type: String, result: FlutterResult, timer: DispatchWorkItem)?

  public static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "epson_epos", binaryMessenger: registrar.messenger())
    let instance = EpsonEposPlugin()
    registrar.addMethodCallDelegate(instance, channel: channel)
    #if DEBUG
    Epos2Log.setLogSettings(
      v(EPOS2_PERIOD_TEMPORARY), output: v(EPOS2_OUTPUT_STORAGE), ipAddress: nil,
      port: 0, logSize: 1, logLevel: v(EPOS2_LOGLEVEL_LOW))
    #endif
  }

  public func handle(_ call: FlutterMethodCall, result rawResult: @escaping FlutterResult) {
    let result = SingleReply(rawResult).reply
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "onDiscovery": onDiscovery(args, result)
    case "onCancelDiscovery": onCancelDiscovery(result)
    case "onPrint": printerQueue.async { self.onPrint(args, result) }
    case "getPrinterSetting": printerQueue.async { self.getPrinterSetting(args, result) }
    case "setPrinterSetting": printerQueue.async { self.setPrinterSetting(args, result) }
    default: result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - Discovery

  private func onDiscovery(_ args: [String: Any], _ result: @escaping FlutterResult) {
    let printType = args["type"] as? String ?? "ALL"
    let portType: Int32
    switch printType {
    case "TCP": portType = v(EPOS2_PORTTYPE_TCP)
    case "BT": portType = v(EPOS2_PORTTYPE_BLUETOOTH)
    case "USB": portType = v(EPOS2_PORTTYPE_USB)
    case "ALL": portType = v(EPOS2_PORTTYPE_ALL)
    default:
      result(response("onDiscovery", false, "Unknown port type: \(printType)"))
      return
    }
    let timeoutMs = (args["timeout"] as? NSNumber)?.intValue ?? (printType == "USB" ? 1000 : 7000)
    let type = "onDiscovery\(printType)"

    DispatchQueue.main.async {
      // Only one discovery at a time: finish any earlier one with what it found so far.
      self.finishDiscovery()
      self.collector.reset()

      let filter = Epos2FilterOption()
      filter.portType = portType
      filter.deviceType = v(EPOS2_TYPE_PRINTER)

      self.stopDiscoverySdk()
      let status = Epos2Discovery.start(filter, delegate: self.collector)
      guard status == v(EPOS2_SUCCESS) else {
        result(self.response(type, false, "Error while searching for printers (\(errorName(status)))"))
        return
      }
      let timer = DispatchWorkItem { [weak self] in self?.finishDiscovery() }
      self.pendingDiscovery = (type, result, timer)
      DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(timeoutMs), execute: timer)
    }
  }

  private func onCancelDiscovery(_ result: @escaping FlutterResult) {
    DispatchQueue.main.async {
      self.finishDiscovery()
      self.stopDiscoverySdk()
      result(self.response("onCancelDiscovery", true))
    }
  }

  /// Main queue only. Stops the SDK discovery and replies to a pending onDiscovery, if any.
  private func finishDiscovery() {
    guard let pending = pendingDiscovery else { return }
    pendingDiscovery = nil
    pending.timer.cancel()
    stopDiscoverySdk()
    pending.result(response(pending.type, true, "Successfully!", collector.printers()))
  }

  private func stopDiscoverySdk() {
    // stop() returns ERR_PROCESSING while the SDK is busy; retry briefly.
    for _ in 0..<20 {
      if Epos2Discovery.stop() != v(EPOS2_ERR_PROCESSING) { return }
      Thread.sleep(forTimeInterval: 0.05)
    }
  }

  // MARK: - Printing (printerQueue)

  private func onPrint(_ args: [String: Any], _ result: @escaping FlutterResult) {
    let type = args["type"] as? String ?? ""
    let series = args["series"] as? String ?? ""
    let respType = "onPrint\(type)"
    guard let target = args["target"] as? String, !target.isEmpty else {
      result(response(respType, false, "Missing printer target."))
      return
    }
    let commands = args["commands"] as? [[String: Any]] ?? []

    guard let printer = Epos2Printer(printerSeries: EpsonMappings.series(series), lang: v(EPOS2_MODEL_ANK)) else {
      result(response(respType, false, "Could not create printer for series \(series)."))
      return
    }
    let receiver = ReceiveWaiter()
    printer.setReceiveEventDelegate(receiver)
    defer { disconnect(printer) }

    let connectStatus = printer.connect(target, timeout: Int(EPOS2_PARAM_DEFAULT))
    guard connectStatus == v(EPOS2_SUCCESS) else {
      result(response(respType, false, connectErrorMessage(connectStatus)))
      return
    }

    for command in commands {
      if let error = addCommand(printer, command) {
        result(response(respType, false, "Invalid print command: \(error)"))
        return
      }
    }

    let sendStatus = printer.sendData(Int(EPOS2_PARAM_DEFAULT))
    guard sendStatus == v(EPOS2_SUCCESS) else {
      result(response(respType, false,
        statusErrorMessage(printer.getStatus(), fallback: "sendData failed (\(errorName(sendStatus)))")))
      return
    }

    // Wait for the printer to confirm the job (or report paper-out, cover-open, ...).
    guard receiver.semaphore.wait(timeout: .now() + .seconds(60)) == .success else {
      result(response(respType, false, "Timed out waiting for the printer to confirm the print job."))
      return
    }
    if receiver.code == v(EPOS2_CODE_SUCCESS) {
      result(response(respType, true, "Printed \(target) \(series)"))
    } else {
      result(response(respType, false,
        statusErrorMessage(receiver.status, fallback: callbackCodeMessage(receiver.code))))
    }
  }

  private func getPrinterSetting(_ args: [String: Any], _ result: @escaping FlutterResult) {
    let respType = "getPrinterSetting"
    guard let target = args["target"] as? String, !target.isEmpty else {
      result(response(respType, false, "Missing printer target."))
      return
    }
    guard let printer = Epos2Printer(printerSeries: EpsonMappings.series(args["series"] as? String ?? ""),
                                     lang: v(EPOS2_MODEL_ANK)) else {
      result(response(respType, false, "Could not create printer."))
      return
    }
    defer { disconnect(printer) }
    let connectStatus = printer.connect(target, timeout: Int(EPOS2_PARAM_DEFAULT))
    guard connectStatus == v(EPOS2_SUCCESS) else {
      result(response(respType, false, connectErrorMessage(connectStatus)))
      return
    }

    var content: [String: Any] = [:]
    let settings: [(String, Int32)] = [
      ("paperWidth", v(EPOS2_PRINTER_SETTING_PAPERWIDTH)),
      ("printDensity", v(EPOS2_PRINTER_SETTING_PRINTDENSITY)),
      ("printSpeed", v(EPOS2_PRINTER_SETTING_PRINTSPEED)),
    ]
    for (key, settingType) in settings {
      let waiter = SettingWaiter()
      guard printer.getSetting(Int(EPOS2_PARAM_DEFAULT), type: settingType, delegate: waiter) == v(EPOS2_SUCCESS),
            waiter.semaphore.wait(timeout: .now() + .seconds(30)) == .success,
            waiter.code == v(EPOS2_CODE_SUCCESS) else { continue }
      content[key] = key == "paperWidth" ? EpsonMappings.paperWidthFromSetting(waiter.value) : Int(waiter.value)
    }
    result(response(respType, true, nil, content))
  }

  private func setPrinterSetting(_ args: [String: Any], _ result: @escaping FlutterResult) {
    let respType = "setPrinterSetting"
    guard let target = args["target"] as? String, !target.isEmpty else {
      result(response(respType, false, "Missing printer target."))
      return
    }
    var settings: [NSNumber: NSNumber] = [:]
    if let mm = (args["paper_width"] as? NSNumber)?.intValue {
      guard let pw = EpsonMappings.paperWidthToSetting(mm) else {
        result(response(respType, false, "Unsupported paper width: \(mm) mm (use 58, 60, 70, 76 or 80)."))
        return
      }
      settings[NSNumber(value: v(EPOS2_PRINTER_SETTING_PAPERWIDTH))] = NSNumber(value: pw)
    }
    // Density and speed are passed straight through as EPOS2_PRINTER_SETTING_* values.
    if let density = args["print_density"] as? NSNumber {
      settings[NSNumber(value: v(EPOS2_PRINTER_SETTING_PRINTDENSITY))] = density
    }
    if let speed = args["print_speed"] as? NSNumber {
      settings[NSNumber(value: v(EPOS2_PRINTER_SETTING_PRINTSPEED))] = speed
    }
    if settings.isEmpty {
      result(response(respType, true, "Nothing to change."))
      return
    }

    guard let printer = Epos2Printer(printerSeries: EpsonMappings.series(args["series"] as? String ?? ""),
                                     lang: v(EPOS2_MODEL_ANK)) else {
      result(response(respType, false, "Could not create printer."))
      return
    }
    defer { disconnect(printer) }
    let connectStatus = printer.connect(target, timeout: Int(EPOS2_PARAM_DEFAULT))
    guard connectStatus == v(EPOS2_SUCCESS) else {
      result(response(respType, false, connectErrorMessage(connectStatus)))
      return
    }
    let waiter = SettingWaiter()
    let status = printer.setPrinterSetting(Int(EPOS2_PARAM_DEFAULT), setttingList: settings, delegate: waiter)
    guard status == v(EPOS2_SUCCESS) else {
      result(response(respType, false, "setPrinterSetting failed (\(errorName(status)))"))
      return
    }
    if waiter.semaphore.wait(timeout: .now() + .seconds(30)) != .success {
      result(response(respType, false, "Timed out waiting for the printer to apply settings."))
    } else if waiter.code == v(EPOS2_CODE_SUCCESS) {
      result(response(respType, true, "Settings applied."))
    } else {
      result(response(respType, false, callbackCodeMessage(waiter.code)))
    }
  }

  private func disconnect(_ printer: Epos2Printer) {
    printer.clearCommandBuffer()
    printer.setReceiveEventDelegate(nil)
    let status = printer.disconnect()
    if status != v(EPOS2_SUCCESS) && status != v(EPOS2_ERR_ILLEGAL) {
      NSLog("[epson_epos] disconnect: \(errorName(status))")
    }
  }

  // MARK: - Commands

  /// Adds one command to the buffer. Returns an error description for an invalid command.
  private func addCommand(_ printer: Epos2Printer, _ command: [String: Any]) -> String? {
    guard let id = command["id"] as? String else { return "command without id" }
    let value = command["value"]
    func int(_ key: String) -> Int? { (command[key] as? NSNumber)?.intValue }
    let status: Int32
    switch id {
    case "appendText":
      status = printer.addText(value.map { "\($0)" } ?? "")
    case "printRawData":
      guard let data = value as? FlutterStandardTypedData else { return "printRawData: expected bytes" }
      status = printer.addCommand(data.data)
    case "addImage":
      guard let b64 = value as? String,
            let data = Data(base64Encoded: b64, options: .ignoreUnknownCharacters),
            let image = UIImage(data: data) else { return "addImage: could not decode image" }
      guard let x = int("posX"), let y = int("posY"), let w = int("width"), let h = int("height") else {
        return "addImage: missing posX/posY/width/height"
      }
      status = printer.add(image, x: x, y: y, width: w, height: h,
                           color: v(EPOS2_COLOR_1), mode: v(EPOS2_MODE_MONO),
                           halftone: v(EPOS2_HALFTONE_DITHER), brightness: 1.0,
                           compress: v(EPOS2_COMPRESS_AUTO))
    case "addFeedLine":
      status = printer.addFeedLine((value as? NSNumber)?.intValue ?? 1)
    case "addLineSpace":
      status = printer.addLineSpace((value as? NSNumber)?.intValue ?? 30)
    case "addCut":
      status = printer.addCut(EpsonMappings.cut(value as? String))
    case "addTextAlign":
      status = printer.addTextAlign(EpsonMappings.align(value as? String))
    case "addTextFont":
      status = printer.addTextFont(EpsonMappings.font(value as? String))
    case "addTextSmooth":
      status = printer.addTextSmooth((value as? Bool ?? false) ? EPOS2_TRUE : EPOS2_FALSE)
    case "addTextSize":
      status = printer.addTextSize(int("width") ?? 1, height: int("height") ?? 1)
    case "addTextStyle":
      status = printer.addTextStyle(
        EpsonMappings.tristate(command["reverse"] as? Bool),
        ul: EpsonMappings.tristate(command["ul"] as? Bool),
        em: EpsonMappings.tristate(command["em"] as? Bool),
        color: EpsonMappings.color(command["color"] as? String))
    default:
      NSLog("[epson_epos] Ignoring unknown command: \(id)")
      return nil
    }
    return status == v(EPOS2_SUCCESS) ? nil : "\(id) (\(errorName(status)))"
  }

  // MARK: - Helpers

  private func response(_ type: String, _ success: Bool, _ message: String? = nil, _ content: Any? = nil) -> String {
    let body: [String: Any] = [
      "type": type,
      "success": success,
      "message": message ?? NSNull(),
      "content": content.map { sanitize($0) } ?? NSNull(),
    ]
    guard let data = try? JSONSerialization.data(withJSONObject: body),
          let json = String(data: data, encoding: .utf8) else {
      return "{\"type\":\"\(type)\",\"success\":false,\"message\":\"Could not encode response\"}"
    }
    return json
  }

  /// Replaces nils with NSNull so JSONSerialization accepts the value.
  private func sanitize(_ value: Any) -> Any {
    switch value {
    case let dict as [String: Any?]: return dict.mapValues { $0.map(sanitize) ?? NSNull() }
    case let dict as [String: Any]: return dict.mapValues(sanitize)
    case let list as [Any]: return list.map(sanitize)
    default: return value
    }
  }

  private func connectErrorMessage(_ status: Int32) -> String {
    switch status {
    case v(EPOS2_ERR_IN_USE):
      return "The printer is in use by another device. Please try again."
    case v(EPOS2_ERR_NOT_FOUND), v(EPOS2_ERR_CONNECT), v(EPOS2_ERR_TIMEOUT):
      return "Can not connect to the printer. \(EpsonMappings.errorMessage("err_no_response"))"
    default:
      return "Can not connect to the printer (\(errorName(status)))."
    }
  }

  private func callbackCodeMessage(_ code: Int32) -> String {
    switch code {
    case v(EPOS2_CODE_ERR_TIMEOUT): return "The printer did not respond in time."
    case v(EPOS2_CODE_ERR_NOT_FOUND): return "The printer could not be found."
    case v(EPOS2_CODE_ERR_COVER_OPEN): return EpsonMappings.errorMessage("err_cover_open")
    case v(EPOS2_CODE_ERR_EMPTY): return EpsonMappings.errorMessage("err_receipt_end")
    case v(EPOS2_CODE_ERR_AUTORECOVER): return EpsonMappings.errorMessage("err_overheat")
    case v(EPOS2_CODE_ERR_CUTTER): return EpsonMappings.errorMessage("err_autocutter")
    case v(EPOS2_CODE_ERR_MECHANICAL): return EpsonMappings.errorMessage("err_need_recover")
    case v(EPOS2_CODE_ERR_UNRECOVERABLE): return EpsonMappings.errorMessage("err_unrecover")
    case v(EPOS2_CODE_PRINTING): return "The printer is busy printing another job."
    default: return "Print failed (callback code \(code))."
    }
  }

  private func statusErrorMessage(_ status: Epos2PrinterStatusInfo?, fallback: String) -> String {
    let parts = EpsonMappings.statusErrorKeys(status).map(EpsonMappings.errorMessage)
    return parts.isEmpty ? fallback : parts.joined(separator: "\n")
  }
}

// MARK: - Callback receivers

/// Collects discovered printers. SDK callbacks and reads may come from different threads.
private final class DiscoveryCollector: NSObject, Epos2DiscoveryDelegate {
  private let lock = NSLock()
  private var byTarget: [String: [String: Any?]] = [:]
  private var order: [String] = []

  func reset() {
    lock.lock(); defer { lock.unlock() }
    byTarget.removeAll()
    order.removeAll()
  }

  func printers() -> [[String: Any?]] {
    lock.lock(); defer { lock.unlock() }
    return order.compactMap { byTarget[$0] }
  }

  func onDiscovery(_ deviceInfo: Epos2DeviceInfo!) {
    guard let info = deviceInfo, let name = info.deviceName, !name.isEmpty else { return }
    func nonEmpty(_ s: String?) -> String? { (s?.isEmpty ?? true) ? nil : s }
    let printer: [String: Any?] = [
      "ipAddress": nonEmpty(info.ipAddress),
      "bdAddress": nonEmpty(info.bdAddress),
      "macAddress": nonEmpty(info.macAddress),
      "model": name,
      "type": String(info.deviceType),
      "printType": String(info.deviceType),
      "target": info.target,
    ]
    // Key by target: unique across TCP, BT and USB.
    let key = info.target ?? "\(name)|\(info.macAddress ?? "")|\(info.bdAddress ?? "")"
    lock.lock(); defer { lock.unlock() }
    if byTarget[key] == nil { order.append(key) }
    byTarget[key] = printer
  }
}


/// Collects the print-job callback for a thread blocked on `semaphore`.
private final class ReceiveWaiter: NSObject, Epos2PtrReceiveDelegate {
  let semaphore = DispatchSemaphore(value: 0)
  var code: Int32 = v(EPOS2_CODE_ERR_FAILURE)
  var status: Epos2PrinterStatusInfo?

  func onPtrReceive(_ printerObj: Epos2Printer!, code: Int32, status: Epos2PrinterStatusInfo!, printJobId: String!) {
    self.code = code
    self.status = status
    semaphore.signal()
  }
}

private final class SettingWaiter: NSObject, Epos2PrinterSettingDelegate {
  let semaphore = DispatchSemaphore(value: 0)
  var code: Int32 = v(EPOS2_CODE_ERR_FAILURE)
  var value: Int32 = 0

  func onGetPrinterSetting(_ code: Int32, type: Int32, value: Int32) {
    self.code = code
    self.value = value
    semaphore.signal()
  }

  func onSetPrinterSetting(_ code: Int32) {
    self.code = code
    semaphore.signal()
  }
}

/// Replies at most once, always on the main queue.
private final class SingleReply {
  private let inner: FlutterResult
  private let lock = NSLock()
  private var replied = false

  init(_ inner: @escaping FlutterResult) { self.inner = inner }

  func reply(_ value: Any?) {
    lock.lock()
    let first = !replied
    replied = true
    lock.unlock()
    guard first else {
      NSLog("[epson_epos] Ignoring duplicate reply")
      return
    }
    if Thread.isMainThread { inner(value) } else { DispatchQueue.main.async { self.inner(value) } }
  }
}

// MARK: - SDK enum helpers

/// ePOS2 C enums import as RawRepresentable structs; the SDK's methods take Int32.
func v<T: RawRepresentable>(_ value: T) -> Int32 where T.RawValue: BinaryInteger {
  Int32(value.rawValue)
}

func v(_ value: Int32) -> Int32 { value }

func errorName(_ status: Int32) -> String {
  switch status {
  case v(EPOS2_ERR_PARAM): return "ERR_PARAM"
  case v(EPOS2_ERR_CONNECT): return "ERR_CONNECT"
  case v(EPOS2_ERR_TIMEOUT): return "ERR_TIMEOUT"
  case v(EPOS2_ERR_MEMORY): return "ERR_MEMORY"
  case v(EPOS2_ERR_ILLEGAL): return "ERR_ILLEGAL"
  case v(EPOS2_ERR_PROCESSING): return "ERR_PROCESSING"
  case v(EPOS2_ERR_NOT_FOUND): return "ERR_NOT_FOUND"
  case v(EPOS2_ERR_IN_USE): return "ERR_IN_USE"
  case v(EPOS2_ERR_TYPE_INVALID): return "ERR_TYPE_INVALID"
  case v(EPOS2_ERR_DISCONNECT): return "ERR_DISCONNECT"
  case v(EPOS2_ERR_UNSUPPORTED): return "ERR_UNSUPPORTED"
  default: return "error \(status)"
  }
}
