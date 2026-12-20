// Integration tests run in a full app, so they reach the plugin's native side.
// Run on a device or simulator: flutter test integration_test

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:epson_epos/epson_epos.dart';
import 'package:epson_epos/src/messages.g.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('reports the bundled SDK version', (tester) async {
    final version = await EpsonEpos.sdkVersion();
    expect(version, isNotEmpty);
  });

  testWidgets('discovery returns a list (may be empty)', (tester) async {
    final devices = await EpsonEpos.discover(
      portType: EpsonPortType.tcp,
      timeout: const Duration(seconds: 2),
    );
    expect(devices, isA<List<EpsonDevice>>());
  });

  testWidgets('connecting to an unreachable printer throws a PlatformException', (tester) async {
    final error = await EpsonEpos.stopDiscovery()
        .then((_) => EpsonPrinter.connect('TCP:0.0.0.0', series: EpsonPrinterSeries.tmM30, timeout: const Duration(seconds: 1)))
        .then<Object?>((_) => null, onError: (Object e) => e);
    expect(error, isA<PlatformException>());
  });

  testWidgets('every kind of device reaches the SDK and fails cleanly when unreachable', (tester) async {
    const target = 'TCP:0.0.0.0';
    const timeout = Duration(seconds: 1);
    final attempts = <String, Future<Object> Function()>{
      'lineDisplay': () => EpsonLineDisplay.connect(target, model: EpsonDisplayModel.d70, timeout: timeout),
      'barcodeScanner': () => EpsonBarcodeScanner.connect(target, timeout: timeout),
      'msr': () => EpsonMsr.connect(target, timeout: timeout),
      'cashChanger': () => EpsonCashChanger.connect(target, timeout: timeout),
      'cat': () => EpsonCat.connect(target, timeout: timeout),
      'hybridPrinter': () => EpsonHybridPrinter.connect(target, timeout: timeout),
      'lfcPrinter': () => EpsonLfcPrinter.connect(target, series: EpsonLfcSeries.tmL90lfc, timeout: timeout),
    };
    for (final MapEntry(key: kind, value: attempt) in attempts.entries) {
      final error = await attempt().then<Object?>((_) => null, onError: (Object e) => e);
      expect(error, isA<PlatformException>(), reason: kind);
      // The SDK refused the connection: not a plugin-side argument or handle error.
      expect((error as PlatformException).code, startsWith('ERR_'), reason: '$kind: ${error.code} ${error.message}');
    }
  });

  testWidgets('a call on an unknown handle throws UNKNOWN_HANDLE', (tester) async {
    final error = await EposHostApi().getHybridStatus('hybridPrinter-999').then<Object?>((_) => null, onError: (Object e) => e);
    expect(error, isA<PlatformException>().having((e) => e.code, 'code', 'UNKNOWN_HANDLE'));
  });
}
