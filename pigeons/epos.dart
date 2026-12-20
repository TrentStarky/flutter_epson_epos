// Platform channel contract for epson_epos. Regenerate after editing:
//   dart run pigeon --input pigeons/epos.dart
//
// Constants cross the channel as ePOS2 SDK *names* (e.g. "CUT_FEED"), never as
// numbers: the Android and iOS SDKs give some constants different values. See
// tool/gen_constants.py and lib/src/constants.g.dart.
import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartOut: 'lib/src/messages.g.dart',
    dartOptions: DartOptions(),
    kotlinOut: 'android/src/main/kotlin/com/tlt/epson_epos/Messages.g.kt',
    kotlinOptions: KotlinOptions(package: 'com.tlt.epson_epos'),
    swiftOut: 'ios/epson_epos/Sources/epson_epos/Messages.g.swift',
    swiftOptions: SwiftOptions(),
    dartPackageName: 'epson_epos',
  ),
)
// ---------------------------------------------------------------------------
// Discovery
// ---------------------------------------------------------------------------

class DiscoveryOptionsMessage {
  DiscoveryOptionsMessage({required this.portType});

  /// EpsonPortType name, e.g. "PORTTYPE_TCP".
  String portType;
  int? timeoutMs;

  /// EpsonDeviceType name, e.g. "TYPE_PRINTER". Null: all device types.
  String? deviceType;

  /// TCP only: broadcast address to search, e.g. "192.168.1.255".
  String? broadcast;

  /// Android only: filter Bluetooth/USB results by Epson device name. Null: the
  /// SDK default (filtered).
  bool? epsonNameFilter;

  /// Android only: also list devices connected before (paired), not only those
  /// that can be connected now.
  bool? includeBondedDevices;

  /// Android only: report USB devices by device name rather than address.
  bool? usbDeviceName;
}

class DiscoveredDeviceMessage {
  DiscoveredDeviceMessage({required this.target});

  String target;
  String? deviceName;

  /// EpsonDeviceType name.
  String? deviceType;
  String? ipAddress;
  String? macAddress;
  String? bdAddress;
  String? leBdAddress;
}

// ---------------------------------------------------------------------------
// Printers
// ---------------------------------------------------------------------------

class PrinterConnectMessage {
  PrinterConnectMessage({required this.target, required this.series});

  String target;

  /// EpsonPrinterSeries name, e.g. "TM_T88".
  String series;

  /// EpsonPrinterLang name, e.g. "MODEL_ANK".
  String? lang;
  int? timeoutMs;
  /// Whether data sent while the SDK is reconnecting is sent once it reconnects
  /// (SDK setBufferingEnabled; null: the SDK default, which sends it). LFC
  /// printers don't support it.
  bool? bufferDuringReconnect;
}

/// Each field is the name of an SDK constant (EpsonTriState, EpsonPaperStatus, ...),
/// "UNKNOWN", or `VALUE_<n>` for a value this plugin does not know.
class PrinterStatusMessage {
  PrinterStatusMessage({
    required this.connection,
    required this.online,
    required this.coverOpen,
    required this.paper,
    required this.paperFeed,
    required this.panelSwitch,
    required this.waitOnline,
    required this.drawer,
    required this.errorStatus,
    required this.autoRecoverError,
    required this.buzzer,
    required this.adapter,
    required this.batteryLevel,
    required this.removalWaiting,
    required this.paperTakenSensor,
    required this.unrecoverError,
  });

  String connection;
  String online;
  String coverOpen;
  String paper;
  String paperFeed;
  String panelSwitch;
  String waitOnline;
  String drawer;
  String errorStatus;
  String autoRecoverError;
  String buzzer;
  String adapter;
  String batteryLevel;
  String removalWaiting;
  String paperTakenSensor;
  String unrecoverError;
}

class PrintResultMessage {
  PrintResultMessage({required this.success, required this.code});

  bool success;

  /// EpsonCallbackCode name, e.g. "CODE_SUCCESS".
  String code;

  /// Human-readable description of a failure.
  String? message;
  String? printJobId;
  PrinterStatusMessage? status;
}

class NetworkStatusMessage {
  NetworkStatusMessage({required this.connection, required this.wifiSignal});

