package com.tlt.epson_epos

import android.content.Context
import com.epson.epos2.Epos2Exception
import com.epson.epos2.Log as SdkLog
import com.epson.epos2.barcodescanner.BarcodeScanner
import com.epson.epos2.cashchanger.CashChanger
import com.epson.epos2.cat.Cat
import com.epson.epos2.linedisplay.LineDisplay
import com.epson.epos2.msr.Msr
import com.epson.epos2.printer.HybridPrinter
import com.epson.epos2.printer.LFCPrinter
import com.epson.epos2.printer.Printer
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicLong
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

/** The typed API (pigeons/epos.dart). Devices are kept by handle until disconnected. */
internal class EposApi(private val context: Context) : EposHostApi {
  private val devices = ConcurrentHashMap<String, DeviceSession>()
  private val sinks = CopyOnWriteArrayList<MessagesPigeonEventSink<EposEventMessage>>()
  private val nextHandle = AtomicLong(1)
  private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
  val discovery = DiscoveryRunner(context)

  private fun emit(event: EposEventMessage) {
    sinks.forEach { it.success(event) } // The sink posts to the main thread itself.
  }

  private fun device(handle: String): DeviceSession = devices[handle]
    ?: throw FlutterError("UNKNOWN_HANDLE", "No connected device with handle '$handle' (already disconnected?).")

  private inline fun <reified T : DeviceSession> device(handle: String, what: String): T =
    device(handle) as? T ?: throw FlutterError("UNSUPPORTED", "Device '$handle' is not a $what.")

  private fun printer(handle: String) = device<PrinterSession>(handle, "receipt printer")
  private fun printerLike(handle: String) = device<PrinterLikeSession>(handle, "printer")

  /** Disconnects every device; called when the engine detaches. */
  fun dispose() {
    discovery.finishCurrent()
    val all = devices.values.toList()
    devices.clear()
    all.forEach { session -> scope.launch { session.disconnect() } }
    sinks.forEach { it.endOfStream() }
    sinks.clear()
  }

  fun cancelScope() = scope.cancel()

  /** Connects [session] with [connect] and registers it, or frees it on failure. */
  private suspend fun <T : DeviceSession> register(session: T, connect: suspend (T) -> Unit): String {
    try {
      connect(session)
    } catch (e: Throwable) {
      session.close()
      throw e
    }
    devices[session.handle] = session
    return session.handle
  }

  private fun newHandle(kind: String) = "$kind-${nextHandle.getAndIncrement()}"

  private inline fun <T : Any> create(what: String, buffering: Boolean?, make: () -> T): T = try {
    make().also { setBuffering(it, what, buffering) }
  } catch (e: Epos2Exception) {
    throw Consts.error(e, "Could not create the $what (${Consts.errorName(e.errorStatus)}).")
  }

  /** setBufferingEnabled (must come before connect); null keeps the SDK default (buffer and send). */
  private fun setBuffering(sdk: Any, what: String, enabled: Boolean?) {
    if (enabled == null) return
    when (sdk) {
      is Printer -> sdk.setBufferingEnabled(if (enabled) Printer.TRUE else Printer.FALSE)
      is HybridPrinter -> sdk.setBufferingEnabled(if (enabled) HybridPrinter.TRUE else HybridPrinter.FALSE)
      is LineDisplay -> sdk.setBufferingEnabled(if (enabled) LineDisplay.TRUE else LineDisplay.FALSE)
      is BarcodeScanner -> sdk.setBufferingEnabled(if (enabled) BarcodeScanner.TRUE else BarcodeScanner.FALSE)
      is Msr -> sdk.setBufferingEnabled(if (enabled) Msr.TRUE else Msr.FALSE)
      is CashChanger -> sdk.setBufferingEnabled(if (enabled) CashChanger.TRUE else CashChanger.FALSE)
      is Cat -> sdk.setBufferingEnabled(if (enabled) Cat.TRUE else Cat.FALSE)
      else -> throw FlutterError("UNSUPPORTED", "bufferDuringReconnect is not supported by the $what.")
    }
  }

  // --- SDK ---

  override fun sdkVersion(): String? = try {
    SdkLog.getSdkVersion()
  } catch (e: Throwable) {
    null
  }

