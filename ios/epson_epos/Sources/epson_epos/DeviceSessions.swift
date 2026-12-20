import Flutter
import Foundation
import libepos2

// Mirrors Android's DeviceSessions.kt.

// MARK: - Line display (customer display)

final class LineDisplaySession: DeviceSession, Epos2DispReceiveDelegate, @unchecked Sendable {
  let display: Epos2LineDisplay
  private static let receive = "receive"

  init(handle: String, display: Epos2LineDisplay, emit: @escaping (EposEventMessage) -> Void) {
    self.display = display
    super.init(handle: handle, emit: emit)
    display.setReceiveEventDelegate(self)
    display.setConnectionEventDelegate(self)
  }

  override func sdkDisconnect() -> Int32 { display.disconnect() }
  override func connection() -> Int32 { display.getStatus()?.connection ?? EPOS2_UNKNOWN }
  override var admin: String? { display.getAdmin() }
  override var location: String? { display.getLocation() }

  override func detachDelegates() {
    display.clearCommandBuffer()
    display.setReceiveEventDelegate(nil)
    display.setConnectionEventDelegate(nil)
  }

  func connect(target: String, timeoutMs: Int64?) async throws {
    try await connect { self.display.connect(target, timeout: sdkTimeout(timeoutMs)) }
  }

  func send(_ commands: [[String: Any?]]) async throws {
    try await op {
      defer { queue.async { _ = self.display.clearCommandBuffer() } }
      // Registering an image can take up to 320 s (manual); everything else uses the normal wait.
      let registering = commands.contains { $0["id"] as? String == "registerDownloadImage" }
      let waitMs = registering ? 330_000 : callbackWaitMs(nil)
      let code: Int32 = try await request(Self.receive, waitMs: waitMs, what: "show the data") {
        try DisplayCommandApplier(self.display).applyAll(commands)
        try Consts.check(self.display.sendData())
      }
      guard Consts.isSuccess(code) else {
        throw PigeonError(
          code: Consts.codeName(code),
          message: "The display rejected the data: \(EpsonMappings.callbackCodeMessage(code))", details: nil)
      }
    }
  }

  func onDispReceive(_ displayObj: Epos2LineDisplay!, code: Int32) { deliver(Self.receive, code) }
}

// MARK: - Barcode scanner and magnetic stripe reader: connect, then events.

final class ScannerSession: DeviceSession, Epos2ScanDelegate, @unchecked Sendable {
  let scanner: Epos2BarcodeScanner

  init(handle: String, scanner: Epos2BarcodeScanner, emit: @escaping (EposEventMessage) -> Void) {
    self.scanner = scanner
    super.init(handle: handle, emit: emit)
    scanner.setScanEventDelegate(self)
    scanner.setConnectionEventDelegate(self)
  }

  override func sdkDisconnect() -> Int32 { scanner.disconnect() }
  override func connection() -> Int32 { scanner.getStatus()?.connection ?? EPOS2_UNKNOWN }
  override var admin: String? { scanner.getAdmin() }
  override var location: String? { scanner.getLocation() }

  override func detachDelegates() {
    scanner.setScanEventDelegate(nil)
    scanner.setConnectionEventDelegate(nil)
  }

  func connect(target: String, timeoutMs: Int64?) async throws {
    try await connect { self.scanner.connect(target, timeout: sdkTimeout(timeoutMs)) }
  }

  func onScanData(_ scannerObj: Epos2BarcodeScanner!, scanData: String!) {
    emit(ScanDataEventMessage(handle: handle, data: scanData ?? ""))
  }
}

final class MsrSession: DeviceSession, Epos2MSRDataDelegate, @unchecked Sendable {
  let msr: Epos2MSR

  init(handle: String, msr: Epos2MSR, emit: @escaping (EposEventMessage) -> Void) {
    self.msr = msr
    super.init(handle: handle, emit: emit)
    msr.setDataEventDelegate(self)
    msr.setConnectionEventDelegate(self)
  }

  override func sdkDisconnect() -> Int32 { msr.disconnect() }
  override func connection() -> Int32 { msr.getStatus()?.connection ?? EPOS2_UNKNOWN }
  override var admin: String? { msr.getAdmin() }
  override var location: String? { msr.getLocation() }

  override func detachDelegates() {
    msr.setDataEventDelegate(nil)
    msr.setConnectionEventDelegate(nil)
  }

  func connect(target: String, timeoutMs: Int64?) async throws {
    try await connect { self.msr.connect(target, timeout: sdkTimeout(timeoutMs)) }
  }

  func onMSRData(_ msrObj: Epos2MSR!, data d: Epos2MSRData!) {
    guard let d = d else { return }
    emit(MsrDataEventMessage(handle: handle, data: MsrDataMessage(
      track1: d.track1, track2: d.track2, track4: d.track4,
      accountNumber: d.accountNumber, expirationData: d.expirationData,
      surname: d.surname, firstName: d.firstName, middleInitial: d.middleInitial,
      title: d.title, serviceCode: d.serviceCode,
      track1Dd: d.track1_dd, track2Dd: d.track2_dd)))
  }
}

// MARK: - Cash changer

