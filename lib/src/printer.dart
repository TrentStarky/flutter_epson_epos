import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'constants.g.dart';
import 'messages.g.dart';

part 'devices.dart';
part 'print_command.dart';

/// Device-independent entry points: discovery, Bluetooth pairing, SDK logging.
///
/// ## Errors
///
/// Every call in this plugin reports failure by throwing a [PlatformException].
/// Its `code` is one of:
///
/// * an [EpsonErrorStatus] SDK name, when the SDK rejected the call, e.g.
///   `ERR_CONNECT`, `ERR_IN_USE` or `ERR_UNSUPPORTED` (the model doesn't support
///   the call);
/// * an [EpsonCallbackCode] SDK name, when the device reported a failure, e.g.
///   `CODE_ERR_COVER_OPEN` or `CODE_ERR_EMPTY`;
/// * `UNKNOWN_HANDLE`: the device was already disconnected;
/// * `UNKNOWN_CONSTANT`: a value the platform's SDK doesn't have (a few
///   constants exist only in the Android SDK; their docs say so);
/// * `INVALID_COMMAND`: a print command was rejected; the message names its
///   position and the SDK error;
/// * `TIMEOUT`: the device didn't answer in time;
/// * `UNSUPPORTED`: the call doesn't apply to this kind of device;
/// * `PERMISSION_DENIED`: Android Bluetooth permissions are missing.
///
/// `message` describes the problem for people.
abstract final class EpsonEpos {
  static EposHostApi _api = EposHostApi();
  static Stream<EposEventMessage>? _events;

  /// Replaces the platform API, for tests.
  @visibleForTesting
  static set hostApi(EposHostApi api) {
    _api = api;
    _events = null;
  }

  static EposHostApi get _host => _api;

  /// Events from every connected device, shared by all listeners.
  static Stream<EposEventMessage> get _allEvents => _events ??= _api.events().asBroadcastStream();

  /// The bundled Epson ePOS2 SDK version.
  static Future<String?> sdkVersion() => _api.sdkVersion();

  /// Configures the SDK's own log (useful when reporting problems to Epson).
  /// Debug builds log to storage by default; release builds don't log.
  static Future<void> setLogSettings({
    required EpsonLogOutput output,
    EpsonLogPeriod period = EpsonLogPeriod.temporary,
    EpsonLogLevel level = EpsonLogLevel.low,
    String? ipAddress,
    int port = 0,
    int logSizeMb = 1,
  }) =>
      _api.setLogSettings(LogSettingsMessage(
        period: period.sdkName,
        output: output.sdkName,
        level: level.sdkName,
        ipAddress: ipAddress,
        port: port,
        logSize: logSizeMb,
      ));

  /// Searches for devices for [timeout] (or until [stopDiscovery]) and returns
  /// what it found. One discovery runs at a time: a new one ends the last.
  ///
  /// [broadcast] limits a TCP search to a subnet (e.g. "192.168.1.255").
  /// Android only: [epsonNameFilter] lists only Bluetooth/USB devices with Epson
  /// names (the SDK does this by default; pass false to see all devices),
  /// [includeBondedDevices] also lists devices connected before, and
  /// [usbDeviceName] reports USB devices by device name. A Bluetooth search
  /// throws PERMISSION_DENIED without the Bluetooth permissions (request them
  /// first); a search of all ports then finds only network and USB devices.
  static Future<List<EpsonDevice>> discover({
    EpsonPortType portType = EpsonPortType.all,
    EpsonDeviceType? deviceType = EpsonDeviceType.printer,
    Duration timeout = const Duration(seconds: 7),
    String? broadcast,
    bool? epsonNameFilter,
    bool includeBondedDevices = false,
    bool usbDeviceName = false,
  }) async {
    final found = await _api.discover(DiscoveryOptionsMessage(
      portType: portType.sdkName,
      timeoutMs: timeout.inMilliseconds,
      deviceType: deviceType?.sdkName,
      broadcast: broadcast,
      epsonNameFilter: epsonNameFilter,
      includeBondedDevices: includeBondedDevices,
      usbDeviceName: usbDeviceName,
    ));
    return found.map(EpsonDevice._).toList();
  }

