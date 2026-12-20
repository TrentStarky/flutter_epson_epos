import 'dart:async';

import 'package:epson_epos/epson_epos.dart';
import 'package:material_ui/material_ui.dart';

import 'main.dart';

/// The typed printer API: connect, print a showcase receipt, status, monitoring and events.
class PrinterTab extends StatefulWidget {
  const PrinterTab({super.key});

  @override
  State<PrinterTab> createState() => _PrinterTabState();
}

class _PrinterTabState extends State<PrinterTab> with TabConsole, AutomaticKeepAliveClientMixin {
  EpsonPrinter? _printer;
  StreamSubscription<EpsonPrinterEventInfo>? _events;
  bool _monitoring = false;

  @override
  bool get wantKeepAlive => true;

  Future<void> _connect(EpsonDevice device) => run('Connect', () async {
        final series = device.series;
        if (series == null) throw StateError('Unknown series for ${device.deviceName}');
        await _disconnect();
        final printer = await EpsonPrinter.connect(device.target, series: series);
        _events = printer.events.listen((e) => say('event: $e'));
        setState(() => _printer = printer);
        return printer;
      });

  Future<void> _disconnect() async {
    final printer = _printer;
    if (printer == null) return;
    await _events?.cancel();
    setState(() {
      _printer = null;
      _monitoring = false;
    });
    await printer.disconnect();
  }

  /// A receipt that exercises most command kinds.
  List<Map<String, dynamic>> _showcase(EpsonPrinter printer) {
    const c = EpsonPrintCommand();
    return [
      c.addTextAlign(EpsonAlign.center),
      c.addTextSize(2, 2),
      c.addTextStyle(bold: true),
      c.addText('epson_epos\n'),
      c.addTextStyle(bold: false),
      c.addTextSize(1, 1),
      c.addText('${DateTime.now()}\n'),
      c.addFeedUnit(10),
      c.addTextAlign(EpsonAlign.left),
      c.addText('Target  ${printer.target}\n'),
      c.addText('Series  ${printer.series.sdkName}\n'),
      c.addHLine(0, 400, style: EpsonLineStyle.thin),
      c.addFeedLine(1),
      c.addTextAlign(EpsonAlign.center),
      c.addBarcode('4901234567894', EpsonBarcodeType.ean13, hri: EpsonHri.below, width: 2, height: 60),
      c.addFeedLine(1),
      c.addQrCode('https://github.com/epson', size: 5),
      c.addFeedLine(3),
      c.addCut(EpsonCutType.cutFeed),
    ];
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final printer = _printer;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (printer == null)
          DevicePicker(deviceType: EpsonDeviceType.printer, onPick: _connect, enabled: !busy)
        else ...[
          ListTile(
            leading: const Icon(Icons.print),
            title: Text(printer.target),
            subtitle: Text(printer.series.sdkName),
            trailing: TextButton(onPressed: busy ? null : _disconnect, child: const Text('Disconnect')),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              FilledButton(
                onPressed: busy ? null : () => run('Print', () => printer.print(_showcase(printer))),
                child: const Text('Print showcase'),
              ),
              OutlinedButton(onPressed: busy ? null : () => run('Status', printer.status), child: const Text('Status')),
              OutlinedButton(
                onPressed: busy
                    ? null
                    : () => run(_monitoring ? 'Stop monitor' : 'Start monitor', () async {
                          _monitoring ? await printer.stopMonitor() : await printer.startMonitor();
                          setState(() => _monitoring = !_monitoring);
                          return null;
                        }),
                child: Text(_monitoring ? 'Stop monitor' : 'Monitor'),
              ),
              OutlinedButton(onPressed: busy ? null : () => run('Open drawer', printer.forcePulse), child: const Text('Open drawer')),
              OutlinedButton(onPressed: busy ? null : () => run('Settings', printer.settings), child: const Text('Settings')),
              OutlinedButton(
                onPressed: busy ? null : () => run('Info', () async => (await printer.information()).keys.join(', ')),
                child: const Text('Info'),
              ),
            ]),
          ),
        ],
        if (busy) const LinearProgressIndicator(),
        const Divider(),
        logView(),
      ],
    );
  }

  @override
  void dispose() {
    _events?.cancel();
    _printer?.disconnect();
    super.dispose();
  }
}
