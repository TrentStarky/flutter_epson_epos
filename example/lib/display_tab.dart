import 'package:epson_epos/epson_epos.dart';
import 'package:material_ui/material_ui.dart';

import 'main.dart';

/// A customer display: connect, then show two lines of text.
class DisplayTab extends StatefulWidget {
  const DisplayTab({super.key});

  @override
  State<DisplayTab> createState() => _DisplayTabState();
}

class _DisplayTabState extends State<DisplayTab> with TabConsole, AutomaticKeepAliveClientMixin {
  EpsonDisplayModel _model = EpsonDisplayModel.d30;
  EpsonLineDisplay? _display;
  final _line1 = TextEditingController(text: 'Welcome!');
  final _line2 = TextEditingController(text: 'Total     \$12.50');

  @override
  bool get wantKeepAlive => true;

  Future<void> _connect(EpsonDevice device) => run('Connect', () async {
        final display = await EpsonLineDisplay.connect(device.target, model: _model);
        setState(() => _display = display);
        return display;
      });

  Future<void> _show(EpsonLineDisplay display) => run('Show', () {
        const d = EpsonDisplayCommand();
        return display.show([
          d.initialize(),
          d.text(_line1.text, x: 1, y: 1),
          d.text(_line2.text, x: 1, y: 2),
        ]);
      });

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final display = _display;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (display == null) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: DropdownButton<EpsonDisplayModel>(
              value: _model,
              items: [for (final m in EpsonDisplayModel.values) DropdownMenuItem(value: m, child: Text(m.sdkName))],
              onChanged: (m) => setState(() => _model = m!),
            ),
          ),
          DevicePicker(deviceType: EpsonDeviceType.display, onPick: _connect, enabled: !busy),
        ] else ...[
          ListTile(
            leading: const Icon(Icons.tv),
            title: Text(display.target),
            subtitle: Text(display.model.sdkName),
            trailing: TextButton(
              onPressed: busy
                  ? null
                  : () async {
                      setState(() => _display = null);
                      await display.disconnect();
                    },
              child: const Text('Disconnect'),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Column(children: [
              TextField(controller: _line1, decoration: const InputDecoration(labelText: 'Line 1')),
              TextField(controller: _line2, decoration: const InputDecoration(labelText: 'Line 2')),
              const SizedBox(height: 8),
              Wrap(spacing: 8, children: [
                FilledButton(onPressed: busy ? null : () => _show(display), child: const Text('Show')),
                OutlinedButton(
                  onPressed: busy ? null : () => run('Clock', () => display.show([const EpsonDisplayCommand().showClock()])),
                  child: const Text('Clock'),
                ),
              ]),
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
    _display?.disconnect();
    _line1.dispose();
    _line2.dispose();
    super.dispose();
  }
}