  /// EpsonTriState name.
  String connection;

  /// EpsonWifiSignal name.
  String wifiSignal;
  String? apMacAddress;
  String? ssid;
}

class LogSettingsMessage {
  LogSettingsMessage({
    required this.period,
    required this.output,
    required this.level,
    required this.port,
    required this.logSize,
  });

  /// EpsonLogPeriod name.
  String period;

  /// EpsonLogOutput name.
  String output;

  /// EpsonLogLevel name.
  String level;
  String? ipAddress;
  int port;

  /// Log size in MB (1-1000).
  int logSize;
}


// ---------------------------------------------------------------------------
// Other devices
// ---------------------------------------------------------------------------

class DeviceConnectMessage {
  DeviceConnectMessage({required this.target});

  String target;
  int? timeoutMs;

  /// LineDisplay: EpsonDisplayModel name. LFC printer: EpsonLfcSeries name.
  String? model;

  /// Hybrid and LFC printers: EpsonPrinterLang name.
  String? lang;
  /// Whether data sent while the SDK is reconnecting is sent once it reconnects
  /// (SDK setBufferingEnabled; null: the SDK default, which sends it). LFC
  /// printers don't support it.
  bool? bufferDuringReconnect;
}

class MsrDataMessage {
  String? track1;
  String? track2;
  String? track4;
  String? accountNumber;
  String? expirationData;
  String? surname;
  String? firstName;
  String? middleInitial;
  String? title;
  String? serviceCode;
  String? track1Dd;
  String? track2Dd;
}

class CashDepositMessage {
  CashDepositMessage({required this.code, required this.status, required this.amount, required this.counts});

  /// EpsonCashChangerCode name.
  String code;

  /// EpsonDepositStatus name.
  String status;
  int amount;

  /// Denomination (e.g. "jpy1000") to count.
  Map<String, int> counts;
}

class DirectIOReplyMessage {
  DirectIOReplyMessage({required this.code, required this.command, required this.data});

  /// EpsonCashChangerCode or EpsonCatCode name.
  String code;
  int command;
  int data;
  String? string;
  int? sequence;

  /// EpsonCatService name (CAT only).
  String? service;
  CatResultMessage? result;
}

class CatAuthorizeMessage {
  CatAuthorizeMessage({required this.service, required this.totalAmount, required this.sequence});

  /// EpsonCatService name.
  String service;
  int totalAmount;
  int? amount;
  int? tax;
  int sequence;
  String? additionalSecurityInformation;
}

class CatResultMessage {
  CatResultMessage({required this.success, required this.code});

  bool success;

  /// EpsonCatCode name.
  String code;

  /// The OPOS error code, when `code` is CODE_ERR_OPOSCODE.
  int? oposErrorCode;
  int? sequence;

  /// EpsonCatService name.
  String? service;
  String? accountNumber;
  int? settledAmount;
  String? slipNumber;
  String? kid;
  String? approvalCode;
  String? transactionNumber;

  /// EpsonPaymentCondition name.
  String? paymentCondition;
  String? voidSlipNumber;
  String? transactionType;
  String? additionalSecurityInformation;
  int? balance;

  /// clearOutput's abort code.
  int? abortCode;
}

class CatDailyLogMessage {
  CatDailyLogMessage({
    required this.kid,
    required this.salesCount,
    required this.salesAmount,
    required this.voidCount,
    required this.voidAmount,
  });

  String? kid;
  int salesCount;
  int salesAmount;
  int voidCount;
  int voidAmount;
}

class CatDailyLogResultMessage {
  CatDailyLogResultMessage({required this.result, required this.logs});

  CatResultMessage result;
  List<CatDailyLogMessage> logs;
}

/// Each field is a constant name, "UNKNOWN", or `VALUE_<n>`.
class HybridStatusMessage {
  HybridStatusMessage({
    required this.connection,
    required this.online,
    required this.coverOpen,
    required this.paper,
    required this.paperFeed,
    required this.panelSwitch,
    required this.waitOnline,
    required this.drawer,
    required this.errorStatus,
    required this.autoRecoverError,
    required this.insertionWaiting,
    required this.removalWaiting,
    required this.slipPaper,
  });

