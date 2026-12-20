part of 'printer.dart';

// Devices other than receipt printers: customer displays, scanners, card
// readers, cash changers, payment terminals, hybrid and liner-free printers.
// Each is connected with its own `connect`, and calls on one device run one at
// a time, in order. Errors are [PlatformException]s, as for [EpsonPrinter].

Future<String> _connectDevice(String kind, String target,
        {String? model, String? lang, Duration? timeout, bool? bufferDuringReconnect}) =>
    EpsonEpos._host.connectDevice(
      kind,
      DeviceConnectMessage(
        target: target,
        timeoutMs: timeout?.inMilliseconds,
        model: model,
        lang: lang,
        bufferDuringReconnect: bufferDuringReconnect,
      ),
    );

/// What every connected device can do.
///
/// Each device class has a static `connect(target, ...)`. Its `timeout` bounds
/// connecting (the SDK default is 15 s), and `bufferDuringReconnect` says
/// whether data sent while the SDK is reconnecting is sent once it reconnects
/// (null: the SDK default, yes). Call [disconnect] when done.
abstract class EpsonConnectedDevice {
  EpsonConnectedDevice._(this.handle, this.target);

  /// Identifies this connection to the platform side.
  final String handle;

  /// The target this device was connected with (see [EpsonDevice.target]).
  final String target;

  EposHostApi get _api => EpsonEpos._host;

  /// Everything the device reports. Each device's docs list its events.
  Stream<EpsonDeviceEvent> get events => _eventsFor(handle);

  /// True while connected, false once the connection dropped; null if the SDK can't tell.
  Future<bool?> isConnected() async => _bool(await _api.getDeviceConnection(handle));

  /// The administrator set on the device ("" if none set; null from LFC printers,
  /// which don't report it).
  Future<String?> admin() => _api.getAdmin(handle);

  /// The location set on the device ("" if none set; null from LFC printers).
  Future<String?> location() => _api.getLocation(handle);

  /// Closes the connection. The object can't be used afterwards. A call still
  /// waiting for the device ends with a `DISCONNECTED` error.
  Future<void> disconnect() => _api.disconnect(handle);

  @override
  String toString() => '$runtimeType($target)';
}

/// Monitoring, transactions and immediate commands, shared by hybrid and LFC
/// printers. LFC printers support only [startMonitor] (without `interval`) and
/// [stopMonitor]; the rest throw an UNSUPPORTED [PlatformException] for them.
mixin EpsonPrinterControls on EpsonConnectedDevice {
  /// Reports status changes as [EpsonStatusChanged] events. [interval] only paces
  /// power-off detection (other events arrive within a second); 1-60 seconds.
  Future<void> startMonitor({Duration? interval}) => _api.startMonitor(handle, interval?.inMilliseconds);

  /// Stops the monitoring started by [startMonitor].
  Future<void> stopMonitor() => _api.stopMonitor(handle);

  /// Groups several print calls so another device can't print in between.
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

  /// Recovers the printer from a recoverable error at once, discarding the
  /// data in its buffer.
  Future<void> forceRecover({Duration? timeout}) => _api.forceRecover(handle, timeout?.inMilliseconds);

  /// Resets the printer at once, as if it were switched off and on.
  Future<void> forceReset({Duration? timeout}) => _api.forceReset(handle, timeout?.inMilliseconds);

  /// Opens a cash drawer at once, even while the printer is busy or in error.
  Future<void> forcePulse({
    EpsonDrawer drawer = EpsonDrawer.drawer2pin,
    EpsonPulse pulse = EpsonPulse.pulse100,
    Duration? timeout,
  }) =>
      _api.forcePulse(handle, drawer.sdkName, pulse.sdkName, timeout?.inMilliseconds);

  /// Sends raw ESC/POS [data] to the printer at once.
  Future<void> forceCommand(Uint8List data, {Duration? timeout}) =>
      _api.forceCommand(handle, data, timeout?.inMilliseconds);
}

// ---------------------------------------------------------------------------
// Line display (customer display)
// ---------------------------------------------------------------------------

/// A customer display (DM-D30, DM-D70, DM-D110, DM-D210). Build what to show
/// with [EpsonDisplayCommand] and send it with [show].
class EpsonLineDisplay extends EpsonConnectedDevice {
  EpsonLineDisplay._(super.handle, super.target, this.model) : super._();

  /// The display model this display was connected as.
  final EpsonDisplayModel model;

  /// Connects to the customer display at [target]; [model] must match it.
  static Future<EpsonLineDisplay> connect(String target,
      {required EpsonDisplayModel model, Duration? timeout, bool? bufferDuringReconnect}) async {
    final handle = await _connectDevice('lineDisplay', target,
        model: model.sdkName, timeout: timeout, bufferDuringReconnect: bufferDuringReconnect);
    return EpsonLineDisplay._(handle, target, model);
  }

  /// Sends [commands] (built with [EpsonDisplayCommand]) and waits until the display has them.
  /// An [EpsonDisplayCommand.registerDownloadImage] must be sent on its own.
  Future<void> show(List<Map<String, dynamic>> commands) {
    if (commands.length > 1 && commands.any((c) => c['id'] == 'registerDownloadImage')) {
      throw ArgumentError.value(commands, 'commands', 'registerDownloadImage must be the only command in a show() call');
    }
    return _api.sendDisplayCommands(handle, commands);
  }
}