final class CashChangerSession: DeviceSession, @unchecked Sendable {
  let changer: Epos2CashChanger
  private static let count = "count", depositEnd = "depositEnd", dispense = "dispense", collect = "collect"
  private static let command = "command", directIO = "directIO", config = "config"
  private static let waitMs: Int64 = 120_000

  init(handle: String, changer: Epos2CashChanger, emit: @escaping (EposEventMessage) -> Void) {
    self.changer = changer
    super.init(handle: handle, emit: emit)
    changer.setCashCountEventDelegate(self)
    changer.setDepositEventDelegate(self)
    changer.setDispenseEventDelegate(self)
    changer.setCollectEventDelegate(self)
    changer.setCommandReplyEventDelegate(self)
    changer.setDirectIOCommandReplyEventDelegate(self)
    changer.setDirectIOEventDelegate(self)
    changer.setStatusUpdateEventDelegate(self)
    changer.setStatusChangeEventDelegate(self)
    changer.setConfigChangeEventDelegate(self)
    changer.setOpenDrawerEventDelegate(self)
    changer.setConnectionEventDelegate(self)
  }

  override func sdkDisconnect() -> Int32 { changer.disconnect() }
  override func connection() -> Int32 { changer.getStatus()?.connection ?? EPOS2_UNKNOWN }
  override var admin: String? { changer.getAdmin() }
  override var location: String? { changer.getLocation() }
  var oposErrorCode: Int32 { changer.getOposErrorCode() }

  override func detachDelegates() {
    changer.setCashCountEventDelegate(nil)
    changer.setDepositEventDelegate(nil)
    changer.setDispenseEventDelegate(nil)
    changer.setCollectEventDelegate(nil)
    changer.setCommandReplyEventDelegate(nil)
    changer.setDirectIOCommandReplyEventDelegate(nil)
    changer.setDirectIOEventDelegate(nil)
    changer.setStatusUpdateEventDelegate(nil)
    changer.setStatusChangeEventDelegate(nil)
    changer.setConfigChangeEventDelegate(nil)
    changer.setOpenDrawerEventDelegate(nil)
    changer.setConnectionEventDelegate(nil)
  }

  func connect(target: String, timeoutMs: Int64?) async throws {
    try await connect { self.changer.connect(target, timeout: sdkTimeout(timeoutMs)) }
  }

  private func check(_ code: Int32, _ what: String) throws {
    guard code != v(EPOS2_CCHANGER_CODE_SUCCESS) else { return }
    let name = Consts.name("cchangerCode", code)
    let opos = code == v(EPOS2_CCHANGER_CODE_ERR_OPOSCODE) ? " (OPOS error \(changer.getOposErrorCode()))" : ""
    throw PigeonError(code: name, message: "Could not \(what): \(name)\(opos).", details: nil)
  }

  private func call(_ kind: String, _ what: String, _ start: @escaping () -> Int32) async throws {
    try await op {
      let code: Int32 = try await request(kind, waitMs: Self.waitMs, what: what) { try Consts.check(start()) }
      try check(code, what)
    }
  }

  func readCashCount() async throws -> [String: Int64] {
    try await op {
      let (code, counts): (Int32, [String: Int64]) = try await request(Self.count, waitMs: Self.waitMs, what: "count the cash") {
        try Consts.check(self.changer.readCashCount())
      }
      try check(code, "count the cash")
      return counts
    }
  }

  func beginDeposit() async throws { try await op { try await onQueue { try Consts.check(self.changer.beginDeposit()) } } }
  func pauseDeposit() async throws { try await op { try await onQueue { try Consts.check(self.changer.pauseDeposit()) } } }
  func restartDeposit() async throws { try await op { try await onQueue { try Consts.check(self.changer.restartDeposit()) } } }

  func endDeposit(config: String) async throws -> CashDepositMessage {
    let c = try Consts.value("depositConfig", config)
    return try await op {
      try await request(Self.depositEnd, waitMs: Self.waitMs, what: "finish the deposit") {
        try Consts.check(self.changer.endDeposit(c))
      }
    }
  }

  func dispenseChange(_ amount: Int64) async throws {
    try await call(Self.dispense, "dispense change") { self.changer.dispenseChange(Int(amount)) }
  }

  func dispenseCash(_ counts: [String: Int64]) async throws {
    let data = counts.mapValues { NSNumber(value: $0) }
    try await call(Self.dispense, "dispense cash") { self.changer.dispenseCash(data) }
  }

  func collectCash(type: String) async throws {
    let t = try Consts.value("collect", type)
    try await call(Self.collect, "collect the cash") { self.changer.collectCash(t) }
  }

  func openDrawer() async throws { try await op { try await onQueue { try Consts.check(self.changer.openDrawer()) } } }

  func sendCommand(_ data: Data) async throws -> Data {
    try await op {
      let (code, reply): (Int32, Data) = try await request(Self.command, waitMs: Self.waitMs, what: "answer the command") {
        try Consts.check(self.changer.sendCommand(data))
      }
      try check(code, "send the command")
      return reply
    }
  }