  override fun setLogSettings(settings: LogSettingsMessage) {
    sdkCall {
      SdkLog.setLogSettings(
        context,
        Consts.value("logPeriod", settings.period),
        Consts.value("logOutput", settings.output),
        settings.ipAddress,
        settings.port.toInt(),
        settings.logSize.toInt(),
        Consts.value("logLevel", settings.level),
      )
    }
  }

  // --- Discovery ---

  override suspend fun discover(options: DiscoveryOptionsMessage) = discovery.discover(options)

  override suspend fun stopDiscovery() = discovery.stop()

  override suspend fun pairBluetooth(target: String?): String = throw unsupportedPairing()

  override suspend fun unpairBluetooth(target: String) = throw unsupportedPairing()

  private fun unsupportedPairing() =
    FlutterError("UNSUPPORTED", "In-app Bluetooth pairing is only available on iOS. On Android, pair in system settings.")

  // --- Connections (any device) ---

  override suspend fun connectPrinter(options: PrinterConnectMessage): String {
    val series = Consts.series(options.series)
    val lang = Consts.value("printerLang", options.lang, Printer.MODEL_ANK)
    val printer = create("printer", options.bufferDuringReconnect) { Printer(series, lang, context) }
    return register(PrinterSession(newHandle("printer"), printer, ::emit)) { it.connect(options.target, options.timeoutMs) }
  }

  override suspend fun connectDevice(kind: String, options: DeviceConnectMessage): String {
    val target = options.target
    val timeout = options.timeoutMs
    val lang = Consts.value("printerLang", options.lang, Printer.MODEL_ANK)
    val buffering = options.bufferDuringReconnect
    return when (kind) {
      "lineDisplay" -> {
        val model = Consts.value("displayModel", options.model ?: throw FlutterError("INVALID_ARGUMENT", "A line display needs its model."))
        val display = create("line display", buffering) { LineDisplay(model, context) }
        register(LineDisplaySession(newHandle(kind), display, ::emit)) { it.connect(target, timeout) }
      }
      "barcodeScanner" -> register(ScannerSession(newHandle(kind), create("scanner", buffering) { BarcodeScanner(context) }, ::emit)) {
        it.connect(target, timeout)
      }
      "msr" -> register(MsrSession(newHandle(kind), create("card reader", buffering) { Msr(context) }, ::emit)) { it.connect(target, timeout) }
      "cashChanger" -> register(CashChangerSession(newHandle(kind), create("cash changer", buffering) { CashChanger(context) }, ::emit)) {
        it.connect(target, timeout)
      }
      "cat" -> register(CatSession(newHandle(kind), create("payment terminal", buffering) { Cat(context) }, ::emit)) { it.connect(target, timeout) }
      "hybridPrinter" -> register(HybridSession(newHandle(kind), create("hybrid printer", buffering) { HybridPrinter(lang, context) }, ::emit)) {
        it.connect(target, timeout)
      }
      "lfcPrinter" -> {
        val series = Consts.value("lfcSeries", options.model ?: throw FlutterError("INVALID_ARGUMENT", "An LFC printer needs its series."))
        val printer = create("LFC printer", buffering) { LFCPrinter(series, lang, context) }
        register(LfcSession(newHandle(kind), printer, ::emit)) { it.connect(target, timeout) }
      }
      else -> throw FlutterError("INVALID_ARGUMENT", "Unknown device kind '$kind'.")
    }
  }

  override suspend fun disconnect(handle: String) {
    devices.remove(handle)?.disconnect()
  }

  override fun getDeviceConnection(handle: String): String = Consts.name("bool", device(handle).connection())

  override fun getOposErrorCode(handle: String): Long = when (val d = device(handle)) {
    is CashChangerSession -> d.oposErrorCode.toLong()
    is CatSession -> d.oposErrorCode.toLong()
    else -> throw FlutterError("UNSUPPORTED", "Only cash changers and payment terminals report OPOS error codes.")
  }

  override fun getAdmin(handle: String): String? = device(handle).admin

  override fun getLocation(handle: String): String? = device(handle).location

  // --- Printers (receipt; the shared calls also take hybrid and LFC printers) ---

  override suspend fun sendCommands(handle: String, commands: List<Map<String, Any?>>, timeoutMs: Long?) =
    printer(handle).print(commands, timeoutMs)

