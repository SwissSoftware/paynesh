import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/api_client.dart';
import '../bridge/bridge_store.dart';
import '../bridge/usb_printer_port.dart';
import '../orders/order_history_screen.dart' show formatTime;
import '../ui/phone_theme.dart';
import 'printers_api.dart';

/// Admin: the printers, with a test print. Each printer prints the lines of
/// the categories assigned to it and/or invoice receipts; a category may go to
/// several printers, and categories without a printer are not printed
/// (change printer-category-routing).
class PrintersScreen extends StatefulWidget {
  const PrintersScreen({
    super.key,
    required this.api,
    this.receipts = true,
    this.openUrl,
    this.usbPort,
    this.bridgeStore,
    this.onOpenBridge,
  });

  final PrintersApi api;

  /// The USB printers of this device; the platform's by default (change
  /// add-escpos-printers, design D9).
  final UsbPrinterPort? usbPort;

  /// The bridge tokens of this device; the platform's by default.
  final BridgeStore? bridgeStore;

  /// Opens the Print bridge screen; "Open print bridge" is shown when set and
  /// this device has a paired printer (design D10).
  final VoidCallback? onOpenBridge;

  /// Opens a printer's web configuration; the system browser by default.
  final Future<bool> Function(Uri url)? openUrl;

  /// Whether the "receipts" switch is shown (feature `invoices`, spec
  /// ticket-printing "Printers and category routing"). Hiding it keeps the
  /// printer's stored setting.
  final bool receipts;

  @override
  State<PrintersScreen> createState() => _PrintersScreenState();
}

class _PrintersScreenState extends State<PrintersScreen> {
  List<PrinterData>? _printers;
  List<PrinterCategory> _unprinted = const [];
  bool _direct = true;
  String? _error;
  int? _testing;
  late final UsbPrinterPort _port =
      widget.usbPort ?? UsbPrinterPort.forPlatform();
  late final BridgeStore _store =
      widget.bridgeStore ?? BridgeStore.forPlatform();

  /// The USB printers connected to this device, and the printers paired here.
  List<UsbPrinterDevice> _devices = const [];
  List<PairedPrinter> _paired = const [];

  @override
  void initState() {
    super.initState();
    _load();
    _loadUsb();
  }

  Future<void> _loadUsb() async {
    List<UsbPrinterDevice> devices = const [];
    List<PairedPrinter> paired = const [];
    try {
      if (_port.supported) devices = await _port.list();
    } catch (_) {}
    try {
      paired = await _store.list();
    } catch (_) {}
    if (mounted) {
      setState(() {
        _devices = devices;
        _paired = paired;
      });
    }
  }

