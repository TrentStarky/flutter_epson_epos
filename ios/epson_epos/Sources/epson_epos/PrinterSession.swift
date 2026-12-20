import Flutter
import Foundation
import libepos2

/// A connected receipt printer. Mirrors Android's PrinterSession.kt.
final class PrinterSession: PrinterLikeSession, @unchecked Sendable {
  let printer: Epos2Printer

  private static let receive = "receive"
  private static let getSettingEx = "getSettingEx"
  private static let setSettingEx = "setSettingEx"
  private static let verify = "verify"

  init(handle: String, printer: Epos2Printer, emit: @escaping (EposEventMessage) -> Void) {
    self.printer = printer
    super.init(handle: handle, common: printer, emit: emit)
    printer.setReceiveEventDelegate(self)
    printer.setStatusChangeEventDelegate(self)
    printer.setConnectionEventDelegate(self)
    printer.setGet(self)
    printer.setSetPrinterSettingExDelegate(self)
    printer.setVerifyPasswordDelegate(self)
  }

  override var kind: String { "receipt" }
  override func sdkDisconnect() -> Int32 { printer.disconnect() }
  override func connection() -> Int32 { printer.getStatus()?.connection ?? EPOS2_UNKNOWN }
  override var admin: String? { printer.getAdmin() }
  override var location: String? { printer.getLocation() }
  override func setIntervalSdk(_ ms: Int) -> Int32? { printer.setInterval(ms) }
  override func forceStopSoundSdk(_ timeout: Int) -> Int32? { printer.forceStopSound(timeout) }
  override func forceCommandSdk(_ data: Data, _ timeout: Int) -> Int32? { printer.forceCommand(data, timeout: timeout) }

  override func detachDelegates() {
    printer.clearCommandBuffer()
    printer.setReceiveEventDelegate(nil)
    printer.setStatusChangeEventDelegate(nil)
    printer.setConnectionEventDelegate(nil)
    printer.setGet(nil)
    printer.setSetPrinterSettingExDelegate(nil)
    printer.setVerifyPasswordDelegate(nil)
  }

  func connect(target: String, timeoutMs: Int64?) async throws {
    try await connect { self.printer.connect(target, timeout: sdkTimeout(timeoutMs)) }
  }

  // MARK: - Printing

  func print(commands: [[String: Any?]], timeoutMs: Int64?) async throws -> PrintResultMessage {
    try await op {
      try await withCommands(commands) {
        try await request(Self.receive, waitMs: callbackWaitMs(timeoutMs), what: "confirm the print job") {
          let status = self.printer.sendData(sdkTimeout(timeoutMs))
          try Consts.check(status) { s in
            EpsonMappings.statusErrorMessage(self.printer.getStatus(), fallback: "sendData failed (\(Consts.errorName(s)))")
          }
        }
      }
    }
  }

  func requestPrintJobStatus(_ printJobId: String, timeoutMs: Int64?) async throws -> PrintResultMessage {
    try await op {
      try await request(Self.receive, waitMs: callbackWaitMs(timeoutMs), what: "report the print job status") {
        try Consts.check(self.printer.requestPrintJobStatus(printJobId))
      }
    }
  }

  // MARK: - Status

  func status() async throws -> PrinterStatusMessage {
    try await op { try await onQueue { statusMessage(self.printer.getStatus()) } }
  }

  func networkStatus(timeoutMs: Int64?) async throws -> NetworkStatusMessage {
    try await op {
      try await onQueue {
        guard let info = self.printer.getNetworkStatus(sdkTimeout(timeoutMs)) else {
          throw PigeonError(code: "ERR_FAILURE", message: "The printer did not report its network status.", details: nil)
        }
        return NetworkStatusMessage(
          connection: Consts.name("bool", info.connection),
          wifiSignal: Consts.name("wifiSignal", info.wifiSignalStatus),
          apMacAddress: info.connectApMacAddress,
          ssid: info.ssid)
      }
    }
  }

  // MARK: - Management

  func printerInformation(timeoutMs: Int64?) async throws -> String {
    try await op {
      let pending = Pending<(Int32, String?)>()
      let delegate = InformationDelegate(pending)
      try await onQueue { try Consts.check(self.printer.getInformation(sdkTimeout(timeoutMs), delegate: delegate)) }
      let (code, json) = try await pending.wait(timeoutMs: callbackWaitMs(timeoutMs), what: "report its information")
      withExtendedLifetime(delegate) {}
      try checkCode(code, "read the printer information")
      return json ?? "{}"
    }
  }

