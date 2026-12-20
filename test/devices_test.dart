import 'dart:async';

import 'package:epson_epos/epson_epos.dart';
import 'package:epson_epos/src/messages.g.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Records device calls and returns canned replies instead of talking to a platform.
class FakeDeviceApi extends EposHostApi {
  final calls = <String, List<Object?>>{};
  final eventController = StreamController<EposEventMessage>.broadcast();
  int _next = 1;
  HybridResultMessage hybridResult = HybridResultMessage(success: true, method: 'METHOD_SENDDATA', code: 'CODE_SUCCESS');

  @override
  Future<String> connectDevice(String kind, DeviceConnectMessage options) async {
    calls['connectDevice'] = [kind, options];
    return '$kind-${_next++}';
  }

  @override
  Future<String> getDeviceConnection(String handle) async => 'TRUE';

  @override
  Future<void> sendDisplayCommands(String handle, List<Map<String, Object?>> commands) async {
    calls['sendDisplayCommands'] = [handle, commands];
  }

  @override
  Future<CatResultMessage> catAuthorize(String handle, String kind, CatAuthorizeMessage request) async {
    calls['catAuthorize'] = [handle, kind, request];
    return CatResultMessage(success: false, code: 'CODE_ERR_CENTER', sequence: request.sequence);
  }

  @override
  Future<CatResultMessage> catCheckCard(String handle, String service, int sequence, String? asi) async {
    calls['catCheckCard'] = [handle, service, sequence, asi];
    return CatResultMessage(success: true, code: 'CODE_SUCCESS', accountNumber: '****1234', balance: 500);
  }

  @override
  Future<CashDepositMessage> endDeposit(String handle, String config) async {
    calls['endDeposit'] = [handle, config];
    return CashDepositMessage(code: 'CODE_SUCCESS', status: 'STATUS_END', amount: 1500, counts: {'jpy1000': 1, 'jpy500': 1});
  }

  @override
  Future<HybridResultMessage> sendHybridCommands(String handle, List<Map<String, Object?>> commands, int? timeoutMs) async =>
      hybridResult;

  @override
  Future<HybridResultMessage> hybridCancelInsertion(String handle) async {
    calls['hybridCancelInsertion'] = [handle];
    return HybridResultMessage(success: false, method: 'METHOD_CANCELINSERTION', code: 'CODE_ERR_CANCEL_FAILED');
  }

  @override
  Stream<EposEventMessage> events() => eventController.stream;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeDeviceApi api;

  setUp(() {
    api = FakeDeviceApi();
    EpsonEpos.hostApi = api;
  });

  test('line display connects with its model and sends built commands', () async {
    final display = await EpsonLineDisplay.connect('TCP:10.0.0.9', model: EpsonDisplayModel.d70);
    final (kind, options) = (api.calls['connectDevice']![0], api.calls['connectDevice']![1] as DeviceConnectMessage);
    expect(kind, 'lineDisplay');
    expect(options.model, 'DM_D70');

    const c = EpsonDisplayCommand();
    await display.show([
      c.initialize(),
      c.text('Total \$12.50', x: 1, y: 2, lang: EpsonDisplayLang.en),
      c.backgroundColor(0, 0, 255, rows: EpsonDisplayRows.oddRows),
      c.setBrightness(EpsonBrightness.percent60),
    ]);
    final commands = api.calls['sendDisplayCommands']![1] as List;
    expect(commands[1], containsPair('lang', 'LANG_EN'));
    expect(commands[2], containsPair('row', 'ODD_ROWS'));
    expect(commands[3], containsPair('brightness', 'BRIGHTNESS_60'));
    expect(await display.isConnected(), isTrue);
  });

  test('scanner scans only include its own handle', () async {
    final a = await EpsonBarcodeScanner.connect('USB:a');
    final b = await EpsonBarcodeScanner.connect('USB:b');
    final scans = <String>[];
    final sub = a.scans.listen(scans.add);
    api.eventController
      ..add(ScanDataEventMessage(handle: b.handle, data: 'other'))
      ..add(ScanDataEventMessage(handle: a.handle, data: '4901234567894'))
      ..add(ConnectionEventMessage(handle: a.handle, event: 'EVENT_RECONNECTING'));
    await pumpEventQueue();
    expect(scans, ['4901234567894']);
    await sub.cancel();
  });

  test('device events map to typed events', () async {
    final changer = await EpsonCashChanger.connect('TCP:10.0.0.7');
    final events = <EpsonDeviceEvent>[];
    final sub = changer.events.listen(events.add);
    api.eventController
      ..add(CashStatusChangeEventMessage(handle: changer.handle, code: 'CODE_SUCCESS', status: {'jpy1': 'ST_NEAR_EMPTY'}))
      ..add(DeviceStatusUpdateEventMessage(handle: changer.handle, status: 'SUE_POWER_ONLINE'))
      ..add(DirectIOEventMessage(handle: changer.handle, eventNumber: 3, data: 4, string: 'x'));
    await pumpEventQueue();
    expect(events, hasLength(3));
    expect((events[0] as EpsonCashStatusChanged).status['jpy1'], EpsonCashUnitStatus.nearEmpty);
    expect((events[1] as EpsonDeviceStatusUpdated).statusName, 'SUE_POWER_ONLINE');
    expect((events[2] as EpsonDirectIOEvent).eventNumber, 3);
    await sub.cancel();
  });