  override suspend fun getStatus(handle: String): PrinterStatusMessage = when (val d = printerLike(handle)) {
    is PrinterSession -> d.status()
    is LfcSession -> d.status()
    else -> throw FlutterError("UNSUPPORTED", "Use getHybridStatus for hybrid printers.")
  }

  override suspend fun startMonitor(handle: String, intervalMs: Long?) = printerLike(handle).startMonitor(intervalMs)

  override suspend fun stopMonitor(handle: String) = printerLike(handle).stopMonitor()

  override suspend fun getNetworkStatus(handle: String, timeoutMs: Long?) = printer(handle).networkStatus(timeoutMs)

  override suspend fun requestPrintJobStatus(handle: String, printJobId: String, timeoutMs: Long?) =
    printer(handle).requestPrintJobStatus(printJobId, timeoutMs)

  override suspend fun beginTransaction(handle: String) = printerLike(handle).beginTransaction()

  override suspend fun endTransaction(handle: String) = printerLike(handle).endTransaction()

  override suspend fun forceRecover(handle: String, timeoutMs: Long?) = printerLike(handle).forceRecover(timeoutMs)

  override suspend fun forceReset(handle: String, timeoutMs: Long?) = printerLike(handle).forceReset(timeoutMs)

  override suspend fun forcePulse(handle: String, drawer: String, pulse: String, timeoutMs: Long?) =
    printerLike(handle).forcePulse(drawer, pulse, timeoutMs)

  override suspend fun forceStopSound(handle: String, timeoutMs: Long?) = printerLike(handle).forceStopSound(timeoutMs)

  override suspend fun forceCommand(handle: String, data: ByteArray, timeoutMs: Long?) =
    printerLike(handle).forceCommand(data, timeoutMs)

  override suspend fun getPrinterInformation(handle: String, timeoutMs: Long?) =
    printer(handle).printerInformation(timeoutMs)

  override suspend fun getMaintenanceCounter(handle: String, type: String, timeoutMs: Long?) =
    printer(handle).maintenanceCounter(type, timeoutMs)

  override suspend fun resetMaintenanceCounter(handle: String, type: String, timeoutMs: Long?) =
    printer(handle).resetMaintenanceCounter(type, timeoutMs)

  override suspend fun getPrinterSettings(handle: String, types: List<String>, timeoutMs: Long?) =
    printer(handle).printerSettings(types, timeoutMs)

  override suspend fun setPrinterSettings(handle: String, settings: Map<String, String>, timeoutMs: Long?) =
    printer(handle).setPrinterSettings(settings, timeoutMs)

  override suspend fun getPrinterSettingEx(handle: String, password: String?, verifyCertificate: Boolean, timeoutMs: Long?) =
    printer(handle).printerSettingEx(password, verifyCertificate, timeoutMs)

  override suspend fun setPrinterSettingEx(
    handle: String, json: String, password: String?, verifyCertificate: Boolean, timeoutMs: Long?,
  ) = printer(handle).setPrinterSettingEx(json, password, verifyCertificate, timeoutMs)

  override suspend fun verifyPassword(handle: String, password: String, verifyCertificate: Boolean, timeoutMs: Long?) =
    printer(handle).verifyPassword(password, verifyCertificate, timeoutMs)

  // --- Line display ---

  override suspend fun sendDisplayCommands(handle: String, commands: List<Map<String, Any?>>) =
    device<LineDisplaySession>(handle, "line display").send(commands)

  // --- Cash changer ---

  private fun changer(handle: String) = device<CashChangerSession>(handle, "cash changer")

  override suspend fun readCashCount(handle: String) = changer(handle).readCashCount()
  override suspend fun beginDeposit(handle: String) = changer(handle).beginDeposit()
  override suspend fun pauseDeposit(handle: String) = changer(handle).pauseDeposit()
  override suspend fun restartDeposit(handle: String) = changer(handle).restartDeposit()
  override suspend fun endDeposit(handle: String, config: String) = changer(handle).endDeposit(config)
  override suspend fun dispenseChange(handle: String, amount: Long) = changer(handle).dispenseChange(amount)
  override suspend fun dispenseCash(handle: String, counts: Map<String, Long>) = changer(handle).dispenseCash(counts)
  override suspend fun collectCash(handle: String, type: String) = changer(handle).collectCash(type)
  override suspend fun openCashDrawer(handle: String) = changer(handle).openDrawer()
  override suspend fun sendCashChangerCommand(handle: String, data: ByteArray) = changer(handle).sendCommand(data)
  override suspend fun sendCashChangerDirectIO(handle: String, command: Long, data: Long, string: String) =
    changer(handle).sendDirectIO(command, data, string)
  override suspend fun setCashCountMode(handle: String, mode: String) = changer(handle).setCountMode(mode)
  override suspend fun setLeftCash(handle: String, coins: Long, bills: Long) = changer(handle).setLeftCash(coins, bills)