  void _say(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  /// The browser's chooser on web; on Android every connected printer is
  /// listed already.
  Future<void> _requestUsb() async {
    final device = await _port.requestNew();
    if (device == null || !mounted) return;
    await _loadUsb();
    await _addUsb(device);
  }

  Future<void> _addUsb(UsbPrinterDevice device) => _openForm(null, null, (
    connection: PrinterConnection.usb,
    port: null,
    usb: device.identity,
  ));

  /// A USB printer of this device for "Pair again": the browser's chooser,
  /// the only connected one, or one picked from a list.
  Future<UsbPrinterDevice?> _chooseUsb() async {
    if (_port.chooser) return _port.requestNew();
    final devices = await _port.list();
    if (devices.isEmpty) {
      _say('No USB printer is connected to this device');
      return null;
    }
    if (devices.length == 1 || !mounted) return devices.first;
    return showDialog<UsbPrinterDevice>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Which USB printer?'),
        children: [
          for (final (i, d) in devices.indexed)
            SimpleDialogOption(
              key: Key('usb-choose-$i'),
              onPressed: () => Navigator.pop(context, d),
              child: Text('${d.name} · ${usbIdentityLabel(d.identity)}'),
            ),
        ],
      ),
    );
  }

  /// Pairs [printer] with this device; the device it was paired with stops
  /// printing it (spec print-bridge "Pair again on another device").
  Future<bool> _pairAgain(PrinterData printer) async {
    final device = await _chooseUsb();
    if (device == null) return false;
    try {
      final token = await widget.api.pair(printer.id, device.identity);
      await _store.save(
        PairedPrinter(
          printerId: printer.id,
          name: printer.name,
          token: token,
          usb: device.identity,
        ),
      );
    } on ApiError catch (e) {
      _say(e.message);
      return false;
    }
    _say('${printer.name} is paired with this device');
    await _loadUsb();
    return true;
  }

  bool _pairedHere(int printerId) =>
      _paired.any((p) => p.printerId == printerId);

  /// "USB printers on this device" (design D9), or why there are none.
  List<Widget> _usbSection() {
    if (!_port.supported) {
      return [
        ListTile(
          key: const Key('usb-unsupported'),
          leading: const Icon(Icons.usb_off),
          title: const Text('USB printers'),
          subtitle: Text(_port.unsupportedHint),
        ),
      ];
    }
    final request = _port.chooser
        ? TextButton(
            key: const Key('usb-request'),
            onPressed: _requestUsb,
            child: const Text('USB printer on this device'),
          )
        : null;
    // On phones the button does not fit next to the title (spec
    // phone-usability, "No horizontal overflow on phones").
    final phone = isPhone(context);
    return [
      ListTile(
        key: const Key('usb-section'),
        leading: const Icon(Icons.usb),
        title: const Text('USB printers on this device'),
        subtitle: _devices.isEmpty
            ? const Text('No USB printer connected or allowed yet')
            : null,
        trailing: phone ? null : request,
      ),
      if (phone && request != null)
        Padding(
          padding: const EdgeInsets.only(left: 56, right: 16),
          child: Align(alignment: AlignmentDirectional.centerStart, child: request),
        ),
      for (final (i, d) in _devices.indexed)
        ListTile(
          key: Key('usb-device-$i'),
          contentPadding: const EdgeInsets.only(left: 56, right: 16),
          title: Text(d.name),
          subtitle: Text(
            [
              usbIdentityLabel(d.identity),
              for (final p in _paired)
                if (usbMatches(d.identity, p.usb)) 'Paired: ${p.name}',
            ].join(' · '),
          ),
          trailing: TextButton(
            key: Key('usb-add-$i'),
            onPressed: () => _addUsb(d),
            child: const Text('Add'),
          ),
        ),
      if (_paired.isNotEmpty)
        const Padding(
          padding: EdgeInsets.only(left: 56, right: 16, bottom: 8),
          child: Text(
            'Paired USB printers print automatically while this app is running. '
            'Keep the app in the foreground; hidden browser tabs may delay printing.',
          ),
        ),
      if (_paired.isNotEmpty && widget.onOpenBridge != null)
        Padding(
          padding: const EdgeInsets.only(left: 56),
          child: Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('open-bridge'),
              onPressed: widget.onOpenBridge,
              icon: const Icon(Icons.print_outlined),
              label: const Text('Open print bridge'),
            ),
          ),
        ),
    ];
  }

  Future<void> _load() async {
    try {
      final list = await widget.api.list();
      if (mounted) {
        setState(() {
          _printers = list.printers;
          _unprinted = list.unprintedCategories;
          _direct = list.directPrinting;
          _error = null;
        });
      }
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _openForm([
    PrinterData? printer,
    String? address,
    ({String connection, int? port, UsbIdentity? usb})? prefill,
  ]) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _PrinterFormDialog(
        api: widget.api,
        printer: printer,
        printers: _printers ?? const [],
        receipts: widget.receipts,
        address: address,
        connection: prefill?.connection,
        port: prefill?.port,
        usb: prefill?.usb,
        bridgeStore: _store,
        onPairAgain: printer != null && printer.isUsb && _port.supported
            ? () => _pairAgain(printer)
            : null,
      ),
    );
    if (saved == true) {
      await _load();
      await _loadUsb();
    }
  }

  /// Searches the network for printers; "Add" on a found printer opens the
  /// printer form with its address (change add-printer-discovery).
  Future<void> _search() async {
    final found = await showDialog<FoundPrinter>(
      context: context,
      builder: (_) => _SearchDialog(
        api: widget.api,
        openUrl:
            widget.openUrl ??
            (url) => launchUrl(url, webOnlyWindowName: '_blank'),
      ),
    );
    if (found == null || !mounted) return;
    if (found.state == FoundState.escposReady) {
      await _openForm(
        null,
        printerHost(found.address).replaceFirst(RegExp(r':\d+$'), ''),
        (
          connection: PrinterConnection.escpos,
          port: PrinterConnection.defaultEscposPort,
          usb: null,
        ),
      );
    } else {
      await _openForm(null, found.address);
    }
  }

  Future<void> _test(PrinterData printer) async {
    setState(() => _testing = printer.id);
    String message;
    try {
      final error = await widget.api.testPrint(printer.id);
      message = error == null
          ? 'Test print sent to ${printer.name}'
          : 'Test print on ${printer.name} failed: $error';
    } on ApiError catch (e) {
      message = e.message;
    } finally {
      if (mounted) setState(() => _testing = null);
    }
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final printers = _printers;
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('printer-add'),
        onPressed: () => _openForm(),
        icon: const Icon(Icons.add),
        label: const Text('Add printer'),
      ),
      body: _error != null
          ? Center(child: Text(_error!))
          : printers == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.only(bottom: 88),
              children: [
                if (_direct)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        key: const Key('printer-search'),
                        onPressed: _search,
                        icon: const Icon(Icons.wifi_find),
                        label: const Text('Find printers in the network'),
                      ),
                    ),
                  )
                else
                  const ListTile(
                    key: Key('printer-needs-device'),
                    leading: Icon(Icons.info_outline),
                    title: Text('Printing needs a device in the restaurant'),
                    subtitle: Text(
                      'This installation runs in the cloud and cannot search for network printers. '
                      'USB printers paired to a running device remain available to this business and can be test-printed here.',
                    ),
                  ),
                ..._usbSection(),
                if (_unprinted.isNotEmpty)
                  ListTile(
                    key: const Key('printer-unprinted'),
                    leading: const Icon(Icons.info_outline),
                    title: Text(
                      'Not printed: ${_unprinted.map((c) => c.name).join(', ')}',
                    ),
                    subtitle: const Text(
                      'No active printer prints these categories. Assign them to a printer '
                      'if their tickets are needed.',
                    ),
                  ),
                for (final p in printers)
                  ListTile(
                    key: Key('printer-${p.name}'),
                    leading: Icon(
                      p.printsReceipts && !p.printsTickets
                          ? Icons.receipt_long
                          : Icons.print_outlined,
                    ),
                    title: Text(
                      p.name,
                      style: p.active
                          ? null
                          : const TextStyle(
                              decoration: TextDecoration.lineThrough,
                            ),
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          [
                            '${_where(p)}${p.active ? '' : ' · inactive'}',
                            if (p.isUsb)
                              _pairedHere(p.id)
                                  ? 'Paired with this device'
                                  : 'Paired with another device',
                            _prints(p),
                            for (final s in p.stations)
                              '${s.name}: ${s.lastSeenAt == null ? 'never connected' : 'last seen ${formatTime(s.lastSeenAt!)}'}',
                          ].join('\n'),
                          key: Key('printer-info-${p.name}'),
                        ),
                        if (p.active && (_direct || p.isUsb))
                          Text(
                            'Status: ${p.status}${p.statusDetail == null ? '' : ': ${p.statusDetail}'}',
                            key: Key('printer-status-${p.name}'),
                            style: _statusStyle(context, p.status),
                          ),
                      ],
                    ),
                    isThreeLine: true,
                    onTap: () => _openForm(p),
                    trailing: !_direct && !p.isUsb
                        ? null
                        : TextButton.icon(
                            key: Key('printer-test-${p.name}'),
                            onPressed: _testing == null ? () => _test(p) : null,
                            icon: _testing == p.id
                                ? const SizedBox.square(
                                    dimension: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.print),
                            label: const Text('Test print'),
                          ),
                  ),
              ],
            ),
    );
  }
}