  test('cash changer endDeposit returns the deposit', () async {
    final changer = await EpsonCashChanger.connect('TCP:10.0.0.7');
    final deposit = await changer.endDeposit(EpsonDepositConfig.change);
    expect(api.calls['endDeposit']![1], 'DEPOSIT_CHANGE');
    expect(deposit.status, EpsonDepositStatus.end);
    expect(deposit.amount, 1500);
    expect(deposit.counts['jpy1000'], 1);
  });

  test('a declined CAT payment is a result, not an exception', () async {
    final cat = await EpsonCat.connect('TCP:10.0.0.8');
    final result = await cat.authorizeSales(EpsonCatService.credit, totalAmount: 1200, sequence: 7);
    final request = api.calls['catAuthorize']![2] as CatAuthorizeMessage;
    expect(api.calls['catAuthorize']![1], 'sales');
    expect(request.service, 'SERVICE_CREDIT');
    expect(request.amount, isNull);
    expect(result.success, isFalse);
    expect(result.code, EpsonCatCode.errCenter);
    expect(result.sequence, 7);
  });

  test('CAT checkCard reads the card', () async {
    final cat = await EpsonCat.connect('TCP:10.0.0.8');
    final result = await cat.checkCard(EpsonCatService.debit, sequence: 3);
    expect(api.calls['catCheckCard'], [cat.handle, 'SERVICE_DEBIT', 3, null]);
    expect(result.accountNumber, '****1234');
    expect(result.balance, 500);
  });

  test('a failed hybrid print throws with the result as details', () async {
    final hybrid = await EpsonHybridPrinter.connect('TCP:10.0.0.6');
    api.hybridResult = HybridResultMessage(
        success: false, method: 'METHOD_SENDDATA', code: 'CODE_ERR_PAPER_TYPE', message: 'Wrong paper');
    await expectLater(
      hybrid.print([const EpsonPrintCommand().addText('x')]),
      throwsA(isA<PlatformException>()
          .having((e) => e.code, 'code', 'CODE_ERR_PAPER_TYPE')
          .having((e) => e.details, 'details', isA<EpsonHybridResult>())),
    );
  });

  test('LFC printers connect with their series and get label events', () async {
    final lfc = await EpsonLfcPrinter.connect('TCP:10.0.0.4', series: EpsonLfcSeries.tmL90lfc);
    expect((api.calls['connectDevice']![1] as DeviceConnectMessage).model, 'TM_L90LFC');
    final events = <EpsonPrinterEventInfo>[];
    final sub = lfc.events.where((e) => e is EpsonPrinterEventInfo).cast<EpsonPrinterEventInfo>().listen(events.add);
    api.eventController.add(LfcPrintCompleteEventMessage(handle: lfc.handle, jobNumber: 42));
    await pumpEventQueue();
    expect((events.single as EpsonLabelPrinted).jobNumber, 42);
    await sub.cancel();
  });

  test('connect passes bufferDuringReconnect, null by default', () async {
    await EpsonBarcodeScanner.connect('TCP:10.0.0.3');
    expect((api.calls['connectDevice']![1] as DeviceConnectMessage).bufferDuringReconnect, isNull);
    await EpsonMsr.connect('TCP:10.0.0.3', bufferDuringReconnect: false);
    expect((api.calls['connectDevice']![1] as DeviceConnectMessage).bufferDuringReconnect, isFalse);
  });

  test('cash drawer and late CAT results arrive as events', () async {
    final changer = await EpsonCashChanger.connect('TCP:10.0.0.7');
    final cat = await EpsonCat.connect('TCP:10.0.0.8');
    final changerEvents = <EpsonDeviceEvent>[];
    final catEvents = <EpsonDeviceEvent>[];
    final subs = [changer.events.listen(changerEvents.add), cat.events.listen(catEvents.add)];
    api.eventController
      ..add(CashChangerDrawerEventMessage(handle: changer.handle, code: 'CODE_SUCCESS'))
      ..add(CatResultEventMessage(
          handle: cat.handle,
          kind: 'authorizeSales',
          result: CatResultMessage(success: true, code: 'CODE_SUCCESS', sequence: 7)));
    await pumpEventQueue();
    expect((changerEvents.single as EpsonCashDrawerOpened).codeName, 'CODE_SUCCESS');
    final late = catEvents.single as EpsonCatLateResult;
    expect(late.kind, 'authorizeSales');
    expect(late.result.success, isTrue);
    for (final s in subs) {
      await s.cancel();
    }
  });

  test('a failed hybrid cancelInsertion throws', () async {
    final hybrid = await EpsonHybridPrinter.connect('TCP:10.0.0.6');
    await expectLater(
      hybrid.cancelInsertion(),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'CODE_ERR_CANCEL_FAILED')),
    );
  });
}
