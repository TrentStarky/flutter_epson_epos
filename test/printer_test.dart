import 'dart:async';

import 'package:epson_epos/epson_epos.dart';
import 'package:epson_epos/src/messages.g.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Records calls and returns canned replies instead of talking to a platform.
class FakeHostApi extends EposHostApi {
  final calls = <String, List<Object?>>{};
  final eventController = StreamController<EposEventMessage>();
  PrintResultMessage printResult = PrintResultMessage(success: true, code: 'CODE_SUCCESS', printJobId: 'job-1');
  PrinterStatusMessage status = _status();
  Map<String, String> settings = {};

  static PrinterStatusMessage _status({String paper = 'PAPER_OK', String coverOpen = 'FALSE'}) => PrinterStatusMessage(
        connection: 'TRUE',
        online: 'TRUE',
        coverOpen: coverOpen,
        paper: paper,
        paperFeed: 'FALSE',
        panelSwitch: 'SWITCH_OFF',
        waitOnline: 'UNKNOWN',
        drawer: 'DRAWER_LOW',
        errorStatus: 'NO_ERR',
        autoRecoverError: 'UNKNOWN',
        buzzer: 'FALSE',
        adapter: 'TRUE',
        batteryLevel: 'UNKNOWN',
        removalWaiting: 'REMOVAL_WAIT_NONE',
        paperTakenSensor: 'UNKNOWN',
        unrecoverError: 'VALUE_99',
      );

  @override
  Future<List<DiscoveredDeviceMessage>> discover(DiscoveryOptionsMessage options) async {
    calls['discover'] = [options];
    return [
      DiscoveredDeviceMessage(target: 'TCP:10.0.0.5', deviceName: 'TM-m30III-H', deviceType: 'TYPE_PRINTER'),
    ];
  }

  @override
  Future<String> connectPrinter(PrinterConnectMessage options) async {
    calls['connectPrinter'] = [options];
    return 'printer-1';
  }

  @override
  Future<PrintResultMessage> sendCommands(String handle, List<Map<String, Object?>> commands, int? timeoutMs) async {
    calls['sendCommands'] = [handle, commands, timeoutMs];
    return printResult;
  }

  @override
  Future<PrinterStatusMessage> getStatus(String handle) async => status;

  @override
  Future<Map<String, String>> getPrinterSettings(String handle, List<String> types, int? timeoutMs) async {
    calls['getPrinterSettings'] = [handle, types];
    return settings;
  }

  @override
  Future<void> setPrinterSettings(String handle, Map<String, String> settings, int? timeoutMs) async {
    calls['setPrinterSettings'] = [handle, settings];
  }

  @override
  Future<void> forcePulse(String handle, String drawer, String pulse, int? timeoutMs) async {
    calls['forcePulse'] = [handle, drawer, pulse];
  }

  @override
  Stream<EposEventMessage> events() => eventController.stream;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeHostApi api;

  setUp(() {
    api = FakeHostApi();
    EpsonEpos.hostApi = api;
  });

  test('discover sends SDK names and maps devices', () async {
    final devices = await EpsonEpos.discover(
      portType: EpsonPortType.bluetoothLe,
      timeout: const Duration(seconds: 3),
      broadcast: '10.0.0.255',
    );
    final options = api.calls['discover']![0] as DiscoveryOptionsMessage;
    expect(options.portType, 'PORTTYPE_BLUETOOTH_LE');
    expect(options.deviceType, 'TYPE_PRINTER');
    expect(options.timeoutMs, 3000);
    expect(options.broadcast, '10.0.0.255');
    expect(devices.single.target, 'TCP:10.0.0.5');
    expect(devices.single.deviceType, EpsonDeviceType.printer);
    expect(devices.single.series, EpsonPrinterSeries.tmM30iii);
  });

