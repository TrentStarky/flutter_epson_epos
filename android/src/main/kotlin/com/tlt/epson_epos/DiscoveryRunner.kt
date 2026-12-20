package com.tlt.epson_epos

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.util.Log
import com.tlt.epson_epos.DeviceSession.Companion.TAG
import com.epson.epos2.Epos2Exception
import com.epson.epos2.discovery.Discovery
import com.epson.epos2.discovery.FilterOption
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Runs the SDK discovery for a fixed time and returns what it found. The SDK allows
 * one discovery at a time: starting another (or [stop]) ends the current one, which
 * then returns what it found so far. State is only touched on the main thread,
 * except a run's `found` map, which the SDK listener fills from its own thread.
 */
internal class DiscoveryRunner(private val context: Context) {
  private class Run {
    val found = LinkedHashMap<String, DiscoveredDeviceMessage>()
    val done = CompletableDeferred<Unit>()
  }

  @Volatile private var current: Run? = null

  suspend fun discover(o: DiscoveryOptionsMessage): List<DiscoveredDeviceMessage> = withContext(Dispatchers.Main) {
    checkBluetoothPermissions(Consts.value("portType", o.portType))
    val filter = FilterOption().apply {
      portType = Consts.value("portType", o.portType)
      deviceType = Consts.value("deviceType", o.deviceType, Discovery.TYPE_ALL)
      o.broadcast?.let { broadcast = it }
      // FilterOption starts at FILTER_NAME (the SDK default), so false must switch it off.
      o.epsonNameFilter?.let { epsonFilter = if (it) Discovery.FILTER_NAME else Discovery.FILTER_NONE }
      if (o.includeBondedDevices == true) bondedDevices = Discovery.TRUE
      if (o.usbDeviceName == true) usbDeviceName = Discovery.TRUE
    }
    finishCurrent()
    val run = Run()
    try {
      stopSdk()
      Discovery.start(context, filter) { info ->
        val target = info?.target?.takeIf { it.isNotEmpty() } ?: return@start
        val device = DiscoveredDeviceMessage(
          target = target,
          // The SDK reports a field it couldn't get as ""; send null, as iOS does.
          deviceName = info.deviceName?.takeIf { it.isNotEmpty() },
          deviceType = Consts.name("deviceType", info.deviceType),
          ipAddress = info.ipAddress?.takeIf { it.isNotEmpty() },
          macAddress = info.macAddress?.takeIf { it.isNotEmpty() },
          bdAddress = info.bdAddress?.takeIf { it.isNotEmpty() },
          leBdAddress = info.leBdAddress?.takeIf { it.isNotEmpty() },
        )
        // Key by target: it is unique across TCP, BT and USB.
        synchronized(run.found) { run.found[target] = device }
      }
    } catch (e: Epos2Exception) {
      throw Consts.error(e, "Error while searching for printers (${Consts.errorName(e.errorStatus)})")
    }
    current = run
    withTimeoutOrNull(o.timeoutMs ?: DEFAULT_TIMEOUT_MS) { run.done.await() }
    if (current === run) {
      current = null
      stopSdk()
    }
    synchronized(run.found) { ArrayList(run.found.values) }
  }

  /**
   * Without its runtime permissions, the SDK's Bluetooth search quietly finds nothing.
   * A Bluetooth-only search fails with PERMISSION_DENIED instead; a search of all
   * ports goes on (the network part still works) and logs a warning.
   */
  private fun checkBluetoothPermissions(portType: Int) {
    val bluetoothOnly = portType == Discovery.PORTTYPE_BLUETOOTH || portType == Discovery.PORTTYPE_BLUETOOTH_LE
    if (!bluetoothOnly && portType != Discovery.PORTTYPE_ALL) return
    val needed = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
      listOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT)
    } else {
      listOf(Manifest.permission.ACCESS_FINE_LOCATION)
    }
    val missing = needed.filter { context.checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }
    if (missing.isEmpty()) return
    val names = missing.joinToString { it.substringAfterLast('.') }
    if (bluetoothOnly) {
      throw FlutterError("PERMISSION_DENIED", "Searching for Bluetooth devices needs these permissions: $names. Request them first.")
    }
    Log.w(TAG, "Missing $names: the search won't find Bluetooth devices.")
  }

  suspend fun stop() = withContext(Dispatchers.Main) {
    finishCurrent()
    stopSdk()
  }

  /** Main thread. Ends the running discovery, which then returns what it found. */
  fun finishCurrent() {
    val run = current ?: return
    current = null
    stopSdk()
    run.done.complete(Unit)
  }

  private fun stopSdk() {
    // Discovery.stop() throws ERR_PROCESSING while the SDK is busy; retry briefly.
    repeat(20) {
      try {
        Discovery.stop()
        return
      } catch (e: Epos2Exception) {
        if (e.errorStatus == Epos2Exception.ERR_PROCESSING) Thread.sleep(50)
        else return // ERR_ILLEGAL: discovery wasn't running.
      }
    }
  }

  companion object {
    const val DEFAULT_TIMEOUT_MS = 7_000L
  }
}
