package com.tlt.epson_epos

import android.content.Context
import android.content.pm.ApplicationInfo
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Handler
import android.os.Looper
import android.util.Base64
import android.util.Log
import com.epson.epos2.Epos2CallbackCode
import com.epson.epos2.Epos2Exception
import com.epson.epos2.Log as PrintLog
import com.epson.epos2.discovery.DeviceInfo
import com.epson.epos2.discovery.Discovery
import com.epson.epos2.discovery.DiscoveryListener
import com.epson.epos2.discovery.FilterOption
import com.epson.epos2.printer.Printer
import com.epson.epos2.printer.PrinterSettingListener
import com.epson.epos2.printer.PrinterStatusInfo
import com.google.gson.Gson
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result
import java.util.concurrent.CountDownLatch
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

class EpsonEposPrinterInfo(
  var ipAddress: String? = null,
  var bdAddress: String? = null,
  var macAddress: String? = null,
  var model: String? = null,
  var type: String? = null,
  var printType: String? = null,
  var target: String? = null
)

/** Response shape shared with the Dart side (`EpsonPrinterResponse`). Sent as a JSON string. */
data class EpsonEposPrinterResult(
  var type: String,
  var success: Boolean,
  var message: String? = null,
  var content: Any? = null
) {
  fun toJSON(): String = Gson().toJson(this)
}

/** EpsonEposPlugin */
class EpsonEposPlugin : FlutterPlugin, MethodCallHandler {
  private lateinit var channel: MethodChannel
  private lateinit var context: Context

  /** All printer I/O runs here, one job at a time, so jobs never share a connection. */
  private var printerExecutor: ExecutorService = Executors.newSingleThreadExecutor()
  private val mainHandler = Handler(Looper.getMainLooper())

  // Discovery state: only touched on the main thread, except `discovered` (synchronized).
  private val discovered = LinkedHashMap<String, EpsonEposPrinterInfo>()
  private var pendingDiscovery: PendingDiscovery? = null

  private class PendingDiscovery(val type: String, val result: Result, val finish: Runnable)