  func sendDirectIO(command: Int64, data: Int64, string: String) async throws -> DirectIOReplyMessage {
    try await op {
      try await request(Self.directIO, waitMs: Self.waitMs, what: "answer the DirectIO command") {
        try Consts.check(self.changer.sendDirectIOCommand(Int(command), data: Int(data), string: string))
      }
    }
  }

  func setCountMode(_ mode: String) async throws {
    let m = try Consts.value("countMode", mode)
    try await call(Self.config, "change the count mode") { self.changer.setConfigCountMode(m) }
  }

  func setLeftCash(coins: Int64, bills: Int64) async throws {
    try await call(Self.config, "change the cash to leave") { self.changer.setConfigLeftCash(Int(coins), bills: Int(bills)) }
  }

  fileprivate static func counts(_ data: [AnyHashable: Any]?) -> [String: Int64] {
    var out: [String: Int64] = [:]
    for (key, value) in data ?? [:] { out["\(key)"] = (value as? NSNumber)?.int64Value ?? 0 }
    return out
  }
}

extension CashChangerSession: Epos2CChangerCashCountDelegate, Epos2CChangerDepositDelegate, Epos2CChangerDispenseDelegate,
  Epos2CChangerCollectDelegate, Epos2CChangerCommandReplyDelegate, Epos2CChangerDirectIOCommandReplyDelegate,
  Epos2CChangerDirectIODelegate, Epos2CChangerStatusUpdateDelegate, Epos2CChangerStatusChangeDelegate,
  Epos2CChangerConfigChangeDelegate, Epos2CChangerOpenDrawerDelegate
{
  func onCChangerOpenDrawer(_ cchangerObj: Epos2CashChanger!, code: Int32) {
    emit(CashChangerDrawerEventMessage(handle: handle, code: Consts.name("cchangerCode", code)))
  }

  func onCChangerCashCount(_ cchangerObj: Epos2CashChanger!, code: Int32, data: [AnyHashable: Any]!) {
    deliver(Self.count, (code, Self.counts(data)) as (Int32, [String: Int64]))
  }

  func onCChangerDeposit(_ cchangerObj: Epos2CashChanger!, code: Int32, status: Int32, amount: Int, data: [AnyHashable: Any]!) {
    let deposit = CashDepositMessage(
      code: Consts.name("cchangerCode", code),
      status: Consts.name("depositStatus", status),
      amount: Int64(amount),
      counts: Self.counts(data))
    emit(CashDepositEventMessage(handle: handle, deposit: deposit))
    if status == v(EPOS2_CCHANGER_STATUS_END) || status == v(EPOS2_CCHANGER_STATUS_ERR) { deliver(Self.depositEnd, deposit) }
  }

  func onCChangerDispense(_ cchangerObj: Epos2CashChanger!, code: Int32) { deliver(Self.dispense, code) }

  func onCChangerCollect(_ cchangerObj: Epos2CashChanger!, code: Int32) { deliver(Self.collect, code) }

  func onCChangerCommandReply(_ cchangerObj: Epos2CashChanger!, code: Int32, data: Data!) {
    deliver(Self.command, (code, data ?? Data()) as (Int32, Data))
  }

  func onCChangerDirectIOCommandReply(_ cchangerObj: Epos2CashChanger!, code: Int32, command: Int, data: Int, string: String!) {
    deliver(Self.directIO, DirectIOReplyMessage(
      code: Consts.name("cchangerCode", code), command: Int64(command), data: Int64(data), string: string))
  }

  func onCChangerDirectIO(_ cchangerObj: Epos2CashChanger!, eventnumber: Int, data: Int, string: String!) {
    emit(DirectIOEventMessage(handle: handle, eventNumber: Int64(eventnumber), data: Int64(data), string: string))
  }

  func onCChangerStatusUpdate(_ cchangerObj: Epos2CashChanger!, status: Int) {
    emit(DeviceStatusUpdateEventMessage(handle: handle, status: Consts.name("cchangerSue", Int32(truncatingIfNeeded: status))))
  }

  func onCChangerStatusChange(_ cchangerObj: Epos2CashChanger!, code: Int32, status: [AnyHashable: Any]!) {
    var units: [String: String] = [:]
    for (key, value) in status ?? [:] {
      units["\(key)"] = Consts.name("cashUnitStatus", (value as? NSNumber)?.int32Value ?? EPOS2_UNKNOWN)
    }
    emit(CashStatusChangeEventMessage(handle: handle, code: Consts.name("cchangerCode", code), status: units))
  }

  func onCChangerConfigChange(_ cchangerObj: Epos2CashChanger!, code: Int32) { deliver(Self.config, code) }
}

// MARK: - Payment terminal (CAT)

final class CatSession: DeviceSession, @unchecked Sendable {
  let cat: Epos2CAT
  /// CAT operations wait for the customer, so allow longer than other devices.
  /// How long a CAT call waits for its result. The terminal's own timeout defaults to none, so the
  /// wait is effectively unbounded until setTimeout; disconnect or clearOutput end it.
  private var waitMs: Int64 = CatSession.noTimeoutWaitMs
  private static let noTimeoutWaitMs: Int64 = 24 * 60 * 60 * 1000
  private static let authorize = "authorize", cashDeposit = "cashDeposit", dailyLog = "dailyLog", directIO = "directIO"
  private static let check = "check", clear = "clear", scanCode = "scanCode", scanData = "scanData"
  private static let checkCard = "checkCard"