/// Builds line display commands for [EpsonLineDisplay.show]. Each method returns
/// one command; pass them in order as a list. Arguments left null use the default.
///
/// Positions and sizes are in characters (columns and rows, from 1) unless a
/// method says dots. Text goes to the current window (see [createWindow]) or
/// text area.
///
/// ```dart
/// const d = EpsonDisplayCommand();
/// await display.show([
///   d.initialize(),
///   d.text('Total', x: 1, y: 1),
///   d.text('\$12.50', x: 14, y: 2),
/// ]);
/// ```
class EpsonDisplayCommand {
  /// The builder; it holds no state, so one instance serves every call.
  const EpsonDisplayCommand();

  /// Resets the display: clears it, and removes windows and settings.
  Map<String, dynamic> initialize() => {'id': 'initialize'};

  /// Creates window [number] (1-4) at column [x], row [y], [width] columns by
  /// [height] rows, and makes it current. [scroll] is how text that doesn't
  /// fit scrolls.
  Map<String, dynamic> createWindow(int number, int x, int y, int width, int height, {EpsonDisplayScroll? scroll}) =>
      {'id': 'createWindow', 'number': number, 'x': x, 'y': y, 'width': width, 'height': height, 'scrollMode': scroll?.sdkName};

  /// Removes window [number].
  Map<String, dynamic> destroyWindow(int number) => {'id': 'destroyWindow', 'number': number};

  /// Makes window [number] the one text goes to.
  Map<String, dynamic> setCurrentWindow(int number) => {'id': 'setCurrentWindow', 'number': number};

  /// Clears the current window.
  Map<String, dynamic> clearCurrentWindow() => {'id': 'clearCurrentWindow'};

  /// Moves the cursor to column [x], row [y] of the current window.
  Map<String, dynamic> setCursorPosition(int x, int y) => {'id': 'setCursorPosition', 'x': x, 'y': y};

  /// Moves the cursor to [position] (top left, bottom left, ...).
  Map<String, dynamic> moveCursor(EpsonCursorMove position) => {'id': 'moveCursorPosition', 'position': position.sdkName};

  /// Shows the cursor as [type] (or hides it).
  Map<String, dynamic> setCursorType(EpsonCursorType type) => {'id': 'setCursorType', 'type': type.sdkName};

  /// Text at the cursor, or at [x], [y]. A color ([r], [g], [b], 0-255) needs a
  /// position and a display that supports it (DM-D70/D110/D210).
  Map<String, dynamic> text(String data, {int? x, int? y, EpsonDisplayLang? lang, int? r, int? g, int? b}) =>
      {'id': 'text', 'data': data, 'x': x, 'y': y, 'lang': lang?.sdkName, 'r': r, 'g': g, 'b': b};

  /// Reverse-video text. [lang] may only be english or japanese here.
  Map<String, dynamic> reverseText(String data, {int? x, int? y, EpsonDisplayLang? lang}) =>
      {'id': 'reverseText', 'data': data, 'x': x, 'y': y, 'lang': lang?.sdkName};

  /// Scrolling text. [unitWait] and [repeatWait] are in milliseconds (1-2000; Epson
  /// recommends at least 600 on a DM-D30 and 100 on a DM-D70); [repeatCount] is
  /// 1-127, or 0 to repeat forever. [lang] may only be english or japanese here.
  Map<String, dynamic> marqueeText(String data,
          {EpsonMarqueeFormat? format,
          required int unitWait,
          required int repeatWait,
          int repeatCount = 0,
          EpsonDisplayLang? lang}) =>
      {
        'id': 'marqueeText',
        'data': data,
        'format': format?.sdkName,
        'unitWait': unitWait,
        'repeatWait': repeatWait,
        'repeatCount': repeatCount,
        'lang': lang?.sdkName,
      };

  /// Blinks the screen every [interval] milliseconds; 0 stops.
  Map<String, dynamic> setBlink(int interval) => {'id': 'setBlink', 'interval': interval};

  /// Sets the display's brightness.
  Map<String, dynamic> setBrightness(EpsonBrightness brightness) => {'id': 'setBrightness', 'brightness': brightness.sdkName};

  /// Shows the display's clock until other content is shown.
  Map<String, dynamic> showClock() => {'id': 'showClock'};

  /// Sends raw display control [bytes].
  Map<String, dynamic> command(Uint8List bytes) => {'id': 'command', 'value': bytes};

  /// DM-D70/D110/D210 only: switches to the screen layout [mode].
  Map<String, dynamic> createScreen(EpsonScreenMode mode) => {'id': 'createScreen', 'mode': mode.sdkName};

  /// DM-D70/D110/D210 only: like [createScreen], with [column] columns and
  /// [row] rows of text.
  Map<String, dynamic> createScreenCustom(EpsonScreenMode mode, int column, int row) =>
      {'id': 'createScreenCustom', 'mode': mode.sdkName, 'column': column, 'row': row};

  /// The background color of [rows] (or of one row, 1-based, with [row]).
  Map<String, dynamic> backgroundColor(int r, int g, int b, {EpsonDisplayRows rows = EpsonDisplayRows.allRows, int? row}) =>
      {'id': 'backgroundColor', 'row': row ?? rows.sdkName, 'r': r, 'g': g, 'b': b};

  /// DM-D70/D110/D210 only: shows the images stored in the display one after
  /// another, each for [interval] milliseconds.
  Map<String, dynamic> startSlideShow(int interval) => {'id': 'startSlideShow', 'interval': interval};

  /// Stops the slide show started by [startSlideShow].
  Map<String, dynamic> stopSlideShow() => {'id': 'stopSlideShow'};