  func maintenanceCounter(type: String, timeoutMs: Int64?) async throws -> Int64 {
    let t = try Consts.value("maintenanceCounter", type)
    return try await op {
      let pending = Pending<(Int32, Int32)>()
      let delegate = CounterDelegate(onGet: pending)
      try await onQueue {
        try Consts.check(self.printer.getMaintenanceCounter(sdkTimeout(timeoutMs), type: t, delegate: delegate))
      }
      let (code, value) = try await pending.wait(timeoutMs: callbackWaitMs(timeoutMs), what: "report the maintenance counter")
      withExtendedLifetime(delegate) {}
      try checkCode(code, "read the maintenance counter")
      return Int64(value)
    }
  }

  func resetMaintenanceCounter(type: String, timeoutMs: Int64?) async throws {
    let t = try Consts.value("maintenanceCounter", type)
    try await op {
      let pending = Pending<Int32>()
      let delegate = CounterDelegate(onReset: pending)
      try await onQueue {
        try Consts.check(self.printer.resetMaintenanceCounter(sdkTimeout(timeoutMs), type: t, delegate: delegate))
      }
      let code = try await pending.wait(timeoutMs: callbackWaitMs(timeoutMs), what: "reset the maintenance counter")
      withExtendedLifetime(delegate) {}
      try checkCode(code, "reset the maintenance counter")
    }
  }

  /// Setting type name to value name. Types the printer doesn't report are left out.
  func printerSettings(types: [String], timeoutMs: Int64?) async throws -> [String: String] {
    try await op {
      var out: [String: String] = [:]
      for type in types {
        let t = try Consts.value("settingType", type)
        let group = try settingValueGroup(type)
        let pending = Pending<(Int32, Int32)>()
        let delegate = SettingDelegate(onGet: pending)
        let started = try await onQueue {
          self.printer.getSetting(sdkTimeout(timeoutMs), type: t, delegate: delegate) == v(EPOS2_SUCCESS)
        }
        guard started,
              let reply = try? await pending.wait(timeoutMs: callbackWaitMs(timeoutMs), what: "report its settings"),
              Consts.isSuccess(reply.0) else { continue }
        withExtendedLifetime(delegate) {}
        out[type] = Consts.name(group, reply.1)
      }
      return out
    }
  }

  func setPrinterSettings(_ settings: [String: String], timeoutMs: Int64?) async throws {
    guard !settings.isEmpty else { return }
    var list: [NSNumber: NSNumber] = [:]
    for (type, value) in settings {
      list[NSNumber(value: try Consts.value("settingType", type))] =
        NSNumber(value: try Consts.value(try settingValueGroup(type), value))
    }
    try await op {
      let pending = Pending<Int32>()
      let delegate = SettingDelegate(onSet: pending)
      try await onQueue {
        try Consts.check(self.printer.setPrinterSetting(sdkTimeout(timeoutMs), setttingList: list, delegate: delegate))
      }
      let code = try await pending.wait(timeoutMs: callbackWaitMs(timeoutMs), what: "apply the settings")
      withExtendedLifetime(delegate) {}
      try checkCode(code, "apply the settings")
    }
  }

  // The settings-Ex and password calls use the SDK's SecureOption variants (the others are obsolete).
  private static func secureOption(_ password: String?, _ verify: Bool) -> Epos2SecureOption {
    let option = Epos2SecureOption()
    option.printerPassword = password
    option.getDoVerification = verify  // Swift's name for the doVerification property.
    return option
  }

  func printerSettingEx(password: String?, verify: Bool, timeoutMs: Int64?) async throws -> String {
    try await op {
      let option = Self.secureOption(password, verify)
      let (code, json): (Int32, String?) = try await request(
        Self.getSettingEx, waitMs: callbackWaitMs(timeoutMs), what: "report its settings"
      ) { try Consts.check(self.printer.getSettingEx(sdkTimeout(timeoutMs), secureOption: option)) }
      try checkCode(code, "read the printer settings")
      return json ?? "{}"
    }
  }

  func setPrinterSettingEx(json: String, password: String?, verify: Bool, timeoutMs: Int64?) async throws {
    try await op {
      let option = Self.secureOption(password, verify)
      let code: Int32 = try await request(Self.setSettingEx, waitMs: callbackWaitMs(timeoutMs), what: "apply the settings") {
        try Consts.check(self.printer.setPrinterSettingEx(sdkTimeout(timeoutMs), jsonString: json, secureOption: option))
      }
      try checkCode(code, "apply the settings")
    }
  }

  func verifyPassword(_ password: String, verify: Bool, timeoutMs: Int64?) async throws {
    try await op {
      let option = Self.secureOption(password, verify)
      let code: Int32 = try await request(Self.verify, waitMs: callbackWaitMs(timeoutMs), what: "verify the password") {
        try Consts.check(self.printer.verifyPassword(sdkTimeout(timeoutMs), secureOption: option))
      }
      try checkCode(code, "verify the password")
    }
  }
}

// MARK: - SDK delegates

