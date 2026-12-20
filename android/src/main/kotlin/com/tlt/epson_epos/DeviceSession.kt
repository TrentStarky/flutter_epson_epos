package com.tlt.epson_epos

import android.util.Log
import com.epson.epos2.ConnectionListener
import com.epson.epos2.Epos2Exception
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/** Runs an SDK call, turning its exception into a PlatformException-shaped error. */
internal inline fun <T> sdkCall(message: (Epos2Exception) -> String? = { null }, call: () -> T): T =
  try {
    call()
  } catch (e: Epos2Exception) {
    throw Consts.error(e, message(e))
  }

/**
 * One connected device. SDK calls that block run on the session's own thread, one
 * operation at a time (an operation includes waiting for its callback), so devices
 * never block each other and operations on one device never interleave.
 *
 * Results that arrive through SDK listeners are handed over with [deliver] to the
 * operation waiting in [request]: nothing blocks a thread waiting for a callback.
 */
internal abstract class DeviceSession(val handle: String, protected val emit: (EposEventMessage) -> Unit) {
  private val executor = Executors.newSingleThreadExecutor { r -> Thread(r, "epson-epos-$handle") }
  private val dispatcher = executor.asCoroutineDispatcher()
  private val mutex = Mutex()
  private val pending = ConcurrentHashMap<String, CompletableDeferred<Any>>()

  /** Runs [block] on the session thread after any earlier operation has finished. */
  protected suspend fun <T> op(block: suspend () -> T): T =
    mutex.withLock { withContext(dispatcher) { block() } }

  /**
   * Starts an SDK call with [start] and waits up to [waitMs] for the listener to
   * [deliver] a result of [kind]. Several kinds may be pending at once.
   */
  protected suspend fun <T : Any> request(kind: String, waitMs: Long, what: String, start: () -> Unit): T {
    val deferred = CompletableDeferred<Any>()
    pending[kind] = deferred
    try {
      start()
      @Suppress("UNCHECKED_CAST")
      return (withTimeoutOrNull(waitMs) { deferred.await() }
        ?: throw FlutterError("TIMEOUT", "Timed out waiting for the device to $what.")) as T
    } finally {
      pending.remove(kind, deferred)
    }
  }

  /** Hands a listener result to the operation waiting for [kind]; false if none is. */
  protected fun deliver(kind: String, value: Any): Boolean = pending[kind]?.complete(value) ?: false

  protected fun connectionListener() = ConnectionListener { _, event ->
    emit(ConnectionEventMessage(handle, Consts.name("connectionEvent", event)))
  }

  /** The SDK's disconnect; throws Epos2Exception. */
  protected abstract fun sdkDisconnect()

  /** Removes the SDK listeners after disconnecting. */
  protected abstract fun detachListeners()

  /** The SDK connection status (TRUE/FALSE/UNKNOWN). */
  abstract fun connection(): Int

  abstract val admin: String?
  abstract val location: String?

  suspend fun connect(connect: () -> Unit) = op {
    sdkCall({ EpsonMappings.connectErrorMessage(it.errorStatus) }) { connect() }
  }

  /**
   * Disconnects (retrying while the SDK is busy, as Epson's samples do) and frees the session.
   * An operation waiting for a callback fails with DISCONNECTED instead of holding it up.
   */
  suspend fun disconnect() {
    pending.values.forEach { it.completeExceptionally(FlutterError("DISCONNECTED", "The device was disconnected.")) }
    try {
      op {
        val deadline = System.currentTimeMillis() + DISCONNECT_RETRY_MS
        while (true) {
          try {
            sdkDisconnect()
            break
          } catch (e: Epos2Exception) {
            if (Consts.isProcessing(e) && System.currentTimeMillis() < deadline) {
              Thread.sleep(500)
              continue
            }
            // ERR_ILLEGAL when not connected; anything else is logged and ignored.
            if (e.errorStatus != Epos2Exception.ERR_ILLEGAL) Log.w(TAG, "disconnect: ${Consts.errorName(e.errorStatus)}")
            break
          }
        }
        detachListeners()
      }
    } finally {
      executor.shutdown()
    }
  }

  /** Frees the session thread of a device that never connected. */
  fun close() = executor.shutdown()

  companion object {
    const val TAG = "Epson_ePOS"
    private const val DISCONNECT_RETRY_MS = 30_000L
    private const val DEFAULT_CALLBACK_WAIT_MS = 60_000L
    private const val CALLBACK_MARGIN_MS = 30_000L

    fun sdkTimeout(timeoutMs: Long?): Int = timeoutMs?.toInt() ?: com.epson.epos2.printer.Printer.PARAM_DEFAULT

    /** The SDK reports within its own timeout; allow a margin on top. */
    fun callbackWaitMs(timeoutMs: Long?): Long =
      if (timeoutMs != null && timeoutMs > 0) timeoutMs + CALLBACK_MARGIN_MS else DEFAULT_CALLBACK_WAIT_MS

    fun bool(value: Boolean): Int = if (value) com.epson.epos2.printer.Printer.TRUE else com.epson.epos2.printer.Printer.FALSE
  }
}

/** Calls Printer, HybridPrinter and LFCPrinter share. */
internal abstract class PrinterLikeSession(handle: String, emit: (EposEventMessage) -> Unit, val target: PrinterTarget) :
  DeviceSession(handle, emit) {

  /** Applies [commands] to the buffer and runs [send]; the buffer is always cleared afterwards. */
  protected suspend fun <T> withCommands(commands: List<Map<String, Any?>>, send: suspend () -> T): T {
    try {
      CommandApplier(target).applyAll(commands)
      return send()
    } finally {
      target.clearCommandBuffer()
    }
  }

  suspend fun startMonitor(intervalMs: Long?) = op {
    sdkCall {
      if (intervalMs != null) target.setInterval(intervalMs.toInt())
      target.startMonitor()
    }
  }

  suspend fun stopMonitor() = op { sdkCall { target.stopMonitor() } }

  suspend fun beginTransaction() = op { sdkCall { target.beginTransaction() } }

  suspend fun endTransaction() = op { sdkCall { target.endTransaction() } }

  suspend fun forceRecover(timeoutMs: Long?) = op { sdkCall { target.forceRecover(sdkTimeout(timeoutMs)) } }

  suspend fun forceReset(timeoutMs: Long?) = op { sdkCall { target.forceReset(sdkTimeout(timeoutMs)) } }

  suspend fun forcePulse(drawer: String, pulse: String, timeoutMs: Long?) = op {
    val d = Consts.value("drawer", drawer)
    val p = Consts.value("pulse", pulse)
    sdkCall { target.forcePulse(d, p, sdkTimeout(timeoutMs)) }
  }

  suspend fun forceStopSound(timeoutMs: Long?) = op { sdkCall { target.forceStopSound(sdkTimeout(timeoutMs)) } }

  suspend fun forceCommand(data: ByteArray, timeoutMs: Long?) = op {
    sdkCall { target.forceCommand(data, sdkTimeout(timeoutMs)) }
  }

  protected fun checkCode(code: Int, what: String) {
    if (!Consts.isSuccess(code)) {
      throw FlutterError(Consts.codeName(code), "Could not $what: ${EpsonMappings.callbackCodeMessage(code)}")
    }
  }
}