  /// A QR code or other symbol. [width] and [height] are the module size in dots
  /// (1-255; QR codes use 3-16 and ignore [height]).
  Map<String, dynamic> symbol(String data, EpsonDisplaySymbol type,
          {EpsonDisplaySymbolLevel? level, int width = 3, int? height, int dotX = 0, int dotY = 0, bool quietZone = false}) =>
      {
        'id': 'symbol',
        'data': data,
        'type': type.sdkName,
        'level': level?.sdkName,
        'width': width,
        'height': height ?? width,
        'dotX': dotX,
        'dotY': dotY,
        'quietZone': quietZone,
      };

  /// Shows an image registered with [registerDownloadImage]. [width] and [height]
  /// (0-1440) both 0 show it at its own size.
  Map<String, dynamic> downloadImage(int key1, int key2, {int dotX = 0, int dotY = 0, int width = 0, int height = 0}) =>
      {'id': 'downloadImage', 'key1': key1, 'key2': key2, 'dotX': dotX, 'dotY': dotY, 'width': width, 'height': height};

  /// Stores an image in the display. Send it on its own (one per [EpsonLineDisplay.show]
  /// call); registering can take up to about 5 minutes for a large image.
  Map<String, dynamic> registerDownloadImage(Uint8List data, int key1, int key2) =>
      {'id': 'registerDownloadImage', 'value': data, 'key1': key1, 'key2': key2};

  /// Shows an image stored in the display's NV memory; [width] and [height] as in [downloadImage].
  Map<String, dynamic> nvImage(int key1, int key2, {int dotX = 0, int dotY = 0, int width = 0, int height = 0}) =>
      {'id': 'nvImage', 'key1': key1, 'key2': key2, 'dotX': dotX, 'dotY': dotY, 'width': width, 'height': height};

  /// Removes the images shown on the screen.
  Map<String, dynamic> clearImage() => {'id': 'clearImage'};

  /// Removes the codes shown with [symbol].
  Map<String, dynamic> clearSymbol() => {'id': 'clearSymbol'};

  /// DM-D70/D110/D210 only: creates text area [number] at [x], [y] dots,
  /// [width] x [height] dots, and makes it current. [scroll] is how text that
  /// doesn't fit scrolls.
  Map<String, dynamic> createTextArea(int number, int x, int y, int width, int height, {EpsonDisplayScroll? scroll}) =>
      {'id': 'createTextArea', 'number': number, 'x': x, 'y': y, 'width': width, 'height': height, 'scrollMode': scroll?.sdkName};

  /// Removes text area [number].
  Map<String, dynamic> destroyTextArea(int number) => {'id': 'destroyTextArea', 'number': number};

  /// Makes text area [number] the one text goes to.
  Map<String, dynamic> setCurrentTextArea(int number) => {'id': 'setCurrentTextArea', 'number': number};

  /// Clears the current text area.
  Map<String, dynamic> clearCurrentTextArea() => {'id': 'clearCurrentTextArea'};
}

// ---------------------------------------------------------------------------
// Barcode scanner and magnetic stripe reader
// ---------------------------------------------------------------------------

/// A barcode scanner. Each scan arrives as an [EpsonScanned] event; [scans] has just the data.
class EpsonBarcodeScanner extends EpsonConnectedDevice {
  EpsonBarcodeScanner._(super.handle, super.target) : super._();

  /// Connects to the barcode scanner at [target].
  static Future<EpsonBarcodeScanner> connect(String target, {Duration? timeout, bool? bufferDuringReconnect}) async =>
      EpsonBarcodeScanner._(
          await _connectDevice('barcodeScanner', target, timeout: timeout, bufferDuringReconnect: bufferDuringReconnect), target);

  /// The data of each scan.
  Stream<String> get scans => events.where((e) => e is EpsonScanned).map((e) => (e as EpsonScanned).data);
}

/// A magnetic stripe card reader. Each swipe arrives as an [EpsonCardSwiped] event.
class EpsonMsr extends EpsonConnectedDevice {
  EpsonMsr._(super.handle, super.target) : super._();

  /// Connects to the card reader at [target].
  static Future<EpsonMsr> connect(String target, {Duration? timeout, bool? bufferDuringReconnect}) async =>
      EpsonMsr._(
          await _connectDevice('msr', target, timeout: timeout, bufferDuringReconnect: bufferDuringReconnect), target);

  /// The data of each swipe.
  Stream<EpsonMsrData> get swipes => events.where((e) => e is EpsonCardSwiped).map((e) => (e as EpsonCardSwiped).data);
}

/// One card swipe. Fields the card or reader doesn't provide are null.
@immutable
class EpsonMsrData {
  EpsonMsrData._(MsrDataMessage m)
      : track1 = m.track1,
        track2 = m.track2,
        track4 = m.track4,
        accountNumber = m.accountNumber,
        expirationData = m.expirationData,
        surname = m.surname,
        firstName = m.firstName,
        middleInitial = m.middleInitial,
        title = m.title,
        serviceCode = m.serviceCode,
        track1DiscretionaryData = m.track1Dd,
        track2DiscretionaryData = m.track2Dd;

  /// The raw data of track 1.
  final String? track1;

  /// The raw data of track 2.
  final String? track2;

  /// The raw data of track 4 (JIS II cards).
  final String? track4;

  /// The card's account number.
  final String? accountNumber;

  /// The card's expiry date, as recorded on the card (YYMM).
  final String? expirationData;

  /// The card holder's surname.
  final String? surname;

  /// The card holder's first name.
  final String? firstName;

  /// The card holder's middle initial.
  final String? middleInitial;

  /// The card holder's title.
  final String? title;

  /// The card's service code.
  final String? serviceCode;

  /// The issuer's own data on track 1.
  final String? track1DiscretionaryData;

  /// The issuer's own data on track 2.
  final String? track2DiscretionaryData;
}

// ---------------------------------------------------------------------------
// Cash changer
// ---------------------------------------------------------------------------

