import '../api/api_client.dart';

/// A menu category as shown with a printer.
typedef PrinterCategory = ({int id, String name});

PrinterCategory _category(dynamic json) => (
  id: (json as Map<String, dynamic>)['id'] as int,
  name: json['name'] as String,
);

/// How a printer is reached (change add-escpos-printers, design D1): Epson
/// ePOS-Print, ESC/POS over the network, or USB on a device through its print
/// bridge. A newer server may know more; such values are kept as they are.
abstract final class PrinterConnection {
  static const epos = 'epos';
  static const escpos = 'escpos';
  static const usb = 'usb';

  static const known = {epos, escpos, usb};

  /// The port of ESC/POS network printers unless set otherwise.
  static const defaultEscposPort = 9100;

  static String label(String connection) => switch (connection) {
    epos => 'Epson ePOS-Print',
    escpos => 'ESC/POS in the network',
    usb => 'USB on a device',
    _ => connection,
  };
}

/// A USB printer as the device reports it; [serial] is null on printers
/// without one.
typedef UsbIdentity = ({int vendorId, int productId, String? serial});

UsbIdentity? usbIdentityFromJson(Object? json) => json is Map<String, dynamic>
    ? (
        vendorId: json['vendorId'] as int,
        productId: json['productId'] as int,
        serial: json['serial'] as String?,
      )
    : null;

Map<String, dynamic> usbIdentityToJson(UsbIdentity usb) => {
  'vendorId': usb.vendorId,
  'productId': usb.productId,
  'serial': usb.serial,
};

/// "36FC:8002" plus the serial, if any.
String usbIdentityLabel(UsbIdentity usb) {
  String hex(int v) => v.toRadixString(16).toUpperCase().padLeft(4, '0');
  return '${hex(usb.vendorId)}:${hex(usb.productId)}${usb.serial == null ? '' : ' · ${usb.serial}'}';
}

class PrinterData {
  PrinterData({
    required this.id,
    required this.name,
    required this.address,
    required this.deviceId,
    required this.active,
    this.connection = PrinterConnection.epos,
    this.port,
    this.paperWidth = 80,
    this.usb,
    this.printsTickets = false,
    this.printsReceipts = false,
    this.categories = const [],
    this.status = 'unknown',
    this.statusDetail,
    this.stations = const [],
  });

  factory PrinterData.fromJson(Map<String, dynamic> json) => PrinterData(
    id: json['id'] as int,
    name: json['name'] as String,
    address: json['address'] as String? ?? '',
    deviceId: json['deviceId'] as String? ?? 'local_printer',
    connection: json['connection'] as String? ?? PrinterConnection.epos,
    port: json['port'] as int?,
    paperWidth: json['paperWidth'] as int? ?? 80,
    usb: usbIdentityFromJson(json['usb']),
    statusDetail: json['statusDetail'] as String?,
    printsTickets: json['printsTickets'] as bool? ?? false,
    printsReceipts: json['printsReceipts'] as bool? ?? false,
    categories: [
      for (final c in json['categories'] as List? ?? const []) _category(c),
    ],
    active: json['active'] as bool,
    status: json['status'] as String? ?? 'unknown',
    stations: [
      for (final s in json['stations'] as List? ?? const [])
        (
          name: s['name'] as String,
          lastSeenAt: s['lastSeenAt'] == null
              ? null
              : DateTime.parse(s['lastSeenAt'] as String),
        ),
    ],
  );

  final int id;
  final String name;

  /// The network address; empty for a USB printer.
  final String address;
  final String deviceId;

  /// See [PrinterConnection]; a value this app does not know is kept.
  final String connection;

  /// The TCP port of an ESC/POS network printer.
  final int? port;

  /// 80 or 58 (mm).
  final int paperWidth;

  /// The USB printer on the paired device.
  final UsbIdentity? usb;

  bool get isUsb => connection == PrinterConnection.usb;

  /// Prints the lines of [categories] (change printer-category-routing).
  final bool printsTickets;

  /// Prints invoice receipts.
  final bool printsReceipts;

  /// The categories whose lines this printer prints while [printsTickets] is on.
  final List<PrinterCategory> categories;
  final bool active;

  /// The printer's last known state: ready, offline, paper end, ... or unknown.
  final String status;

  /// Explains [status], e.g. "print bridge not connected".
  final String? statusDetail;

  /// Stations showing this printer and when each last asked for its tickets,
  /// so a station tablet that went to sleep is noticed.
  final List<({String name, DateTime? lastSeenAt})> stations;
}

/// What the search found at an address (changes add-printer-discovery,
/// improve-printer-discovery). [notAnswering] and [notEpson] are only reported
/// for configured printers and a checked address. States of a newer server
/// are kept as [other].
enum FoundState {
  ready,
  eposOff,

  /// An ESC/POS printer answering on port 9100 (change add-escpos-printers).
  escposReady,
  notAnswering,
  notEpson,
  other;