/// Green for "ready", which is easy to read in light and dark theme; the
/// error color for a problem; plain for "unknown" (change
/// redirect-open-tickets, design D7).
TextStyle? _statusStyle(BuildContext context, String status) =>
    switch (status) {
      'ready' => TextStyle(color: Colors.green.shade700),
      'unknown' => null,
      _ => TextStyle(color: Theme.of(context).colorScheme.error),
    };

/// An address without scheme, trailing slash, and port 80, in lower case, for
/// comparing (as on the server, design D3).
String printerHost(String address) {
  var a = address.trim().toLowerCase().replaceFirst(RegExp(r'^https?://'), '');
  if (a.endsWith('/')) a = a.substring(0, a.length - 1);
  return a.endsWith(':80') ? a.substring(0, a.length - 3) : a;
}

/// Whether [address] is an IPv4 address outside 10.0.0.0/8, 172.16.0.0/12,
/// and 192.168.0.0/16, as the printer search sees private networks. Host
/// names are not IPv4 addresses.
bool isPublicIpv4(String address) {
  final m = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})(:\d+)?$')
      .firstMatch(printerHost(address));
  if (m == null) return false;
  final o = [for (var i = 1; i <= 4; i++) int.parse(m.group(i)!)];
  if (o.any((x) => x > 255)) return false;
  final private =
      o[0] == 10 ||
      (o[0] == 172 && o[1] >= 16 && o[1] <= 31) ||
      (o[0] == 192 && o[1] == 168);
  return !private;
}

/// Where the printer is: "192.168.1.50 · local_printer" (Epson),
/// "192.168.1.120:9100 · ESC/POS", or "USB on a device · 36FC:8002", plus the
/// paper width when it is not 80 mm.
String _where(PrinterData p) {
  final where = switch (p.connection) {
    PrinterConnection.epos => '${p.address} · ${p.deviceId}',
    PrinterConnection.escpos =>
      '${p.address}:${p.port ?? PrinterConnection.defaultEscposPort} · ESC/POS',
    PrinterConnection.usb => [
      'USB on a device',
      if (p.usb != null) usbIdentityLabel(p.usb!),
    ].join(' · '),
    _ => [
      PrinterConnection.label(p.connection),
      if (p.address.isNotEmpty) p.address,
    ].join(' · '),
  };
  return p.paperWidth == 80 ? where : '$where · ${p.paperWidth} mm';
}