  /// Ends a running [discover] early; it then returns what it found so far.
  static Future<void> stopDiscovery() => _api.stopDiscovery();

  /// iOS only: pairs a Bluetooth printer from inside the app and returns its
  /// target. With no [target], shows the system's accessory picker.
  static Future<String> pairBluetooth([String? target]) => _api.pairBluetooth(target);

  /// iOS only: removes a pairing made with [pairBluetooth].
  static Future<void> unpairBluetooth(String target) => _api.unpairBluetooth(target);
}

/// A device found by [EpsonEpos.discover].
@immutable
class EpsonDevice {
  EpsonDevice._(DiscoveredDeviceMessage m)
      : target = m.target,
        deviceName = m.deviceName,
        deviceType = EpsonDeviceType.fromSdkName(m.deviceType),
        ipAddress = m.ipAddress,
        macAddress = m.macAddress,
        bdAddress = m.bdAddress,
        leBdAddress = m.leBdAddress;

  /// What to pass to `connect`, e.g. "TCP:192.168.1.20" or "BT:00:01:90:...".
  final String target;

  /// The model name, e.g. "TM-m30III".
  final String? deviceName;

  /// What kind of device it is (printer, display, scanner, ...), if reported.
  final EpsonDeviceType? deviceType;

  /// The IP address of a network device.
  final String? ipAddress;

  /// The MAC address of a network device.
  final String? macAddress;

  /// The Bluetooth address of a Bluetooth device.
  final String? bdAddress;

  /// The Bluetooth LE address of a Bluetooth LE device.
  final String? leBdAddress;

  /// The printer series for [deviceName], if it is a known printer model.
  EpsonPrinterSeries? get series => seriesForModel(deviceName);

  @override
  String toString() => 'EpsonDevice($deviceName, $target)';
}

/// The printer series for a model name such as "TM-m30III" or "TM-T20IV":
/// the exact series if there is one, else the longest series the model starts with.
EpsonPrinterSeries? seriesForModel(String? model) {
  if (model == null || model.isEmpty) return null;
  final key = model.toUpperCase().replaceAll('-', '_');
  EpsonPrinterSeries? best;
  for (final series in EpsonPrinterSeries.values) {
    final name = series.sdkName;
    if (key == name) return series;
    if (key.startsWith(name) && (best == null || name.length > best.sdkName.length)) {
      best = series;
    }
  }
  return best;
}

/// A connected printer. Create with [EpsonPrinter.connect]; call [disconnect]
/// when done. Calls on one printer run one at a time, in order.
class EpsonPrinter {
  EpsonPrinter._(this.handle, this.target, this.series);

  /// Identifies this connection to the platform side.
  final String handle;

  /// The target this printer was connected with.
  final String target;

  /// The series this printer was connected as.
  final EpsonPrinterSeries series;

  static EposHostApi get _api => EpsonEpos._host;

  /// Connects to the printer at [target] (see [EpsonDevice.target]).
  ///
  /// [series] must match the printer (see [EpsonDevice.series]). [lang] selects
  /// the printer model's character set; a model the printer doesn't support
  /// fails with `ERR_UNSUPPORTED`. [timeout] bounds connecting (the SDK default
  /// is 15 s). [bufferDuringReconnect]: whether data sent while the SDK is
  /// reconnecting is sent once it reconnects (null: the SDK default, yes).
  ///
  /// A Bluetooth printer accepts one connection at a time: while another app or
  /// phone holds it, connecting fails (`ERR_CONNECT` or `ERR_IN_USE`).
  static Future<EpsonPrinter> connect(
    String target, {
    required EpsonPrinterSeries series,
    EpsonPrinterLang lang = EpsonPrinterLang.ank,
    Duration? timeout,
    bool? bufferDuringReconnect,
  }) async {
    final handle = await _api.connectPrinter(PrinterConnectMessage(
      target: target,
      series: series.sdkName,
      lang: lang.sdkName,
      timeoutMs: timeout?.inMilliseconds,
      bufferDuringReconnect: bufferDuringReconnect,
    ));
    return EpsonPrinter._(handle, target, series);
  }

