import 'package:epson_epos/epson_epos.dart';
import 'package:material_ui/material_ui.dart';

import 'display_tab.dart';
import 'printer_tab.dart';
import 'scanner_tab.dart';

/// Example and smoke-test harness: one tab per kind of device.
void main() => runApp(const ExampleApp());

class ExampleApp extends StatelessWidget {
  const ExampleApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'epson_epos example',
        theme: ThemeData(colorSchemeSeed: Colors.indigo),
        home: DefaultTabController(
          length: 3,
          child: Scaffold(
            appBar: AppBar(
              title: const Text('epson_epos example'),
              bottom: const TabBar(tabs: [
                Tab(icon: Icon(Icons.print), text: 'Printer'),
                Tab(icon: Icon(Icons.tv), text: 'Display'),
                Tab(icon: Icon(Icons.qr_code_scanner), text: 'Scanner'),
              ]),
            ),
            body: const TabBarView(children: [PrinterTab(), DisplayTab(), ScannerTab()]),
          ),
        ),
      );
}

/// A busy flag and a log, shared by the tabs.
mixin TabConsole<T extends StatefulWidget> on State<T> {
  bool busy = false;
  final List<String> log = [];

  void say(String line) {
    if (!mounted) return;
    setState(() => log.insert(0, '${TimeOfDay.now().format(context)}  $line'));
  }

  /// Runs [action], logging its result or error.
  Future<void> run(String label, Future<Object?> Function() action) async {
    setState(() => busy = true);
    try {
      final result = await action();
      say(result == null ? '$label: done' : '$label: $result');
    } catch (e) {
      say('$label failed: $e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget logView() => Expanded(
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          children: [for (final line in log) Text(line, style: const TextStyle(fontFamily: 'monospace', fontSize: 12))],
        ),
      );
}

/// Discovers devices of [deviceType] and lets the user pick one.
class DevicePicker extends StatefulWidget {
  const DevicePicker({super.key, required this.deviceType, required this.onPick, this.enabled = true});

  final EpsonDeviceType? deviceType;
  final ValueChanged<EpsonDevice> onPick;
  final bool enabled;

  @override
  State<DevicePicker> createState() => _DevicePickerState();
}

class _DevicePickerState extends State<DevicePicker> {
  EpsonPortType _portType = EpsonPortType.all;
  List<EpsonDevice> _found = [];
  bool _searching = false;
  bool _searched = false;
  String? _error;

  Future<void> _discover() async {
    setState(() {
      _searching = true;
      _error = null;
    });
    try {
      final found = await EpsonEpos.discover(portType: _portType, deviceType: widget.deviceType);
      setState(() {
        _found = found;
        _searched = true;
      });
    } catch (e) {
      setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(
              spacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                DropdownButton<EpsonPortType>(
                  value: _portType,
                  items: [
                    for (final t in [EpsonPortType.all, EpsonPortType.tcp, EpsonPortType.bluetooth, EpsonPortType.usb])
                      DropdownMenuItem(value: t, child: Text(t.name)),
                  ],
                  onChanged: _searching ? null : (t) => setState(() => _portType = t!),
                ),
                FilledButton(onPressed: _searching ? null : _discover, child: const Text('Discover')),
                OutlinedButton(onPressed: _searching ? EpsonEpos.stopDiscovery : null, child: const Text('Stop')),
              ],
            ),
          ),
          if (_searching) const LinearProgressIndicator(),
          if (_error != null) Padding(padding: const EdgeInsets.all(12), child: Text(_error!)),
          if (_searched && !_searching && _error == null && _found.isEmpty)
            const Padding(padding: EdgeInsets.all(12), child: Text('No devices found.')),
          for (final d in _found)
            ListTile(
              dense: true,
              title: Text(d.deviceName ?? 'Unknown model'),
              subtitle: Text('${d.series?.sdkName ?? d.deviceType?.sdkName ?? '?'} • ${d.target}'),
              trailing: TextButton(onPressed: widget.enabled ? () => widget.onPick(d) : null, child: const Text('Connect')),
            ),
        ],
      );
}