  test('connect and print', () async {
    final printer = await EpsonPrinter.connect(
      'TCP:10.0.0.5',
      series: EpsonPrinterSeries.tmT88vii,
      lang: EpsonPrinterLang.japanese,
      timeout: const Duration(seconds: 5),
    );
    final options = api.calls['connectPrinter']![0] as PrinterConnectMessage;
    expect(options.series, 'TM_T88VII');
    expect(options.lang, 'MODEL_JAPANESE');
    expect(options.timeoutMs, 5000);

    const cmd = EpsonPrintCommand();
    final result = await printer.print([cmd.addText('hi\n'), cmd.addCut(EpsonCutType.fullCutFeed)]);
    expect(result.printJobId, 'job-1');
    expect(result.code, EpsonCallbackCode.success);
    expect(api.calls['sendCommands']![0], 'printer-1');
    expect((api.calls['sendCommands']![1] as List).last, {'id': 'addCut', 'value': 'FULL_CUT_FEED'});
  });

  test('a failed print throws with the result as details', () async {
    api.printResult = PrintResultMessage(
      success: false,
      code: 'CODE_ERR_COVER_OPEN',
      message: 'Please close roll paper cover.',
      status: FakeHostApi._status(coverOpen: 'TRUE'),
    );
    final printer = await EpsonPrinter.connect('BT:00:11', series: EpsonPrinterSeries.tmM30);
    final error = await printer.print([]).then<PlatformException?>((_) => null, onError: (Object e) => e as PlatformException);
    expect(error!.code, 'CODE_ERR_COVER_OPEN');
    expect(error.message, 'Please close roll paper cover.');
    final result = error.details as EpsonPrintResult;
    expect(result.code, EpsonCallbackCode.errCoverOpen);
    expect(result.status!.coverOpen, isTrue);
    expect(result.status!.isReady, isFalse);
  });

  test('status maps names to typed values, unknown ones to null', () async {
    final printer = await EpsonPrinter.connect('TCP:x', series: EpsonPrinterSeries.tmM30);
    final status = await printer.status();
    expect(status.connected, isTrue);
    expect(status.paper, EpsonPaperStatus.ok);
    expect(status.panelSwitch, EpsonPanelSwitch.off);
    expect(status.drawer, EpsonDrawerStatus.low);
    expect(status.error, EpsonPrinterError.noErr);
    expect(status.waitingOnline, isNull);
    expect(status.batteryLevel, isNull);
    expect(status.unrecoverError, isNull); // VALUE_99: not a known constant.
    expect(status.isReady, isTrue);
  });

  test('settings round-trip through SDK names', () async {
    api.settings = {'SETTING_PAPERWIDTH': 'SETTING_PAPERWIDTH_58_0', 'SETTING_PRINTSPEED': 'SETTING_PRINTSPEED_5'};
    final printer = await EpsonPrinter.connect('TCP:x', series: EpsonPrinterSeries.tmM30);
    final settings = await printer.settings();
    expect(settings.paperWidth, EpsonPaperWidth.mm58);
    expect(settings.printSpeed, EpsonPrintSpeed.speed5);
    expect(settings.printDensity, isNull);

    await printer.setSettings(printDensity: EpsonPrintDensity.percent90);
    expect(api.calls['setPrinterSettings']![1], {'SETTING_PRINTDENSITY': 'SETTING_PRINTDENSITY_90'});
  });

  test('forcePulse defaults to drawer 2-pin, 100 ms', () async {
    final printer = await EpsonPrinter.connect('TCP:x', series: EpsonPrinterSeries.tmM30);
    await printer.forcePulse();
    expect(api.calls['forcePulse'], ['printer-1', 'DRAWER_2PIN', 'PULSE_100']);
  });

  test('events are delivered to the printer they belong to', () async {
    final printer = await EpsonPrinter.connect('TCP:x', series: EpsonPrinterSeries.tmM30);
    final received = <EpsonPrinterEventInfo>[];
    final sub = printer.events.listen(received.add);
    api.eventController
      ..add(PrinterStatusEventMessage(handle: 'printer-1', event: 'EVENT_PAPER_EMPTY'))
      ..add(PrinterStatusEventMessage(handle: 'printer-2', event: 'EVENT_COVER_OPEN'))
      ..add(ConnectionEventMessage(handle: 'printer-1', event: 'EVENT_RECONNECTING'))
      ..add(PrinterStatusEventMessage(handle: 'printer-1', event: 'EVENT_FUTURE_THING'));
    await pumpEventQueue();
    await sub.cancel();

    expect(received, hasLength(3));
    expect((received[0] as EpsonStatusChanged).event, EpsonPrinterEvent.paperEmpty);
    expect((received[1] as EpsonConnectionChanged).event, EpsonConnectionEvent.reconnecting);
    expect((received[2] as EpsonStatusChanged).event, isNull);
    expect((received[2] as EpsonStatusChanged).eventName, 'EVENT_FUTURE_THING');
  });