/// A cash changer. Cash counts map a denomination key (as the device reports
/// it, e.g. "jpy1", "jpy1000") to a count.
///
/// Events: [EpsonCashDepositChanged] while depositing, [EpsonCashStatusChanged],
/// [EpsonDeviceStatusUpdated] (an [EpsonCashChangerStatusUpdate] name),
/// [EpsonCashDrawerOpened], [EpsonDirectIOEvent] and [EpsonConnectionChanged].
class EpsonCashChanger extends EpsonConnectedDevice {
  EpsonCashChanger._(super.handle, super.target) : super._();

  /// Connects to the cash changer at [target].
  static Future<EpsonCashChanger> connect(String target, {Duration? timeout, bool? bufferDuringReconnect}) async =>
      EpsonCashChanger._(
          await _connectDevice('cashChanger', target, timeout: timeout, bufferDuringReconnect: bufferDuringReconnect), target);

  /// How many of each denomination the cash changer holds.
  Future<Map<String, int>> readCashCount() => _api.readCashCount(handle);

  /// Starts counting inserted cash; progress arrives as [EpsonCashDepositChanged] events.
  Future<void> beginDeposit() => _api.beginDeposit(handle);

  /// Pauses counting inserted cash.
  Future<void> pauseDeposit() => _api.pauseDeposit(handle);

  /// Resumes counting after [pauseDeposit].
  Future<void> restartDeposit() => _api.restartDeposit(handle);

  /// Ends the deposit: keep the cash and pay [EpsonDepositConfig.change],
  /// keep it all ([EpsonDepositConfig.nochange]) or return it ([EpsonDepositConfig.repay]).
  Future<EpsonCashDeposit> endDeposit(EpsonDepositConfig config) async =>
      EpsonCashDeposit._(await _api.endDeposit(handle, config.sdkName));

  /// Pays out [amount] (in the currency's smallest unit), choosing the
  /// denominations itself.
  Future<void> dispenseChange(int amount) => _api.dispenseChange(handle, amount);

  /// Pays out exactly [counts]: denomination key to the number to pay.
  Future<void> dispenseCash(Map<String, int> counts) => _api.dispenseCash(handle, counts);

  /// Moves cash to the collection box: [type] says all of it or part (see
  /// [setLeftCash]).
  Future<void> collectCash(EpsonCollectType type) => _api.collectCash(handle, type.sdkName);

  /// Opens the cash changer's drawer; an [EpsonCashDrawerOpened] event follows.
  Future<void> openDrawer() => _api.openCashDrawer(handle);

  /// Sends raw bytes and returns the device's reply.
  Future<Uint8List> sendCommand(Uint8List data) => _api.sendCashChangerCommand(handle, data);

  /// Sends a vendor-specific DirectIO [command] with its [data] and [string]
  /// (see the device's manual) and returns the reply.
  Future<EpsonDirectIOReply> sendDirectIO(int command, int data, String string) async =>
      EpsonDirectIOReply._(await _api.sendCashChangerDirectIO(handle, command, data, string));

  /// How the cash changer counts cash.
  Future<void> setCountMode(EpsonCountMode mode) => _api.setCashCountMode(handle, mode.sdkName);

  /// How much cash to leave in the device when collecting.
  Future<void> setLeftCash({required int coins, required int bills}) => _api.setLeftCash(handle, coins, bills);

  /// The OPOS error code after a CODE_ERR_OPOSCODE error.
  Future<int> oposError() => _api.getOposErrorCode(handle);
}

/// A deposit's progress or result.
@immutable
class EpsonCashDeposit {
  EpsonCashDeposit._(CashDepositMessage m)
      : codeName = m.code,
        code = EpsonCashChangerCode.fromSdkName(m.code),
        statusName = m.status,
        status = EpsonDepositStatus.fromSdkName(m.status),
        amount = m.amount,
        counts = Map.unmodifiable(m.counts);

  /// The SDK result code, e.g. "CODE_SUCCESS".
  final String codeName;

  /// [codeName] as an enum; null for a code this plugin version doesn't know.
  final EpsonCashChangerCode? code;

  /// The SDK deposit status, e.g. "STATUS_BUSY".
  final String statusName;

  /// [statusName] as an enum; null for a status this plugin version doesn't know.
  final EpsonDepositStatus? status;

  /// The amount deposited so far.
  final int amount;

  /// Denomination key to the number deposited.
  final Map<String, int> counts;

  @override
  String toString() => 'EpsonCashDeposit($statusName, $amount)';
}

/// A device's reply to a DirectIO command.
@immutable
class EpsonDirectIOReply {
  EpsonDirectIOReply._(DirectIOReplyMessage m)
      : codeName = m.code,
        command = m.command,
        data = m.data,
        string = m.string,
        sequence = m.sequence,
        serviceName = m.service,
        result = m.result == null ? null : EpsonCatResult._(m.result!);

  /// A cash changer or CAT callback code name, e.g. "CODE_SUCCESS".
  final String codeName;

  /// The command this replies to.
  final int command;

  /// The numeric data of the reply.
  final int data;

  /// The text data of the reply.
  final String? string;

  /// CAT only: the transaction sequence number.
  final int? sequence;

  /// CAT only: the payment service.
  final String? serviceName;

  /// CAT only: the transaction result.
  final EpsonCatResult? result;
}

// ---------------------------------------------------------------------------
// Payment terminal (CAT)
// ---------------------------------------------------------------------------

