import Flutter
import Foundation
import libepos2

/// The typed API (pigeons/epos.dart). Devices are kept by handle until disconnected.
/// Mirrors Android's EposApi.kt.
final class EposApi: EposHostApi {
  private let lock = NSLock()
  private var devices: [String: DeviceSession] = [:]
  private var sinks: [ObjectIdentifier: MessagesPigeonEventSink<EposEventMessage>] = [:]
  private var nextHandle = 1
  let discovery = DiscoveryRunner()

  private func emit(_ event: EposEventMessage) {
    lock.lock()
    let all = Array(sinks.values)
    lock.unlock()
    for sink in all { sink.success(event) }
  }

  private func device(_ handle: String) throws -> DeviceSession {
    lock.lock()
    defer { lock.unlock() }
    guard let session = devices[handle] else {
      throw PigeonError(
        code: "UNKNOWN_HANDLE", message: "No connected device with handle '\(handle)' (already disconnected?).", details: nil)
    }
    return session
  }

  private func device<T: DeviceSession>(_ handle: String, _ type: T.Type, _ what: String) throws -> T {
    guard let session = try device(handle) as? T else {
      throw PigeonError(code: "UNSUPPORTED", message: "Device '\(handle)' is not a \(what).", details: nil)
    }
    return session
  }

  private func printer(_ handle: String) throws -> PrinterSession { try device(handle, PrinterSession.self, "receipt printer") }

  private func printerLike(_ handle: String) throws -> PrinterLikeSession { try device(handle, PrinterLikeSession.self, "printer") }

  /// Disconnects every device; called when the engine detaches.
  func dispose() {
    DispatchQueue.main.async { self.discovery.finishCurrent() }
    lock.lock()
    let all = Array(devices.values)
    devices.removeAll()
    let allSinks = Array(sinks.values)
    sinks.removeAll()
    lock.unlock()
    for session in all { Task { await session.disconnect() } }
    for sink in allSinks { sink.endOfStream() }
  }

  // MARK: - SDK

  func sdkVersion() throws -> String? { Epos2Log.getSdkVersion() }

  func setLogSettings(settings: LogSettingsMessage) throws {
    try Consts.check(Epos2Log.setLogSettings(
      try Consts.value("logPeriod", settings.period),
      output: try Consts.value("logOutput", settings.output),
      ipAddress: settings.ipAddress,
      port: Int32(settings.port),
      logSize: Int32(settings.logSize),
      logLevel: try Consts.value("logLevel", settings.level)))
  }

  // MARK: - Discovery

  func discover(options: DiscoveryOptionsMessage) async throws -> [DiscoveredDeviceMessage] {
    try await discovery.discover(options)
  }

  func stopDiscovery() async throws {
    await MainActor.run { discovery.stop() }
  }