  /// Status changes (while monitoring, see [startMonitor]), connection drops
  /// and reconnects, and print results that arrived after their call timed out.
  Stream<EpsonPrinterEventInfo> get events =>
      _eventsFor(handle).where((e) => e is EpsonPrinterEventInfo).cast<EpsonPrinterEventInfo>();

  /// Closes the connection. The object can't be used afterwards; connect again
  /// for a new one.
  Future<void> disconnect() => _api.disconnect(handle);

  /// Whether the SDK still has a connection to the printer (null if it can't tell).
  Future<bool?> isConnected() async => _bool(await _api.getDeviceConnection(handle));

  // --- Printing ---

  /// Prints [commands] (built with [EpsonPrintCommand]) and waits for the
  /// printer's confirmation.
  ///
  /// Throws a [PlatformException] if the job fails (cover open, out of paper,
  /// ...): its `code` is the callback code and its `details` the
  /// [EpsonPrintResult]. [timeout] bounds the wait for the printer (the SDK
  /// default is 10 s; large images may need more); a result that arrives later
  /// is reported on [events] as [EpsonPrintJobFinished].
  Future<EpsonPrintResult> print(List<Map<String, dynamic>> commands, {Duration? timeout}) async {
    final result = EpsonPrintResult._(await _api.sendCommands(handle, commands, timeout?.inMilliseconds));
    if (!result.success) {
      throw PlatformException(code: result.codeName, message: result.message, details: result);
    }
    return result;
  }

  /// The result of an earlier job, by its [EpsonPrintResult.printJobId].
  /// Only some network printers keep job results; others time out (the TM-m30
  /// does not support it).
  Future<EpsonPrintResult> printJobStatus(String printJobId, {Duration? timeout}) async =>
      EpsonPrintResult._(await _api.requestPrintJobStatus(handle, printJobId, timeout?.inMilliseconds));

  /// Groups several [print] calls so another device can't print in between.
  /// Prefer [transaction], which always ends the group.
  Future<void> beginTransaction() => _api.beginTransaction(handle);

  /// Ends the group started by [beginTransaction].
  Future<void> endTransaction() => _api.endTransaction(handle);

  /// Runs [body] between [beginTransaction] and [endTransaction].
  Future<T> transaction<T>(Future<T> Function() body) async {
    await beginTransaction();
    try {
      return await body();
    } finally {
      await endTransaction();
    }
  }

  // --- Status ---

  /// The printer's current status (online, cover, paper, errors, ...).
  Future<EpsonPrinterStatus> status() async => EpsonPrinterStatus._(await _api.getStatus(handle));

  /// Starts reporting status changes on [events] as [EpsonStatusChanged],
  /// checking every [interval] (the SDK default is 3 s). The current state is
  /// reported first.
  Future<void> startMonitor({Duration? interval}) => _api.startMonitor(handle, interval?.inMilliseconds);

  /// Stops the monitoring started by [startMonitor].
  Future<void> stopMonitor() => _api.stopMonitor(handle);

  /// The Wi-Fi status of a network printer. Fails on a printer connected by
  /// Bluetooth or USB.
  Future<EpsonNetworkStatus> networkStatus({Duration? timeout}) async =>
      EpsonNetworkStatus._(await _api.getNetworkStatus(handle, timeout?.inMilliseconds));