/// A payment terminal (CAT). Calls wait for the terminal, which may wait for
/// the customer: by default with no time limit (until the terminal answers,
/// [clearOutput] or [disconnect]); after [setTimeout], about that long. A result
/// that arrives after its call ended comes as an [EpsonCatLateResult] event.
///
/// A declined or failed transaction isn't an exception: check [EpsonCatResult.success].
/// Events: [EpsonDeviceStatusUpdated] (an [EpsonCatStatusUpdate] name),
/// [EpsonCatLateResult] (a result that arrived after its call ended),
/// [EpsonDirectIOEvent] and [EpsonConnectionChanged].
class EpsonCat extends EpsonConnectedDevice {
  EpsonCat._(super.handle, super.target) : super._();

  /// Connects to the payment terminal at [target].
  static Future<EpsonCat> connect(String target, {Duration? timeout, bool? bufferDuringReconnect}) async =>
      EpsonCat._(
          await _connectDevice('cat', target, timeout: timeout, bufferDuringReconnect: bufferDuringReconnect), target);

  Future<EpsonCatResult> _authorize(String kind, EpsonCatService service, int totalAmount, int sequence,
          int? amount, int? tax, String? additionalSecurityInformation) async =>
      EpsonCatResult._(await _api.catAuthorize(
        handle,
        kind,
        CatAuthorizeMessage(
          service: service.sdkName,
          totalAmount: totalAmount,
          amount: amount,
          tax: tax,
          sequence: sequence,
          additionalSecurityInformation: additionalSecurityInformation,
        ),
      ));

  /// Charges [totalAmount] (tax included) to the customer's card or e-money
  /// [service]. [amount] and [tax] split the total; leaving [amount] null
  /// makes it [totalAmount] minus [tax]. [sequence] is the app's own
  /// transaction number, echoed in the result.
  Future<EpsonCatResult> authorizeSales(EpsonCatService service,
          {required int totalAmount, required int sequence, int? amount, int? tax, String? additionalSecurityInformation}) =>
      _authorize('sales', service, totalAmount, sequence, amount, tax, additionalSecurityInformation);

  /// Cancels an earlier sale; arguments as in [authorizeSales].
  Future<EpsonCatResult> authorizeVoid(EpsonCatService service,
          {required int totalAmount, required int sequence, int? amount, int? tax, String? additionalSecurityInformation}) =>
      _authorize('void', service, totalAmount, sequence, amount, tax, additionalSecurityInformation);

  /// Refunds an earlier sale; arguments as in [authorizeSales].
  Future<EpsonCatResult> authorizeRefund(EpsonCatService service,
          {required int totalAmount, required int sequence, int? amount, int? tax, String? additionalSecurityInformation}) =>
      _authorize('refund', service, totalAmount, sequence, amount, tax, additionalSecurityInformation);

  /// Completes a pre-authorised sale; arguments as in [authorizeSales].
  Future<EpsonCatResult> authorizeCompletion(EpsonCatService service,
          {required int totalAmount, required int sequence, int? amount, int? tax, String? additionalSecurityInformation}) =>
      _authorize('completion', service, totalAmount, sequence, amount, tax, additionalSecurityInformation);

  /// Charges [amount] onto the customer's e-money [service] (a top-up).
  Future<EpsonCatResult> cashDeposit(EpsonCatService service, {required int amount, required int sequence}) async =>
      EpsonCatResult._(await _api.catCashDeposit(handle, service.sdkName, amount, sequence));

  /// The terminal's daily totals for [service]. [dailyLogType] selects the
  /// report, as the terminal defines it.
  Future<EpsonCatDailyLogResult> accessDailyLog(EpsonCatService service,
          {required int sequence, String? dailyLogType, String? additionalSecurityInformation}) async =>
      EpsonCatDailyLogResult._(await _api.catAccessDailyLog(
          handle, service.sdkName, sequence, dailyLogType, additionalSecurityInformation));

  /// Sends a vendor-specific DirectIO [command] with its [data] and [string]
  /// (see the terminal's manual) and returns the reply.
  Future<EpsonDirectIOReply> sendDirectIO(int command, int data, String string,
          {EpsonCatService service = EpsonCatService.common, String? additionalSecurityInformation}) async =>
      EpsonDirectIOReply._(await _api.catSendDirectIO(
          handle, command, data, string, service.sdkName, additionalSecurityInformation));

  /// Checks that the terminal can reach its card centre.
  Future<EpsonCatResult> checkConnection({String? additionalSecurityInformation}) async =>
      EpsonCatResult._(await _api.catCheckConnection(handle, additionalSecurityInformation));

  /// Reads a card without charging it: account number, balance, ...
  Future<EpsonCatResult> checkCard(EpsonCatService service, {required int sequence, String? additionalSecurityInformation}) async =>
      EpsonCatResult._(await _api.catCheckCard(handle, service.sdkName, sequence, additionalSecurityInformation));

  /// Aborts the running operation (it doesn't wait for it to finish).
  Future<EpsonCatResult> clearOutput() async => EpsonCatResult._(await _api.catClearOutput(handle));

  /// Has the terminal read a code (for example a QR code payment) and returns it.
  Future<EpsonCatResult> scanCode() async => EpsonCatResult._(await _api.catScanCode(handle));

  /// Sends scanned [string] data to the terminal with a vendor-specific
  /// [command].
  Future<EpsonCatResult> scanData(int command, String string) async =>
      EpsonCatResult._(await _api.catScanData(handle, command, string));

  /// Turns training mode on or off: transactions are simulated, not charged.
  Future<void> setTrainingMode(bool enabled) => _api.catSetTrainingMode(handle, enabled);

  /// Whether training mode is on.
  Future<bool> trainingMode() => _api.catGetTrainingMode(handle);