  static FoundState parse(Object? value) => switch (value) {
    'READY' => ready,
    'EPOS_OFF' => eposOff,
    'ESCPOS_READY' => escposReady,
    'NO_ANSWER' => notAnswering,
    'NOT_EPSON' => notEpson,
    _ => other,
  };
}

/// A printer found by the network search (change add-printer-discovery).
class FoundPrinter {
  FoundPrinter({
    required this.address,
    required this.state,
    this.hint,
    this.reason,
    this.configuredId,
    this.configuredName,
  });

  factory FoundPrinter.fromJson(Map<String, dynamic> json) {
    final configured = json['configuredPrinter'] as Map<String, dynamic>?;
    return FoundPrinter(
      address: json['address'] as String,
      state: FoundState.parse(json['state']),
      hint: json['hint'] as String?,
      reason: json['reason'] as String?,
      configuredId: configured?['id'] as int?,
      configuredName: configured?['name'] as String?,
    );
  }

  final String address;

  final FoundState state;

  /// ePOS-Print or ESC/POS answers, so the printer can be added.
  bool get ready =>
      state == FoundState.ready || state == FoundState.escposReady;

  /// Why an ePOS answer was not a plain success, e.g. another device ID.
  final String? hint;

  /// Why the address is no usable printer: "no connection", "no answer in
  /// time", or "not an Epson printer".
  final String? reason;

  /// The configured printer with this address, if any.
  final int? configuredId;
  final String? configuredName;

  bool get configured => configuredId != null;
}

/// The result of a printer search: the network searched ("192.168.1"), or
/// the address checked when [singleAddress] is true, and the printers found,
/// in address order. [retried] counts the printers that answered only on the
/// second, more patient attempt.
typedef PrinterSearch = ({
  String network,
  bool singleAddress,
  int durationMs,
  int retried,
  List<FoundPrinter> printers,
});

/// The networks of the server to choose from when the admin's device is the
/// server itself and the server is in several networks (change
/// improve-printer-discovery, design D4); empty for other errors.
List<String> searchNetworkChoices(ApiError error) {
  final networks = error.details['networks'];
  return networks is List ? [for (final n in networks) n.toString()] : const [];
}

/// The printers, and the categories that no active printer with tickets on
/// prints (information only: printing is opt-in per category).
/// [directPrinting] is false on a hosted installation: it does not print,
/// test, or search for network printers itself. USB printers still use their
/// paired device's bridge for tickets and test prints (change cloud-hosting,
/// design D5).
typedef PrinterList = ({
  List<PrinterData> printers,
  List<PrinterCategory> unprintedCategories,
  bool directPrinting,
});

/// What happens to the open tickets of a printer that is deactivated or
/// deleted (change redirect-open-tickets, design D2): redirect them to
/// [target], or discard them.
class OpenTicketsChoice {
  const OpenTicketsChoice.redirect(int this.target) : action = 'redirect';
  const OpenTicketsChoice.discard() : action = 'discard', target = null;

  /// "redirect" or "discard".
  final String action;
  final int? target;

  Map<String, dynamic> toJson() => {'action': action, 'target': ?target};
}

/// The server asks what happens to the printer's open tickets before it
/// deactivates or deletes it: [pending] waiting, [unclear] unclear and not
/// resolved. [suggestedTargetId] is an active printer with the same address,
/// else one printing the same categories; null when there is none.
class OpenTicketsRequired {
  OpenTicketsRequired({
    required this.pending,
    required this.unclear,
    this.suggestedTargetId,
    this.suggestedTargetName,
    required this.message,
  });

  /// Null unless [error] is the server's 409 "open-tickets" answer.
  static OpenTicketsRequired? fromError(ApiError error) {
    final d = error.details;
    if (error.status != 409 || d['code'] != 'open-tickets') return null;
    final target = d['suggestedTarget'] as Map<String, dynamic>?;
    return OpenTicketsRequired(
      pending: d['pending'] as int? ?? 0,
      unclear: d['unclear'] as int? ?? 0,
      suggestedTargetId: target?['id'] as int?,
      suggestedTargetName: target?['name'] as String?,
      message: error.message,
    );
  }

  final int pending;
  final int unclear;
  final int? suggestedTargetId;
  final String? suggestedTargetName;
  final String message;

  int get total => pending + unclear;
}

class PrintersApi {
  PrintersApi(this._api);

  final ApiClient _api;

  Future<PrinterList> list() async {
    final json = await _api.get('/admin/printers') as Map<String, dynamic>;
    return (
      printers: [
        for (final p in json['printers'] as List)
          PrinterData.fromJson(p as Map<String, dynamic>),
      ],
      unprintedCategories: [
        for (final c in json['unprintedCategories'] as List? ?? const [])
          _category(c),
      ],
      directPrinting: json['directPrinting'] as bool? ?? true,
    );
  }

  /// All menu categories, to choose which ones a printer prints.
  Future<List<PrinterCategory>> categories() async => [
    for (final c in await _api.get('/admin/categories') as List) _category(c),
  ];

