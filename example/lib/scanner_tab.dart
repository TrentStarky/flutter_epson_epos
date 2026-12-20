import 'dart:async';

import 'package:epson_epos/epson_epos.dart';
import 'package:material_ui/material_ui.dart';

import 'main.dart';

/// A barcode scanner or card reader connected through an Epson device (e.g. a TM-i
/// printer or DM-D display): shows each scan or swipe.
class ScannerTab extends StatefulWidget {
  const ScannerTab({super.key});

  @override
  State<ScannerTab> createState() => _ScannerTabState();
}

class _ScannerTabState extends State<ScannerTab> with TabConsole, AutomaticKeepAliveClientMixin {
  bool _cardReader = false;
  EpsonConnectedDevice? _device;
  StreamSubscription<EpsonDeviceEvent>? _events;

  @override
  bool get wantKeepAlive => true;

  Future<void> _connect(EpsonDevice found) => run('Connect', () async {
        final EpsonConnectedDevice device =
            _cardReader ? await EpsonMsr.connect(found.target) : await EpsonBarcodeScanner.connect(found.target);
        _events = device.events.listen((e) => switch (e) {
              EpsonScanned(:final data) => say('scanned: $data'),
              EpsonCardSwiped(:final data) => say('card: ${data.accountNumber ?? data.track2 ?? '(no data)'}'),
              _ => say('event: $e'),
            });
        setState(() => _device = device);
        return device;
      });

  Future<void> _disconnect(EpsonConnectedDevice device) async {
    await _events?.cancel();
    setState(() => _device = null);
    await device.disconnect();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final device = _device;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (device == null) ...[
          SwitchListTile(
            title: const Text('Card reader (MSR)'),
            subtitle: const Text('Off: barcode scanner'),
            value: _cardReader,
            onChanged: (v) => setState(() => _cardReader = v),
          ),
          DevicePicker(
            key: ValueKey(_cardReader),
            deviceType: _cardReader ? EpsonDeviceType.msr : EpsonDeviceType.scanner,
            onPick: _connect,
            enabled: !busy,
          ),
        ] else
          ListTile(
            leading: Icon(device is EpsonMsr ? Icons.credit_card : Icons.qr_code_scanner),
            title: Text(device.target),
            subtitle: const Text('Waiting for scans…'),
            trailing: TextButton(onPressed: () => _disconnect(device), child: const Text('Disconnect')),
          ),
        if (busy) const LinearProgressIndicator(),
        const Divider(),
        logView(),
      ],
    );
  }

  @override
  void dispose() {
    _events?.cancel();
    _device?.disconnect();
    super.dispose();
  }
}
