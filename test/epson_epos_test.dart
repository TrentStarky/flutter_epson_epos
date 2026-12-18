import 'dart:convert';

import 'package:epson_epos/epson_epos.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const channel = MethodChannel('epson_epos');
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late List<MethodCall> calls;
  late Object? Function(MethodCall) reply;

  setUp(() {
    calls = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return reply(call);
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  String response({required bool success, String? message, Object? content}) =>
      jsonEncode({
        'type': 'test',
        'success': success,
        'message': message,
        'content': content,
      });

  group('onDiscovery', () {
    test('defaults to ALL and maps printers with their series', () async {
      reply = (_) => response(success: true, content: [
            {
              'ipAddress': '192.168.1.20',
              'model': 'TM-m30III',
              'target': 'TCP:192.168.1.20',
            },
            {'bdAddress': 'AA:BB', 'model': 'TM-T88VI', 'target': 'BT:AA:BB'},
          ]);

      final printers = await EpsonEPOS.onDiscovery();

      expect(calls.single.method, 'onDiscovery');
      expect(calls.single.arguments, {'type': 'ALL'});
      expect(printers, hasLength(2));
      expect(printers![0].series, 'TM_M30III');
      expect(printers[0].target, 'TCP:192.168.1.20');
      expect(printers[1].series, 'TM_T88');
      expect(printers[1].type, 'ALL');
    });

    test('sends port type and timeout', () async {
      reply = (_) => response(success: true, content: []);

      final printers = await EpsonEPOS.onDiscovery(
        type: EpsonEPOSPortType.BLUETOOTH,
        timeout: const Duration(seconds: 3),
      );

      expect(calls.single.arguments, {'type': 'BT', 'timeout': 3000});
      expect(printers, isEmpty);
    });

    test('throws PlatformException when native reports failure', () async {
      reply = (_) => response(success: false, message: 'Bluetooth off');

      expect(
        EpsonEPOS.onDiscovery(),
        throwsA(isA<PlatformException>()
            .having((e) => e.message, 'message', 'Bluetooth off')),
      );
    });
  });

  test('onPrint sends printer details and commands', () async {
    reply = (_) => response(success: true);
    final printer = EpsonPrinterModel(
      type: 'TCP',
      series: 'TM_M30III',
      target: 'TCP:192.168.1.20',
    );
    final cmd = EpsonEPOSCommand();

    await EpsonEPOS.onPrint(printer, [
      cmd.append('hello\n'),
      cmd.addCut(EpsonEPOSCut.CUT_FEED),
    ]);

    final args = calls.single.arguments as Map;
    expect(calls.single.method, 'onPrint');
    expect(args['series'], 'TM_M30III');
    expect(args['target'], 'TCP:192.168.1.20');
    expect(args['commands'], [
      {'id': 'appendText', 'value': 'hello\n'},
      {'id': 'addCut', 'value': 'CUT_FEED'},
    ]);
  });

  test('setPrinterSetting sends snake_case keys', () async {
    reply = (_) => response(success: true);
    await EpsonEPOS.setPrinterSetting(
      EpsonPrinterModel(type: 'TCP', series: 'TM_T88', target: 't'),
      paperWidth: 58,
    );
    final args = calls.single.arguments as Map;
    expect(calls.single.method, 'setPrinterSetting');
    expect(args['paper_width'], 58);
    expect(args['print_density'], isNull);
  });

  group('EpsonEPOSCommand', () {
    final cmd = EpsonEPOSCommand();

    test('builds command maps', () {
      expect(cmd.addTextAlign(EpsonEPOSTextAlign.CENTER),
          {'id': 'addTextAlign', 'value': 'CENTER'});
      expect(cmd.addTextFont(EpsonEPOSFont.FONT_B),
          {'id': 'addTextFont', 'value': 'FONT_B'});
      expect(cmd.addTextSize(2, 1),
          {'id': 'addTextSize', 'width': 2, 'height': 1});
      expect(cmd.addTextStyle(bold: true, color: EpsonEPOSColor.COLOR_1), {
        'id': 'addTextStyle',
        'reverse': null,
        'ul': null,
        'em': true,
        'color': 'COLOR_1',
      });
      expect(cmd.appendBitmap('b64', 100, 50, 0, 0), {
        'id': 'addImage',
        'value': 'b64',
        'width': 100,
        'height': 50,
        'posX': 0,
        'posY': 0,
      });
    });
  });

  group('EpsonEPOSHelper.getSeries', () {
    final helper = EpsonEPOSHelper();

    test('matches exact model and model_suffix', () {
      expect(helper.getSeries('TM-m30II-H')?.id, 'TM_M30II');
      expect(helper.getSeries('TM-T20III_001')?.id, 'TM_T20');
      expect(helper.getSeries('TM-m55')?.id, 'TM_M55');
      expect(helper.getSeries(''), isNull);
      expect(helper.getSeries('Unknown'), isNull);
    });
  });
}