/// "Tickets: Pizza, Dessert · Receipts", or "Prints nothing".
String _prints(PrinterData p) {
  final parts = [
    if (p.printsTickets)
      'Tickets: ${p.categories.isEmpty ? 'no categories' : p.categories.map((c) => c.name).join(', ')}',
    if (p.printsReceipts) 'Receipts',
  ];
  return parts.isEmpty ? 'Prints nothing' : parts.join(' · ');
}

class _PrinterFormDialog extends StatefulWidget {
  const _PrinterFormDialog({
    required this.api,
    this.printer,
    required this.printers,
    required this.receipts,
    this.address,
    this.connection,
    this.port,
    this.usb,
    this.bridgeStore,
    this.onPairAgain,
  });

  /// Keeps the bridge token of a new USB printer on this device.
  final BridgeStore? bridgeStore;

  /// Pairs the USB printer with this device; true when paired.
  final Future<bool> Function()? onPairAgain;

  /// The connection of a new printer found by the search or on this device.
  final String? connection;

  /// The port of a new ESC/POS printer found by the search.
  final int? port;

  /// The USB printer on this device that a new USB printer is paired with.
  final UsbIdentity? usb;

  /// All printers, for the address warnings and the open-ticket targets.
  final List<PrinterData> printers;

  final bool receipts;

  /// The address of a new printer found by the search.
  final String? address;

  final PrintersApi api;
  final PrinterData? printer;

  @override
  State<_PrinterFormDialog> createState() => _PrinterFormDialogState();
}

class _PrinterFormDialogState extends State<_PrinterFormDialog> {
  late final _name = TextEditingController(text: widget.printer?.name);
  late final _address = TextEditingController(
    text: widget.printer?.address ?? widget.address,
  );
  late final _deviceId = TextEditingController(
    text: widget.printer?.deviceId ?? 'local_printer',
  );
  late bool _printsTickets = widget.printer?.printsTickets ?? true;
  late bool _printsReceipts = widget.printer?.printsReceipts ?? false;
  late final Set<int> _categoryIds = {
    for (final c in widget.printer?.categories ?? const []) c.id,
  };
  late bool _active = widget.printer?.active ?? true;
  late String _connection =
      widget.printer?.connection ?? widget.connection ?? PrinterConnection.epos;
  late final _port = TextEditingController(
    text:
        '${widget.printer?.port ?? widget.port ?? PrinterConnection.defaultEscposPort}',
  );
  late int _paperWidth = widget.printer?.paperWidth ?? 80;
  List<PrinterCategory>? _categories;
  Map<String, String> _fieldErrors = {};
  String? _error;
  bool _busy = false;

  bool get _isNew => widget.printer == null;

  /// The connection a newer server reported, which this app cannot edit; it
  /// is left as it is when saving.
  bool get _unknownConnection => !PrinterConnection.known.contains(_connection);

  /// The USB printer of a USB connection: chosen on this device, or saved.
  UsbIdentity? get _usb => widget.usb ?? widget.printer?.usb;

  /// USB is offered only for a printer paired on a device (design D9): a new
  /// one chosen in "USB printers on this device", or one that already is USB.
  bool get _usbAvailable => widget.usb != null || widget.printer?.isUsb == true;

  /// The connection, port, and USB identity to send, or nulls to keep them.
  ({String? connection, int? port, UsbIdentity? usb}) get _connectionFields {
    if (_unknownConnection) return (connection: null, port: null, usb: null);
    return (
      connection: _connection,
      port: _connection == PrinterConnection.escpos
          ? int.tryParse(_port.text.trim())
          : null,
      usb: _connection == PrinterConnection.usb ? widget.usb : null,
    );
  }

  @override
  void initState() {
    super.initState();
    _address.addListener(() => setState(() {}));
    _loadCategories();
  }

  /// The form fields that show their own server error.
  static const _formFields = {
    'name',
    'address',
    'deviceId',
    'categoryIds',
    'port',
    'paperWidth',
    'connection',
  };

  /// Asks what happens to the printer's open tickets; null when cancelled
  /// (change redirect-open-tickets, design D7).
  Future<OpenTicketsChoice?> _chooseOpenTickets(
    OpenTicketsRequired asked, {
    required bool deleting,
  }) {
    final printer = widget.printer!;
    return showDialog<OpenTicketsChoice>(
      context: context,
      builder: (_) => _OpenTicketsDialog(
        printer: printer,
        asked: asked,
        deleting: deleting,
        targets: [
          for (final p in widget.printers)
            if (p.active && p.id != printer.id) p,
        ],
      ),
    );
  }

