package com.tlt.epson_epos

import android.content.Context
import android.content.pm.ApplicationInfo
import android.util.Log
import com.epson.epos2.Log as SdkLog
import io.flutter.embedding.engine.plugins.FlutterPlugin

/** Registers the Pigeon host API ([EposApi]), which serves every call from Dart. */
class EpsonEposPlugin : FlutterPlugin {
  private lateinit var context: Context
  private lateinit var api: EposApi

  override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
    context = binding.applicationContext
    api = EposApi(context)
    EposHostApi.setUp(binding.binaryMessenger, api)
    configureSdkLogging()
  }

  override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
    EposHostApi.setUp(binding.binaryMessenger, null)
    api.dispose()
  }

  /** SDK logging to storage only in debuggable builds; disabled in release. Apps can override it. */
  private fun configureSdkLogging() {
    val debuggable = (context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
    try {
      SdkLog.setLogSettings(
        context,
        SdkLog.PERIOD_TEMPORARY,
        if (debuggable) SdkLog.OUTPUT_STORAGE else SdkLog.OUTPUT_DISABLE,
        null,
        0,
        1,
        SdkLog.LOGLEVEL_LOW
      )
    } catch (e: Exception) {
      Log.w(TAG, "Could not configure ePOS SDK logging", e)
    }
  }

  companion object {
    private const val TAG = "Epson_ePOS"
  }
}