  /// Epos2BluetoothConnection blocks until the user picks a device in Apple's picker, which
  /// the main thread has to draw: the manual says never to call it there. Runs on a background queue.
  private func offMain<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { continuation in
      DispatchQueue.global(qos: .userInitiated).async {
        continuation.resume(with: Result { try work() })
      }
    }
  }

  func pairBluetooth(target: String?) async throws -> String {
    try await offMain {
      let connection = Epos2BluetoothConnection()
      let address = NSMutableString(string: target ?? "")
      let status = connection?.connectDevice(address) ?? v(EPOS2_BT_ERR_FAILURE)
      guard status == v(EPOS2_BT_SUCCESS) || status == v(EPOS2_BT_ERR_ALREADY_CONNECT) else {
        throw PigeonError(code: Self.bluetoothErrorName(status), message: "Bluetooth pairing failed (\(Self.bluetoothErrorName(status))).", details: nil)
      }
      // The SDK fills in the paired printer's address; targets are "BT:<address>".
      let paired = address as String
      return paired.hasPrefix("BT:") ? paired : "BT:\(paired)"
    }
  }

  func unpairBluetooth(target: String) async throws {
    try await offMain {
      // The SDK takes the target with its "BT:" prefix (e.g. "BT:00:11:22:33:44:55").
      let address = target.hasPrefix("BT:") ? target : "BT:\(target)"
      let status = Epos2BluetoothConnection()?.disconnectDevice(address) ?? v(EPOS2_BT_ERR_FAILURE)
      guard status == v(EPOS2_BT_SUCCESS) else {
        throw PigeonError(code: Self.bluetoothErrorName(status), message: "Bluetooth unpairing failed (\(Self.bluetoothErrorName(status))).", details: nil)
      }
    }
  }

  private static func bluetoothErrorName(_ status: Int32) -> String {
    switch status {
    case v(EPOS2_BT_SUCCESS): return "BT_SUCCESS"
    case v(EPOS2_BT_ERR_PARAM): return "BT_ERR_PARAM"
    case v(EPOS2_BT_ERR_UNSUPPORTED): return "BT_ERR_UNSUPPORTED"
    case v(EPOS2_BT_ERR_CANCEL): return "BT_ERR_CANCEL"
    case v(EPOS2_BT_ERR_ALREADY_CONNECT): return "BT_ERR_ALREADY_CONNECT"
    case v(EPOS2_BT_ERR_ILLEGAL_DEVICE): return "BT_ERR_ILLEGAL_DEVICE"
    default: return "BT_ERR_FAILURE"
    }
  }

  // MARK: - Connections (any device)

  private func newHandle(_ kind: String) -> String {
    lock.lock()
    defer { lock.unlock() }
    let handle = "\(kind)-\(nextHandle)"
    nextHandle += 1
    return handle
  }

  /// Connects `session` with `connect` and registers it.
  private func register<S: DeviceSession>(_ session: S, _ connect: (S) async throws -> Void) async throws -> String {
    try await connect(session)
    store(session)
    return session.handle
  }

  private func store(_ session: DeviceSession) {
    lock.lock()
    devices[session.handle] = session
    lock.unlock()
  }

  private func remove(_ handle: String) -> DeviceSession? {
    lock.lock()
    defer { lock.unlock() }
    return devices.removeValue(forKey: handle)
  }

  private func created<T>(_ object: T?, _ what: String, buffering: Bool? = nil) throws -> T {
    guard let object = object else {
      throw PigeonError(code: "ERR_PARAM", message: "Could not create the \(what).", details: nil)
    }
    try setBuffering(object, what, buffering)
    return object
  }

  /// setBufferingEnabled (must come before connect); nil keeps the SDK default (buffer and send).
  private func setBuffering(_ sdk: Any, _ what: String, _ enabled: Bool?) throws {
    guard let enabled = enabled else { return }
    let value = enabled ? EPOS2_TRUE : EPOS2_FALSE
    let status: Int32
    switch sdk {
    case let p as Epos2Printer: status = p.setBufferingEnabled(value)
    case let p as Epos2HybridPrinter: status = p.setBufferingEnabled(value)
    case let d as Epos2LineDisplay: status = d.setBufferingEnabled(value)
    case let d as Epos2BarcodeScanner: status = d.setBufferingEnabled(value)
    case let d as Epos2MSR: status = d.setBufferingEnabled(value)
    case let d as Epos2CashChanger: status = d.setBufferingEnabled(value)
    case let d as Epos2CAT: status = d.setBufferingEnabled(value)
    default:
      throw PigeonError(code: "UNSUPPORTED", message: "bufferDuringReconnect is not supported by the \(what).", details: nil)
    }
    try Consts.check(status)
  }

  private var emitter: (EposEventMessage) -> Void { { [weak self] in self?.emit($0) } }

  func connectPrinter(options: PrinterConnectMessage) async throws -> String {
    let series = try Consts.series(options.series)
    let lang = try Consts.value("printerLang", options.lang, default: v(EPOS2_MODEL_ANK))
    let printer = try created(Epos2Printer(printerSeries: series, lang: lang), "printer for series \(options.series)", buffering: options.bufferDuringReconnect)
    return try await register(PrinterSession(handle: newHandle("printer"), printer: printer, emit: emitter)) {
      try await $0.connect(target: options.target, timeoutMs: options.timeoutMs)
    }
  }

  func connectDevice(kind: String, options: DeviceConnectMessage) async throws -> String {
    let target = options.target, timeout = options.timeoutMs
    let lang = try Consts.value("printerLang", options.lang, default: v(EPOS2_MODEL_ANK))
    func model(_ what: String) throws -> String {
      guard let m = options.model else {
        throw PigeonError(code: "INVALID_ARGUMENT", message: "A \(what) needs its model.", details: nil)
      }
      return m
    }
    switch kind {
    case "lineDisplay":
      let m = try Consts.value("displayModel", try model("line display"))
      let display = try created(Epos2LineDisplay(displayModel: m), "line display", buffering: options.bufferDuringReconnect)
      return try await register(LineDisplaySession(handle: newHandle(kind), display: display, emit: emitter)) {
        try await $0.connect(target: target, timeoutMs: timeout)
      }
    case "barcodeScanner":
      let scanner = try created(Epos2BarcodeScanner(), "scanner", buffering: options.bufferDuringReconnect)
      return try await register(ScannerSession(handle: newHandle(kind), scanner: scanner, emit: emitter)) {
        try await $0.connect(target: target, timeoutMs: timeout)
      }
    case "msr":
      let msr = try created(Epos2MSR(), "card reader", buffering: options.bufferDuringReconnect)
      return try await register(MsrSession(handle: newHandle(kind), msr: msr, emit: emitter)) {
        try await $0.connect(target: target, timeoutMs: timeout)
      }
    case "cashChanger":
      let changer = try created(Epos2CashChanger(), "cash changer", buffering: options.bufferDuringReconnect)
      return try await register(CashChangerSession(handle: newHandle(kind), changer: changer, emit: emitter)) {
        try await $0.connect(target: target, timeoutMs: timeout)
      }
    case "cat":
      let cat = try created(Epos2CAT(), "payment terminal", buffering: options.bufferDuringReconnect)
      return try await register(CatSession(handle: newHandle(kind), cat: cat, emit: emitter)) {
        try await $0.connect(target: target, timeoutMs: timeout)
      }
    case "hybridPrinter":
      let printer = try created(Epos2HybridPrinter(lang: lang), "hybrid printer", buffering: options.bufferDuringReconnect)
      return try await register(HybridSession(handle: newHandle(kind), printer: printer, emit: emitter)) {
        try await $0.connect(target: target, timeoutMs: timeout)
      }
    case "lfcPrinter":
      let series = try Consts.value("lfcSeries", try model("LFC printer"))
      let printer = try created(Epos2LFCPrinter(printerSeries: series, lang: lang), "LFC printer", buffering: options.bufferDuringReconnect)
      return try await register(LfcSession(handle: newHandle(kind), printer: printer, emit: emitter)) {
        try await $0.connect(target: target, timeoutMs: timeout)
      }
    default:
      throw PigeonError(code: "INVALID_ARGUMENT", message: "Unknown device kind '\(kind)'.", details: nil)
    }
  }

  func disconnect(handle: String) async throws {
    await remove(handle)?.disconnect()
  }

  func getDeviceConnection(handle: String) throws -> String { Consts.name("bool", try device(handle).connection()) }

  func getOposErrorCode(handle: String) throws -> Int64 {
    switch try device(handle) {
    case let d as CashChangerSession: return Int64(d.oposErrorCode)
    case let d as CatSession: return Int64(d.oposErrorCode)
    default:
      throw PigeonError(
        code: "UNSUPPORTED", message: "Only cash changers and payment terminals report OPOS error codes.", details: nil)
    }
  }

  func getAdmin(handle: String) throws -> String? { try device(handle).admin }

  func getLocation(handle: String) throws -> String? { try device(handle).location }

  // MARK: - Printers (receipt; the shared calls also take hybrid and LFC printers)

  func sendCommands(handle: String, commands: [[String: Any?]], timeoutMs: Int64?) async throws -> PrintResultMessage {
    try await printer(handle).print(commands: commands, timeoutMs: timeoutMs)
  }

  func getStatus(handle: String) async throws -> PrinterStatusMessage {
    switch try printerLike(handle) {
    case let d as PrinterSession: return try await d.status()
    case let d as LfcSession: return try await d.status()
    default: throw PigeonError(code: "UNSUPPORTED", message: "Use getHybridStatus for hybrid printers.", details: nil)
    }
  }

  func startMonitor(handle: String, intervalMs: Int64?) async throws {
    try await printerLike(handle).startMonitor(intervalMs: intervalMs)
  }

  func stopMonitor(handle: String) async throws { try await printerLike(handle).stopMonitor() }

  func getNetworkStatus(handle: String, timeoutMs: Int64?) async throws -> NetworkStatusMessage {
    try await printer(handle).networkStatus(timeoutMs: timeoutMs)
  }

  func requestPrintJobStatus(handle: String, printJobId: String, timeoutMs: Int64?) async throws -> PrintResultMessage {
    try await printer(handle).requestPrintJobStatus(printJobId, timeoutMs: timeoutMs)
  }

  func beginTransaction(handle: String) async throws { try await printerLike(handle).beginTransaction() }

  func endTransaction(handle: String) async throws { try await printerLike(handle).endTransaction() }

  func forceRecover(handle: String, timeoutMs: Int64?) async throws {
    try await printerLike(handle).forceRecover(timeoutMs: timeoutMs)
  }

  func forceReset(handle: String, timeoutMs: Int64?) async throws {
    try await printerLike(handle).forceReset(timeoutMs: timeoutMs)
  }

  func forcePulse(handle: String, drawer: String, pulse: String, timeoutMs: Int64?) async throws {
    try await printerLike(handle).forcePulse(drawer: drawer, pulse: pulse, timeoutMs: timeoutMs)
  }

  func forceStopSound(handle: String, timeoutMs: Int64?) async throws {
    try await printerLike(handle).forceStopSound(timeoutMs: timeoutMs)
  }

  func forceCommand(handle: String, data: FlutterStandardTypedData, timeoutMs: Int64?) async throws {
    try await printerLike(handle).forceCommand(data.data, timeoutMs: timeoutMs)
  }

  func getPrinterInformation(handle: String, timeoutMs: Int64?) async throws -> String {
    try await printer(handle).printerInformation(timeoutMs: timeoutMs)
  }

  func getMaintenanceCounter(handle: String, type: String, timeoutMs: Int64?) async throws -> Int64 {
    try await printer(handle).maintenanceCounter(type: type, timeoutMs: timeoutMs)
  }

  func resetMaintenanceCounter(handle: String, type: String, timeoutMs: Int64?) async throws {
    try await printer(handle).resetMaintenanceCounter(type: type, timeoutMs: timeoutMs)
  }

  func getPrinterSettings(handle: String, types: [String], timeoutMs: Int64?) async throws -> [String: String] {
    try await printer(handle).printerSettings(types: types, timeoutMs: timeoutMs)
  }

  func setPrinterSettings(handle: String, settings: [String: String], timeoutMs: Int64?) async throws {
    try await printer(handle).setPrinterSettings(settings, timeoutMs: timeoutMs)
  }

  func getPrinterSettingEx(handle: String, password: String?, verifyCertificate: Bool, timeoutMs: Int64?) async throws -> String {
    try await printer(handle).printerSettingEx(password: password, verify: verifyCertificate, timeoutMs: timeoutMs)
  }

  func setPrinterSettingEx(handle: String, json: String, password: String?, verifyCertificate: Bool, timeoutMs: Int64?) async throws {
    try await printer(handle).setPrinterSettingEx(json: json, password: password, verify: verifyCertificate, timeoutMs: timeoutMs)
  }

  func verifyPassword(handle: String, password: String, verifyCertificate: Bool, timeoutMs: Int64?) async throws {
    try await printer(handle).verifyPassword(password, verify: verifyCertificate, timeoutMs: timeoutMs)
  }

  // MARK: - Line display

  func sendDisplayCommands(handle: String, commands: [[String: Any?]]) async throws {
    try await device(handle, LineDisplaySession.self, "line display").send(commands)
  }

  // MARK: - Cash changer

  private func changer(_ handle: String) throws -> CashChangerSession { try device(handle, CashChangerSession.self, "cash changer") }

  func readCashCount(handle: String) async throws -> [String: Int64] { try await changer(handle).readCashCount() }
  func beginDeposit(handle: String) async throws { try await changer(handle).beginDeposit() }
  func pauseDeposit(handle: String) async throws { try await changer(handle).pauseDeposit() }
  func restartDeposit(handle: String) async throws { try await changer(handle).restartDeposit() }
  func endDeposit(handle: String, config: String) async throws -> CashDepositMessage {
    try await changer(handle).endDeposit(config: config)
  }
  func dispenseChange(handle: String, amount: Int64) async throws { try await changer(handle).dispenseChange(amount) }
  func dispenseCash(handle: String, counts: [String: Int64]) async throws { try await changer(handle).dispenseCash(counts) }
  func collectCash(handle: String, type: String) async throws { try await changer(handle).collectCash(type: type) }
  func openCashDrawer(handle: String) async throws { try await changer(handle).openDrawer() }
  func sendCashChangerCommand(handle: String, data: FlutterStandardTypedData) async throws -> FlutterStandardTypedData {
    FlutterStandardTypedData(bytes: try await changer(handle).sendCommand(data.data))
  }
  func sendCashChangerDirectIO(handle: String, command: Int64, data: Int64, string: String) async throws -> DirectIOReplyMessage {
    try await changer(handle).sendDirectIO(command: command, data: data, string: string)
  }
  func setCashCountMode(handle: String, mode: String) async throws { try await changer(handle).setCountMode(mode) }
  func setLeftCash(handle: String, coins: Int64, bills: Int64) async throws {
    try await changer(handle).setLeftCash(coins: coins, bills: bills)
  }

  // MARK: - Payment terminal

  private func cat(_ handle: String) throws -> CatSession { try device(handle, CatSession.self, "payment terminal") }

  func catAuthorize(handle: String, kind: String, request: CatAuthorizeMessage) async throws -> CatResultMessage {
    try await cat(handle).authorize(kind: kind, request)
  }
  func catCashDeposit(handle: String, service: String, amount: Int64, sequence: Int64) async throws -> CatResultMessage {
    try await cat(handle).cashDeposit(service: service, amount: amount, sequence: sequence)
  }
  func catAccessDailyLog(
    handle: String, service: String, sequence: Int64, dailyLogType: String?, additionalSecurityInformation: String?
  ) async throws -> CatDailyLogResultMessage {
    try await cat(handle).accessDailyLog(service: service, sequence: sequence, type: dailyLogType, asi: additionalSecurityInformation)
  }
  func catSendDirectIO(
    handle: String, command: Int64, data: Int64, string: String, service: String, additionalSecurityInformation: String?
  ) async throws -> DirectIOReplyMessage {
    try await cat(handle).sendDirectIO(
      command: command, data: data, string: string, service: service, asi: additionalSecurityInformation)
  }
  func catCheckConnection(handle: String, additionalSecurityInformation: String?) async throws -> CatResultMessage {
    try await cat(handle).checkConnection(asi: additionalSecurityInformation)
  }
  func catCheckCard(handle: String, service: String, sequence: Int64, additionalSecurityInformation: String?) async throws
    -> CatResultMessage
  {
    try await cat(handle).checkCard(service: service, sequence: sequence, asi: additionalSecurityInformation)
  }
  func catClearOutput(handle: String) async throws -> CatResultMessage { try await cat(handle).clearOutput() }
  func catScanCode(handle: String) async throws -> CatResultMessage { try await cat(handle).scanCode() }
  func catScanData(handle: String, command: Int64, string: String) async throws -> CatResultMessage {
    try await cat(handle).scanData(command: command, string: string)
  }
  func catSetTrainingMode(handle: String, enabled: Bool) async throws { try await cat(handle).setTrainingMode(enabled) }
  func catGetTrainingMode(handle: String) async throws -> Bool { try await cat(handle).trainingMode() }
  func catSetTimeout(handle: String, timeoutMs: Int64) async throws { try await cat(handle).setTimeout(timeoutMs) }

  // MARK: - Hybrid printer

  private func hybrid(_ handle: String) throws -> HybridSession { try device(handle, HybridSession.self, "hybrid printer") }

  func sendHybridCommands(handle: String, commands: [[String: Any?]], timeoutMs: Int64?) async throws -> HybridResultMessage {
    try await hybrid(handle).print(commands: commands, timeoutMs: timeoutMs)
  }
  func getHybridStatus(handle: String) async throws -> HybridStatusMessage { try await hybrid(handle).status() }
  func hybridSelectPaperType(handle: String, type: String) async throws { try await hybrid(handle).selectPaperType(type) }
  func hybridWaitInsertion(handle: String, timeoutMs: Int64?) async throws -> HybridResultMessage {
    try await hybrid(handle).waitInsertion(timeoutMs: timeoutMs)
  }
  func hybridCancelInsertion(handle: String) async throws -> HybridResultMessage { try await hybrid(handle).cancelInsertion() }
  func hybridEjectPaper(handle: String) async throws -> HybridResultMessage { try await hybrid(handle).ejectPaper() }
  func hybridReadMicr(handle: String, font: String, timeoutMs: Int64?) async throws -> HybridResultMessage {
    try await hybrid(handle).readMicr(font: font, timeoutMs: timeoutMs)
  }
  func hybridCleanMicr(handle: String, timeoutMs: Int64?) async throws -> HybridResultMessage {
    try await hybrid(handle).cleanMicr(timeoutMs: timeoutMs)
  }
  func hybridSetWaitTime(handle: String, waitTimeMs: Int64) async throws { try await hybrid(handle).setWaitTime(waitTimeMs) }
  func hybridSetMode40Cpl(handle: String, enabled: Bool) async throws { try await hybrid(handle).setMode40Cpl(enabled) }

  // MARK: - LFC printer

  func sendLfcCommands(handle: String, commands: [[String: Any?]], jobNumber: Int64, timeoutMs: Int64?) async throws
    -> LfcSendResultMessage
  {
    try await device(handle, LfcSession.self, "LFC printer").print(commands: commands, jobNumber: jobNumber, timeoutMs: timeoutMs)
  }

  // MARK: - Events

  func events(sink: MessagesPigeonEventSink<EposEventMessage>) -> (() -> Void)? {
    let key = ObjectIdentifier(sink)
    lock.lock()
    sinks[key] = sink
    lock.unlock()
    return { [weak self] in
      guard let self = self else { return }
      self.lock.lock()
      self.sinks.removeValue(forKey: key)
      self.lock.unlock()
    }
  }
}