  override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
    context = binding.applicationContext
    channel = MethodChannel(binding.binaryMessenger, "epson_epos")
    channel.setMethodCallHandler(this)
    if (printerExecutor.isShutdown) printerExecutor = Executors.newSingleThreadExecutor()
    configureSdkLogging()
  }

  override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
    channel.setMethodCallHandler(null)
    finishDiscovery()
    printerExecutor.shutdown()
  }

  /** SDK logging to storage only in debuggable builds; disabled in release. */
  private fun configureSdkLogging() {
    val debuggable = (context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
    try {
      PrintLog.setLogSettings(
        context,
        PrintLog.PERIOD_TEMPORARY,
        if (debuggable) PrintLog.OUTPUT_STORAGE else PrintLog.OUTPUT_DISABLE,
        null,
        0,
        1,
        PrintLog.LOGLEVEL_LOW
      )
    } catch (e: Exception) {
      Log.w(TAG, "Could not configure ePOS SDK logging", e)
    }
  }

  override fun onMethodCall(call: MethodCall, rawResult: Result) {
    val result = SingleReplyResult(rawResult)
    Log.d(TAG, "Method called: ${call.method}")
    when (call.method) {
      "onDiscovery" -> onDiscovery(call, result)
      "onCancelDiscovery" -> onCancelDiscovery(result)
      "onPrint" -> printerExecutor.execute { guarded("onPrint", result) { onPrint(call, result) } }
      "getPrinterSetting" -> printerExecutor.execute {
        guarded("getPrinterSetting", result) { getPrinterSetting(call, result) }
      }
      "setPrinterSetting" -> printerExecutor.execute {
        guarded("setPrinterSetting", result) { setPrinterSetting(call, result) }
      }
      else -> result.notImplemented()
    }
  }

  /** Last-resort catch so an unexpected exception still replies instead of hanging the Dart Future. */
  private fun guarded(type: String, result: Result, block: () -> Unit) {
    try {
      block()
    } catch (e: Throwable) {
      Log.e(TAG, "$type failed", e)
      result.success(EpsonEposPrinterResult(type, false, e.message ?: e.toString()).toJSON())
    }
  }

  // ---------------------------------------------------------------------------
  // Discovery
  // ---------------------------------------------------------------------------

  private fun onDiscovery(call: MethodCall, result: Result) {
    val printType = call.argument<String>("type") ?: "ALL"
    val portType = when (printType) {
      "TCP" -> Discovery.PORTTYPE_TCP
      "BT" -> Discovery.PORTTYPE_BLUETOOTH
      "USB" -> Discovery.PORTTYPE_USB
      "ALL" -> Discovery.PORTTYPE_ALL
      else -> {
        result.success(EpsonEposPrinterResult("onDiscovery", false, "Unknown port type: $printType").toJSON())
        return
      }
    }
    val timeoutMs = (call.argument<Number>("timeout")?.toLong())
      ?: if (printType == "USB") 1000L else 7000L

    mainHandler.post {
      // Only one discovery can run at a time: finish any earlier one with what it found so far.
      finishDiscovery()
      synchronized(discovered) { discovered.clear() }

      val filter = FilterOption().apply {
        this.portType = portType
        deviceType = Discovery.TYPE_PRINTER
        if (printType == "BT") epsonFilter = Discovery.FILTER_NAME
      }
      val type = "onDiscovery$printType"
      try {
        stopDiscoverySdk()
        Discovery.start(context, filter, discoveryListener)
      } catch (e: Exception) {
        Log.e(TAG, "Discovery.start failed", e)
        val msg = if (e is Epos2Exception) "Error while searching for printers (${errorName(e.errorStatus)})"
        else "Error while searching for printers: ${e.message}"
        result.success(EpsonEposPrinterResult(type, false, msg).toJSON())
        return@post
      }
      val finish = Runnable { finishDiscovery() }
      pendingDiscovery = PendingDiscovery(type, result, finish)
      mainHandler.postDelayed(finish, timeoutMs)
    }
  }

  private fun onCancelDiscovery(result: Result) {
    mainHandler.post {
      finishDiscovery()
      stopDiscoverySdk()
      result.success(EpsonEposPrinterResult("onCancelDiscovery", true).toJSON())
    }
  }

  /** Main thread only. Stops the SDK discovery and replies to a pending onDiscovery, if any. */
  private fun finishDiscovery() {
    val pending = pendingDiscovery ?: return
    pendingDiscovery = null
    mainHandler.removeCallbacks(pending.finish)
    stopDiscoverySdk()
    val found = synchronized(discovered) { ArrayList(discovered.values) }
    pending.result.success(EpsonEposPrinterResult(pending.type, true, "Successfully!", found).toJSON())
  }

  private fun stopDiscoverySdk() {
    // Discovery.stop() throws ERR_PROCESSING while the SDK is busy; retry briefly.
    repeat(20) {
      try {
        Discovery.stop()
        return
      } catch (e: Epos2Exception) {
        when (e.errorStatus) {
          Epos2Exception.ERR_PROCESSING -> Thread.sleep(50)
          else -> return // ERR_ILLEGAL: discovery wasn't running.
        }
      }
    }
  }

  private val discoveryListener = DiscoveryListener { deviceInfo: DeviceInfo? ->
    if (deviceInfo == null || deviceInfo.deviceName.isNullOrEmpty()) return@DiscoveryListener
    Log.d(TAG, "Found: ${deviceInfo.deviceName} ${deviceInfo.target}")
    val printer = EpsonEposPrinterInfo(
      deviceInfo.ipAddress,
      deviceInfo.bdAddress,
      deviceInfo.macAddress,
      deviceInfo.deviceName,
      deviceInfo.deviceType.toString(),
      deviceInfo.deviceType.toString(),
      deviceInfo.target
    )
    // Key by target: it is unique across TCP, BT and USB (ipAddress is null for BT/USB).
    val key = deviceInfo.target ?: "${deviceInfo.deviceName}|${deviceInfo.macAddress}|${deviceInfo.bdAddress}"
    synchronized(discovered) { discovered[key] = printer }
  }

  // ---------------------------------------------------------------------------
  // Printing (runs on printerExecutor)
  // ---------------------------------------------------------------------------

  private fun onPrint(call: MethodCall, result: Result) {
    val type = call.argument<String>("type") ?: ""
    val series = call.argument<String>("series") ?: ""
    val target = call.argument<String>("target")
    val commands = call.argument<List<Map<String, Any?>>>("commands") ?: emptyList()
    val respType = "onPrint$type"

    if (target.isNullOrEmpty()) {
      result.success(EpsonEposPrinterResult(respType, false, "Missing printer target.").toJSON())
      return
    }

    val printer = Printer(EpsonMappings.seriesToConstant(series), Printer.MODEL_ANK, context)
    val latch = CountDownLatch(1)
    var receiveCode = Epos2CallbackCode.CODE_ERR_FAILURE
    var receiveStatus: PrinterStatusInfo? = null
    printer.setReceiveEventListener { _, code, status, _ ->
      receiveCode = code
      receiveStatus = status
      latch.countDown()
    }

    try {
      try {
        printer.connect(target, Printer.PARAM_DEFAULT)
      } catch (e: Epos2Exception) {
        Log.e(TAG, "Connect error ${errorName(e.errorStatus)}", e)
        result.success(
          EpsonEposPrinterResult(respType, false, connectErrorMessage(e.errorStatus)).toJSON()
        )
        return
      }

      try {
        commands.forEach { addCommand(printer, it) }
      } catch (e: Exception) {
        Log.e(TAG, "Invalid print command", e)
        result.success(EpsonEposPrinterResult(respType, false, "Invalid print command: ${e.message}").toJSON())
        return
      }

      try {
        printer.sendData(Printer.PARAM_DEFAULT)
      } catch (e: Epos2Exception) {
        Log.e(TAG, "sendData error ${errorName(e.errorStatus)}", e)
        result.success(
          EpsonEposPrinterResult(respType, false, statusErrorMessage(printer.status, "sendData failed (${errorName(e.errorStatus)})")).toJSON()
        )
        return
      }

      // Wait for the printer to confirm the job (or report paper-out, cover-open, ...).
      if (!latch.await(PRINT_CALLBACK_TIMEOUT_S, TimeUnit.SECONDS)) {
        result.success(EpsonEposPrinterResult(respType, false, "Timed out waiting for the printer to confirm the print job.").toJSON())
        return
      }

      if (receiveCode == Epos2CallbackCode.CODE_SUCCESS) {
        result.success(EpsonEposPrinterResult(respType, true, "Printed $target $series").toJSON())
      } else {
        val msg = statusErrorMessage(receiveStatus, callbackCodeMessage(receiveCode))
        result.success(EpsonEposPrinterResult(respType, false, msg).toJSON())
      }
    } finally {
      disconnect(printer)
    }
  }

  private fun getPrinterSetting(call: MethodCall, result: Result) {
    val series = call.argument<String>("series") ?: ""
    val target = call.argument<String>("target")
    val respType = "getPrinterSetting"
    if (target.isNullOrEmpty()) {
      result.success(EpsonEposPrinterResult(respType, false, "Missing printer target.").toJSON())
      return
    }

    val printer = Printer(EpsonMappings.seriesToConstant(series), Printer.MODEL_ANK, context)
    try {
      try {
        printer.connect(target, Printer.PARAM_DEFAULT)
      } catch (e: Epos2Exception) {
        result.success(EpsonEposPrinterResult(respType, false, connectErrorMessage(e.errorStatus)).toJSON())
        return
      }

      val content = HashMap<String, Any?>()
      for ((key, settingType) in listOf(
        "paperWidth" to Printer.SETTING_PAPERWIDTH,
        "printDensity" to Printer.SETTING_PRINTDENSITY,
        "printSpeed" to Printer.SETTING_PRINTSPEED,
      )) {
        val latch = CountDownLatch(1)
        var code = Epos2CallbackCode.CODE_ERR_FAILURE
        var value: Int? = null
        try {
          printer.getPrinterSetting(Printer.PARAM_DEFAULT, settingType, object : PrinterSettingListener {
            override fun onGetPrinterSetting(c: Int, type: Int, v: Int) {
              code = c; value = v; latch.countDown()
            }
            override fun onSetPrinterSetting(c: Int) {}
          })
        } catch (e: Epos2Exception) {
          Log.w(TAG, "getPrinterSetting($key) failed: ${errorName(e.errorStatus)}")
          continue
        }
        if (latch.await(SETTING_CALLBACK_TIMEOUT_S, TimeUnit.SECONDS) && code == Epos2CallbackCode.CODE_SUCCESS) {
          content[key] = if (settingType == Printer.SETTING_PAPERWIDTH) EpsonMappings.paperWidthFromSetting(value!!) else value
        }
      }
      result.success(EpsonEposPrinterResult(respType, true, null, content).toJSON())
    } finally {
      disconnect(printer)
    }
  }

  private fun setPrinterSetting(call: MethodCall, result: Result) {
    val series = call.argument<String>("series") ?: ""
    val target = call.argument<String>("target")
    val paperWidth = call.argument<Number>("paper_width")?.toInt()
    val printDensity = call.argument<Number>("print_density")?.toInt()
    val printSpeed = call.argument<Number>("print_speed")?.toInt()
    val respType = "setPrinterSetting"

    if (target.isNullOrEmpty()) {
      result.success(EpsonEposPrinterResult(respType, false, "Missing printer target.").toJSON())
      return
    }
    val settings = HashMap<Int, Int>()
    if (paperWidth != null) {
      val pw = EpsonMappings.paperWidthToSetting(paperWidth)
      if (pw == null) {
        result.success(EpsonEposPrinterResult(respType, false, "Unsupported paper width: $paperWidth mm (use 58, 60, 70, 76 or 80).").toJSON())
        return
      }
      settings[Printer.SETTING_PAPERWIDTH] = pw
    }
    // Density and speed are passed straight through as Printer.SETTING_PRINTDENSITY_* / SETTING_PRINTSPEED_* values.
    if (printDensity != null) settings[Printer.SETTING_PRINTDENSITY] = printDensity
    if (printSpeed != null) settings[Printer.SETTING_PRINTSPEED] = printSpeed
    if (settings.isEmpty()) {
      result.success(EpsonEposPrinterResult(respType, true, "Nothing to change.").toJSON())
      return
    }

    val printer = Printer(EpsonMappings.seriesToConstant(series), Printer.MODEL_ANK, context)
    try {
      try {
        printer.connect(target, Printer.PARAM_DEFAULT)
      } catch (e: Epos2Exception) {
        result.success(EpsonEposPrinterResult(respType, false, connectErrorMessage(e.errorStatus)).toJSON())
        return
      }
      val latch = CountDownLatch(1)
      var code = Epos2CallbackCode.CODE_ERR_FAILURE
      try {
        printer.setPrinterSetting(Printer.PARAM_DEFAULT, settings, object : PrinterSettingListener {
          override fun onGetPrinterSetting(c: Int, type: Int, v: Int) {}
          override fun onSetPrinterSetting(c: Int) {
            code = c; latch.countDown()
          }
        })
      } catch (e: Epos2Exception) {
        result.success(EpsonEposPrinterResult(respType, false, "setPrinterSetting failed (${errorName(e.errorStatus)})").toJSON())
        return
      }
      if (!latch.await(SETTING_CALLBACK_TIMEOUT_S, TimeUnit.SECONDS)) {
        result.success(EpsonEposPrinterResult(respType, false, "Timed out waiting for the printer to apply settings.").toJSON())
      } else if (code == Epos2CallbackCode.CODE_SUCCESS) {
        result.success(EpsonEposPrinterResult(respType, true, "Settings applied.").toJSON())
      } else {
        result.success(EpsonEposPrinterResult(respType, false, callbackCodeMessage(code)).toJSON())
      }
    } finally {
      disconnect(printer)
    }
  }

  private fun disconnect(printer: Printer) {
    try {
      printer.clearCommandBuffer()
      printer.setReceiveEventListener(null)
      printer.disconnect()
    } catch (e: Epos2Exception) {
      // ERR_ILLEGAL when never connected; anything else is logged and ignored.
      if (e.errorStatus != Epos2Exception.ERR_ILLEGAL) Log.w(TAG, "disconnect: ${errorName(e.errorStatus)}")
    } catch (e: Exception) {
      Log.w(TAG, "disconnect failed", e)
    }
  }

  // ---------------------------------------------------------------------------
  // Commands
  // ---------------------------------------------------------------------------

  /** Adds one command to the printer buffer. Throws on an invalid command so the job fails loudly. */
  private fun addCommand(printer: Printer, command: Map<String, Any?>) {
    val id = command["id"] as? String ?: throw IllegalArgumentException("command without id")
    val value = command["value"]
    when (id) {
      "appendText" -> printer.addText(value.toString())
      "printRawData" -> printer.addCommand(value as ByteArray)
      "addImage" -> {
        val bitmap = convertBase64toBitmap(value as String)
          ?: throw IllegalArgumentException("addImage: could not decode image")
        printer.addImage(
          bitmap,
          (command["posX"] as Number).toInt(),
          (command["posY"] as Number).toInt(),
          (command["width"] as Number).toInt(),
          (command["height"] as Number).toInt(),
          Printer.COLOR_1,
          Printer.MODE_MONO,
          Printer.HALFTONE_DITHER,
          1.0,
          Printer.COMPRESS_AUTO
        )
      }
      "addFeedLine" -> printer.addFeedLine((value as Number).toInt())
      "addLineSpace" -> printer.addLineSpace((value as Number).toInt())
      "addCut" -> printer.addCut(EpsonMappings.cut(value?.toString()))
      "addTextAlign" -> printer.addTextAlign(EpsonMappings.align(value?.toString()))
      "addTextFont" -> printer.addTextFont(EpsonMappings.font(value?.toString()))
      "addTextSmooth" -> printer.addTextSmooth(if (value as Boolean) Printer.TRUE else Printer.FALSE)
      "addTextSize" -> printer.addTextSize(
        (command["width"] as Number).toInt(),
        (command["height"] as Number).toInt()
      )
      "addTextStyle" -> printer.addTextStyle(
        EpsonMappings.tristate(command["reverse"] as Boolean?),
        EpsonMappings.tristate(command["ul"] as Boolean?),
        EpsonMappings.tristate(command["em"] as Boolean?),
        EpsonMappings.color(command["color"] as String?)
      )
      else -> Log.w(TAG, "Ignoring unknown command: $id")
    }
  }

  private fun convertBase64toBitmap(base64Str: String): Bitmap? {
    val decodedBytes: ByteArray = Base64.decode(base64Str, Base64.DEFAULT)
    return BitmapFactory.decodeByteArray(decodedBytes, 0, decodedBytes.size)
  }

  // ---------------------------------------------------------------------------
  // Error messages
  // ---------------------------------------------------------------------------

  private fun connectErrorMessage(errorStatus: Int): String = when (errorStatus) {
    Epos2Exception.ERR_IN_USE -> "The printer is in use by another device. Please try again."
    Epos2Exception.ERR_NOT_FOUND, Epos2Exception.ERR_CONNECT, Epos2Exception.ERR_TIMEOUT ->
      "Can not connect to the printer. ${EpsonMappings.errorMessage("err_no_response")}"
    else -> "Can not connect to the printer (${errorName(errorStatus)})."
  }

  private fun callbackCodeMessage(code: Int): String = when (code) {
    Epos2CallbackCode.CODE_ERR_TIMEOUT -> "The printer did not respond in time."
    Epos2CallbackCode.CODE_ERR_NOT_FOUND -> "The printer could not be found."
    Epos2CallbackCode.CODE_ERR_COVER_OPEN -> EpsonMappings.errorMessage("err_cover_open")
    Epos2CallbackCode.CODE_ERR_EMPTY -> EpsonMappings.errorMessage("err_receipt_end")
    Epos2CallbackCode.CODE_ERR_AUTORECOVER -> EpsonMappings.errorMessage("err_overheat")
    Epos2CallbackCode.CODE_ERR_CUTTER -> EpsonMappings.errorMessage("err_autocutter")
    Epos2CallbackCode.CODE_ERR_MECHANICAL -> EpsonMappings.errorMessage("err_need_recover")
    Epos2CallbackCode.CODE_ERR_UNRECOVERABLE -> EpsonMappings.errorMessage("err_unrecover")
    Epos2CallbackCode.CODE_PRINTING -> "The printer is busy printing another job."
    else -> "Print failed (callback code $code)."
  }

  /** Combines every problem the status reports; falls back to [fallback] when it reports none. */
  private fun statusErrorMessage(status: PrinterStatusInfo?, fallback: String): String {
    val parts = EpsonMappings.statusErrorKeys(status).map { EpsonMappings.errorMessage(it) }
    return if (parts.isEmpty()) fallback else parts.joinToString("\n")
  }

  private fun errorName(status: Int): String = when (status) {
    Epos2Exception.ERR_PARAM -> "ERR_PARAM"
    Epos2Exception.ERR_CONNECT -> "ERR_CONNECT"
    Epos2Exception.ERR_TIMEOUT -> "ERR_TIMEOUT"
    Epos2Exception.ERR_MEMORY -> "ERR_MEMORY"
    Epos2Exception.ERR_ILLEGAL -> "ERR_ILLEGAL"
    Epos2Exception.ERR_PROCESSING -> "ERR_PROCESSING"
    Epos2Exception.ERR_NOT_FOUND -> "ERR_NOT_FOUND"
    Epos2Exception.ERR_IN_USE -> "ERR_IN_USE"
    Epos2Exception.ERR_TYPE_INVALID -> "ERR_TYPE_INVALID"
    Epos2Exception.ERR_DISCONNECT -> "ERR_DISCONNECT"
    Epos2Exception.ERR_UNSUPPORTED -> "ERR_UNSUPPORTED"
    else -> "error $status"
  }

  /** Replies at most once, always on the main thread. */
  private class SingleReplyResult(private val inner: Result) : Result {
    private val replied = AtomicBoolean(false)
    private val handler = Handler(Looper.getMainLooper())

    private fun once(block: () -> Unit) {
      if (replied.compareAndSet(false, true)) handler.post(block)
      else Log.w(TAG, "Ignoring duplicate reply")
    }

    override fun success(result: Any?) = once { inner.success(result) }
    override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) =
      once { inner.error(errorCode, errorMessage, errorDetails) }
    override fun notImplemented() = once { inner.notImplemented() }
  }

  companion object {
    private const val TAG = "Epson_ePOS"
    private const val PRINT_CALLBACK_TIMEOUT_S = 60L
    private const val SETTING_CALLBACK_TIMEOUT_S = 30L
  }
}
