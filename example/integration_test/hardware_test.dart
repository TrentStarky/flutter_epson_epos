// Runs against a real printer. Prints three short receipts.
//
//   flutter test integration_test/hardware_test.dart -d <device>
//   flutter test integration_test/hardware_test.dart -d <device> --dart-define=PRINTER_TARGET=TCP:192.168.1.50
//
// Without PRINTER_TARGET it uses the first printer discovery finds (network first, then any port,
// including paired Bluetooth printers). On Android, grant the app its Bluetooth permissions first.

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:epson_epos/epson_epos.dart';

const _target = String.fromEnvironment('PRINTER_TARGET');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late EpsonDevice device;
  late EpsonPrinter printer;
  const c = EpsonPrintCommand();

  void log(String s) => debugPrint('[hw] $s');

  testWidgets('finds the printer', (tester) async {
    log('SDK ${await EpsonEpos.sdkVersion()}');
    var found = await EpsonEpos.discover(portType: EpsonPortType.tcp, timeout: const Duration(seconds: 8));
    if (found.isEmpty && _target.isEmpty) {
      // A printer that's already paired often isn't advertising, so include paired devices.
      found = await EpsonEpos.discover(timeout: const Duration(seconds: 8), includeBondedDevices: true);
    }
    if (found.isEmpty && _target.isEmpty && defaultTargetPlatform == TargetPlatform.iOS) {
      // iOS lists only paired printers: show Apple's accessory picker (tap the printer on the phone).
      log('no printer found: pairing (tap the printer in the picker on the phone)');
      final paired = await EpsonEpos.pairBluetooth();
      log('paired $paired');
      found = await EpsonEpos.discover(portType: EpsonPortType.bluetooth, timeout: const Duration(seconds: 8));
    }
    for (final d in found) {
      log('found ${d.target} ${d.deviceName} ip=${d.ipAddress} mac=${d.macAddress} series=${d.series?.sdkName}');
    }
    if (_target.isNotEmpty) {
      device = found.firstWhere((d) => d.target == _target,
          orElse: () => fail('PRINTER_TARGET $_target not found; found ${found.map((d) => d.target)}'));
    } else {
      expect(found, isNotEmpty, reason: 'no printer found');
      device = found.firstWhere((d) => d.series != null, orElse: () => found.first);
    }
    expect(device.series, isNotNull, reason: 'unknown model ${device.deviceName}');
    log('using ${device.target} (${device.deviceName}, ${device.series!.sdkName})');
  });

  testWidgets('connects and reads status, info and settings', (tester) async {
    printer = await EpsonPrinter.connect(device.target, series: device.series!, timeout: const Duration(seconds: 15));
    final status = await printer.status();
    log('status: $status');
    expect(status.connected, isTrue);

    log('admin="${await printer.admin()}" location="${await printer.location()}"');
    if (device.target.startsWith('TCP')) log('network: ${await printer.networkStatus()}');

    final info = await printer.information();
    log('information keys: ${info.keys.toList()}');
    expect(info, isNotEmpty);

    final settings = await printer.settings();
    log('settings: width=${settings.paperWidth} density=${settings.printDensity} speed=${settings.printSpeed}');

    final ex = await printer.settingsEx();
    log('settingsEx keys: ${ex.keys.toList()}');
    expect(ex, isNotEmpty);

    for (final counter in EpsonMaintenanceCounter.values) {
      try {
        log('maintenance ${counter.sdkName}: ${await printer.maintenanceCounter(counter)}');
      } catch (e) {
        log('maintenance ${counter.sdkName}: $e');
      }
    }
  });

  testWidgets('monitors status', (tester) async {
    final events = <EpsonPrinterEventInfo>[];
    final sub = printer.events.listen(events.add);
    await printer.startMonitor();
    await Future<void>.delayed(const Duration(seconds: 3));
    await printer.stopMonitor();
    await sub.cancel();
    log('events while monitoring: $events');
  });

  testWidgets('prints a receipt with the fixed commands', (tester) async {
    final status = await printer.status();
    expect(status.online, isTrue, reason: 'printer offline: $status');
    final result = await printer.print([
      c.addTextAlign(EpsonAlign.center),
      c.addTextStyle(bold: true), // the call that failed on iOS (nulls for the rest)
      c.addTextSize(2, 2),
      c.addText('epson_epos\n'),
      c.addTextSize(1, 1),
      c.addTextStyle(), // reset everything
      c.addText('Hardware test ${DateTime.now().toIso8601String().substring(0, 19)}\n'),
      c.addText('${device.deviceName} / ${device.series!.sdkName}\n'),
      c.addTextAlign(EpsonAlign.left),
      c.addTextStyle(underline: true),
      c.addText('Underlined\n'),
      c.addTextStyle(reverse: true),
      c.addText(' Reversed \n'),
      c.addTextStyle(),
      c.addFeedLine(1),
      c.addTextAlign(EpsonAlign.center),
      c.addBarcode('4901234567894', EpsonBarcodeType.ean13, hri: EpsonHri.below), // default width/height
      c.addFeedLine(1),
      c.addQrCode('https://example.com/epson_epos'),
      c.addFeedLine(1),
      c.addSymbol('PDF417 default size', EpsonSymbolType.pdf417Standard), // all defaults
      c.addFeedLine(1),
      c.addCut(EpsonCutType.cutFeed),
    ], timeout: const Duration(seconds: 30));
    log('print: success=${result.success} code=${result.codeName} job=${result.printJobId}');
    expect(result.success, isTrue);

    final id = result.printJobId;
    if (id != null && id.isNotEmpty) {
      final job = await printer.printJobStatus(id);
      log('job status: ${job.codeName}');
    }
  });

  testWidgets('prints two jobs in one transaction', (tester) async {
    await printer.transaction(() async {
      for (final n in [1, 2]) {
        final r = await printer.print([c.addText('Transaction job $n\n'), if (n == 2) c.addCut(EpsonCutType.cutFeed)]);
        expect(r.success, isTrue);
      }
    });
  });

  testWidgets('disconnects', (tester) async {
    await printer.disconnect();
  });

}