  init(handle: String, cat: Epos2CAT, emit: @escaping (EposEventMessage) -> Void) {
    self.cat = cat
    super.init(handle: handle, emit: emit)
    cat.setAuthorizeSalesEventDelegate(self)
    cat.setAuthorizeVoidEventDelegate(self)
    cat.setAuthorizeRefundEventDelegate(self)
    cat.setAuthorizeCompletionEventDelegate(self)
    cat.setCashDepositEventDelegate(self)
    // The manual asks for one daily-log delegate, the Ex one (it also carries the additional
    // security information); it answers accessDailyLog.
    cat.setAccessDailyLogExEventDelegate(self)
    cat.setCheckCardEventDelegate(self)
    cat.setDirectIOCommandReplyEventDelegate(self)
    cat.setCheckConnectionEventDelegate(self)
    cat.setClearOutputEventDelegate(self)
    cat.setScanCodeEventDelegate(self)
    cat.setScanDataEventDelegate(self)
    cat.setDirectIOEventDelegate(self)
    cat.setStatusUpdateEventDelegate(self)
    cat.setConnectionEventDelegate(self)
  }

  override func sdkDisconnect() -> Int32 { cat.disconnect() }
  override func connection() -> Int32 { cat.getStatus()?.connection ?? EPOS2_UNKNOWN }
  override var admin: String? { cat.getAdmin() }
  override var location: String? { cat.getLocation() }
  var oposErrorCode: Int32 { cat.getOposErrorCode() }

  override func detachDelegates() {
    cat.setAuthorizeSalesEventDelegate(nil)
    cat.setAuthorizeVoidEventDelegate(nil)
    cat.setAuthorizeRefundEventDelegate(nil)
    cat.setAuthorizeCompletionEventDelegate(nil)
    cat.setCashDepositEventDelegate(nil)
    cat.setAccessDailyLogEventDelegate(nil)
    cat.setAccessDailyLogExEventDelegate(nil)
    cat.setCheckCardEventDelegate(nil)
    cat.setDirectIOCommandReplyEventDelegate(nil)
    cat.setCheckConnectionEventDelegate(nil)
    cat.setClearOutputEventDelegate(nil)
    cat.setScanCodeEventDelegate(nil)
    cat.setScanDataEventDelegate(nil)
    cat.setDirectIOEventDelegate(nil)
    cat.setStatusUpdateEventDelegate(nil)
    cat.setConnectionEventDelegate(nil)
  }

  func connect(target: String, timeoutMs: Int64?) async throws {
    try await connect { self.cat.connect(target, timeout: sdkTimeout(timeoutMs)) }
  }

  private func run<T>(_ kind: String, _ what: String, _ start: @escaping () -> Int32) async throws -> T {
    try await op { try await request(kind, waitMs: waitMs, what: what) { try Consts.check(start()) } }
  }

  func authorize(kind: String, _ r: CatAuthorizeMessage) async throws -> CatResultMessage {
    let service = try Consts.value("catService", r.service)
    let full = r.amount != nil || r.tax != nil || r.additionalSecurityInformation != nil
    let total = Int(r.totalAmount), seq = Int(r.sequence)
    // totalAmount includes tax, so the sales amount without it is the rest.
    let tax = Int(r.tax ?? 0), amount = Int(r.amount ?? (r.totalAmount - (r.tax ?? 0)))
    let asi = r.additionalSecurityInformation ?? ""
    let c = cat
    let start: () -> Int32
    switch kind {
    case "sales":
      start = { full ? c.authorizeSales(service, totalAmount: total, amount: amount, tax: tax, sequence: seq, additionalSecurityInformation: asi)
        : c.authorizeSales(service, totalAmount: total, sequence: seq) }
    case "void":
      start = { full ? c.authorizeVoid(service, totalAmount: total, amount: amount, tax: tax, sequence: seq, additionalSecurityInformation: asi)
        : c.authorizeVoid(service, totalAmount: total, sequence: seq) }
    case "refund":
      start = { full ? c.authorizeRefund(service, totalAmount: total, amount: amount, tax: tax, sequence: seq, additionalSecurityInformation: asi)
        : c.authorizeRefund(service, totalAmount: total, sequence: seq) }
    case "completion":
      start = { full ? c.authorizeCompletion(service, totalAmount: total, amount: amount, tax: tax, sequence: seq, additionalSecurityInformation: asi)
        : c.authorizeCompletion(service, totalAmount: total, sequence: seq) }
    default:
      throw PigeonError(
        code: "INVALID_ARGUMENT", message: "Unknown authorize kind '\(kind)' (sales, void, refund or completion).", details: nil)
    }
    return try await run(Self.authorize, "authorize the payment", start)
  }

  func cashDeposit(service: String, amount: Int64, sequence: Int64) async throws -> CatResultMessage {
    let s = try Consts.value("catService", service)
    return try await run(Self.cashDeposit, "deposit the cash") { self.cat.cashDeposit(s, amount: Int(amount), sequence: Int(sequence)) }
  }