/// Runs the SDK discovery for a fixed time and returns what it found. The SDK allows
/// one discovery at a time: starting another (or `stop`) ends the current one, which
/// then returns what it found so far. Main thread only, except `Run.found`.
final class DiscoveryRunner {
  private final class Run: NSObject, Epos2DiscoveryDelegate {
    private let lock = NSLock()
    private var byTarget: [String: DiscoveredDeviceMessage] = [:]
    private var order: [String] = []
    let done = Pending<Void>()

    var found: [DiscoveredDeviceMessage] {
      lock.lock()
      defer { lock.unlock() }
      return order.compactMap { byTarget[$0] }
    }

    func onDiscovery(_ deviceInfo: Epos2DeviceInfo!) {
      guard let info = deviceInfo, let target = info.target, !target.isEmpty else { return }
      func nonEmpty(_ s: String?) -> String? { (s?.isEmpty ?? true) ? nil : s }
      let device = DiscoveredDeviceMessage(
        target: target,
        deviceName: nonEmpty(info.deviceName),
        deviceType: Consts.name("deviceType", info.deviceType),
        ipAddress: nonEmpty(info.ipAddress),
        macAddress: nonEmpty(info.macAddress),
        bdAddress: nonEmpty(info.bdAddress),
        leBdAddress: nonEmpty(info.leBdAddress))
      // Key by target: unique across TCP, BT and USB.
      lock.lock()
      defer { lock.unlock() }
      if byTarget[target] == nil { order.append(target) }
      byTarget[target] = device
    }
  }