  /// The other printers with the same address.
  List<PrinterData> get _sameAddress {
    final host = printerHost(_address.text);
    if (host.isEmpty) return const [];
    return [
      for (final p in widget.printers)
        if (p.id != widget.printer?.id && printerHost(p.address) == host) p,
    ];
  }

  Future<void> _loadCategories() async {
    try {
      final categories = await widget.api.categories();
      if (mounted) setState(() => _categories = categories);
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _delete() async {
    final printer = widget.printer!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete ${printer.name}?'),
        content: const Text(
          'Tickets it already printed keep its name. Its categories are no longer printed '
          'unless another printer has them.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('printer-delete-confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      OpenTicketsChoice? choice;
      while (true) {
        final asked = await widget.api.delete(printer.id, openTickets: choice);
        if (asked == null) break;
        if (!mounted) return;
        choice = await _chooseOpenTickets(asked, deleting: true);
        if (choice == null) return;
      }
      try {
        if (printer.isUsb) await widget.bridgeStore?.remove(printer.id);
      } catch (_) {
        // A token left behind only fails with 401 and is removed by the bridge.
      }
      if (mounted) Navigator.pop(context, true);
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pairAgain() async {
    if (await widget.onPairAgain!() && mounted) Navigator.pop(context, true);
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
      _fieldErrors = {};
    });
    final c = _connectionFields;
    try {
      if (_isNew) {
        final saved = await widget.api.create(
          name: _name.text.trim(),
          address: _address.text.trim(),
          deviceId: _deviceId.text.trim(),
          printsTickets: _printsTickets,
          printsReceipts: _printsReceipts,
          categoryIds: _categoryIds.toList(),
          active: _active,
          connection: c.connection,
          port: c.port,
          paperWidth: _paperWidth,
          usb: c.usb,
        );
        // A new USB printer is paired with this device (design D4).
        final token = saved['bridgeToken'];
        if (token is String && c.usb != null) {
          await widget.bridgeStore?.save(
            PairedPrinter(
              printerId: saved['id'] as int,
              name: _name.text.trim(),
              token: token,
              usb: c.usb!,
            ),
          );
        }
      } else {
        OpenTicketsChoice? choice;
        while (true) {
          final asked = await widget.api.update(
            widget.printer!.id,
            name: _name.text.trim(),
            address: _address.text.trim(),
            deviceId: _deviceId.text.trim(),
            printsTickets: _printsTickets,
            printsReceipts: _printsReceipts,
            categoryIds: _categoryIds.toList(),
            active: _active,
            connection: c.connection,
            port: c.port,
            paperWidth: _paperWidth,
            usb: c.usb,
            openTickets: choice,
          );
          if (asked == null) break;
          if (!mounted) return;
          choice = await _chooseOpenTickets(asked, deleting: false);
          if (choice == null) return;
        }
      }
      if (mounted) Navigator.pop(context, true);
    } on ApiError catch (e) {
      if (mounted) {
        setState(() {
          _fieldErrors = e.fieldErrors;
          _error = e.fieldErrors.keys.any(_formFields.contains)
              ? null
              : e.message;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(_isNew ? 'Add printer' : 'Edit ${widget.printer!.name}'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const Key('printer-name'),
                controller: _name,
                decoration: InputDecoration(
                  labelText: 'Name',
                  hintText: 'e.g. Kitchen',
                  errorText: _fieldErrors['name'],
                ),
              ),
              ..._connectionFieldsWidgets(context),
              const SizedBox(height: 8),
              SwitchListTile(
                key: const Key('printer-tickets'),
                title: const Text('Tickets'),
                subtitle: const Text(
                  'Prints the lines of the selected categories',
                ),
                value: _printsTickets,
                onChanged: (v) => setState(() => _printsTickets = v),
              ),
              if (_printsTickets) _categoryChips(context),
              if (_fieldErrors['categoryIds'] != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _fieldErrors['categoryIds']!,
                    key: const Key('printer-categories-error'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              if (widget.receipts)
                SwitchListTile(
                  key: const Key('printer-receipts'),
                  title: const Text('Receipts'),
                  subtitle: const Text('Prints invoice receipts'),
                  value: _printsReceipts,
                  onChanged: (v) => setState(() => _printsReceipts = v),
                ),
              SwitchListTile(
                key: const Key('printer-active'),
                title: const Text('Active'),
                value: _active,
                onChanged: (v) => setState(() => _active = v),
              ),
              if (_error != null)
                Text(
                  _error!,
                  key: const Key('printer-error'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
      actions: [
        if (!_isNew)
          TextButton(
            key: const Key('printer-delete'),
            onPressed: _busy ? null : _delete,
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            child: const Text('Delete'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('printer-save'),
          onPressed: _busy ? null : _save,
          child: const Text('Save'),
        ),
      ],
    );
  }

  /// The connection selector and the fields of the chosen connection (change
  /// add-escpos-printers, design D1).
  List<Widget> _connectionFieldsWidgets(BuildContext context) {
    if (_unknownConnection) {
      return [
        ListTile(
          key: const Key('printer-connection-unknown'),
          contentPadding: EdgeInsets.zero,
          title: Text('Connection: ${PrinterConnection.label(_connection)}'),
          subtitle: const Text('Set up with a newer app; it stays as it is.'),
        ),
      ];
    }
    final network = _connection != PrinterConnection.usb;
    return [
      DropdownButtonFormField<String>(
        key: const Key('printer-connection'),
        initialValue: _connection,
        // Long labels fit phones with an ellipsis (spec phone-usability).
        isExpanded: true,
        decoration: InputDecoration(
          labelText: 'Connection',
          errorText: _fieldErrors['connection'],
        ),
        items: [
          for (final c in [
            PrinterConnection.epos,
            PrinterConnection.escpos,
            if (_usbAvailable) PrinterConnection.usb,
          ])
            DropdownMenuItem(
              key: Key('printer-connection-$c'),
              value: c,
              child: Text(PrinterConnection.label(c), overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: (v) => setState(() => _connection = v ?? _connection),
      ),
      if (network) ...[
        TextField(
          key: const Key('printer-address'),
          controller: _address,
          decoration: InputDecoration(
            labelText: 'Address',
            hintText: 'e.g. 192.168.1.50',
            errorText: _fieldErrors['address'],
          ),
        ),
        ..._addressWarnings(context),
      ],
      if (_connection == PrinterConnection.epos)
        TextField(
          key: const Key('printer-device-id'),
          controller: _deviceId,
          decoration: InputDecoration(
            labelText: 'ePOS device ID',
            errorText: _fieldErrors['deviceId'],
          ),
        ),
      if (_connection == PrinterConnection.escpos)
        TextField(
          key: const Key('printer-port'),
          controller: _port,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            labelText: 'Port',
            hintText: '9100',
            errorText: _fieldErrors['port'],
          ),
        ),
      if (_connection == PrinterConnection.usb)
        ListTile(
          key: const Key('printer-usb'),
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.usb),
          title: const Text('USB printer on a device'),
          subtitle: Text(
            [
              if (_usb != null) usbIdentityLabel(_usb!),
              'Prints while the Print bridge screen is open on that device.',
            ].join('\n'),
          ),
          trailing: widget.onPairAgain == null
              ? null
              : TextButton(
                  key: const Key('printer-pair-again'),
                  onPressed: _busy ? null : _pairAgain,
                  child: const Text('Pair again'),
                ),
        ),
      DropdownButtonFormField<int>(
        key: const Key('printer-paper-width'),
        initialValue: _paperWidth,
        isExpanded: true,
        decoration: InputDecoration(
          labelText: 'Paper width',
          errorText: _fieldErrors['paperWidth'],
        ),
        items: const [
          DropdownMenuItem(
            key: Key('printer-paper-80'),
            value: 80,
            child: Text('80 mm (48 characters)', overflow: TextOverflow.ellipsis),
          ),
          DropdownMenuItem(
            key: Key('printer-paper-58'),
            value: 58,
            child: Text('58 mm (32 characters)', overflow: TextOverflow.ellipsis),
          ),
        ],
        onChanged: (v) => setState(() => _paperWidth = v ?? _paperWidth),
      ),
    ];
  }

  /// Warnings that do not prevent saving (change redirect-open-tickets, spec
  /// "Printer address warnings").
  List<Widget> _addressWarnings(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error);
    final same = _sameAddress;
    return [
      if (isPublicIpv4(_address.text))
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            'This address is not in a local network. Check for a typo, e.g. 192.1.168.x '
            'instead of 192.168.1.x.',
            key: const Key('printer-address-public'),
            style: style,
          ),
        ),
      if (same.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            '${same.map((p) => '"${p.name}"${p.active ? '' : ' (inactive)'}').join(', ')} already '
            '${same.length == 1 ? 'uses' : 'use'} this address.',
            key: const Key('printer-address-duplicate'),
            style: style,
          ),
        ),
    ];
  }

  Widget _categoryChips(BuildContext context) {
    final categories = _categories;
    if (categories == null) return const LinearProgressIndicator();
    if (categories.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(horizontal: 16),
        child: Text('No categories yet. Create them in the menu first.'),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Wrap(
        key: const Key('printer-categories'),
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final c in categories)
            FilterChip(
              key: Key('printer-category-${c.name}'),
              label: Text(c.name),
              selected: _categoryIds.contains(c.id),
              onSelected: (on) => setState(
                () => on ? _categoryIds.add(c.id) : _categoryIds.remove(c.id),
              ),
            ),
        ],
      ),
    );
  }
}

/// Searches the network of this device (or another one entered) for Epson
/// printers, or checks one address, and lists them with the configured
/// printers' state; pops with the address of a printer to add.
class _SearchDialog extends StatefulWidget {
  const _SearchDialog({required this.api, required this.openUrl});

  final PrintersApi api;
  final Future<bool> Function(Uri url) openUrl;

  @override
  State<_SearchDialog> createState() => _SearchDialogState();
}

class _SearchDialogState extends State<_SearchDialog> {
  final _network = TextEditingController();
  PrinterSearch? _result;
  String? _networkError;
  String? _error;
  bool _busy = false;

  /// The server's networks to choose from (change improve-printer-discovery).
  List<String> _choices = const [];

  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  void dispose() {
    _network.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    setState(() {
      _busy = true;
      _networkError = null;
      _error = null;
      _choices = const [];
    });
    try {
      final result = await widget.api.discover(network: _network.text);
      if (mounted) setState(() => _result = result);
    } on ApiError catch (e) {
      if (mounted) {
        setState(() {
          _result = null;
          _networkError = e.fieldErrors['network'];
          _error = _networkError == null ? e.message : null;
          _choices = searchNetworkChoices(e);
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _choose(String network) {
    _network.text = network;
    _search();
  }

  Widget _row(FoundPrinter p) {
    Widget? action;
    final String status;
    var problem = false;
    switch (p.state) {
      case FoundState.ready:
        status = p.configured
            ? 'Added as ${p.configuredName}'
            : 'ePOS-Print ready';
        if (!p.configured) {
          action = FilledButton.tonal(
            key: Key('printer-found-add-${p.address}'),
            onPressed: () => Navigator.pop(context, p),
            child: const Text('Add'),
          );
        }
      case FoundState.escposReady:
        status = p.configured
            ? 'Added as ${p.configuredName}'
            : 'ESC/POS ready (port 9100)';
        if (!p.configured) {
          action = FilledButton.tonal(
            key: Key('printer-found-add-${p.address}'),
            onPressed: () => Navigator.pop(context, p),
            child: const Text('Add'),
          );
        }
      case FoundState.eposOff:
        status = [
          if (p.configured) 'Added as ${p.configuredName}',
          'Epson printer, ePOS-Print off: enable it in its web configuration, then search again',
        ].join(' · ');
        problem = p.configured;
        action = TextButton(
          key: Key('printer-found-setup-${p.address}'),
          onPressed: () => widget.openUrl(Uri.parse('http://${p.address}/')),
          child: const Text('Open setup'),
        );
      case FoundState.notAnswering:
        status = [
          if (p.configured) p.configuredName!,
          'Not answering${p.reason == null ? '' : ': ${p.reason}'}',
        ].join(' · ');
        problem = true;
      case FoundState.notEpson:
      case FoundState.other:
        status = [
          if (p.configured) p.configuredName!,
          p.reason ?? 'Not an Epson printer',
        ].join(' · ');
        problem = true;
    }
    return ListTile(
      key: Key('printer-found-${p.address}'),
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        p.ready ? Icons.print_outlined : Icons.print_disabled_outlined,
        color: problem ? Theme.of(context).colorScheme.error : null,
      ),
      title: Text(p.address),
      subtitle: Text(
        [status, ?p.hint].join('\n'),
        key: Key('printer-found-status-${p.address}'),
        style: problem
            ? TextStyle(color: Theme.of(context).colorScheme.error)
            : null,
      ),
      trailing: action,
    );
  }

  Widget _networkField() => TextField(
    key: const Key('printer-search-network'),
    controller: _network,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    decoration: InputDecoration(
      labelText: 'Network',
      hintText:
          'This device\'s network, e.g. 192.168.1, or one printer address',
      errorText: _networkError,
      errorMaxLines: 3,
    ),
    onSubmitted: (_) => _busy ? null : _search(),
  );

  Widget _searchButton() => FilledButton(
    key: const Key('printer-search-start'),
    onPressed: _busy ? null : _search,
    child: const Text('Search'),
  );

  String _summary(PrinterSearch result) {
    final seconds = (result.durationMs / 1000).toStringAsFixed(1);
    final slow = result.retried == 0
        ? ''
        : ' (${result.retried} answered slowly)';
    return result.singleAddress
        ? 'Checked ${result.network} in $seconds s$slow'
        : 'Searched ${result.network}.x in $seconds s$slow';
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    final compact = MediaQuery.sizeOf(context).width < 600;
    return AlertDialog(
      scrollable: true,
      title: const Text('Find printers'),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (compact)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _networkField(),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerRight,
                    child: _searchButton(),
                  ),
                ],
              )
            else
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: _networkField()),
                  const SizedBox(width: 8),
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: _searchButton(),
                  ),
                ],
              ),
            if (_choices.isNotEmpty && !_busy)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Wrap(
                  spacing: 8,
                  children: [
                    for (final n in _choices)
                      ActionChip(
                        key: Key('printer-search-choice-$n'),
                        label: Text('$n.x'),
                        onPressed: () => _choose(n),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 16),
            if (_busy)
              const Row(
                children: [
                  SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  SizedBox(width: 12),
                  Flexible(child: Text('Searching… nothing is printed')),
                ],
              )
            else if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              )
            else if (result != null) ...[
              Text(
                _summary(result),
                key: const Key('printer-search-summary'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (result.printers.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    'No printers found in ${result.network}.x.',
                    key: const Key('printer-search-empty'),
                  ),
                )
              else
                Column(children: [for (final p in result.printers) _row(p)]),
              const SizedBox(height: 12),
              Text(
                'Reserve a fixed IP for each printer in the router, so its address does not change.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

/// Asks what happens to the open tickets of a printer that is deactivated or
/// deleted: redirect them to another active printer, pre-selected from the
/// server's suggestion, or discard them (change redirect-open-tickets, design
/// D7). Pops with the choice, or null when cancelled.
class _OpenTicketsDialog extends StatefulWidget {
  const _OpenTicketsDialog({
    required this.printer,
    required this.asked,
    required this.deleting,
    required this.targets,
  });

  final PrinterData printer;
  final OpenTicketsRequired asked;
  final bool deleting;

  /// The active printers other than [printer].
  final List<PrinterData> targets;

  @override
  State<_OpenTicketsDialog> createState() => _OpenTicketsDialogState();
}

class _OpenTicketsDialogState extends State<_OpenTicketsDialog> {
  late int? _target =
      widget.targets.any((p) => p.id == widget.asked.suggestedTargetId)
      ? widget.asked.suggestedTargetId
      : null;

  @override
  Widget build(BuildContext context) {
    final asked = widget.asked;
    final name = widget.printer.name;
    final canRedirect = widget.targets.isNotEmpty;
    final discardBlocked = widget.deleting && asked.unclear > 0;
    final small = Theme.of(context).textTheme.bodySmall;
    return AlertDialog(
      key: const Key('printer-open-tickets'),
      title: Text('${widget.deleting ? 'Delete' : 'Deactivate'} $name'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$name has ${asked.total} open ticket${asked.total == 1 ? '' : 's'}'
              '${asked.unclear > 0 ? ' (${asked.unclear} unclear)' : ''}. '
              '${widget.deleting ? 'Before it is deleted' : 'An inactive printer prints nothing, so'}, '
              'choose what happens to them.',
              key: const Key('printer-open-tickets-count'),
            ),
            const SizedBox(height: 12),
            if (canRedirect) ...[
              DropdownButtonFormField<int>(
                key: const Key('printer-open-tickets-target'),
                initialValue: _target,
                decoration: const InputDecoration(labelText: 'Redirect to'),
                items: [
                  for (final p in widget.targets)
                    DropdownMenuItem(
                      value: p.id,
                      child: Text('${p.name} · ${p.isUsb ? 'USB' : p.address}'),
                    ),
                ],
                onChanged: (v) => setState(() => _target = v),
              ),
              const SizedBox(height: 8),
              Text(
                'Redirect: waiting tickets print there with its name and next numbers. Unclear '
                'tickets move there without printing; its stations ask whether they were printed.',
                style: small,
              ),
            ] else
              const Text(
                'No other printer is active, so the tickets can only be discarded.',
              ),
            const SizedBox(height: 8),
            Text(
              widget.deleting
                  ? 'Discard: waiting tickets are marked failed with "printer was deleted".'
                  : 'Discard: waiting tickets are marked failed with "no active printer". Unclear '
                        'tickets stay with $name.',
              style: small,
            ),
            if (discardBlocked)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'Unclear tickets cannot be discarded: choose a target printer, or resolve them at '
                  'the station first.',
                  key: const Key('printer-open-tickets-hint'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton(
          key: const Key('printer-open-tickets-discard'),
          onPressed: discardBlocked
              ? null
              : () => Navigator.pop(context, const OpenTicketsChoice.discard()),
          child: const Text('Discard'),
        ),
        if (canRedirect)
          FilledButton(
            key: const Key('printer-open-tickets-redirect'),
            onPressed: _target == null
                ? null
                : () => Navigator.pop(
                    context,
                    OpenTicketsChoice.redirect(_target!),
                  ),
            child: const Text('Redirect'),
          ),
      ],
    );
  }
}
