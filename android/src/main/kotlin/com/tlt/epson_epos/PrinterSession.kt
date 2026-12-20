package com.tlt.epson_epos

import android.util.Log
import com.epson.epos2.Epos2Exception
import com.epson.epos2.printer.MaintenanceCounterListener
import com.epson.epos2.printer.Printer
import com.epson.epos2.printer.SecureOption
import com.epson.epos2.printer.PrinterSettingListener
import com.epson.epos2.printer.PrinterStatusInfo
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.withTimeoutOrNull

/** A connected receipt printer. */
internal class PrinterSession(handle: String, val printer: Printer, emit: (EposEventMessage) -> Unit) :
  PrinterLikeSession(handle, emit, ReceiptTarget(printer)) {

  init {
    printer.setReceiveEventListener { _, code, status, jobId ->
      val result = printResult(code, status, jobId)
      if (!deliver(RECEIVE, result)) emit(PrintJobEventMessage(handle, result))
    }
    printer.setStatusChangeEventListener { _, event ->
      emit(PrinterStatusEventMessage(handle, Consts.name("printerEvent", event)))
    }
    printer.setConnectionEventListener(connectionListener())
    printer.setGetPrinterSettingExListener { _, code, json -> deliver(GET_SETTING_EX, code to json) }
    printer.setSetPrinterSettingExListener { _, code -> deliver(SET_SETTING_EX, code) }
    printer.setVerifyPasswordListener { _, code -> deliver(VERIFY, code) }
  }

  override fun sdkDisconnect() = printer.disconnect()

  override fun detachListeners() {
    printer.clearCommandBuffer()
    printer.setReceiveEventListener(null)
    printer.setStatusChangeEventListener(null)
    printer.setConnectionEventListener(null)
    printer.setGetPrinterSettingExListener(null)
    printer.setSetPrinterSettingExListener(null)
    printer.setVerifyPasswordListener(null)
  }

  override fun connection(): Int = printer.status?.connection ?: Printer.UNKNOWN
  override val admin: String? get() = printer.admin
  override val location: String? get() = printer.location

  suspend fun connect(target: String, timeoutMs: Long?) = connect { printer.connect(target, sdkTimeout(timeoutMs)) }

  // --- Printing ---

  suspend fun print(commands: List<Map<String, Any?>>, timeoutMs: Long?): PrintResultMessage = op {
    withCommands(commands) {
      request(RECEIVE, callbackWaitMs(timeoutMs), "confirm the print job") {
        sdkCall({ EpsonMappings.statusErrorMessage(printer.status, "sendData failed (${Consts.errorName(it.errorStatus)})") }) {
          printer.sendData(sdkTimeout(timeoutMs))
        }
      }
    }
  }

  suspend fun requestPrintJobStatus(printJobId: String, timeoutMs: Long?): PrintResultMessage = op {
    request(RECEIVE, callbackWaitMs(timeoutMs), "report the print job status") {
      sdkCall { printer.requestPrintJobStatus(printJobId) }
    }
  }

  // --- Status ---

  suspend fun status(): PrinterStatusMessage = op { statusMessage(printer.status) }

  suspend fun networkStatus(timeoutMs: Long?): NetworkStatusMessage = op {
    val info = sdkCall { printer.getNetworkStatus(sdkTimeout(timeoutMs)) }
      ?: throw FlutterError("ERR_FAILURE", "The printer did not report its network status.")
    NetworkStatusMessage(
      connection = Consts.name("bool", info.connection),
      wifiSignal = Consts.name("wifiSignal", info.wifiSignalStatus),
      apMacAddress = info.connectApMacAddress,
      ssid = info.ssid,
    )
  }

  // --- Management ---

  suspend fun printerInformation(timeoutMs: Long?): String = op {
    val (code, json) = request<Pair<Int, String?>>("information", callbackWaitMs(timeoutMs), "report its information") {
      sdkCall { printer.getPrinterInformation(sdkTimeout(timeoutMs)) { code, json -> deliver("information", code to json) } }
    }
    checkCode(code, "read the printer information")
    json ?: "{}"
  }

  suspend fun maintenanceCounter(type: String, timeoutMs: Long?): Long = op {
    val t = Consts.value("maintenanceCounter", type)
    val (code, value) = request<Pair<Int, Int>>("counter", callbackWaitMs(timeoutMs), "report the maintenance counter") {
      sdkCall { printer.getMaintenanceCounter(sdkTimeout(timeoutMs), t, counterListener(onGet = { c, v -> deliver("counter", c to v) })) }
    }
    checkCode(code, "read the maintenance counter")
    value.toLong()
  }

  suspend fun resetMaintenanceCounter(type: String, timeoutMs: Long?) = op {
    val t = Consts.value("maintenanceCounter", type)
    val code = request<Int>("counterReset", callbackWaitMs(timeoutMs), "reset the maintenance counter") {
      sdkCall { printer.resetMaintenanceCounter(sdkTimeout(timeoutMs), t, counterListener(onReset = { deliver("counterReset", it) })) }
    }
    checkCode(code, "reset the maintenance counter")
  }

  /** Setting type name to value name. Types the printer doesn't report are left out. */
  suspend fun printerSettings(types: List<String>, timeoutMs: Long?): Map<String, String> = op {
    val out = LinkedHashMap<String, String>()
    for (type in types) {
      val t = Consts.value("settingType", type)
      val deferred = CompletableDeferred<Pair<Int, Int>>()
      try {
        printer.getPrinterSetting(sdkTimeout(timeoutMs), t, settingListener(onGet = { c, v -> deferred.complete(c to v) }))
      } catch (e: Epos2Exception) {
        Log.w(TAG, "getPrinterSetting($type): ${Consts.errorName(e.errorStatus)}")
        continue
      }
      val reply = withTimeoutOrNull(callbackWaitMs(timeoutMs)) { deferred.await() } ?: continue
      if (Consts.isSuccess(reply.first)) out[type] = Consts.name(settingValueGroup(type), reply.second)
    }
    out
  }

  suspend fun setPrinterSettings(settings: Map<String, String>, timeoutMs: Long?) = op {
    if (settings.isEmpty()) return@op
    val map = HashMap<Int, Int>()
    for ((type, value) in settings) {
      map[Consts.value("settingType", type)] = Consts.value(settingValueGroup(type), value)
    }
    val code = request<Int>("setSettings", callbackWaitMs(timeoutMs), "apply the settings") {
      sdkCall { printer.setPrinterSetting(sdkTimeout(timeoutMs), map, settingListener(onSet = { deliver("setSettings", it) })) }
    }
    checkCode(code, "apply the settings")
  }

  // The settings-Ex and password calls use the SDK's SecureOption variants (the others are obsolete).
  suspend fun printerSettingEx(password: String?, verify: Boolean, timeoutMs: Long?): String = op {
    val (code, json) = request<Pair<Int, String?>>(GET_SETTING_EX, callbackWaitMs(timeoutMs), "report its settings") {
      sdkCall { printer.getPrinterSettingEx(sdkTimeout(timeoutMs), SecureOption(password, verify)) }
    }
    checkCode(code, "read the printer settings")
    json ?: "{}"
  }

  suspend fun setPrinterSettingEx(json: String, password: String?, verify: Boolean, timeoutMs: Long?) = op {
    val code = request<Int>(SET_SETTING_EX, callbackWaitMs(timeoutMs), "apply the settings") {
      sdkCall { printer.setPrinterSettingEx(sdkTimeout(timeoutMs), json, SecureOption(password, verify)) }
    }
    checkCode(code, "apply the settings")
  }

  suspend fun verifyPassword(password: String, verify: Boolean, timeoutMs: Long?) = op {
    val code = request<Int>(VERIFY, callbackWaitMs(timeoutMs), "verify the password") {
      sdkCall { printer.verifyPassword(sdkTimeout(timeoutMs), SecureOption(password, verify)) }
    }
    checkCode(code, "verify the password")
  }

  companion object {
    private const val RECEIVE = "receive"
    private const val GET_SETTING_EX = "getSettingEx"
    private const val SET_SETTING_EX = "setSettingEx"
    private const val VERIFY = "verify"

    fun settingValueGroup(type: String): String = when (type) {
      "SETTING_PAPERWIDTH" -> "paperWidth"
      "SETTING_PRINTDENSITY" -> "printDensity"
      "SETTING_PRINTSPEED" -> "printSpeed"
      else -> throw FlutterError("UNKNOWN_CONSTANT", "'$type' is not a known settingType constant.")
    }

    fun statusMessage(s: PrinterStatusInfo?): PrinterStatusMessage {
      fun v(group: String, value: Int?) = if (value == null) "UNKNOWN" else Consts.name(group, value)
      return PrinterStatusMessage(
        connection = v("bool", s?.connection),
        online = v("bool", s?.online),
        coverOpen = v("bool", s?.coverOpen),
        paper = v("paper", s?.paper),
        paperFeed = v("bool", s?.paperFeed),
        panelSwitch = v("panelSwitch", s?.panelSwitch),
        waitOnline = v("bool", s?.waitOnline),
        drawer = v("drawerStatus", s?.drawer),
        errorStatus = v("printerError", s?.errorStatus),
        autoRecoverError = v("autoRecoverError", s?.autoRecoverError),
        buzzer = v("bool", s?.buzzer),
        adapter = v("bool", s?.adapter),
        batteryLevel = v("batteryLevel", s?.batteryLevel),
        removalWaiting = v("removalWaiting", s?.removalWaiting),
        paperTakenSensor = v("paperTakenSensor", s?.paperTakenSensor),
        unrecoverError = v("unrecoverError", s?.unrecoverError),
      )
    }

    fun printResult(code: Int, status: PrinterStatusInfo?, jobId: String?): PrintResultMessage {
      val ok = Consts.isSuccess(code)
      return PrintResultMessage(
        success = ok,
        code = Consts.codeName(code),
        message = if (ok) null else EpsonMappings.statusErrorMessage(status, EpsonMappings.callbackCodeMessage(code)),
        printJobId = jobId,
        status = status?.let { statusMessage(it) },
      )
    }

    private fun settingListener(
      onGet: (code: Int, value: Int) -> Unit = { _, _ -> },
      onSet: (code: Int) -> Unit = {},
    ) = object : PrinterSettingListener {
      override fun onGetPrinterSetting(code: Int, type: Int, value: Int) = onGet(code, value)
      override fun onSetPrinterSetting(code: Int) = onSet(code)
    }

    private fun counterListener(
      onGet: (code: Int, value: Int) -> Unit = { _, _ -> },
      onReset: (code: Int) -> Unit = {},
    ) = object : MaintenanceCounterListener {
      override fun onGetMaintenanceCounter(code: Int, type: Int, value: Int) = onGet(code, value)
      override fun onResetMaintenanceCounter(code: Int, type: Int) = onReset(code)
    }
  }
}