  String connection;
  String online;
  String coverOpen;
  String paper;
  String paperFeed;
  String panelSwitch;
  String waitOnline;
  String drawer;
  String errorStatus;
  String autoRecoverError;

  /// EpsonInsertionWaiting name.
  String insertionWaiting;
  String removalWaiting;

  /// EpsonSlipPaper name.
  String slipPaper;
}

class HybridResultMessage {
  HybridResultMessage({required this.success, required this.method, required this.code});

  bool success;

  /// EpsonHybridMethod name: which call this answers.
  String method;

  /// EpsonCallbackCode name.
  String code;
  String? message;
  String? micrData;
  HybridStatusMessage? status;
}

class LfcSendResultMessage {
  LfcSendResultMessage({required this.success, required this.jobNumber, required this.code});

  bool success;
  int jobNumber;

  /// EpsonCallbackCode name.
  String code;
  String? message;
  PrinterStatusMessage? status;
}

// ---------------------------------------------------------------------------
// Events
// ---------------------------------------------------------------------------

sealed class EposEventMessage {}

/// A printer status change while monitoring (EpsonPrinterEvent name).
class PrinterStatusEventMessage extends EposEventMessage {
  PrinterStatusEventMessage(this.handle, this.event);
  String handle;
  String event;
}

/// The connection to a device dropped, is reconnecting, or reconnected
/// (EpsonConnectionEvent name).
class ConnectionEventMessage extends EposEventMessage {
  ConnectionEventMessage(this.handle, this.event);
  String handle;
  String event;
}

/// A print job result that wasn't the reply to a call (e.g. a job still
/// running when its call timed out).
class PrintJobEventMessage extends EposEventMessage {
  PrintJobEventMessage(this.handle, this.result);
  String handle;
  PrintResultMessage result;
}


/// A barcode scanner read a code.
class ScanDataEventMessage extends EposEventMessage {
  ScanDataEventMessage(this.handle, this.data);
  String handle;
  String data;
}

/// A card was swiped.
class MsrDataEventMessage extends EposEventMessage {
  MsrDataEventMessage(this.handle, this.data);
  String handle;
  MsrDataMessage data;
}

/// The cash changer reported its drawer opening (SDK 2.39+; code is an
/// EpsonCashChangerCode name).
class CashChangerDrawerEventMessage extends EposEventMessage {
  CashChangerDrawerEventMessage(this.handle, this.code);
  String handle;
  String code;
}

/// A payment terminal result that arrived after the call stopped waiting for it
/// (kind: "authorize", "cashDeposit" or "checkCard").
class CatResultEventMessage extends EposEventMessage {
  CatResultEventMessage(this.handle, this.kind, this.result);
  String handle;
  String kind;
  CatResultMessage result;
}

/// Deposit progress (between beginDeposit and endDeposit).
class CashDepositEventMessage extends EposEventMessage {
  CashDepositEventMessage(this.handle, this.deposit);
  String handle;
  CashDepositMessage deposit;
}

/// Cash unit levels changed: denomination to EpsonCashUnitStatus name.
class CashStatusChangeEventMessage extends EposEventMessage {
  CashStatusChangeEventMessage(this.handle, this.code, this.status);
  String handle;
  String code;
  Map<String, String> status;
}

/// A cash changer or CAT status update (EpsonCashChangerStatusUpdate /
/// EpsonCatStatusUpdate name).
class DeviceStatusUpdateEventMessage extends EposEventMessage {
  DeviceStatusUpdateEventMessage(this.handle, this.status);
  String handle;
  String status;
}

/// A device-specific DirectIO event.
class DirectIOEventMessage extends EposEventMessage {
  DirectIOEventMessage(this.handle, this.eventNumber, this.data, this.string);
  String handle;
  int eventNumber;
  int data;
  String? string;
}

/// An LFC printer finished printing a job.
class LfcPrintCompleteEventMessage extends EposEventMessage {
  LfcPrintCompleteEventMessage(this.handle, this.jobNumber);
  String handle;
  int jobNumber;
}

// ---------------------------------------------------------------------------
// API
// ---------------------------------------------------------------------------