  // --- Immediate commands (bypass the print buffer) ---
  //
  // These run at once, even while the printer is busy or in error. Not every
  // model supports them: the others fail with ERR_UNSUPPORTED (the TM-m30
  // supports none of them).

  /// Recovers the printer from a recoverable error (for example after clearing
  /// a paper jam), discarding the data in its buffer.
  Future<void> forceRecover({Duration? timeout}) => _api.forceRecover(handle, timeout?.inMilliseconds);

  /// Resets the printer, as if it were switched off and on.
  Future<void> forceReset({Duration? timeout}) => _api.forceReset(handle, timeout?.inMilliseconds);

  /// Opens a cash drawer now, even while the printer is busy or in error.
  Future<void> forcePulse({
    EpsonDrawer drawer = EpsonDrawer.drawer2pin,
    EpsonPulse pulse = EpsonPulse.pulse100,
    Duration? timeout,
  }) =>
      _api.forcePulse(handle, drawer.sdkName, pulse.sdkName, timeout?.inMilliseconds);

  /// Stops the buzzer.
  Future<void> forceStopSound({Duration? timeout}) => _api.forceStopSound(handle, timeout?.inMilliseconds);

  /// Sends raw ESC/POS [data] to the printer at once.
  Future<void> forceCommand(Uint8List data, {Duration? timeout}) =>
      _api.forceCommand(handle, data, timeout?.inMilliseconds);

  // --- Management ---

  /// Serial number, product name, printer specs, thermal head and maintenance
  /// details, as the printer reports them (JSON).
  Future<Map<String, dynamic>> information({Duration? timeout}) async =>
      _decode(await _api.getPrinterInformation(handle, timeout?.inMilliseconds));

  /// A lifetime counter: the amount of paper fed, or the number of autocutter
  /// cuts (see Epson's manual for the units of each model).
  Future<int> maintenanceCounter(EpsonMaintenanceCounter type, {Duration? timeout}) =>
      _api.getMaintenanceCounter(handle, type.sdkName, timeout?.inMilliseconds);

  /// Sets a lifetime counter back to zero. This can't be undone.
  Future<void> resetMaintenanceCounter(EpsonMaintenanceCounter type, {Duration? timeout}) =>
      _api.resetMaintenanceCounter(handle, type.sdkName, timeout?.inMilliseconds);

  /// Paper width, print density and print speed. A setting the printer
  /// doesn't report is null.
  Future<EpsonPrinterSettings> settings({Duration? timeout}) async {
    final values = await _api.getPrinterSettings(
      handle,
      EpsonSettingType.values.map((t) => t.sdkName).toList(),
      timeout?.inMilliseconds,
    );
    return EpsonPrinterSettings(
      paperWidth: EpsonPaperWidth.fromSdkName(values[EpsonSettingType.paperwidth.sdkName]),
      printDensity: EpsonPrintDensity.fromSdkName(values[EpsonSettingType.printdensity.sdkName]),
      printSpeed: EpsonPrintSpeed.fromSdkName(values[EpsonSettingType.printspeed.sdkName]),
    );
  }

  /// Changes the given settings (null leaves one unchanged). The printer
  /// restarts to apply them: the connection drops, so reconnect afterwards.
  ///
  /// A value the model doesn't support is accepted without an error and then
  /// ignored (a TM-m30 keeps its paper width when asked for 60 mm), so read the
  /// result back with [settings] after reconnecting.
  Future<void> setSettings({
    EpsonPaperWidth? paperWidth,
    EpsonPrintDensity? printDensity,
    EpsonPrintSpeed? printSpeed,
    Duration? timeout,
  }) =>
      _api.setPrinterSettings(
        handle,
        {
          if (paperWidth != null) EpsonSettingType.paperwidth.sdkName: paperWidth.sdkName,
          if (printDensity != null) EpsonSettingType.printdensity.sdkName: printDensity.sdkName,
          if (printSpeed != null) EpsonSettingType.printspeed.sdkName: printSpeed.sdkName,
        },
        timeout?.inMilliseconds,
      );

