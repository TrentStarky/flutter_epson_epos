import 'package:epson_epos/epson_epos.dart';
import 'package:flutter/material.dart';

/// Smoke-test harness: discover printers, then print a test receipt.
void main() => runApp(const MaterialApp(home: PrinterPage()));

class PrinterPage extends StatefulWidget {
  const PrinterPage({super.key});

  @override
  State<PrinterPage> createState() => _PrinterPageState();
}

class _PrinterPageState extends State<PrinterPage> {
  EpsonEPOSPortType _portType = EpsonEPOSPortType.ALL;
  List<EpsonPrinterModel> _printers = [];
  bool _busy = false;
  String _log = '';

  Future<void> _run(String label, Future<Object?> Function() action) async {
    setState(() {
      _busy = true;
      _log = '$label…';
    });
    try {
      final result = await action();
      setState(() => _log = '$label: $result');
    } catch (e) {
      setState(() => _log = '$label failed: $e');
    } finally {
      setState(() => _busy = false);
    }
  }

  Future<void> _discover() => _run('Discover', () async {
        final found = await EpsonEPOS.onDiscovery(type: _portType) ?? [];
        setState(() => _printers = found);
        return '${found.length} printer(s)';
      });

  Future<void> _print(EpsonPrinterModel printer) => _run('Print', () {
        final c = EpsonEPOSCommand();
        return EpsonEPOS.onPrint(printer, [
          c.addTextAlign(EpsonEPOSTextAlign.CENTER),
          c.addTextStyle(bold: true),
          c.addTextSize(2, 2),
          c.append('epson_epos\n'),
          c.addTextSize(1, 1),
          c.addTextStyle(bold: false),
          c.append('Test receipt\n${DateTime.now()}\n'),
          c.addTextAlign(EpsonEPOSTextAlign.LEFT),
          c.append('Model:  ${printer.model}\n'),
          c.append('Series: ${printer.series}\n'),
          c.append('Target: ${printer.target}\n'),
          c.addFeedLine(3),
          c.addCut(EpsonEPOSCut.CUT_FEED),
        ]);
      });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('epson_epos example')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                DropdownButton<EpsonEPOSPortType>(
                  value: _portType,
                  items: EpsonEPOSPortType.values
                      .map((t) => DropdownMenuItem(value: t, child: Text(t.name)))
                      .toList(),
                  onChanged: _busy ? null : (t) => setState(() => _portType = t!),
                ),
                const SizedBox(width: 12),
                FilledButton(
                  onPressed: _busy ? null : _discover,
                  child: const Text('Discover'),
                ),
                const SizedBox(width: 12),
                OutlinedButton(
                  onPressed: () => EpsonEPOS.onCancelDiscovery(),
                  child: const Text('Cancel'),
                ),
              ],
            ),
          ),
          if (_busy) const LinearProgressIndicator(),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(_log),
          ),
          Expanded(
            child: ListView(
              children: [
                for (final p in _printers)
                  ListTile(
                    title: Text(p.model ?? 'Unknown model'),
                    subtitle: Text('${p.series ?? 'unknown series'} • ${p.target}'),
                    trailing: IconButton(
                      icon: const Icon(Icons.print),
                      onPressed: _busy || p.series == null ? null : () => _print(p),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