/// Errors are reported as PlatformException with `code` set to an
/// EpsonErrorStatus name (e.g. "ERR_CONNECT"), an EpsonCallbackCode name, or one
/// of: "UNKNOWN_HANDLE", "UNKNOWN_CONSTANT", "INVALID_COMMAND", "TIMEOUT",
/// "UNSUPPORTED".
@HostApi()
abstract class EposHostApi {
  /// The bundled Epson SDK version, or null where the SDK doesn't report it.
  String? sdkVersion();

  void setLogSettings(LogSettingsMessage settings);

  @async
  List<DiscoveredDeviceMessage> discover(DiscoveryOptionsMessage options);

  @async
  void stopDiscovery();

  /// iOS: pairs a Bluetooth printer in-app; returns its target. Pass null to
  /// show the system picker. Android: throws "UNSUPPORTED".
  @async
  String pairBluetooth(String? target);

  @async
  void unpairBluetooth(String target);

  /// Connects a receipt printer and returns a handle used by the other calls.
  /// disconnect, getAdmin and getLocation take any device's handle; getStatus,
  /// start/stopMonitor, begin/endTransaction and the force calls also take a
  /// hybrid or LFC printer's handle.
  @async
  String connectPrinter(PrinterConnectMessage options);

  @async
  void disconnect(String handle);

  /// Applies `commands` (built with EpsonPrintCommand) and prints them. Resolves when
  /// the printer reports the job's result.
  @async
  PrintResultMessage sendCommands(
    String handle,
    List<Map<String, Object?>> commands,
    int? timeoutMs,
  );

  @async
  PrinterStatusMessage getStatus(String handle);

  @async
  void startMonitor(String handle, int? intervalMs);

  @async
  void stopMonitor(String handle);

  @async
  NetworkStatusMessage getNetworkStatus(String handle, int? timeoutMs);

  @async
  PrintResultMessage requestPrintJobStatus(
    String handle,
    String printJobId,
    int? timeoutMs,
  );

  @async
  void beginTransaction(String handle);

  @async
  void endTransaction(String handle);

  @async
  void forceRecover(String handle, int? timeoutMs);

  @async
  void forceReset(String handle, int? timeoutMs);

  /// `drawer`: EpsonDrawer name; `pulse`: EpsonPulse name.
  @async
  void forcePulse(String handle, String drawer, String pulse, int? timeoutMs);

  @async
  void forceStopSound(String handle, int? timeoutMs);

  @async
  void forceCommand(String handle, Uint8List data, int? timeoutMs);

  /// JSON from the printer (serial number, product name, ...).
  @async
  String getPrinterInformation(String handle, int? timeoutMs);

  /// `type`: EpsonMaintenanceCounter name.
  @async
  int getMaintenanceCounter(String handle, String type, int? timeoutMs);

  @async
  void resetMaintenanceCounter(String handle, String type, int? timeoutMs);

  /// `types`: EpsonSettingType names. Returns setting type name to value name
  /// (EpsonPaperWidth / EpsonPrintDensity / EpsonPrintSpeed).
  @async
  Map<String, String> getPrinterSettings(
    String handle,
    List<String> types,
    int? timeoutMs,
  );

  @async
  void setPrinterSettings(
    String handle,
    Map<String, String> settings,
    int? timeoutMs,
  );

  /// The settings-Ex calls use the SDK's SecureOption variants: the printer's
  /// administrator [password] (null if none is set) and whether to verify the
  /// printer's certificate.
  @async
  String getPrinterSettingEx(String handle, String? password, bool verifyCertificate, int? timeoutMs);

  @async
  void setPrinterSettingEx(
    String handle,
    String json,
    String? password,
    bool verifyCertificate,
    int? timeoutMs,
  );

  @async
  void verifyPassword(String handle, String password, bool verifyCertificate, int? timeoutMs);

  /// Any device's administrator name.
  String? getAdmin(String handle);

  /// Any device's location.
  String? getLocation(String handle);

  // --- Other devices ---

  /// `kind`: lineDisplay, barcodeScanner, msr, cashChanger, cat,
  /// hybridPrinter or lfcPrinter. Returns a handle for the other calls.
  @async
  String connectDevice(String kind, DeviceConnectMessage options);

  /// The device's connection status (EpsonTriState name).
  String getDeviceConnection(String handle);