  /// Every printer setting, in Epson's JSON format. Printers with an
  /// administrator password need [password]. [verifyCertificate] checks the
  /// printer's certificate (off by default, as the older SDK calls did).
  Future<Map<String, dynamic>> settingsEx({String? password, bool verifyCertificate = false, Duration? timeout}) async =>
      _decode(await _api.getPrinterSettingEx(handle, password, verifyCertificate, timeout?.inMilliseconds));

  /// Changes settings in Epson's JSON format (start from [settingsEx] of the same
  /// model). The printer restarts to apply them, so reconnect afterwards.
  /// Printers with an administrator password need [password].
  Future<void> setSettingsEx(Map<String, dynamic> settings,
          {String? password, bool verifyCertificate = false, Duration? timeout}) =>
      _api.setPrinterSettingEx(handle, jsonEncode(settings), password, verifyCertificate, timeout?.inMilliseconds);

  /// Checks [password] against the printer's administrator password; throws if it doesn't match.
  Future<void> verifyPassword(String password, {bool verifyCertificate = false, Duration? timeout}) =>
      _api.verifyPassword(handle, password, verifyCertificate, timeout?.inMilliseconds);

  /// The administrator name set on the printer, if any.
  Future<String?> admin() => _api.getAdmin(handle);

  /// The location set on the printer, if any.
  Future<String?> location() => _api.getLocation(handle);

  @override
  String toString() => 'EpsonPrinter($target, ${series.sdkName})';
}

Map<String, dynamic> _decode(String json) {
  final value = jsonDecode(json);
  return value is Map<String, dynamic> ? value : {'value': value};
}

String _handleOf(EposEventMessage e) => switch (e) {
      PrinterStatusEventMessage() => e.handle,
      ConnectionEventMessage() => e.handle,
      PrintJobEventMessage() => e.handle,
      ScanDataEventMessage() => e.handle,
      MsrDataEventMessage() => e.handle,
      CashDepositEventMessage() => e.handle,
      CashStatusChangeEventMessage() => e.handle,
      DeviceStatusUpdateEventMessage() => e.handle,
      DirectIOEventMessage() => e.handle,
      LfcPrintCompleteEventMessage() => e.handle,
      CashChangerDrawerEventMessage() => e.handle,
      CatResultEventMessage() => e.handle,
    };

/// The events of the device with [handle].
Stream<EpsonDeviceEvent> _eventsFor(String handle) =>
    EpsonEpos._allEvents.where((e) => _handleOf(e) == handle).map(EpsonDeviceEvent._from);

bool? _bool(String name) => switch (name) {
      'TRUE' => true,
      'FALSE' => false,
      _ => null,
    };

/// A printer's status. A value the printer doesn't report is null.
@immutable
class EpsonPrinterStatus {
  EpsonPrinterStatus._(PrinterStatusMessage m)
      : connected = _bool(m.connection),
        online = _bool(m.online),
        coverOpen = _bool(m.coverOpen),
        paper = EpsonPaperStatus.fromSdkName(m.paper),
        paperFeed = _bool(m.paperFeed),
        panelSwitch = EpsonPanelSwitch.fromSdkName(m.panelSwitch),
        waitingOnline = _bool(m.waitOnline),
        drawer = EpsonDrawerStatus.fromSdkName(m.drawer),
        error = EpsonPrinterError.fromSdkName(m.errorStatus),
        autoRecoverError = EpsonAutoRecoverError.fromSdkName(m.autoRecoverError),
        buzzer = _bool(m.buzzer),
        adapterConnected = _bool(m.adapter),
        batteryLevel = EpsonBatteryLevel.fromSdkName(m.batteryLevel),
        removalWaiting = EpsonRemovalWaiting.fromSdkName(m.removalWaiting),
        paperTakenSensor = EpsonPaperTakenSensor.fromSdkName(m.paperTakenSensor),
        unrecoverError = EpsonUnrecoverError.fromSdkName(m.unrecoverError);