extension PrinterSession: Epos2PtrReceiveDelegate, Epos2PtrStatusChangeDelegate,
  Epos2PrinterGetPrinterSettingExDelegate, Epos2PrinterSetPrinterSettingExDelegate, Epos2PrinterVerifyPasswordDelegate
{
  func onPtrReceive(_ printerObj: Epos2Printer!, code: Int32, status: Epos2PrinterStatusInfo!, printJobId: String!) {
    let result = printResult(code: code, status: status, printJobId: printJobId)
    if !deliver(Self.receive, result) {
      emit(PrintJobEventMessage(handle: handle, result: result))
    }
  }

  func onPtrStatusChange(_ printerObj: Epos2Printer!, eventType: Int32) {
    emit(PrinterStatusEventMessage(handle: handle, event: Consts.name("printerEvent", eventType)))
  }

  func onGetPrinterSettingEx(_ printerObj: Epos2Printer!, code: Int32, jsonString: String!) {
    deliver(Self.getSettingEx, (code, jsonString) as (Int32, String?))
  }

  func onSetPrinterSettingEx(_ printerObj: Epos2Printer!, code: Int32) { deliver(Self.setSettingEx, code) }

  func onVerifyPassword(_ printerObj: Epos2Printer!, code: Int32) { deliver(Self.verify, code) }
}

private final class InformationDelegate: NSObject, Epos2PrinterInformationDelegate {
  private let pending: Pending<(Int32, String?)>
  init(_ pending: Pending<(Int32, String?)>) { self.pending = pending }
  func onGetPrinterInformation(_ code: Int32, jsonString: String!) { _ = pending.complete(.success((code, jsonString))) }
}

private final class CounterDelegate: NSObject, Epos2MaintenanceCounterDelegate {
  private let onGet: Pending<(Int32, Int32)>?
  private let onReset: Pending<Int32>?
  init(onGet: Pending<(Int32, Int32)>? = nil, onReset: Pending<Int32>? = nil) {
    self.onGet = onGet
    self.onReset = onReset
  }
  func onGetMaintenanceCounter(_ code: Int32, type: Int32, value: Int32) { _ = onGet?.complete(.success((code, value))) }
  func onResetMaintenanceCounter(_ code: Int32, type: Int32) { _ = onReset?.complete(.success(code)) }
}

private final class SettingDelegate: NSObject, Epos2PrinterSettingDelegate {
  private let onGet: Pending<(Int32, Int32)>?
  private let onSet: Pending<Int32>?
  init(onGet: Pending<(Int32, Int32)>? = nil, onSet: Pending<Int32>? = nil) {
    self.onGet = onGet
    self.onSet = onSet
  }
  func onGetPrinterSetting(_ code: Int32, type: Int32, value: Int32) { _ = onGet?.complete(.success((code, value))) }
  func onSetPrinterSetting(_ code: Int32) { _ = onSet?.complete(.success(code)) }
}

// MARK: - Helpers

func settingValueGroup(_ type: String) throws -> String {
  switch type {
  case "SETTING_PAPERWIDTH": return "paperWidth"
  case "SETTING_PRINTDENSITY": return "printDensity"
  case "SETTING_PRINTSPEED": return "printSpeed"
  default:
    throw PigeonError(code: "UNKNOWN_CONSTANT", message: "'\(type)' is not a known settingType constant.", details: nil)
  }
}

func statusMessage(_ s: Epos2PrinterStatusInfo?) -> PrinterStatusMessage {
  func n(_ group: String, _ value: Int32?) -> String { value.map { Consts.name(group, $0) } ?? "UNKNOWN" }
  return PrinterStatusMessage(
    connection: n("bool", s?.connection),
    online: n("bool", s?.online),
    coverOpen: n("bool", s?.coverOpen),
    paper: n("paper", s?.paper),
    paperFeed: n("bool", s?.paperFeed),
    panelSwitch: n("panelSwitch", s?.panelSwitch),
    waitOnline: n("bool", s?.waitOnline),
    drawer: n("drawerStatus", s?.drawer),
    errorStatus: n("printerError", s?.errorStatus),
    autoRecoverError: n("autoRecoverError", s?.autoRecoverError),
    buzzer: n("bool", s?.buzzer),
    adapter: n("bool", s?.adapter),
    batteryLevel: n("batteryLevel", s?.batteryLevel),
    removalWaiting: n("removalWaiting", s?.removalWaiting),
    paperTakenSensor: n("paperTakenSensor", s?.paperTakenSensor),
    unrecoverError: n("unrecoverError", s?.unrecoverError))
}

func printResult(code: Int32, status: Epos2PrinterStatusInfo?, printJobId: String?) -> PrintResultMessage {
  let ok = Consts.isSuccess(code)
  return PrintResultMessage(
    success: ok,
    code: Consts.codeName(code),
    message: ok ? nil : EpsonMappings.statusErrorMessage(status, fallback: EpsonMappings.callbackCodeMessage(code)),
    printJobId: printJobId,
    status: status.map(statusMessage))
}