  /// The OPOS error code after CODE_ERR_OPOSCODE (cash changer, CAT).
  int getOposErrorCode(String handle);

  // Line display

  /// Applies `commands` (see EpsonDisplayCommand) and sends them.
  @async
  void sendDisplayCommands(String handle, List<Map<String, Object?>> commands);

  // Cash changer

  @async
  Map<String, int> readCashCount(String handle);

  /// Starts accepting cash. Progress arrives as CashDepositEventMessage.
  @async
  void beginDeposit(String handle);

  @async
  void pauseDeposit(String handle);

  @async
  void restartDeposit(String handle);

  /// `config`: EpsonDepositConfig name. Resolves with the final deposit.
  @async
  CashDepositMessage endDeposit(String handle, String config);

  @async
  void dispenseChange(String handle, int amount);

  @async
  void dispenseCash(String handle, Map<String, int> counts);

  /// `type`: EpsonCollectType name.
  @async
  void collectCash(String handle, String type);

  @async
  void openCashDrawer(String handle);

  @async
  Uint8List sendCashChangerCommand(String handle, Uint8List data);

  @async
  DirectIOReplyMessage sendCashChangerDirectIO(String handle, int command, int data, String string);

  /// `mode`: EpsonCountMode name.
  @async
  void setCashCountMode(String handle, String mode);

  @async
  void setLeftCash(String handle, int coins, int bills);

  // Payment terminal (CAT)

  /// `kind`: sales, void, refund or completion.
  @async
  CatResultMessage catAuthorize(String handle, String kind, CatAuthorizeMessage request);

  @async
  CatResultMessage catCashDeposit(String handle, String service, int amount, int sequence);

  @async
  CatDailyLogResultMessage catAccessDailyLog(
    String handle,
    String service,
    int sequence,
    String? dailyLogType,
    String? additionalSecurityInformation,
  );

  @async
  DirectIOReplyMessage catSendDirectIO(
    String handle,
    int command,
    int data,
    String string,
    String service,
    String? additionalSecurityInformation,
  );

  @async
  CatResultMessage catCheckConnection(String handle, String? additionalSecurityInformation);

  /// Reads a card without charging it (SDK 2.39+): account, balance, ...
  @async
  CatResultMessage catCheckCard(String handle, String service, int sequence, String? additionalSecurityInformation);

  @async
  CatResultMessage catClearOutput(String handle);

  @async
  CatResultMessage catScanCode(String handle);

  @async
  CatResultMessage catScanData(String handle, int command, String string);

  @async
  void catSetTrainingMode(String handle, bool enabled);

  @async
  bool catGetTrainingMode(String handle);

  @async
  void catSetTimeout(String handle, int timeoutMs);

  // Hybrid printer (receipt + slip/validation/endorsement, MICR)

  @async
  HybridResultMessage sendHybridCommands(String handle, List<Map<String, Object?>> commands, int? timeoutMs);

  @async
  HybridStatusMessage getHybridStatus(String handle);

  /// `type`: EpsonPaperType name.
  @async
  void hybridSelectPaperType(String handle, String type);

  @async
  HybridResultMessage hybridWaitInsertion(String handle, int? timeoutMs);

  /// Ends a pending hybridWaitInsertion / hybridReadMicr / hybridCleanMicr
  /// (runs even while it waits). Returns the cancel's own result.
  @async
  HybridResultMessage hybridCancelInsertion(String handle);

  @async
  HybridResultMessage hybridEjectPaper(String handle);

  /// `font`: EpsonMicrFont name.
  @async
  HybridResultMessage hybridReadMicr(String handle, String font, int? timeoutMs);

  @async
  HybridResultMessage hybridCleanMicr(String handle, int? timeoutMs);

  @async
  void hybridSetWaitTime(String handle, int waitTimeMs);

  @async
  void hybridSetMode40Cpl(String handle, bool enabled);

  // Liner-free label printer (TM-L90LFC, TM-L100)

  @async
  LfcSendResultMessage sendLfcCommands(
    String handle,
    List<Map<String, Object?>> commands,
    int jobNumber,
    int? timeoutMs,
  );

  /// Events from every connected device, tagged with their handle.
  @asyncCallback
  Stream<EposEventMessage> events();
}