  func accessDailyLog(service: String, sequence: Int64, type: String?, asi: String?) async throws -> CatDailyLogResultMessage {
    let s = try Consts.value("catService", service)
    return try await run(Self.dailyLog, "read the daily log") {
      type == nil && asi == nil
        ? self.cat.accessDailyLog(s, sequence: Int(sequence))
        : self.cat.accessDailyLog(s, sequence: Int(sequence), dailyLogType: type ?? "", additionalSecurityInformation: asi ?? "")
    }
  }

  func sendDirectIO(command: Int64, data: Int64, string: String, service: String, asi: String?) async throws -> DirectIOReplyMessage {
    let s = try Consts.value("catService", service)
    return try await run(Self.directIO, "answer the DirectIO command") {
      asi.map { self.cat.sendDirectIOCommand(Int(command), data: Int(data), string: string, service: s, additionalSecurityInformation: $0) }
        ?? self.cat.sendDirectIOCommand(Int(command), data: Int(data), string: string, service: s)
    }
  }

  /// Reads a card without charging it (SDK 2.39+).
  func checkCard(service: String, sequence: Int64, asi: String?) async throws -> CatResultMessage {
    let s = try Consts.value("catService", service)
    return try await run(Self.checkCard, "read the card") {
      self.cat.checkCard(s, sequence: Int(sequence), additionalSecurityInformation: asi ?? "")
    }
  }

  func checkConnection(asi: String?) async throws -> CatResultMessage {
    try await run(Self.check, "check the connection") { self.cat.checkConnection(asi ?? "") }
  }

  /// Aborts the running operation, so it doesn't wait for it.
  func clearOutput() async throws -> CatResultMessage {
    try await request(Self.clear, waitMs: waitMs, what: "clear the output") { try Consts.check(self.cat.clearOutput()) }
  }

  func scanCode() async throws -> CatResultMessage {
    try await run(Self.scanCode, "scan a code") { self.cat.scanCode() }
  }

  func scanData(command: Int64, string: String) async throws -> CatResultMessage {
    try await run(Self.scanData, "scan data") { self.cat.scanData(Int(command), string: string) }
  }

  func setTrainingMode(_ enabled: Bool) async throws {
    try await op { try await onQueue { try Consts.check(self.cat.setTrainingMode(sdkBool(enabled))) } }
  }

  func trainingMode() async throws -> Bool {
    try await op { try await onQueue { self.cat.getTrainingMode() == EPOS2_TRUE } }
  }

  func setTimeout(_ timeoutMs: Int64) async throws {
    try await op {
      try await onQueue { try Consts.check(self.cat.setTimeout(Int(timeoutMs))) }
      // 0 or -1 mean "no timeout" to the terminal.
      waitMs = timeoutMs > 0 ? timeoutMs + 30_000 : Self.noTimeoutWaitMs
    }
  }

  fileprivate static func dailyLogs(_ dailyLog: [Any]?) -> [CatDailyLogMessage] {
    (dailyLog ?? []).compactMap { $0 as? Epos2CATDailyLog }.map {
      CatDailyLogMessage(
        kid: $0.kid, salesCount: Int64($0.salesCount), salesAmount: Int64($0.salesAmount),
        voidCount: Int64($0.voidCount), voidAmount: Int64($0.voidAmount))
    }
  }

  fileprivate func base(_ code: Int32, sequence: Int? = nil, service: Int32? = nil) -> CatResultMessage {
    CatResultMessage(
      success: code == v(EPOS2_CAT_CODE_SUCCESS),
      code: Consts.name("catCode", code),
      oposErrorCode: code == v(EPOS2_CAT_CODE_ERR_OPOSCODE) ? Int64(cat.getOposErrorCode()) : nil,
      sequence: sequence.map { Int64($0) },
      service: service.map { Consts.name("catService", $0) })
  }

  fileprivate func authorized(_ code: Int32, _ seq: Int, _ service: Int32, _ r: Epos2CATAuthorizeResult?) {
    var m = base(code, sequence: seq, service: service)
    if let r = r {
      m.accountNumber = r.accountNumber
      m.settledAmount = Int64(r.settledAmount)
      m.slipNumber = r.slipNumber
      m.kid = r.kid
      m.approvalCode = r.approvalCode
      m.transactionNumber = r.transactionNumber
      m.paymentCondition = Consts.name("paymentCondition", r.paymentCondition)
      m.voidSlipNumber = r.voidSlipNumber
      m.transactionType = r.transactionType
      m.additionalSecurityInformation = r.additionalSecurityInformation
      m.balance = Int64(r.balance)
    }
    result(Self.authorize, m)
  }

  /// Delivers a CAT result, or, if nothing is waiting any more, sends it as an event so a late
  /// payment result isn't lost.
  fileprivate func result(_ kind: String, _ m: CatResultMessage) {
    if !deliver(kind, m) {
      emit(CatResultEventMessage(handle: handle, kind: kind, result: m))
    }
  }
}

