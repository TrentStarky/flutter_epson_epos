import Flutter
import Foundation
import libepos2

/// One connected device. Mirrors Android's DeviceSession.kt.
///
/// Blocking SDK calls run on the session's serial queue, one operation at a time
/// (an operation includes waiting for its callback), so devices never block each
/// other and operations on one device never interleave. Results that arrive through
/// SDK delegates are handed with `deliver` to the operation waiting in `request`: no
/// thread ever waits on a semaphore for a delegate, whichever thread the SDK uses.
class DeviceSession: NSObject, Epos2ConnectionDelegate, @unchecked Sendable {
  let handle: String
  let emit: (EposEventMessage) -> Void
  let queue: DispatchQueue
  private let lock = AsyncLock()
  private let pendingLock = NSLock()
  private var pending: [String: Pending<Any>] = [:]

  init(handle: String, emit: @escaping (EposEventMessage) -> Void) {
    self.handle = handle
    self.emit = emit
    self.queue = DispatchQueue(label: "com.tlt.epson_epos.\(handle)")
    super.init()
  }

  // MARK: - Subclass hooks

  /// The SDK's disconnect status.
  func sdkDisconnect() -> Int32 { v(EPOS2_SUCCESS) }

  /// Removes the SDK delegates after disconnecting (on the session queue).
  func detachDelegates() {}

  /// The SDK connection status (EPOS2_TRUE / EPOS2_FALSE / EPOS2_UNKNOWN).
  func connection() -> Int32 { EPOS2_UNKNOWN }

  var admin: String? { nil }
  var location: String? { nil }

  // MARK: - Running operations

  /// Runs `body` after any earlier operation on this device has finished.
  func op<T>(_ body: () async throws -> T) async throws -> T {
    await lock.lock()
    do {
      let result = try await body()
      await lock.unlock()
      return result
    } catch {
      await lock.unlock()
      throw error
    }
  }

  /// Runs a blocking SDK call on the session queue.
  func onQueue<T>(_ body: @escaping () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { (c: CheckedContinuation<T, Error>) in
      queue.async {
        do { c.resume(returning: try body()) } catch { c.resume(throwing: error) }
      }
    }
  }

  /// Starts an SDK call with `start` (on the session queue) and waits up to `waitMs`
  /// for a delegate to `deliver` a result of `kind`. Several kinds may be pending at once.
  func request<T>(_ kind: String, waitMs: Int64, what: String, start: @escaping () throws -> Void) async throws -> T {
    let p = Pending<Any>()
    setPending(kind, p)
    defer { clearPending(kind, p) }
    try await onQueue(start)
    let value = try await p.wait(timeoutMs: waitMs, what: what)
    guard let result = value as? T else {
      throw PigeonError(code: "ERR_FAILURE", message: "Unexpected reply from the device to \(what).", details: nil)
    }
    return result
  }

  private func setPending(_ kind: String, _ p: Pending<Any>) {
    pendingLock.lock()
    pending[kind] = p
    pendingLock.unlock()
  }

  private func clearPending(_ kind: String, _ p: Pending<Any>) {
    pendingLock.lock()
    if pending[kind] === p { pending.removeValue(forKey: kind) }
    pendingLock.unlock()
  }

  private func takeAllPending() -> [Pending<Any>] {
    pendingLock.lock()
    defer { pendingLock.unlock() }
    let all = Array(pending.values)
    pending.removeAll()
    return all
  }

  /// Hands a delegate result to the operation waiting for `kind`; false if none is.
  @discardableResult
  func deliver(_ kind: String, _ value: Any) -> Bool {
    pendingLock.lock()
    let p = pending[kind]
    pendingLock.unlock()
    return p?.complete(.success(value)) ?? false
  }

  // MARK: - Connection

  func connect(_ connect: @escaping () -> Int32) async throws {
    try await op { try await onQueue { try Consts.check(connect(), EpsonMappings.connectErrorMessage) } }
  }

  /// Disconnects (retrying while the SDK is busy, as Epson's samples do) and detaches the delegates.
  /// An operation waiting for a callback fails with DISCONNECTED instead of holding it up.
  func disconnect() async {
    for p in takeAllPending() {
      p.complete(.failure(PigeonError(code: "DISCONNECTED", message: "The device was disconnected.", details: nil)))
    }
    _ = try? await op {
      try await onQueue {
        let deadline = Date().addingTimeInterval(30)
        var status = self.sdkDisconnect()
        while status == v(EPOS2_ERR_PROCESSING) && Date() < deadline {
          Thread.sleep(forTimeInterval: 0.5)
          status = self.sdkDisconnect()
        }
        if status != v(EPOS2_SUCCESS) && status != v(EPOS2_ERR_ILLEGAL) {
          NSLog("[epson_epos] disconnect: \(Consts.errorName(status))")
        }
        self.detachDelegates()
      }
    }
  }

  func onConnection(_ deviceObj: Any!, eventType: Int32) {
    emit(ConnectionEventMessage(handle: handle, event: Consts.name("connectionEvent", eventType)))
  }

  func checkCode(_ code: Int32, _ what: String) throws {
    guard !Consts.isSuccess(code) else { return }
    throw PigeonError(
      code: Consts.codeName(code),
      message: "Could not \(what): \(EpsonMappings.callbackCodeMessage(code))", details: nil)
  }
}

/// Calls Epos2Printer, Epos2HybridPrinter and Epos2LFCPrinter share.
class PrinterLikeSession: DeviceSession, @unchecked Sendable {
  let common: Epos2CommonPrinter

  init(handle: String, common: Epos2CommonPrinter, emit: @escaping (EposEventMessage) -> Void) {
    self.common = common
    super.init(handle: handle, emit: emit)
  }