  /// How long the terminal waits (for the customer, the card center, ...);
  /// [Duration.zero] waits with no limit (the default).
  Future<void> setTimeout(Duration timeout) => _api.catSetTimeout(handle, timeout.inMilliseconds);

  /// The OPOS error code after a CODE_ERR_OPOSCODE error.
  Future<int> oposError() => _api.getOposErrorCode(handle);
}

/// A payment terminal's answer. Fields an operation doesn't report are null.
@immutable
class EpsonCatResult {
  EpsonCatResult._(CatResultMessage m)
      : success = m.success,
        codeName = m.code,
        code = EpsonCatCode.fromSdkName(m.code),
        oposErrorCode = m.oposErrorCode,
        sequence = m.sequence,
        service = EpsonCatService.fromSdkName(m.service),
        accountNumber = m.accountNumber,
        settledAmount = m.settledAmount,
        slipNumber = m.slipNumber,
        kid = m.kid,
        approvalCode = m.approvalCode,
        transactionNumber = m.transactionNumber,
        paymentCondition = EpsonPaymentCondition.fromSdkName(m.paymentCondition),
        voidSlipNumber = m.voidSlipNumber,
        transactionType = m.transactionType,
        additionalSecurityInformation = m.additionalSecurityInformation,
        balance = m.balance,
        abortCode = m.abortCode;

  /// Whether the operation succeeded (a declined payment is not a success).
  final bool success;

  /// The SDK result code, e.g. "CODE_SUCCESS".
  final String codeName;

  /// [codeName] as an enum; null for a code this plugin version doesn't know.
  final EpsonCatCode? code;

  /// The OPOS error code, when [codeName] is CODE_ERR_OPOSCODE.
  final int? oposErrorCode;

  /// The app's transaction number, as passed to the call.
  final int? sequence;

  /// The payment service used.
  final EpsonCatService? service;

  /// The card's account number (usually partly masked).
  final String? accountNumber;

  /// The amount settled.
  final int? settledAmount;

  /// The terminal's slip number for the transaction.
  final String? slipNumber;

  /// The card company's code (KID).
  final String? kid;

  /// The card centre's approval code.
  final String? approvalCode;

  /// The transaction number.
  final String? transactionNumber;

  /// How the customer pays (lump sum, instalments, ...).
  final EpsonPaymentCondition? paymentCondition;

  /// The slip number of the transaction a void cancelled.
  final String? voidSlipNumber;

  /// The kind of transaction, as the terminal reports it.
  final String? transactionType;

  /// Extra security data, as the terminal and card centre define it.
  final String? additionalSecurityInformation;

  /// The remaining e-money balance.
  final int? balance;

  /// Why the terminal aborted the operation, as its code.
  final int? abortCode;

  @override
  String toString() => 'EpsonCatResult($codeName)';
}

/// The daily totals of one card company, from [EpsonCat.accessDailyLog].
@immutable
class EpsonCatDailyLog {
  EpsonCatDailyLog._(CatDailyLogMessage m)
      : kid = m.kid,
        salesCount = m.salesCount,
        salesAmount = m.salesAmount,
        voidCount = m.voidCount,
        voidAmount = m.voidAmount;

  /// The card company's code (KID).
  final String? kid;

  /// The number of sales.
  final int salesCount;

  /// The total of the sales.
  final int salesAmount;

  /// The number of voided sales.
  final int voidCount;

  /// The total of the voided sales.
  final int voidAmount;
}

/// The answer to [EpsonCat.accessDailyLog].
@immutable
class EpsonCatDailyLogResult {
  EpsonCatDailyLogResult._(CatDailyLogResultMessage m)
      : result = EpsonCatResult._(m.result),
        logs = List.unmodifiable(m.logs.map(EpsonCatDailyLog._));

  /// Whether reading the log succeeded, and the terminal's details.
  final EpsonCatResult result;

  /// The totals, one per card company.
  final List<EpsonCatDailyLog> logs;
}

// ---------------------------------------------------------------------------
// Hybrid printer
// ---------------------------------------------------------------------------

/// A hybrid printer (TM-H6000): receipts, slips, validation and endorsement
/// printing, and MICR (cheque) reading. Select the paper with
/// [selectPaperType] before [print]. Ruled lines and layouts aren't supported.
///
/// Events: [EpsonStatusChanged] (an [EpsonHybridEvent] name, while monitoring)
/// and [EpsonConnectionChanged].
class EpsonHybridPrinter extends EpsonConnectedDevice with EpsonPrinterControls {
  EpsonHybridPrinter._(super.handle, super.target) : super._();

  /// Connects to the hybrid printer at [target], with the character set of
  /// [lang].
  static Future<EpsonHybridPrinter> connect(String target,
          {EpsonPrinterLang lang = EpsonPrinterLang.ank, Duration? timeout, bool? bufferDuringReconnect}) async =>
      EpsonHybridPrinter._(
          await _connectDevice('hybridPrinter', target,
              lang: lang.sdkName, timeout: timeout, bufferDuringReconnect: bufferDuringReconnect),
          target);

  static EpsonHybridResult _check(HybridResultMessage m) {
    final result = EpsonHybridResult._(m);
    if (!result.success) {
      throw PlatformException(code: result.codeName, message: result.message, details: result);
    }
    return result;
  }

  /// Prints [commands] (built with [EpsonPrintCommand]). Throws a
  /// [PlatformException] whose `details` is the [EpsonHybridResult] on failure.
  Future<EpsonHybridResult> print(List<Map<String, dynamic>> commands, {Duration? timeout}) async =>
      _check(await _api.sendHybridCommands(handle, commands, timeout?.inMilliseconds));