extension CatSession: Epos2CATAuthorizeSalesDelegate, Epos2CATAuthorizeVoidDelegate, Epos2CATAuthorizeRefundDelegate,
  Epos2CATAuthorizeCompletionDelegate, Epos2CATCashDepositDelegate,
  Epos2CATDirectIOCommandReplyDelegate, Epos2CATCheckConnectionDelegate, Epos2CATClearOutputDelegate,
  Epos2CATScanCodeDelegate, Epos2CATScanDataDelegate, Epos2CATDirectIODelegate, Epos2CATStatusUpdateDelegate,
  Epos2CATCheckCardDelegate, Epos2CATAccessDailyLogExDelegate
{
  func onCATCheckCard(_ catObj: Epos2CAT!, code: Int32, sequence: Int, service: Int32, result r: Epos2CATCheckCardResult!) {
    var m = base(code, sequence: sequence, service: service)
    if let r = r {
      m.accountNumber = r.accountNumber
      m.settledAmount = Int64(r.settledAmount)
      m.slipNumber = r.slipNumber
      m.kid = r.kid
      m.approvalCode = r.approvalCode
      m.transactionNumber = r.transactionNumber
      m.paymentCondition = Consts.name("paymentCondition", r.paymentCondition)
      m.transactionType = r.transactionType
      m.additionalSecurityInformation = r.additionalSecurityInformation
      m.balance = Int64(r.balance)
    }
    result(Self.checkCard, m)
  }

  /// SDK 2.39+: the daily log with additional security information (same request as accessDailyLog).
  func onCATAccessDailyLogEx(
    _ catObj: Epos2CAT!, code: Int32, sequence: Int, service: Int32, dailyLog: [Any]!, additionalSecurityInformation asi: String!
  ) {
    var result = base(code, sequence: sequence, service: service)
    result.additionalSecurityInformation = asi
    deliver(Self.dailyLog, CatDailyLogResultMessage(result: result, logs: Self.dailyLogs(dailyLog)))
  }

  func onCATAuthorizeSales(_ catObj: Epos2CAT!, code: Int32, sequence: Int, service: Int32, result: Epos2CATAuthorizeResult!) {
    authorized(code, sequence, service, result)
  }

  func onCATAuthorizeVoid(_ catObj: Epos2CAT!, code: Int32, sequence: Int, service: Int32, result: Epos2CATAuthorizeResult!) {
    authorized(code, sequence, service, result)
  }

  func onCATAuthorizeRefund(_ catObj: Epos2CAT!, code: Int32, sequence: Int, service: Int32, result: Epos2CATAuthorizeResult!) {
    authorized(code, sequence, service, result)
  }

  func onCATAuthorizeCompletion(_ catObj: Epos2CAT!, code: Int32, sequence: Int, service: Int32, result: Epos2CATAuthorizeResult!) {
    authorized(code, sequence, service, result)
  }

  func onCATCashDeposit(_ catObj: Epos2CAT!, code: Int32, sequence: Int, service: Int32, result r: Epos2CATCashDepositResult!) {
    var m = base(code, sequence: sequence, service: service)
    if let r = r {
      m.accountNumber = r.accountNumber
      m.slipNumber = r.slipNumber
      m.paymentCondition = Consts.name("paymentCondition", r.paymentCondition)
      m.additionalSecurityInformation = r.additionalSecurityInformation
      m.balance = Int64(r.balance)
    }
    result(Self.cashDeposit, m)
  }


  func onCATDirectIOCommandReply(
    _ catObj: Epos2CAT!, code: Int32, command: Int, data: Int, string: String!, sequence: Int, service: Int32,
    result r: Epos2CATDirectIOResult!
  ) {
    var result: CatResultMessage? = nil
    if let r = r {
      var m = base(code)
      m.accountNumber = r.accountNumber
      m.settledAmount = Int64(r.settledAmount)
      m.slipNumber = r.slipNumber
      m.transactionNumber = r.transactionNumber
      m.paymentCondition = Consts.name("paymentCondition", r.paymentCondition)
      m.balance = Int64(r.balance)
      m.additionalSecurityInformation = r.additionalSecurityInformation
      result = m
    }
    deliver(Self.directIO, DirectIOReplyMessage(
      code: Consts.name("catCode", code), command: Int64(command), data: Int64(data), string: string,
      sequence: Int64(sequence), service: Consts.name("catService", service), result: result))
  }

  func onCATCheckConnection(_ catObj: Epos2CAT!, code: Int32, additionalSecurityInformation asi: String!) {
    var m = base(code)
    m.additionalSecurityInformation = asi
    deliver(Self.check, m)
  }

  func onCATClearOutput(_ catObj: Epos2CAT!, code: Int32, abortCode: Int) {
    var m = base(code)
    m.abortCode = Int64(abortCode)
    deliver(Self.clear, m)
  }

  func onCATScanCode(_ catObj: Epos2CAT!, code: Int32, additionalSecurityInformation asi: String!) {
    var m = base(code)
    m.additionalSecurityInformation = asi
    deliver(Self.scanCode, m)
  }

  func onCATScanData(_ catObj: Epos2CAT!, code: Int32, additionalSecurityInformation asi: String!) {
    var m = base(code)
    m.additionalSecurityInformation = asi
    deliver(Self.scanData, m)
  }

  func onCATDirectIO(_ catObj: Epos2CAT!, eventNumber: Int, data: Int, string: String!) {
    emit(DirectIOEventMessage(handle: handle, eventNumber: Int64(eventNumber), data: Int64(data), string: string))
  }

  func onCATStatusUpdate(_ catObj: Epos2CAT!, status: Int) {
    emit(DeviceStatusUpdateEventMessage(handle: handle, status: Consts.name("catSue", Int32(truncatingIfNeeded: status))))
  }
}

