// Full printer test matrix against real hardware. Prints a few metres of paper.
//
//   Android: flutter test integration_test/printer_matrix_test.dart -d <device> --no-uninstall
//   iOS (wireless): flutter run -t integration_test/printer_matrix_test.dart -d <udid>
//   Options: --dart-define=PRINTER_TARGET=BT:00:11:22:33:44:55
//            --dart-define=WRITE_SETTINGS=true   (also change every printer setting, then restore)
//            --dart-define=CASES=T35,G21          (run only these case ids)
//            --dart-define=ONLY=settings,devices  (run only these groups: discovery, info, print, lang, control,
//                                                  settings, devices; the report keeps each case's latest result)
//
// Every case prints a `[matrix] {json}` line; save the console output and run
// tool/matrix_report.py to update docs/TEST_MATRIX.md.

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:epson_epos/epson_epos.dart';

import 'matrix/harness.dart';
import 'matrix/printer_cases.dart';

const _target = String.fromEnvironment('PRINTER_TARGET');
const _writeSettings = bool.fromEnvironment('WRITE_SETTINGS');
const _only = String.fromEnvironment('ONLY');
bool _runs(String group) => _only.isEmpty || _only.split(',').contains(group);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const long = Timeout(Duration(minutes: 60));

  late PrinterCtx ctx;
  late MatrixRunner runner;

  testWidgets('finds the printer and runs discovery cases', (tester) async {
    final found = await EpsonEpos.discover(timeout: const Duration(seconds: 8), includeBondedDevices: true);
    final device = _target.isNotEmpty
        ? found.firstWhere((d) => d.target == _target, orElse: () => fail('$_target not found in $found'))
        : found.firstWhere((d) => d.series != null, orElse: () => fail('no known printer found: $found'));
    ctx = PrinterCtx(device);
    runner = MatrixRunner(
      model: device.series!.sdkName,
      target: device.target,
      runId: DateTime.now().toUtc().toIso8601String().substring(0, 19),
    );
    debugPrint('[matrix-run] ${runner.runId} ${runner.platform} ${device.deviceName} ${device.target}');
    ctx.image = await makeTestImage();
    if (_runs('discovery')) await runner.run(discoveryCases(device));
  }, timeout: long);

  testWidgets('connection, status and information', (tester) async {
    await ctx.connect();
    if (_runs('info')) await runner.run(infoCases(ctx));
  }, timeout: long);

  testWidgets('print commands', (tester) async {
    if (!_runs('print')) return;
    await ctx.ensureConnected();
    for (final cases in [
      textCases(ctx),
      feedCutCases(ctx),
      graphicsCases(ctx),
      barcodeCases(ctx),
      symbolCases(ctx),
      pageCases(ctx),
      hardwareCases(ctx),
    ]) {
      await runner.run(cases);
      // Cut after each group so the receipts come out in sections.
      await ctx.printer.print([const EpsonPrintCommand().addText('--- end of ${cases.first.area} ---\n'),
        const EpsonPrintCommand().addFeedLine(2), const EpsonPrintCommand().addCut(EpsonCutType.cutFeed)]);
    }
  }, timeout: long);

  testWidgets('printer languages', (tester) async {
    if (!_runs('lang')) return;
    await ctx.ensureConnected();
    await runner.run(languageCases(ctx));
    await ctx.ensureConnected();
    await ctx.printer.print([const EpsonPrintCommand().addText('--- end of Printer language ---\n'),
      const EpsonPrintCommand().addFeedLine(2), const EpsonPrintCommand().addCut(EpsonCutType.cutFeed)]);
  }, timeout: long);

  testWidgets('transactions and force commands', (tester) async {
    if (!_runs('control')) return;
    await ctx.ensureConnected();
    await runner.run(controlCases(ctx));
  }, timeout: long);

  testWidgets('printer settings (writes)', (tester) async {
    if (!_runs('settings')) return;
    await ctx.ensureConnected();
    EpsonPrinterSettings? original;
    if (_writeSettings) original = await ctx.printer.settings();
    try {
      await runner.run(settingsWriteCases(ctx, enabled: _writeSettings));
    } finally {
      if (original != null) {
        final now = await ctx.printer.settings();
        if (now.paperWidth != original.paperWidth ||
            now.printDensity != original.printDensity ||
            now.printSpeed != original.printSpeed) {
          await ctx.printer.setSettings(
              paperWidth: original.paperWidth, printDensity: original.printDensity, printSpeed: original.printSpeed);
          await ctx.reconnectAfterRestart();
        }
        debugPrint('[matrix-restore] ${await ctx.printer.settings()}');
      }
    }
  }, timeout: long);

  testWidgets('other devices and summary', (tester) async {
    if (_runs('devices')) await runner.run(otherDeviceCases());
    debugPrint('[matrix-summary] ${runner.summary()}');
    // Only unexpected failures fail the test; expected rejections are results, not errors.
    final failed = runner.results.where((r) => r['outcome'] == 'fail').map((r) => '${r['id']} ${r['detail']}');
    expect(failed, isEmpty, reason: 'unexpected failures:\n${failed.join('\n')}');
  }, timeout: long);
}