  /// Hooks for calls only some printer classes have; nil means unsupported.
  func setIntervalSdk(_ ms: Int) -> Int32? { nil }
  func forceStopSoundSdk(_ timeout: Int) -> Int32? { nil }
  func forceCommandSdk(_ data: Data, _ timeout: Int) -> Int32? { nil }
  /// Transactions and forceRecover/Reset/Pulse (LFC printers have none of them).
  var supportsTransactionsAndForce: Bool { true }
  var kind: String { "printer" }

  private func requireSupport(_ call: String) throws {
    if !supportsTransactionsAndForce { throw unsupported(call) }
  }

  private func unsupported(_ call: String) -> PigeonError {
    PigeonError(code: "UNSUPPORTED", message: "\(call) is not supported by \(kind) printers.", details: nil)
  }

  /// Applies `commands` to the buffer (on the queue) and runs `send`; the buffer is always cleared.
  func withCommands<T>(_ commands: [[String: Any?]], _ send: () async throws -> T) async throws -> T {
    defer { queue.async { _ = self.common.clearCommandBuffer() } }
    try await onQueue { try CommandApplier(self.common).applyAll(commands) }
    return try await send()
  }

  func startMonitor(intervalMs: Int64?) async throws {
    try await op {
      try await onQueue {
        if let interval = intervalMs {
          guard let status = self.setIntervalSdk(Int(interval)) else { throw self.unsupported("Setting the monitor interval") }
          try Consts.check(status)
        }
        try Consts.check(self.common.startMonitor())
      }
    }
  }

  func stopMonitor() async throws { try await op { try await onQueue { try Consts.check(self.common.stopMonitor()) } } }

  func beginTransaction() async throws {
    try requireSupport("beginTransaction")
    try await op { try await onQueue { try Consts.check(self.common.beginTransaction()) } }
  }

  func endTransaction() async throws {
    try requireSupport("endTransaction")
    try await op { try await onQueue { try Consts.check(self.common.endTransaction()) } }
  }

  func forceRecover(timeoutMs: Int64?) async throws {
    try requireSupport("forceRecover")
    try await op { try await onQueue { try Consts.check(self.common.forceRecover(sdkTimeout(timeoutMs))) } }
  }

  func forceReset(timeoutMs: Int64?) async throws {
    try requireSupport("forceReset")
    try await op { try await onQueue { try Consts.check(self.common.forceReset(sdkTimeout(timeoutMs))) } }
  }

  func forcePulse(drawer: String, pulse: String, timeoutMs: Int64?) async throws {
    try requireSupport("forcePulse")
    let d = try Consts.value("drawer", drawer)
    let p = try Consts.value("pulse", pulse)
    try await op {
      try await onQueue { try Consts.check(self.common.forcePulse(d, pulseTime: p, timeout: sdkTimeout(timeoutMs))) }
    }
  }

  func forceStopSound(timeoutMs: Int64?) async throws {
    try await op {
      try await onQueue {
        guard let status = self.forceStopSoundSdk(sdkTimeout(timeoutMs)) else { throw self.unsupported("forceStopSound") }
        try Consts.check(status)
      }
    }
  }

  func forceCommand(_ data: Data, timeoutMs: Int64?) async throws {
    try await op {
      try await onQueue {
        guard let status = self.forceCommandSdk(data, sdkTimeout(timeoutMs)) else { throw self.unsupported("forceCommand") }
        try Consts.check(status)
      }
    }
  }
}

// MARK: - Helpers

private let callbackMarginMs: Int64 = 30_000
private let defaultCallbackWaitMs: Int64 = 60_000

func sdkTimeout(_ timeoutMs: Int64?) -> Int { timeoutMs.map { Int($0) } ?? Int(EPOS2_PARAM_DEFAULT) }

/// The SDK reports within its own timeout; allow a margin on top.
func callbackWaitMs(_ timeoutMs: Int64?) -> Int64 {
  if let t = timeoutMs, t > 0 { return t + callbackMarginMs }
  return defaultCallbackWaitMs
}

func sdkBool(_ value: Bool) -> Int32 { value ? EPOS2_TRUE : EPOS2_FALSE }

/// A result delivered once by an SDK callback, awaited with a timeout.
final class Pending<T>: @unchecked Sendable {
  private let lock = NSLock()
  private var continuation: CheckedContinuation<T, Error>?
  private var result: Result<T, Error>?

  /// Returns false if a result (or the timeout) was already delivered.
  @discardableResult
  func complete(_ value: Result<T, Error>) -> Bool {
    lock.lock()
    guard result == nil else {
      lock.unlock()
      return false
    }
    result = value
    let c = continuation
    continuation = nil
    lock.unlock()
    c?.resume(with: value)
    return true
  }

  func wait(timeoutMs: Int64, what: String) async throws -> T {
    try await withCheckedThrowingContinuation { (c: CheckedContinuation<T, Error>) in
      lock.lock()
      if let r = result {
        lock.unlock()
        c.resume(with: r)
        return
      }
      continuation = c
      lock.unlock()
      DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(Int(timeoutMs))) { [weak self] in
        self?.complete(.failure(PigeonError(
          code: "TIMEOUT", message: "Timed out waiting for the device to \(what).", details: nil)))
      }
    }
  }
}

/// A FIFO lock for async code: holds across suspension points, unlike NSLock.
actor AsyncLock {
  private var locked = false
  private var waiters: [CheckedContinuation<Void, Never>] = []

  func lock() async {
    if !locked {
      locked = true
      return
    }
    await withCheckedContinuation { waiters.append($0) }
  }

  func unlock() {
    if waiters.isEmpty {
      locked = false
    } else {
      waiters.removeFirst().resume()
    }
  }
}