// MARK: - Hybrid printer (receipt + slip/validation/endorsement, MICR)

final class HybridSession: PrinterLikeSession, Epos2HybdReceiveDelegate, Epos2HybdStatusChangeDelegate, @unchecked Sendable {
  let printer: Epos2HybridPrinter

  init(handle: String, printer: Epos2HybridPrinter, emit: @escaping (EposEventMessage) -> Void) {
    self.printer = printer
    super.init(handle: handle, common: printer, emit: emit)
    printer.setReceiveEventDelegate(self)
    printer.setStatusChangeEventDelegate(self)
    printer.setConnectionEventDelegate(self)
  }

  override var kind: String { "hybrid" }
  override func sdkDisconnect() -> Int32 { printer.disconnect() }
  override func connection() -> Int32 { printer.getStatus()?.connection ?? EPOS2_UNKNOWN }
  override var admin: String? { printer.getAdmin() }
  override var location: String? { printer.getLocation() }
  override func setIntervalSdk(_ ms: Int) -> Int32? { printer.setInterval(ms) }
  override func forceCommandSdk(_ data: Data, _ timeout: Int) -> Int32? { printer.forceCommand(data, timeout: timeout) }

  override func detachDelegates() {
    printer.clearCommandBuffer()
    printer.setReceiveEventDelegate(nil)
    printer.setStatusChangeEventDelegate(nil)
    printer.setConnectionEventDelegate(nil)
  }

  func connect(target: String, timeoutMs: Int64?) async throws {
    try await connect { self.printer.connect(target, timeout: sdkTimeout(timeoutMs)) }
  }

  private func call(_ method: Int32, _ timeoutMs: Int64?, _ what: String, _ start: @escaping () -> Int32) async throws
    -> HybridResultMessage
  {
    try await request(Consts.name("hybridMethod", method), waitMs: callbackWaitMs(timeoutMs), what: what) {
      try Consts.check(start())
    }
  }

  func print(commands: [[String: Any?]], timeoutMs: Int64?) async throws -> HybridResultMessage {
    try await op {
      try await withCommands(commands) {
        try await call(v(EPOS2_METHOD_SENDDATA), timeoutMs, "confirm the print job") { self.printer.sendData(sdkTimeout(timeoutMs)) }
      }
    }
  }

  func status() async throws -> HybridStatusMessage {
    try await op { try await onQueue { hybridStatus(self.printer.getStatus()) } }
  }

  func selectPaperType(_ type: String) async throws {
    let t = try Consts.value("paperType", type)
    try await op { try await onQueue { try Consts.check(self.printer.selectPaperType(t)) } }
  }

  func waitInsertion(timeoutMs: Int64?) async throws -> HybridResultMessage {
    try await op {
      try await call(v(EPOS2_METHOD_WAITINSERTION), timeoutMs, "detect the paper") { self.printer.waitInsertion(sdkTimeout(timeoutMs)) }
    }
  }

  /// Ends a pending `waitInsertion`, `readMicr` or `cleanMicr` (they end with CODE_CANCELED).
  /// Not under the op lock: it has to run while one of them waits.
  func cancelInsertion() async throws -> HybridResultMessage {
    try await call(v(EPOS2_METHOD_CANCELINSERTION), nil, "cancel waiting for the paper") { self.printer.cancelInsertion() }
  }

  func ejectPaper() async throws -> HybridResultMessage {
    try await op { try await call(v(EPOS2_METHOD_EJECTPAPER), nil, "eject the paper") { self.printer.ejectPaper() } }
  }

  func readMicr(font: String, timeoutMs: Int64?) async throws -> HybridResultMessage {
    let f = try Consts.value("micrFont", font)
    return try await op {
      try await call(v(EPOS2_METHOD_READMICRDATA), timeoutMs, "read the MICR data") {
        self.printer.readMicrData(f, timeout: sdkTimeout(timeoutMs))
      }
    }
  }

  func cleanMicr(timeoutMs: Int64?) async throws -> HybridResultMessage {
    try await op {
      try await call(v(EPOS2_METHOD_CLEANMICRREADER), timeoutMs, "clean the MICR reader") {
        self.printer.cleanMicrReader(sdkTimeout(timeoutMs))
      }
    }
  }

  func setWaitTime(_ ms: Int64) async throws {
    try await op { try await onQueue { try Consts.check(self.printer.setWaitTime(Int(ms))) } }
  }

  func setMode40Cpl(_ enabled: Bool) async throws {
    try await op { try await onQueue { try Consts.check(self.printer.setMode40Cpl(sdkBool(enabled))) } }
  }