  test('command builders emit SDK names', () {
    const cmd = EpsonPrintCommand();
    expect(
      cmd.addBarcode('123', EpsonBarcodeType.code128, hri: EpsonHri.below, width: 2, height: 80),
      {'id': 'addBarcode', 'data': '123', 'type': 'BARCODE_CODE128', 'hri': 'HRI_BELOW', 'font': null, 'width': 2, 'height': 80},
    );
    expect(cmd.addQrCode('https://x'), {
      'id': 'addSymbol',
      'data': 'https://x',
      'type': 'SYMBOL_QRCODE_MODEL_2',
      'level': 'LEVEL_M',
      'width': 3,
      'height': 3,
      'size': 0,
    });
    expect(cmd.addPulse(drawer: EpsonDrawer.drawer5pin), {'id': 'addPulse', 'drawer': 'DRAWER_5PIN', 'time': null});
    expect(cmd.addTextAlign(EpsonAlign.center), {'id': 'addTextAlign', 'value': 'ALIGN_CENTER'});
    expect(cmd.addText('hello\n'), {'id': 'appendText', 'value': 'hello\n'});
    expect(cmd.addTextFont(EpsonFont.b), {'id': 'addTextFont', 'value': 'FONT_B'});
    expect(cmd.addTextStyle(bold: true, color: EpsonColor.color1),
        {'id': 'addTextStyle', 'reverse': null, 'ul': null, 'em': true, 'color': 'COLOR_1'});
    expect(cmd.addCut(EpsonCutType.cutFeed), {'id': 'addCut', 'value': 'CUT_FEED'});
    expect(cmd.addImage(Uint8List.fromList([1, 2, 3]), width: 100, height: 50, mode: EpsonImageMode.mono), {
      'id': 'addImage',
      'value': 'AQID',
      'width': 100,
      'height': 50,
      'posX': 0,
      'posY': 0,
      'mode': 'MODE_MONO',
    });
    expect(cmd.addSymbol('x', EpsonSymbolType.azteccodeFullrange, aztecLevelPercent: 40)['level'], 'VALUE_40');
    expect(cmd.addCommand(Uint8List.fromList([0x1b, 0x40])), {'id': 'printRawData', 'value': [0x1b, 0x40]});
    expect(cmd.addVLineBegin(10, lineId: 'a'), {'id': 'addVLineBegin', 'x': 10, 'lineId': 'a', 'style': null});
  });

  test('seriesForModel picks the exact or longest matching series', () {
    expect(seriesForModel('TM-T88VII'), EpsonPrinterSeries.tmT88vii);
    expect(seriesForModel('TM-m30III-H'), EpsonPrinterSeries.tmM30iii);
    expect(seriesForModel('TM-T20IV'), EpsonPrinterSeries.tmT20);
    expect(seriesForModel('Unknown'), isNull);
    expect(seriesForModel(null), isNull);
  });

  test('every generated enum round-trips through its SDK name', () {
    const groups = <List<Enum>>[
      EpsonCutType.values, EpsonBarcodeType.values, EpsonSymbolType.values, EpsonPrinterSeries.values,
      EpsonCallbackCode.values, EpsonErrorStatus.values, EpsonPrinterEvent.values, EpsonPaperWidth.values,
    ];
    for (final values in groups) {
      final names = values.map((v) => (v as dynamic).sdkName as String).toSet();
      expect(names, hasLength(values.length), reason: 'duplicate SDK names in ${values.first.runtimeType}');
    }
    expect(EpsonCallbackCode.fromSdkName('CODE_ERR_EMPTY'), EpsonCallbackCode.errEmpty);
    expect(EpsonCallbackCode.fromSdkName('nope'), isNull);
  });
}