  /// Whether the printer answers.
  final bool? connected;

  /// Whether the printer is online (offline while the cover is open, paper is
  /// out, or it is in error).
  final bool? online;

  /// Whether the roll paper cover is open.
  final bool? coverOpen;

  /// Whether paper is loaded, nearly empty or empty.
  final EpsonPaperStatus? paper;

  /// The paper is being fed with the feed button.
  final bool? paperFeed;

  /// Whether the feed button is pressed.
  final EpsonPanelSwitch? panelSwitch;

  /// Whether the printer is waiting to come back online.
  final bool? waitingOnline;

  /// The drawer kick connector's signal (which state means "open" depends on the drawer).
  final EpsonDrawerStatus? drawer;

  /// The error state: [EpsonPrinterError.noErr] when there is none.
  final EpsonPrinterError? error;

  /// Which recoverable error the printer is waiting out, if [error] is one.
  final EpsonAutoRecoverError? autoRecoverError;

  /// Whether the buzzer is sounding.
  final bool? buzzer;

  /// Whether the AC adapter is connected (battery-powered printers).
  final bool? adapterConnected;

  /// Battery level (battery-powered printers).
  final EpsonBatteryLevel? batteryLevel;

  /// Whether the printer waits for printed paper to be removed.
  final EpsonRemovalWaiting? removalWaiting;

  /// State of the paper-taken sensor (printers that have one).
  final EpsonPaperTakenSensor? paperTakenSensor;

  /// Which unrecoverable error occurred, if [error] is one.
  final EpsonUnrecoverError? unrecoverError;

  /// Connected, online, cover closed, paper loaded and no error.
  bool get isReady =>
      connected == true &&
      online == true &&
      coverOpen != true &&
      paper != EpsonPaperStatus.empty &&
      (error == null || error == EpsonPrinterError.noErr);

  @override
  String toString() =>
      'EpsonPrinterStatus(connected: $connected, online: $online, coverOpen: $coverOpen, '
      'paper: ${paper?.name}, error: ${error?.name})';
}

/// The printer's answer to a print job.
@immutable
class EpsonPrintResult {
  EpsonPrintResult._(PrintResultMessage m)
      : success = m.success,
        codeName = m.code,
        code = EpsonCallbackCode.fromSdkName(m.code),
        message = m.message,
        printJobId = m.printJobId,
        status = m.status == null ? null : EpsonPrinterStatus._(m.status!);

  /// Whether the job printed.
  final bool success;

  /// The SDK callback code, e.g. "CODE_SUCCESS" or "CODE_ERR_EMPTY".
  final String codeName;

  /// [codeName] as an enum; null for a code this plugin version doesn't know.
  final EpsonCallbackCode? code;

  /// What went wrong, for people.
  final String? message;

  /// The job's id, for [EpsonPrinter.printJobStatus]; only some network
  /// printers report one.
  final String? printJobId;

  /// The printer status when the job finished.
  final EpsonPrinterStatus? status;

  @override
  String toString() => 'EpsonPrintResult($codeName${message == null ? '' : ', $message'})';
}

/// The Wi-Fi status of a network printer, from [EpsonPrinter.networkStatus].
@immutable
class EpsonNetworkStatus {
  EpsonNetworkStatus._(NetworkStatusMessage m)
      : connected = _bool(m.connection),
        wifiSignal = EpsonWifiSignal.fromSdkName(m.wifiSignal),
        apMacAddress = m.apMacAddress,
        ssid = m.ssid;

  /// Whether the printer is connected to the network.
  final bool? connected;

  /// Signal strength.
  final EpsonWifiSignal? wifiSignal;

  /// The MAC address of the access point.
  final String? apMacAddress;