  /// [connection], [port], [paperWidth], and [usb] are only sent when set, so
  /// an edit keeps what this app does not know (change add-escpos-printers).
  Map<String, dynamic> _body(
    String name,
    String address,
    String deviceId,
    bool printsTickets,
    bool printsReceipts,
    List<int> categoryIds,
    bool active, {
    String? connection,
    int? port,
    int? paperWidth,
    UsbIdentity? usb,
  }) => {
    'name': name,
    'address': address,
    'deviceId': deviceId,
    'printsTickets': printsTickets,
    'printsReceipts': printsReceipts,
    'categoryIds': categoryIds,
    'active': active,
    'connection': ?connection,
    'port': ?port,
    'paperWidth': ?paperWidth,
    if (usb != null) 'usb': usbIdentityToJson(usb),
  };

  /// Adds the printer and returns the server's answer; for a USB printer it
  /// holds the `bridgeToken` for this device (change add-escpos-printers,
  /// design D4).
  Future<Map<String, dynamic>> create({
    required String name,
    required String address,
    required String deviceId,
    required bool printsTickets,
    required bool printsReceipts,
    required List<int> categoryIds,
    required bool active,
    String? connection,
    int? port,
    int? paperWidth,
    UsbIdentity? usb,
  }) async =>
      await _api.post(
        '/admin/printers',
        _body(
          name,
          address,
          deviceId,
          printsTickets,
          printsReceipts,
          categoryIds,
          active,
          connection: connection,
          port: port,
          paperWidth: paperWidth,
          usb: usb,
        ),
      ) as Map<String, dynamic>? ??
      const {};

  /// Saves the printer. Deactivating a printer with open tickets needs
  /// [openTickets]; without it nothing is saved and the server's question is
  /// returned. Returns null when saved.
  Future<OpenTicketsRequired?> update(
    int id, {
    required String name,
    required String address,
    required String deviceId,
    required bool printsTickets,
    required bool printsReceipts,
    required List<int> categoryIds,
    required bool active,
    String? connection,
    int? port,
    int? paperWidth,
    UsbIdentity? usb,
    OpenTicketsChoice? openTickets,
  }) => _askingForOpenTickets(
    () => _api.put('/admin/printers/$id', {
      ..._body(
        name,
        address,
        deviceId,
        printsTickets,
        printsReceipts,
        categoryIds,
        active,
        connection: connection,
        port: port,
        paperWidth: paperWidth,
        usb: usb,
      ),
      if (openTickets != null) 'openTickets': openTickets.toJson(),
    }),
  );

  /// Turns the server's 409 "open-tickets" answer into a result; other errors
  /// are thrown.
  static Future<OpenTicketsRequired?> _askingForOpenTickets(
    Future<dynamic> Function() call,
  ) async {
    try {
      await call();
      return null;
    } on ApiError catch (e) {
      final asked = OpenTicketsRequired.fromError(e);
      if (asked == null) rethrow;
      return asked;
    }
  }

  /// Searches [network] (first three numbers, e.g. "192.168.1"), checks one
  /// address (e.g. "192.168.1.107"), or searches the network of this device
  /// when it is null or empty. Prints nothing.
  Future<PrinterSearch> discover({String? network}) async {
    final json = await _api.post('/admin/printers/discover', {
      if (network != null && network.trim().isNotEmpty)
        'network': network.trim(),
    }) as Map<String, dynamic>;
    return (
      network: json['network'] as String,
      singleAddress: json['kind'] == 'ADDRESS',
      durationMs: json['durationMs'] as int,
      retried: json['retried'] as int? ?? 0,
      printers: [
        for (final p in json['printers'] as List)
          FoundPrinter.fromJson(p as Map<String, dynamic>),
      ],
    );
  }

  /// Deletes the printer; its tickets keep its name. With open tickets it
  /// needs [openTickets]; without it nothing is deleted and the server's
  /// question is returned (change redirect-open-tickets). Returns null when
  /// deleted.
  Future<OpenTicketsRequired?> delete(
    int id, {
    OpenTicketsChoice? openTickets,
  }) {
    final query = openTickets == null
        ? ''
        : '?openTickets=${openTickets.action}${openTickets.target == null ? '' : '&target=${openTickets.target}'}';
    return _askingForOpenTickets(
      () => _api.delete('/admin/printers/$id$query'),
    );
  }

  /// Pairs the USB printer with this device ([usb]: the printer as this
  /// device sees it) and returns the new bridge token; the previously paired
  /// device stops printing it (change add-escpos-printers, design D4).
  Future<String> pair(int id, UsbIdentity usb) async {
    final json = await _api.post('/admin/printers/$id/pair', {
      'usb': usbIdentityToJson(usb),
    }) as Map<String, dynamic>;
    return json['bridgeToken'] as String;
  }

  /// Prints a test ticket now. Returns null on success, else the printer's
  /// error.
  Future<String?> testPrint(int id) async {
    final result =
        await _api.post('/admin/printers/$id/test') as Map<String, dynamic>;
    return result['success'] == true ? null : result['error'] as String;
  }
}