  /// The printer's current status.
  Future<EpsonHybridStatus> status() async => EpsonHybridStatus._(await _api.getHybridStatus(handle));

  /// Selects the paper the next [print] goes to (receipt, slip, validation,
  /// endorsement).
  Future<void> selectPaperType(EpsonPaperType type) => _api.hybridSelectPaperType(handle, type.sdkName);

  /// Waits for a slip or cheque to be inserted. [cancelInsertion] ends the wait:
  /// it then throws with code CODE_CANCELED.
  Future<EpsonHybridResult> waitInsertion({Duration? timeout}) async =>
      _check(await _api.hybridWaitInsertion(handle, timeout?.inMilliseconds));

  /// Ends a pending [waitInsertion], [readMicr] or [cleanMicrReader]. Throws if the
  /// printer couldn't cancel (CODE_ERR_CANCEL_FAILED).
  Future<EpsonHybridResult> cancelInsertion() async => _check(await _api.hybridCancelInsertion(handle));

  /// Ejects the inserted slip or cheque.
  Future<EpsonHybridResult> ejectPaper() async => _check(await _api.hybridEjectPaper(handle));

  /// Reads a cheque's MICR line; the text is in [EpsonHybridResult.micrData].
  Future<EpsonHybridResult> readMicr(EpsonMicrFont font, {Duration? timeout}) async =>
      _check(await _api.hybridReadMicr(handle, font.sdkName, timeout?.inMilliseconds));

  /// Cleans the MICR reader with an inserted cleaning sheet.
  Future<EpsonHybridResult> cleanMicrReader({Duration? timeout}) async =>
      _check(await _api.hybridCleanMicr(handle, timeout?.inMilliseconds));

  /// How long the printer waits after a slip is inserted before taking it.
  Future<void> setWaitTime(Duration wait) => _api.hybridSetWaitTime(handle, wait.inMilliseconds);

  /// Prints slips at 40 characters per line.
  Future<void> setMode40Cpl(bool enabled) => _api.hybridSetMode40Cpl(handle, enabled);
}

/// A hybrid printer's status. A value the printer doesn't report is null; the
/// fields shared with [EpsonPrinterStatus] mean the same.
@immutable
class EpsonHybridStatus {
  EpsonHybridStatus._(HybridStatusMessage m)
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
        insertionWaiting = EpsonInsertionWaiting.fromSdkName(m.insertionWaiting),
        removalWaiting = EpsonRemovalWaiting.fromSdkName(m.removalWaiting),
        slipPaper = EpsonSlipPaper.fromSdkName(m.slipPaper);

  /// Whether the printer answers.
  final bool? connected;

  /// Whether the printer is online.
  final bool? online;

  /// Whether the cover is open.
  final bool? coverOpen;

  /// Roll paper status.
  final EpsonPaperStatus? paper;

  /// The paper is being fed with the feed button.
  final bool? paperFeed;

  /// Whether the feed button is pressed.
  final EpsonPanelSwitch? panelSwitch;

  /// Whether the printer is waiting to come back online.
  final bool? waitingOnline;

  /// The drawer kick connector's signal.
  final EpsonDrawerStatus? drawer;

  /// The error state: [EpsonPrinterError.noErr] when there is none.
  final EpsonPrinterError? error;

  /// Which recoverable error the printer is waiting out.
  final EpsonAutoRecoverError? autoRecoverError;

  /// Whether the printer waits for a slip or cheque to be inserted.
  final EpsonInsertionWaiting? insertionWaiting;

  /// Whether the printer waits for paper to be removed.
  final EpsonRemovalWaiting? removalWaiting;

  /// Slip paper status.
  final EpsonSlipPaper? slipPaper;
}

/// A hybrid printer's answer to an operation.
@immutable
class EpsonHybridResult {
  EpsonHybridResult._(HybridResultMessage m)
      : success = m.success,
        method = EpsonHybridMethod.fromSdkName(m.method),
        codeName = m.code,
        code = EpsonCallbackCode.fromSdkName(m.code),
        message = m.message,
        micrData = m.micrData,
        status = m.status == null ? null : EpsonHybridStatus._(m.status!);

  /// Whether the operation succeeded.
  final bool success;

  /// The call this answers.
  final EpsonHybridMethod? method;

  /// The SDK callback code, e.g. "CODE_SUCCESS".
  final String codeName;

  /// [codeName] as an enum; null for a code this plugin version doesn't know.
  final EpsonCallbackCode? code;

  /// What went wrong, for people.
  final String? message;

  /// The MICR line, after [EpsonHybridPrinter.readMicr].
  final String? micrData;

  /// The printer status when the operation finished.
  final EpsonHybridStatus? status;

  @override
  String toString() => 'EpsonHybridResult(${method?.sdkName}, $codeName)';
}

// ---------------------------------------------------------------------------
// Liner-free label printer
// ---------------------------------------------------------------------------

/// A liner-free label printer (TM-L90LFC, TM-L100). Each label is a job with a
/// number; [print] returns when the printer accepted it, and an
/// [EpsonLabelPrinted] event follows when it is printed. Ruled lines and layouts
/// aren't supported.
///
/// Events: [EpsonLabelPrinted] and [EpsonStatusChanged] (an [EpsonLfcEvent] name,
/// while monitoring). The SDK reports no connection events for LFC printers.
class EpsonLfcPrinter extends EpsonConnectedDevice with EpsonPrinterControls {
  EpsonLfcPrinter._(super.handle, super.target) : super._();

