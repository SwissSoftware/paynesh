import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../admin/printers_api.dart' show usbIdentityLabel;
import '../station/station_devices.dart' show KeepAwake;
import 'bridge_controller.dart';
import 'bridge_loop.dart';
import 'bridge_store.dart';
import 'escpos_status.dart';
import 'usb_printer_port.dart';

/// The USB printers and bridge tokens of this device; tests pass fakes.
class BridgeSetup {
  BridgeSetup({required this.store, required this.port, this.httpClient});

  factory BridgeSetup.platform() => BridgeSetup(store: BridgeStore.forPlatform(), port: UsbPrinterPort.forPlatform());

  final BridgeStore store;
  final UsbPrinterPort port;

  /// For the bridge requests; a new client when null.
  final http.Client? httpClient;
}

/// The Print bridge screen (change add-escpos-printers, design D10; spec
/// print-bridge "Print bridge screen"): shows the USB print loops and keeps
/// the display awake while open. Needs no staff login: bridge tokens are the
/// loops' credentials.
class BridgeScreen extends StatefulWidget {
  const BridgeScreen({
    super.key,
    required this.controller,
    required this.keepAwake,
  });

  static const route = '/bridge';

  final BridgeController controller;
  final KeepAwake keepAwake;

  @override
  State<BridgeScreen> createState() => _BridgeScreenState();
}

class _BridgeScreenState extends State<BridgeScreen> {
  late final AppLifecycleListener _lifecycle;

  /// The screen was hidden (another tab, minimized, app in the background):
  /// browsers slow down hidden tabs, so tickets may have printed late.
  bool _wasHidden = false;

  @override
  void initState() {
    super.initState();
    widget.keepAwake.enable();
    _lifecycle = AppLifecycleListener(onHide: () => setState(() => _wasHidden = true));
  }

  /// Forgets a printer that was deleted or paired with another device.
  Future<void> _forget(BridgeLoop loop) => widget.controller.forget(loop);

  @override
  void dispose() {
    _lifecycle.dispose();
    widget.keepAwake.disable();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final loops = widget.controller.loops;
        final error = TextStyle(color: Theme.of(context).colorScheme.error);
        return Scaffold(
          appBar: AppBar(title: const Text('Print bridge')),
          body: loops.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'No USB printer is paired with this device. An admin pairs one on the Printers page.',
                      key: Key('bridge-empty'),
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(8),
                  children: [
                    const ListTile(
                      leading: Icon(Icons.info_outline),
                      title: Text('USB printing runs while the app is running'),
                      subtitle: Text(
                        'You do not need to keep this screen open. Keep the app in the foreground; '
                        'browsers may delay printing from hidden tabs.',
                      ),
                    ),
                    if (_wasHidden)
                      ListTile(
                        key: const Key('bridge-hidden-warning'),
                        leading: Icon(Icons.warning_amber, color: error.color),
                        title: Text('This screen was in the background', style: error),
                        subtitle: const Text(
                          'Browsers may slow down hidden tabs, so tickets can print late. Keep the app open '
                          'and the tab visible when possible.',
                        ),
                        trailing: IconButton(
                          tooltip: 'Dismiss',
                          icon: const Icon(Icons.close),
                          onPressed: () => setState(() => _wasHidden = false),
                        ),
                      ),
                    for (final loop in loops) _printer(loop, error),
                  ],
                ),
        );
      },
    );
  }

  Widget _printer(BridgeLoop loop, TextStyle error) {
    final p = loop.printer;
    final s = loop.state;
    final id = p.printerId;
    return Card(
      key: Key('bridge-printer-$id'),
      child: ListTile(
        leading: const Icon(Icons.usb),
        title: Text(p.name),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(usbIdentityLabel(p.usb)),
            if (s.removed) ...[
              Text(
                'This printer was deleted or paired with another device. This device no longer prints it.',
                key: Key('bridge-removed-$id'),
                style: error,
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  key: Key('bridge-forget-$id'),
                  onPressed: () => _forget(loop),
                  child: const Text('Remove from this device'),
                ),
              ),
            ] else ...[
              Text(
                'Status: ${s.status}${s.statusDetail == null ? '' : ': ${s.statusDetail}'}',
                key: Key('bridge-status-$id'),
                style: s.status == PrinterStates.ready ? TextStyle(color: Colors.green.shade700) : null,
              ),
              Text('Waiting: ${s.waiting}', key: Key('bridge-waiting-$id')),
              if (s.lastResult != null) Text(s.lastResult!, key: Key('bridge-last-$id')),
              if (s.serverError != null)
                Text(
                  'Server not reachable (${s.serverError}); trying again.',
                  key: Key('bridge-server-$id'),
                  style: error,
                ),
            ],
          ],
        ),
      ),
    );
  }
}