  /// The network name.
  final String? ssid;
}

/// Paper width, print density and print speed, from [EpsonPrinter.settings].
/// A setting the printer doesn't report is null.
@immutable
class EpsonPrinterSettings {
  /// Settings with the given values.
  const EpsonPrinterSettings({this.paperWidth, this.printDensity, this.printSpeed});

  /// Width of the paper roll.
  final EpsonPaperWidth? paperWidth;

  /// Print density, in percent.
  final EpsonPrintDensity? printDensity;

  /// Print speed level.
  final EpsonPrintSpeed? printSpeed;

  @override
  String toString() =>
      'EpsonPrinterSettings(${paperWidth?.name}, ${printDensity?.name}, ${printSpeed?.name})';
}

/// Something that happened on a connected device (see each device's `events`).
sealed class EpsonDeviceEvent {
  const EpsonDeviceEvent();

  static EpsonDeviceEvent _from(EposEventMessage e) => switch (e) {
        PrinterStatusEventMessage() => EpsonStatusChanged._(e.event),
        ConnectionEventMessage() => EpsonConnectionChanged._(e.event),
        PrintJobEventMessage() => EpsonPrintJobFinished._(EpsonPrintResult._(e.result)),
        LfcPrintCompleteEventMessage() => EpsonLabelPrinted._(e.jobNumber),
        ScanDataEventMessage() => EpsonScanned._(e.data),
        MsrDataEventMessage() => EpsonCardSwiped._(EpsonMsrData._(e.data)),
        CashDepositEventMessage() => EpsonCashDepositChanged._(EpsonCashDeposit._(e.deposit)),
        CashStatusChangeEventMessage() => EpsonCashStatusChanged._(e.code, e.status),
        DeviceStatusUpdateEventMessage() => EpsonDeviceStatusUpdated._(e.status),
        DirectIOEventMessage() => EpsonDirectIOEvent._(e.eventNumber, e.data, e.string),
        CashChangerDrawerEventMessage() => EpsonCashDrawerOpened._(e.code),
        CatResultEventMessage() => EpsonCatLateResult._(e.kind, EpsonCatResult._(e.result)),
      };
}

/// Something that happened on a connected printer (see [EpsonPrinter.events]).
sealed class EpsonPrinterEventInfo extends EpsonDeviceEvent {
  const EpsonPrinterEventInfo();
}

/// A status change reported while monitoring.
class EpsonStatusChanged extends EpsonPrinterEventInfo {
  EpsonStatusChanged._(this.eventName) : event = EpsonPrinterEvent.fromSdkName(eventName);

  /// Null for an event this plugin version doesn't know, and for hybrid- or
  /// LFC-only events (see [EpsonHybridEvent] and [EpsonLfcEvent]); see [eventName].
  final EpsonPrinterEvent? event;

  /// The SDK event name, e.g. "EVENT_COVER_OPEN".
  final String eventName;

  @override
  String toString() => 'EpsonStatusChanged($eventName)';
}

/// The connection dropped, is being re-established, or was re-established.
/// Every kind of device reports this.
class EpsonConnectionChanged extends EpsonPrinterEventInfo {
  EpsonConnectionChanged._(this.eventName) : event = EpsonConnectionEvent.fromSdkName(eventName);

  /// The change; null for an event this plugin version doesn't know.
  final EpsonConnectionEvent? event;

  /// The SDK event name, e.g. "EVENT_DISCONNECT".
  final String eventName;

  @override
  String toString() => 'EpsonConnectionChanged($eventName)';
}

/// A print result that wasn't the answer to a call (it arrived after the call timed out).
class EpsonPrintJobFinished extends EpsonPrinterEventInfo {
  const EpsonPrintJobFinished._(this.result);

  /// The job's result.
  final EpsonPrintResult result;

  @override
  String toString() => 'EpsonPrintJobFinished($result)';
}
