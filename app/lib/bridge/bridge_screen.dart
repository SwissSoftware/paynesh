import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../admin/printers_api.dart' show usbIdentityLabel;
import '../station/station_devices.dart' show KeepAwake;
import 'bridge_api.dart';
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
/// print-bridge "Print bridge screen"): prints the server's jobs on the USB
/// printers paired with this device while it is open, one loop per printer,
/// and keeps the display awake. Needs no staff login: the bridge tokens are
/// its credentials.
class BridgeScreen extends StatefulWidget {
  const BridgeScreen({
    super.key,
    required this.setup,
    required this.baseUrl,
    required this.keepAwake,
    this.pollInterval = const Duration(seconds: 2),
  });

  static const route = '/bridge';

  final BridgeSetup setup;
  final String Function() baseUrl;
  final KeepAwake keepAwake;
  final Duration pollInterval;

  @override
  State<BridgeScreen> createState() => _BridgeScreenState();
}

class _BridgeScreenState extends State<BridgeScreen> {
  List<BridgeLoop>? _loops;
  late final AppLifecycleListener _lifecycle;

  /// The screen was hidden (another tab, minimized, app in the background):
  /// browsers slow down hidden tabs, so tickets may have printed late.
  bool _wasHidden = false;

  @override
  void initState() {
    super.initState();
    widget.keepAwake.enable();
    _lifecycle = AppLifecycleListener(onHide: () => setState(() => _wasHidden = true));
    _start();
  }

  Future<void> _start() async {
    List<PairedPrinter> printers;
    try {
      printers = await widget.setup.store.list();
    } catch (_) {
      printers = const [];
    }
    if (!mounted) return;
    final api = BridgeApi(baseUrl: widget.baseUrl, httpClient: widget.setup.httpClient);
    setState(() {
      _loops = [
        for (final p in printers)
          BridgeLoop(printer: p, api: api, port: widget.setup.port, pollInterval: widget.pollInterval)
            ..addListener(_changed)
            ..start(),
      ];
    });
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  /// Forgets a printer that was deleted or paired with another device.
  Future<void> _forget(BridgeLoop loop) async {
    await widget.setup.store.remove(loop.printer.printerId);
    loop.dispose();
    if (mounted) setState(() => _loops = [...?_loops]..remove(loop));
  }

  @override
  void dispose() {
    for (final loop in _loops ?? const <BridgeLoop>[]) {
      loop.dispose();
    }
    _lifecycle.dispose();
    widget.keepAwake.disable();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final loops = _loops;
    final error = TextStyle(color: Theme.of(context).colorScheme.error);
    return Scaffold(
      appBar: AppBar(title: const Text('Print bridge')),
      body: loops == null
          ? const Center(child: CircularProgressIndicator())
          : loops.isEmpty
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
                  title: Text('Keep this screen open and visible'),
                  subtitle: Text('The USB printers below print only while it is open.'),
                ),
                if (_wasHidden)
                  ListTile(
                    key: const Key('bridge-hidden-warning'),
                    leading: Icon(Icons.warning_amber, color: error.color),
                    title: Text('This screen was in the background', style: error),
                    subtitle: const Text(
                      'Browsers slow down hidden tabs, so tickets may print late. Keep this tab visible, '
                      'best in a window of its own.',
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