  private var current: Run?

  func discover(_ o: DiscoveryOptionsMessage) async throws -> [DiscoveredDeviceMessage] {
    let run: Run = try await MainActor.run {
      let filter = Epos2FilterOption()
      filter.portType = try Consts.value("portType", o.portType)
      filter.deviceType = try Consts.value("deviceType", o.deviceType, default: v(EPOS2_TYPE_ALL))
      if let broadcast = o.broadcast { filter.broadcast = broadcast }
      // epsonNameFilter, includeBondedDevices and usbDeviceName are Android-only SDK options.
      self.finishCurrent()
      self.stopSdk()
      let run = Run()
      try Consts.check(Epos2Discovery.start(filter, delegate: run)) {
        "Error while searching for printers (\(Consts.errorName($0)))"
      }
      self.current = run
      return run
    }
    _ = try? await run.done.wait(timeoutMs: o.timeoutMs ?? 7000, what: "finish discovery")
    await MainActor.run {
      if self.current === run {
        self.current = nil
        self.stopSdk()
      }
    }
    return run.found
  }

  func stop() {
    finishCurrent()
    stopSdk()
  }

  /// Main thread. Ends the running discovery, which then returns what it found.
  func finishCurrent() {
    guard let run = current else { return }
    current = nil
    stopSdk()
    run.done.complete(.success(()))
  }

  private func stopSdk() {
    // stop() returns ERR_PROCESSING while the SDK is busy; retry briefly.
    for _ in 0..<20 {
      if Epos2Discovery.stop() != v(EPOS2_ERR_PROCESSING) { return }
      Thread.sleep(forTimeInterval: 0.05)
    }
  }
}