  // --- Payment terminal ---

  private fun cat(handle: String) = device<CatSession>(handle, "payment terminal")

  override suspend fun catAuthorize(handle: String, kind: String, request: CatAuthorizeMessage) = cat(handle).authorize(kind, request)
  override suspend fun catCashDeposit(handle: String, service: String, amount: Long, sequence: Long) =
    cat(handle).cashDeposit(service, amount, sequence)
  override suspend fun catAccessDailyLog(
    handle: String, service: String, sequence: Long, dailyLogType: String?, additionalSecurityInformation: String?,
  ) = cat(handle).accessDailyLog(service, sequence, dailyLogType, additionalSecurityInformation)
  override suspend fun catSendDirectIO(
    handle: String, command: Long, data: Long, string: String, service: String, additionalSecurityInformation: String?,
  ) = cat(handle).sendDirectIO(command, data, string, service, additionalSecurityInformation)
  override suspend fun catCheckConnection(handle: String, additionalSecurityInformation: String?) =
    cat(handle).checkConnection(additionalSecurityInformation)
  override suspend fun catCheckCard(handle: String, service: String, sequence: Long, additionalSecurityInformation: String?) =
    cat(handle).checkCard(service, sequence, additionalSecurityInformation)
  override suspend fun catClearOutput(handle: String) = cat(handle).clearOutput()
  override suspend fun catScanCode(handle: String) = cat(handle).scanCode()
  override suspend fun catScanData(handle: String, command: Long, string: String) = cat(handle).scanData(command, string)
  override suspend fun catSetTrainingMode(handle: String, enabled: Boolean) = cat(handle).setTrainingMode(enabled)
  override suspend fun catGetTrainingMode(handle: String) = cat(handle).trainingMode()
  override suspend fun catSetTimeout(handle: String, timeoutMs: Long) = cat(handle).setTimeout(timeoutMs)

  // --- Hybrid printer ---

  private fun hybrid(handle: String) = device<HybridSession>(handle, "hybrid printer")

  override suspend fun sendHybridCommands(handle: String, commands: List<Map<String, Any?>>, timeoutMs: Long?) =
    hybrid(handle).print(commands, timeoutMs)
  override suspend fun getHybridStatus(handle: String) = hybrid(handle).status()
  override suspend fun hybridSelectPaperType(handle: String, type: String) = hybrid(handle).selectPaperType(type)
  override suspend fun hybridWaitInsertion(handle: String, timeoutMs: Long?) = hybrid(handle).waitInsertion(timeoutMs)
  override suspend fun hybridCancelInsertion(handle: String) = hybrid(handle).cancelInsertion()
  override suspend fun hybridEjectPaper(handle: String) = hybrid(handle).ejectPaper()
  override suspend fun hybridReadMicr(handle: String, font: String, timeoutMs: Long?) = hybrid(handle).readMicr(font, timeoutMs)
  override suspend fun hybridCleanMicr(handle: String, timeoutMs: Long?) = hybrid(handle).cleanMicr(timeoutMs)
  override suspend fun hybridSetWaitTime(handle: String, waitTimeMs: Long) = hybrid(handle).setWaitTime(waitTimeMs)
  override suspend fun hybridSetMode40Cpl(handle: String, enabled: Boolean) = hybrid(handle).setMode40Cpl(enabled)

  // --- LFC printer ---

  override suspend fun sendLfcCommands(handle: String, commands: List<Map<String, Any?>>, jobNumber: Long, timeoutMs: Long?) =
    device<LfcSession>(handle, "LFC printer").print(commands, jobNumber, timeoutMs)

  // --- Events ---

  override fun events(sink: MessagesPigeonEventSink<EposEventMessage>): AutoCloseable? {
    sinks.add(sink)
    return AutoCloseable { sinks.remove(sink) }
  }
}