  /// Connects to the label printer at [target]; [series] must match it.
  static Future<EpsonLfcPrinter> connect(String target,
          {required EpsonLfcSeries series, EpsonPrinterLang lang = EpsonPrinterLang.ank, Duration? timeout}) async =>
      EpsonLfcPrinter._(
          await _connectDevice('lfcPrinter', target, model: series.sdkName, lang: lang.sdkName, timeout: timeout),
          target);

  /// Sends [commands] (built with [EpsonPrintCommand]) as job [jobNumber].
  /// Throws a [PlatformException] whose `details` is the [EpsonLfcSendResult] on failure.
  Future<EpsonLfcSendResult> print(List<Map<String, dynamic>> commands, {required int jobNumber, Duration? timeout}) async {
    final result = EpsonLfcSendResult._(
        await _api.sendLfcCommands(handle, commands, jobNumber, timeout?.inMilliseconds));
    if (!result.success) {
      throw PlatformException(code: result.codeName, message: result.message, details: result);
    }
    return result;
  }

  /// The printer's current status.
  Future<EpsonPrinterStatus> status() async => EpsonPrinterStatus._(await _api.getStatus(handle));
}

/// The answer to [EpsonLfcPrinter.print]: whether the printer accepted the job.
@immutable
class EpsonLfcSendResult {
  EpsonLfcSendResult._(LfcSendResultMessage m)
      : success = m.success,
        jobNumber = m.jobNumber,
        codeName = m.code,
        code = EpsonCallbackCode.fromSdkName(m.code),
        message = m.message,
        status = m.status == null ? null : EpsonPrinterStatus._(m.status!);

  /// Whether the printer accepted the job.
  final bool success;

  /// The job's number, as passed to [EpsonLfcPrinter.print].
  final int jobNumber;

  /// The SDK callback code, e.g. "CODE_SUCCESS".
  final String codeName;

  /// [codeName] as an enum; null for a code this plugin version doesn't know.
  final EpsonCallbackCode? code;

  /// What went wrong, for people.
  final String? message;

  /// The printer status when the job was sent.
  final EpsonPrinterStatus? status;

  @override
  String toString() => 'EpsonLfcSendResult($jobNumber, $codeName)';
}

// ---------------------------------------------------------------------------
// Device events
// ---------------------------------------------------------------------------

/// An LFC printer finished printing label [jobNumber].
class EpsonLabelPrinted extends EpsonPrinterEventInfo {
  const EpsonLabelPrinted._(this.jobNumber);

  /// The job's number, as passed to [EpsonLfcPrinter.print].
  final int jobNumber;

  @override
  String toString() => 'EpsonLabelPrinted($jobNumber)';
}

/// A barcode scanner read [data].
class EpsonScanned extends EpsonDeviceEvent {
  const EpsonScanned._(this.data);

  /// What was scanned.
  final String data;

  @override
  String toString() => 'EpsonScanned($data)';
}

/// A card was swiped through a card reader.
class EpsonCardSwiped extends EpsonDeviceEvent {
  const EpsonCardSwiped._(this.data);

  /// What the reader read.
  final EpsonMsrData data;
}

/// A cash changer's deposit progressed, paused or ended.
class EpsonCashDepositChanged extends EpsonDeviceEvent {
  const EpsonCashDepositChanged._(this.deposit);

  /// The deposit's state.
  final EpsonCashDeposit deposit;

  @override
  String toString() => 'EpsonCashDepositChanged($deposit)';
}

/// A cash changer opened its drawer (SDK open-drawer event); [codeName] is the
/// result's CODE_* name.
class EpsonCashDrawerOpened extends EpsonDeviceEvent {
  const EpsonCashDrawerOpened._(this.codeName);

  /// The SDK result code, e.g. "CODE_SUCCESS".
  final String codeName;

  @override
  String toString() => 'EpsonCashDrawerOpened($codeName)';
}

/// A payment terminal answered a call ([kind], e.g. "authorizeSales") after the
/// call had already ended (it timed out or the device was disconnected).
class EpsonCatLateResult extends EpsonDeviceEvent {
  const EpsonCatLateResult._(this.kind, this.result);

  /// The call this answers, e.g. "authorizeSales".
  final String kind;

  /// The terminal's answer.
  final EpsonCatResult result;

  @override
  String toString() => 'EpsonCatLateResult($kind, $result)';
}

/// A cash changer's cash units changed state (near empty, full, ...).
class EpsonCashStatusChanged extends EpsonDeviceEvent {
  EpsonCashStatusChanged._(this.codeName, Map<String, String> status)
      : statusNames = Map.unmodifiable(status),
        status = Map.unmodifiable(status.map((k, v) => MapEntry(k, EpsonCashUnitStatus.fromSdkName(v))));

  /// The SDK result code, e.g. "CODE_SUCCESS".
  final String codeName;

  /// Cash unit to its state, null for a state this plugin version doesn't know.
  final Map<String, EpsonCashUnitStatus?> status;

  /// Cash unit to its SDK state name.
  final Map<String, String> statusNames;
}

/// A cash changer or payment terminal reported a status update: an
/// [EpsonCashChangerStatusUpdate] or [EpsonCatStatusUpdate] name in [statusName].
class EpsonDeviceStatusUpdated extends EpsonDeviceEvent {
  const EpsonDeviceStatusUpdated._(this.statusName);

  /// The SDK status update name.
  final String statusName;

  @override
  String toString() => 'EpsonDeviceStatusUpdated($statusName)';
}

/// A DirectIO event from a cash changer or payment terminal.
class EpsonDirectIOEvent extends EpsonDeviceEvent {
  const EpsonDirectIOEvent._(this.eventNumber, this.data, this.string);

  /// The vendor-specific event number.
  final int eventNumber;

  /// The event's numeric data.
  final int data;

  /// The event's text data.
  final String? string;
}