  func onHybdReceive(
    _ hybridPrinterObj: Epos2HybridPrinter!, method: Int32, code: Int32, micrData: String!, status: Epos2HybridPrinterStatusInfo!
  ) {
    let ok = Consts.isSuccess(code)
    let result = HybridResultMessage(
      success: ok,
      method: Consts.name("hybridMethod", method),
      code: Consts.codeName(code),
      message: ok ? nil : EpsonMappings.callbackCodeMessage(code),
      micrData: micrData,
      status: status.map(hybridStatus))
    // Each result answers only its own method's call.
    if !deliver(result.method, result) { NSLog("[epson_epos] Unrequested hybrid result: \(result.method) \(result.code)") }
    // A successful cancel ends whatever was waiting for paper, if the SDK hasn't answered it already.
    if method == v(EPOS2_METHOD_CANCELINSERTION) && ok {
      for waiting in [EPOS2_METHOD_WAITINSERTION, EPOS2_METHOD_READMICRDATA, EPOS2_METHOD_CLEANMICRREADER] {
        let name = Consts.name("hybridMethod", v(waiting))
        _ = deliver(name, HybridResultMessage(
          success: false, method: name, code: "CODE_CANCELED", message: "Waiting for the paper was cancelled.",
          micrData: nil, status: result.status))
      }
    }
  }

  func onHybdStatusChange(_ hybridPrinterObj: Epos2HybridPrinter!, eventType: Int32) {
    emit(PrinterStatusEventMessage(handle: handle, event: Consts.name("hybridEvent", eventType)))
  }
}

func hybridStatus(_ s: Epos2HybridPrinterStatusInfo?) -> HybridStatusMessage {
  func n(_ group: String, _ value: Int32?) -> String { value.map { Consts.name(group, $0) } ?? "UNKNOWN" }
  return HybridStatusMessage(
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
    insertionWaiting: n("insertionWaiting", s?.insertionWaiting),
    removalWaiting: n("removalWaiting", s?.removalWaiting),
    slipPaper: n("slipPaper", s?.slipPaper))
}

// MARK: - Liner-free label printer

final class LfcSession: PrinterLikeSession, Epos2LFCSendCompleteDelegate, Epos2LFCPrintCompleteDelegate,
  Epos2LFCStatusChangeDelegate, @unchecked Sendable
{
  let printer: Epos2LFCPrinter

  init(handle: String, printer: Epos2LFCPrinter, emit: @escaping (EposEventMessage) -> Void) {
    self.printer = printer
    super.init(handle: handle, common: printer, emit: emit)
    printer.setSendCompleteEventDelegate(self)
    printer.setPrintCompleteEventDelegate(self)
    printer.setStatusChangeEventDelegate(self)
  }

  override var kind: String { "LFC" }
  override var supportsTransactionsAndForce: Bool { false }
  override func sdkDisconnect() -> Int32 { printer.disconnect() }
  override func connection() -> Int32 { printer.getStatus()?.connection ?? EPOS2_UNKNOWN }

  override func detachDelegates() {
    printer.clearCommandBuffer()
    printer.setSendCompleteEventDelegate(nil)
    printer.setPrintCompleteEventDelegate(nil)
    printer.setStatusChangeEventDelegate(nil)
  }

  func connect(target: String, timeoutMs: Int64?) async throws {
    try await connect { self.printer.connect(target, timeout: sdkTimeout(timeoutMs)) }
  }

  func print(commands: [[String: Any?]], jobNumber: Int64, timeoutMs: Int64?) async throws -> LfcSendResultMessage {
    try await op {
      try await withCommands(commands) {
        try await request("send-\(jobNumber)", waitMs: callbackWaitMs(timeoutMs), what: "accept the label") {
          try Consts.check(self.printer.sendLFCData(sdkTimeout(timeoutMs), jobNumber: Int(jobNumber)))
        }
      }
    }
  }

  func status() async throws -> PrinterStatusMessage {
    try await op { try await onQueue { lfcStatus(self.printer.getStatus()) } }
  }

  func onSendComplete(_ lfcPrinterObj: Epos2LFCPrinter!, jobNumber: Int, code: Int32, status: Epos2LFCPrinterStatusInfo!) {
    let ok = Consts.isSuccess(code)
    let result = LfcSendResultMessage(
      success: ok, jobNumber: Int64(jobNumber), code: Consts.codeName(code),
      message: ok ? nil : EpsonMappings.callbackCodeMessage(code),
      status: status.map(lfcStatus))
    if !deliver("send-\(jobNumber)", result) { NSLog("[epson_epos] Unrequested LFC send result for job \(jobNumber)") }
  }

  func onPrintComplete(_ lfcPrinterObj: Epos2LFCPrinter!, jobNumber: Int) {
    emit(LfcPrintCompleteEventMessage(handle: handle, jobNumber: Int64(jobNumber)))
  }

  func onLFCStatusChange(_ lfcPrinterObj: Epos2LFCPrinter!, eventType: Int32) {
    emit(PrinterStatusEventMessage(handle: handle, event: Consts.name("lfcEvent", eventType)))
  }
}

func lfcStatus(_ s: Epos2LFCPrinterStatusInfo?) -> PrinterStatusMessage {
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
    paperTakenSensor: "UNKNOWN",
    unrecoverError: "UNKNOWN")
}
