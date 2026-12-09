import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

part 'fake_salon.dart';

class FakeStaff {
  FakeStaff(this.id, this.username, this.displayName, this.role, this.pin);
  final int id;
  final String username;
  String displayName;
  String role;
  String pin;
  bool active = true;
  List<int> printerIds = [];

  Map<String, dynamic> toJson() => {
    'id': id,
    'username': username,
    'displayName': displayName,
    'role': role,
    'active': active,
    'printerIds': printerIds,
  };
}

/// In-memory stand-in for the backend's auth and staff endpoints.
class FakeBackend {
  /// Answered by `GET /installation`; [suspended] answers 503 instead.
  String businessName = 'Restaurant Bären';
  bool suspended = false;

  /// False for a hosted installation (change cloud-hosting, design D5).
  bool directPrinting = true;

  final staff = <FakeStaff>[];
  final sessions = <String, FakeStaff>{};
  int _nextId = 1;

  FakeStaff addStaff(String username, String role, String pin, {String? displayName}) {
    final s = FakeStaff(_nextId++, username, displayName ?? username, role, pin);
    staff.add(s);
    return s;
  }

  void expireAllSessions() => sessions.clear();

  // --- menu

  final categories = <Map<String, dynamic>>[];
  final items = <Map<String, dynamic>>[];
  int _nextMenuId = 100;
  int menuRequests = 0;
  int uploads = 0;

  int addCategory(String name) {
    final id = _nextMenuId++;
    categories.add({'id': id, 'name': name, 'displayOrder': categories.length});
    return id;
  }

  int addItem(
    int categoryId,
    String name,
    String price, {
    bool active = true,
    String? imageUrl,
    int? durationMin,
    String vatRate = '8.1',
    int? fillColor,
  }) {
    final id = _nextMenuId++;
    items.add({
      'durationMin': durationMin,
      'vatRate': vatRate,
      'fillColor': fillColor,
      'id': id,
      'categoryId': categoryId,
      'name': name,
      'price': price,
      'description': null,
      'displayOrder': items.where((i) => i['categoryId'] == categoryId).length,
      'active': active,
      'imageUrl': imageUrl,
    });
    return id;
  }

  Map<String, dynamic> _menuJson() => {
    'categories': [
      for (final c in categories)
        if (items.any((i) => i['categoryId'] == c['id'] && i['active'] == true))
          {
            'id': c['id'],
            'name': c['name'],
            'items': [
              for (final i in items)
                if (i['categoryId'] == c['id'] && i['active'] == true)
                  {
                    'id': i['id'],
                    'name': i['name'],
                    'price': i['price'],
                    'description': i['description'],
                    'imageUrl': i['imageUrl'],
                    'durationMin': i['durationMin'],
                    'vatRate': i['vatRate'],
                    'fillColor': i['fillColor'],
                  },
            ],
          },
    ],
  };

  http.Response? _menuRoutes(http.Request r, Map<String, dynamic>? body) {
    final path = r.url.path;
    if (path == '/menu') {
      menuRequests++;
      final json = jsonEncode(_menuJson());
      final etag = '"${json.hashCode}"';
      if (r.headers['If-None-Match'] == etag) return http.Response('', 304);
      return http.Response(
        json,
        200,
        headers: {'content-type': 'application/json; charset=utf-8', 'etag': etag},
      );
    }
    if (path == '/admin/categories' && r.method == 'GET') return _json(200, categories);
    if (path == '/admin/categories' && r.method == 'POST') {
      final id = addCategory(body!['name'] as String);
      return _json(201, categories.firstWhere((c) => c['id'] == id));
    }
    final cat = RegExp(r'^/admin/categories/(\d+)$').firstMatch(path);
    if (cat != null && r.method == 'DELETE') {
      final id = int.parse(cat.group(1)!);
      final names = [
        for (final i in items)
          if (i['categoryId'] == id) i['name'],
      ];
      if (names.isNotEmpty) {
        return _json(409, {
          'status': 409,
          'detail': 'The category still contains items: ${names.join(', ')}',
          'items': names,
        });
      }
      categories.removeWhere((c) => c['id'] == id);
      return http.Response('', 204);
    }
    if (path == '/admin/items' && r.method == 'GET') return _json(200, items);
    if (path == '/admin/items' && r.method == 'POST') {
      final errors = _validateItem(body!);
      if (errors.isNotEmpty) return _problem(400, 'Validation failed', errors);
      final id = addItem(
        body['categoryId'] as int,
        body['name'] as String,
        body['price'] as String,
        active: body['active'] as bool? ?? true,
        durationMin: body['durationMin'] as int?,
        vatRate: body['vatRate'] as String? ?? '8.1',
        fillColor: body['fillColor'] as int?,
      );
      return _json(201, items.firstWhere((i) => i['id'] == id));
    }
    final item = RegExp(r'^/admin/items/(\d+)(/image)?$').firstMatch(path);
    if (item != null) {
      final i = items.firstWhere((i) => i['id'] == int.parse(item.group(1)!));
      if (item.group(2) != null) {
        if (r.method == 'DELETE') {
          i['imageUrl'] = null;
        } else {
          uploads++;
          i['imageUrl'] = '/images/upload-$uploads.webp';
        }
        return _json(200, i);
      }
      if (r.method == 'DELETE') {
        final ordered = orders.any((o) => (o['lines'] as List).any((l) => l['menuItemId'] == i['id']));
        if (ordered) {
          return _json(409, {
            'status': 409,
            'detail': '${i['name']} was already ordered and cannot be deleted. Deactivate it instead.',
            'alreadyOrdered': true,
          });
        }
        items.remove(i);
        return http.Response('', 204);
      }
      final errors = _validateItem(body!);
      if (errors.isNotEmpty) return _problem(400, 'Validation failed', errors);
      i
        ..['categoryId'] = body['categoryId']
        ..['name'] = body['name']
        ..['price'] = body['price']
        ..['active'] = body['active']
        ..['durationMin'] = body['durationMin']
        ..['vatRate'] = body['vatRate'] ?? i['vatRate']
        ..['fillColor'] = body['fillColor'];
      return _json(200, i);
    }
    return null;
  }

  Map<String, String> _validateItem(Map<String, dynamic> b) => {
    if ((b['name'] as String? ?? '').trim().isEmpty) 'name': 'must not be blank',
    if (b['durationMin'] != null &&
        ((b['durationMin'] as int) < 5 || (b['durationMin'] as int) > 600))
      'durationMin': 'Duration must be between 5 and 600 minutes',
    if (!RegExp(r'^\d{1,5}(\.\d{1,2})?$').hasMatch(b['price'] as String? ?? ''))
      'price': 'Price must be at least 0.00 with at most two decimals',
    if (b['fillColor'] != null && ((b['fillColor'] as int) < 0 || (b['fillColor'] as int) > 9))
      'fillColor': 'Fill colour must be between 0 and 9, or empty for automatic',
  };

  // --- orders

  final orders = <Map<String, dynamic>>[];
  int _nextOrderId = 1000;
  int _nextLineId = 5000;

  /// Status of tickets created by a reprint.
  String reprintStatus = 'printed';

  /// When true, every request fails as if the server were unreachable.
  bool offline = false;

  /// The next this many sends are handled but their answers are lost, as on a
  /// dropped WiFi connection.
  int loseSendAnswers = 0;

  /// Method, path, and Idempotency-Key of every changing order request.
  final orderWrites = <({String method, String path, String? key})>[];

  /// Answers already given per idempotency key, as the real server replays them.
  final _replies = <String, http.Response>{};

  /// Saves a sent order, as another device would. [lines] are (item id, qty).
  Map<String, dynamic> addSentOrder(
    String? table,
    FakeStaff waiter,
    List<(int, int)> lines, {
    String sentAt = '2026-10-29T18:30:00Z',
  }) {
    final order = {
      'id': _nextOrderId++,
      'tableLabel': table,
      'status': 'sent',
      'waiter': waiter.displayName,
      'sentAt': sentAt,
      'version': 0,
      'voidReason': null,
      'lines': <Map<String, dynamic>>[for (final (itemId, qty) in lines) _line(itemId, qty, null)],
      'tickets': <Map<String, dynamic>>[],
    };
    orders.add(order);
    return order;
  }

  // --- tickets

  int _nextTicketId = 9000;

  /// Adds a ticket to an order, e.g. a failed kitchen ticket.
  Map<String, dynamic> addTicket(
    Map<String, dynamic> order, {
    String kind = 'normal',
    String? printer = 'Kitchen',
    String status = 'printed',
    String? error,
    String? waitingReason,
    String? label,
    String? resolution,
    int? reprintOf,
  }) {
    final ticket = {
      'id': _nextTicketId++,
      'kind': kind,
      'printer': printer,
      'status': status,
      'waitingReason': waitingReason,
      'error': error,
      'label': label,
      'resolution': resolution,
      'reprintOf': reprintOf,
    };
    (order['tickets'] as List).add(ticket);
    return ticket;
  }

  List<Map<String, dynamic>> _ticketsJson(Map<String, dynamic> o) {
    final tickets = (o['tickets'] as List).cast<Map<String, dynamic>>();
    return [
      for (final t in tickets) {...t, 'reprinted': tickets.any((r) => r['reprintOf'] == t['id'])},
    ];
  }

  /// Like the backend: failed if any current ticket failed, else unclear if
  /// any is unclear, else pending if any waits or prints (with the reason);
  /// tickets replaced by a reprint do not count.
  (String?, String?) _printStatus(Map<String, dynamic> o) {
    final current = _ticketsJson(o).where((t) => t['reprinted'] != true).toList();
    for (final status in ['failed', 'unclear']) {
      final hit = current.where((t) => t['status'] == status);
      if (hit.isNotEmpty) return (status, hit.first['error'] as String?);
    }
    final waiting = current.where((t) => t['status'] == 'pending' || t['status'] == 'printing');
    if (waiting.isNotEmpty) {
      return ('pending', waiting.map((t) => t['waitingReason'] as String?).nonNulls.firstOrNull);
    }
    return (current.isEmpty ? null : 'printed', null);
  }

  Map<String, dynamic> _line(int itemId, int qty, String? note) {
    final item = items.firstWhere((i) => i['id'] == itemId);
    return {
      'id': _nextLineId++,
      'menuItemId': itemId,
      'name': item['name'],
      'unitPrice': item['price'],
      'qty': qty,
      'note': note,
      'status': 'sent',
      'cancelReason': null,
      'cancelledBy': null,
      'cancelledAtStation': null,
    };
  }

  Map<String, dynamic> order(int id) => orders.firstWhere((o) => o['id'] == id);

  static int _rappen(String price) => int.parse(price.replaceAll('.', ''));

  static String _chf(int rappen) => '${rappen ~/ 100}.${(rappen % 100).toString().padLeft(2, '0')}';

  static int _lineTotal(Map<String, dynamic> l) =>
      l['status'] == 'cancelled' ? 0 : (l['qty'] as int) * _rappen(l['unitPrice'] as String);

  Map<String, dynamic> _invoiceRef(Map<String, dynamic> o) {
    final i = salon.invoiceOf(o['id'] as int);
    return {
      'customerId': o['customerId'],
      'customerNumber': o['customerNumber'],
      'customerName': o['customerName'],
      'invoice': i == null ? null : {'id': i['id'], 'number': i['number'], 'status': i['status']},
    };
  }

  Map<String, dynamic> _orderJson(Map<String, dynamic> o) {
    final lines = (o['lines'] as List).cast<Map<String, dynamic>>();
    return {
      ..._invoiceRef(o),
      'id': o['id'],
      'tableLabel': o['tableLabel'],
      'status': o['status'],
      'waiter': o['waiter'],
      'sentAt': o['sentAt'],
      'version': o['version'],
      'voidReason': o['voidReason'],
      'voidedBy': o['voidedBy'],
      'voidedAtStation': o['voidedAtStation'],
      'total': _chf(lines.fold(0, (sum, l) => sum + _lineTotal(l))),
      'lines': [
        for (final l in lines) {...l, 'lineTotal': _chf(_lineTotal(l))},
      ],
      'tickets': _ticketsJson(o),
    };
  }

  http.Response? _orderRoutes(http.Request r, Map<String, dynamic>? body, FakeStaff me) {
    final path = r.url.path;
    if (!path.startsWith('/orders') && !path.startsWith('/admin/orders')) return null;
    final key = r.headers['Idempotency-Key'];
    if (r.method == 'GET') return _orderRoute(r, body, me);
    orderWrites.add((method: r.method, path: path, key: key));
    final replyKey = '${me.id}:$key';
    final response = key != null && _replies.containsKey(replyKey)
        ? _replies[replyKey]
        : _orderRoute(r, body, me);
    if (key != null && response != null) _replies[replyKey] = response;
    if (path == '/orders' && loseSendAnswers > 0) {
      loseSendAnswers--;
      throw http.ClientException('Connection lost', r.url);
    }
    return response;
  }

  http.Response? _orderRoute(http.Request r, Map<String, dynamic>? body, FakeStaff me) {
    final path = r.url.path;
    if (path == '/orders' && r.method == 'GET') {
      final date = r.url.queryParameters['date'];
      return _json(200, [
        for (final o in orders.reversed.where(
          (o) => date == null || (o['sentAt'] as String).startsWith(date),
        ))
          {
            'id': o['id'],
            'tableLabel': o['tableLabel'],
            'status': o['status'],
            'waiter': o['waiter'],
            'sentAt': o['sentAt'],
            'total': _orderJson(o)['total'],
            'printStatus': _printStatus(o).$1,
            'printError': _printStatus(o).$2,
            ..._invoiceRef(o),
          },
      ]);
    }
    if (path == '/orders' && r.method == 'POST') {
      // Order target per features, as the backend (spec order-taking).
      final tables = salon.has('tables');
      final withCustomers = salon.has('customers');
      final rawLabel = (body!['tableLabel'] as String?)?.trim();
      String? label;
      if (tables) {
        label = (rawLabel ?? '').toUpperCase();
        if (!RegExp(r'^[A-Z0-9]{1,10}$').hasMatch(label)) {
          return _json(400, {
            'status': 400,
            'detail': 'Validation failed',
            'errors': {'tableLabel': 'Table must be 1 to 10 letters or digits'},
          });
        }
      } else if (rawLabel != null && rawLabel.isNotEmpty) {
        return _problem(400, 'Validation failed', {
          'tableLabel': 'Tables are switched off, so orders have no table',
        });
      }
      final customerId = body['customerId'] as int?;
      if (!withCustomers && customerId != null) {
        return _problem(400, 'Validation failed', {
          'customerId': 'Customers are switched off, so orders have no customer',
        });
      }
      if (withCustomers && !tables && customerId == null) {
        return _problem(400, 'Validation failed', {'customerId': 'Customer is required'});
      }
      Map<String, dynamic>? customer;
      if (customerId != null) {
        customer = salon.customer(customerId);
        if (customer['active'] != true) {
          return _json(409, {
            'status': 409,
            'detail': '${FakeSalon.customerName(customer)} is no longer active',
            'inactiveCustomerId': customerId,
          });
        }
      }
      final lines = (body['lines'] as List).cast<Map<String, dynamic>>();
      final deleted = {
        for (final l in lines)
          if (!items.any((i) => i['id'] == l['menuItemId'])) l['menuItemId'] as int,
      };
      final inactive = [
        for (final l in lines)
          if (!deleted.contains(l['menuItemId'])) items.firstWhere((i) => i['id'] == l['menuItemId']),
      ].where((i) => i['active'] != true).toSet();
      if (inactive.isNotEmpty || deleted.isNotEmpty) {
        final names = [
          ...inactive.map((i) => i['name'] as String),
          if (deleted.isNotEmpty) inactive.isEmpty ? 'Deleted items' : 'deleted items',
        ];
        return _json(409, {
          'status': 409,
          'detail': '${names.join(', ')} no longer available',
          'inactiveMenuItemIds': [for (final i in inactive) i['id'], ...deleted],
        });
      }
      final order = addSentOrder(label, me, const []);
      if (customer != null) {
        order
          ..['customerId'] = customerId
          ..['customerNumber'] = customer['number']
          ..['customerName'] = FakeSalon.customerName(customer);
      }
      for (final l in lines) {
        final note = (l['note'] as String?)?.trim();
        (order['lines'] as List).add(
          _line(
            l['menuItemId'] as int,
            l['qty'] as int,
            note == null || note.isEmpty ? null : note,
          ),
        );
      }
      return _json(201, _orderJson(order));
    }
    final reprint = RegExp(r'^/orders/(\d+)/tickets/(\d+)/reprint$').firstMatch(path);
    if (reprint != null && r.method == 'POST') {
      final o = order(int.parse(reprint.group(1)!));
      final original = (o['tickets'] as List).cast<Map<String, dynamic>>().firstWhere(
        (t) => t['id'] == int.parse(reprint.group(2)!),
      );
      if (original['status'] == 'pending' || original['status'] == 'printing') {
        return _problem(409, 'The ticket is still being printed');
      }
      if (original['status'] == 'unclear') original['resolution'] = 'reprint';
      final ticket = addTicket(
        o,
        kind: 'reprint',
        printer: original['printer'] as String? ?? 'Kitchen',
        status: reprintStatus,
        reprintOf: original['id'] as int,
      );
      return _json(201, {...ticket, 'reprinted': false});
    }
    final detail = RegExp(r'^/orders/(\d+)$').firstMatch(path);
    if (detail != null) {
      final json = jsonEncode(_orderJson(order(int.parse(detail.group(1)!))));
      final etag = '"${json.hashCode}"';
      if (r.headers['If-None-Match'] == etag) return http.Response('', 304);
      return http.Response(
        json,
        200,
        headers: {'content-type': 'application/json; charset=utf-8', 'etag': etag},
      );
    }
    final admin = RegExp(r'^/admin/orders/(\d+)/(?:lines/(\d+)/cancel|void)$').firstMatch(path);
    if (admin == null) return null;
    final o = order(int.parse(admin.group(1)!));
    if (o['status'] != 'sent') {
      return _problem(409, 'The order is ${o['status']} and can no longer be changed');
    }
    final lines = (o['lines'] as List).cast<Map<String, dynamic>>();
    final reason = body!['reason'] as String;
    if (admin.group(2) != null) {
      final line = lines.firstWhere((l) => l['id'] == int.parse(admin.group(2)!));
      if (line['status'] == 'cancelled') return _problem(409, 'The line is already cancelled');
      line
        ..['status'] = 'cancelled'
        ..['cancelReason'] = reason
        ..['cancelledBy'] = me.displayName;
    } else {
      if (body['version'] != null && body['version'] != o['version']) {
        return _problem(409, 'The order was changed meanwhile. Please check it and try again.');
      }
      for (final l in lines.where((l) => l['status'] == 'sent')) {
        l
          ..['status'] = 'cancelled'
          ..['cancelReason'] = reason
          ..['cancelledBy'] = me.displayName;
      }
      o
        ..['status'] = 'voided'
        ..['voidReason'] = reason
        ..['voidedBy'] = me.displayName;
    }
    o['version'] = (o['version'] as int) + 1;
    return _json(200, _orderJson(o));
  }

  // --- printers

  final printers = <Map<String, dynamic>>[];
  int _nextPrinterId = 700;

  /// Printer error per printer name for test prints; absent means success.
  final testPrintErrors = <String, String>{};

  /// Names of printers a test print was sent to.
  final testPrints = <String>[];

  /// Open tickets per printer name: deactivating or deleting such a printer
  /// needs a choice to redirect or discard them (change redirect-open-tickets).
  final openTickets = <String, ({int pending, int unclear})>{};

  /// The open-ticket choices received, e.g. `{'printer': 'Kitchen',
  /// 'via': 'delete', 'action': 'redirect', 'target': 701}`.
  final openTicketChoices = <Map<String, dynamic>>[];

  /// The 409 "open-tickets" answer, suggesting an active printer with the same
  /// address (the real server also looks at the categories).
  http.Response? _askOpenTickets(Map<String, dynamic> p, Map<String, dynamic>? choice, String via) {
    final open = openTickets[p['name']];
    if (open == null || open.pending + open.unclear == 0) return null;
    if (choice == null) {
      final target = printers
          .where((o) => o['id'] != p['id'] && o['active'] == true && o['address'] == p['address'])
          .firstOrNull;
      return _json(409, {
        'status': 409,
        'detail': 'The printer has ${open.pending + open.unclear} open tickets',
        'code': 'open-tickets',
        'pending': open.pending,
        'unclear': open.unclear,
        'suggestedTarget': target == null ? null : {'id': target['id'], 'name': target['name']},
      });
    }
    if (choice['action'] == 'discard' && via == 'delete' && open.unclear > 0) {
      return _problem(409, 'The unclear ticket needs a target printer or a resolution at the station', {
        'openTickets': 'The unclear ticket needs a target printer or a resolution at the station',
      });
    }
    openTicketChoices.add({'printer': p['name'], 'via': via, ...choice});
    openTickets.remove(p['name']);
    return null;
  }

  /// The network of the admin's device as the server sees it; null means
  /// unknown, so the search asks for the network (add-printer-discovery).
  String? discoveryDeviceNetwork = '192.168.1';

  /// Printers the search finds per network: address, state, and hint.
  final foundPrinters = <String, List<Map<String, dynamic>>>{};

  /// The network sent with each search (null: the device's network).
  final discoverRequests = <String?>[];

  /// When the device's network is unknown and these are set, the search asks
  /// to choose one of the server's networks (change improve-printer-discovery).
  List<String> discoveryServerNetworks = const [];

  /// Printers that answered only on the second attempt.
  int discoveryRetried = 0;

  /// Holds discovery requests open when a test needs to inspect the searching state.
  Completer<void>? discoveryGate;

  /// A printer that prints the lines of [categoryIds] if [tickets] is on, and
  /// invoice receipts if [receipts] is on (change printer-category-routing).
  int addPrinter(
    String name, {
    bool tickets = true,
    bool receipts = false,
    List<int> categoryIds = const [],
    String? address = '192.168.1.50',
    bool active = true,
    String connection = 'epos',
    int? port,
    int paperWidth = 80,
    Map<String, dynamic>? usb,
    String status = 'unknown',
    String? statusDetail,
  }) {
    final id = _nextPrinterId++;
    printers.add({
      'id': id,
      'name': name,
      'connection': connection,
      'address': address,
      'port': port,
      'deviceId': 'local_printer',
      'paperWidth': paperWidth,
      'usb': usb,
      'printsTickets': tickets,
      'printsReceipts': receipts,
      'categoryIds': [...categoryIds],
      'active': active,
      'status': status,
      'statusDetail': statusDetail,
    });
    return id;
  }

  Map<String, dynamic> _printerJson(Map<String, dynamic> p) => {
    ...p,
    'categories': [
      for (final c in categories)
        if ((p['categoryIds'] as List).contains(c['id'])) {'id': c['id'], 'name': c['name']},
    ],
  };

  http.Response? _printerRoutes(http.Request r, Map<String, dynamic>? body) {
    final path = r.url.path;
    if (path == '/admin/printers/discover' && r.method == 'POST') {
      final network = (body?['network'] as String?) ?? discoveryDeviceNetwork;
      discoverRequests.add(body?['network'] as String?);
      if (network == null && discoveryServerNetworks.length > 1) {
        return _json(400, {
          'status': 400,
          'detail': 'Validation failed',
          'errors': {'network': 'Enter the network to search, e.g. ${discoveryServerNetworks.join(' or ')}'},
          'networks': discoveryServerNetworks,
        });
      }
      if (network == null) {
        return _problem(400, 'Validation failed', {'network': 'Enter the network to search, e.g. 192.168.1'});
      }
      final single = RegExp(r'^(10|172|192)\.\d{1,3}\.\d{1,3}\.\d{1,3}$').hasMatch(network);
      if (!single && !RegExp(r'^(10|172|192)\.\d{1,3}\.\d{1,3}$').hasMatch(network)) {
        return _problem(400, 'Validation failed', {
          'network': 'Enter a private network (e.g. 192.168.1) or a printer address (e.g. 192.168.1.107)',
        });
      }
      String? host(String a) => a.replaceFirst(RegExp(r'^https?://'), '').replaceFirst(RegExp(r'/$'), '');
      return _json(200, {
        'network': network,
        'kind': single ? 'ADDRESS' : 'NETWORK',
        'durationMs': 2800,
        'retried': discoveryRetried,
        'printers': [
          for (final f in foundPrinters[network] ??
              (single
                  ? [
                      {'address': network, 'state': 'NO_ANSWER', 'reason': 'no connection'},
                    ]
                  : const <Map<String, dynamic>>[]))
            {
              ...f,
              'configuredPrinter': () {
                for (final p in printers) {
                  final a = p['address'] as String?;
                  if (a != null && host(a) == f['address']) return {'id': p['id'], 'name': p['name']};
                }
                return null;
              }(),
            },
        ],
      });
    }
    if (path == '/admin/printers' && r.method == 'GET') {
      bool printed(Map<String, dynamic> c) => printers.any(
        (p) =>
            p['active'] == true &&
            p['printsTickets'] == true &&
            (p['categoryIds'] as List).contains(c['id']),
      );
      return _json(200, {
        'directPrinting': directPrinting,
        'printers': [for (final p in printers) _printerJson(p)],
        'unprintedCategories': [
          for (final c in categories)
            if (!printed(c)) {'id': c['id'], 'name': c['name']},
        ],
      });
    }
    final pairMatch = RegExp(r'^/admin/printers/(\d+)/pair$').firstMatch(path);
    if (pairMatch != null && r.method == 'POST') {
      final p = printers.firstWhere((p) => p['id'] == int.parse(pairMatch.group(1)!));
      if (p['connection'] != 'usb') return _problem(409, 'Not a USB printer', const {});
      if (body?['usb'] != null) p['usb'] = body!['usb'];
      final token = 'token-${p['id']}-${++_bridgeTokens}';
      pairings.add((printerId: p['id'] as int, usb: body?['usb'] as Map<String, dynamic>?, token: token));
      return _json(200, {..._printerJson(p), 'bridgeToken': token});
    }
    final match = RegExp(r'^/admin/printers(?:/(\d+))?(/test)?$').firstMatch(path);
    if (match == null) return null;
    final id = match.group(1) == null ? null : int.parse(match.group(1)!);
    if (r.method == 'DELETE') {
      final p = printers.firstWhere((p) => p['id'] == id);
      final q = r.url.queryParameters;
      final asked = _askOpenTickets(
        p,
        q['openTickets'] == null
            ? null
            : {'action': q['openTickets'], if (q['target'] != null) 'target': int.parse(q['target']!)},
        'delete',
      );
      if (asked != null) return asked;
      printers.remove(p);
      return http.Response('', 204);
    }
    if (match.group(2) != null) {
      final p = printers.firstWhere((p) => p['id'] == id);
      testPrints.add(p['name'] as String);
      final error = testPrintErrors[p['name']];
      return _json(200, {'success': error == null, 'error': error});
    }
    final errors = <String, String>{};
    if ((body!['name'] as String).isEmpty) errors['name'] = 'must not be blank';
    final connection = body['connection'] as String? ?? 'epos';
    if (connection != 'usb' && ((body['address'] as String?) ?? '').isEmpty) {
      errors['address'] = 'Enter the printer\'s IP address or host name';
    }
    final categoryIds = [for (final c in body['categoryIds'] as List? ?? const []) c as int];
    final unknown = categoryIds.where((c) => !categories.any((k) => k['id'] == c));
    if (unknown.isNotEmpty) errors['categoryIds'] = 'Unknown category: ${unknown.first}';
    if (errors.isNotEmpty) return _problem(400, 'Validation failed', errors);
    if (id == null) {
      final newId = addPrinter(
        body['name'] as String,
        tickets: body['printsTickets'] as bool? ?? false,
        receipts: body['printsReceipts'] as bool? ?? false,
        categoryIds: categoryIds,
        address: connection == 'usb' ? null : body['address'] as String,
        active: body['active'] as bool,
        connection: connection,
        port: connection == 'escpos' ? body['port'] as int? ?? 9100 : null,
        paperWidth: body['paperWidth'] as int? ?? 80,
        usb: body['usb'] as Map<String, dynamic>?,
      );
      return _json(201, {
        ..._printerJson(printers.firstWhere((p) => p['id'] == newId)),
        if (connection == 'usb') 'bridgeToken': 'token-$newId-${++_bridgeTokens}',
      });
    }
    final existing = printers.firstWhere((p) => p['id'] == id);
    if (existing['active'] == true && body['active'] == false) {
      final asked = _askOpenTickets(existing, body['openTickets'] as Map<String, dynamic>?, 'deactivate');
      if (asked != null) return asked;
    }
    final p = existing
      ..addAll({...body}..remove('openTickets'))
      ..['categoryIds'] = categoryIds;
    return _json(200, _printerJson(p));
  }

  int _bridgeTokens = 0;

  /// Every `POST /admin/printers/{id}/pair`, with the token it returned.
  final pairings = <({int printerId, Map<String, dynamic>? usb, String token})>[];

  // --- station

  /// What `/station/printers` answers, as the station's assigned printers.
  final stationPrinters = <Map<String, dynamic>>[];

  /// Tickets per printer id, as `/station/tickets` lists them.
  final stationTickets = <int, List<Map<String, dynamic>>>{};

  /// Method, path, and body of every changing station request.
  final stationWrites = <({String method, String path, Map<String, dynamic>? body})>[];

  Map<String, dynamic> addStationPrinter(
    String name, {
    String status = 'ready',
    int waiting = 0,
    int unclear = 0,
    String? lastPrintedLabel,
    int? oldestWaitingSeconds,
  }) {
    final p = {
      'id': _nextPrinterId++,
      'name': name,
      'status': status,
      'waiting': waiting,
      'unclear': unclear,
      'lastPrintedLabel': lastPrintedLabel,
      'oldestWaitingSeconds': oldestWaitingSeconds,
    };
    stationPrinters.add(p);
    stationTickets[p['id'] as int] = [];
    return p;
  }

  Map<String, dynamic> addStationTicket(
    Map<String, dynamic> printer,
    Map<String, dynamic> order, {
    String status = 'printed',
    String kind = 'normal',
    String? label,
    String? waitingReason,
    String? error,
    int lines = 1,
  }) {
    final t = {
      'id': _nextTicketId++,
      'orderId': order['id'],
      'label': label,
      'kind': kind,
      'status': status,
      'waitingReason': waitingReason,
      'error': error,
      'tableLabel': order['tableLabel'],
      'waiter': order['waiter'],
      'lines': lines,
      'resolution': null,
      'reprinted': false,
      'needsResolution': status == 'unclear',
      'createdAt': order['sentAt'],
    };
    stationTickets[printer['id'] as int]!.insert(0, t);
    return t;
  }

  http.Response? _stationRoutes(http.Request r, Map<String, dynamic>? body, FakeStaff me) {
    final path = r.url.path;
    if (!path.startsWith('/station/')) return null;
    if (me.role != 'station') return _problem(403, 'Forbidden');
    if (r.method != 'GET') stationWrites.add((method: r.method, path: path, body: body));
    if (path == '/station/printers') return _json(200, stationPrinters);
    if (path == '/station/tickets') {
      final tickets = stationTickets[int.parse(r.url.queryParameters['printerId']!)];
      if (tickets == null) return _problem(403, 'This station does not show that printer');
      final sorted = [
        ...tickets.where((t) => t['needsResolution'] == true),
        ...tickets.where((t) => t['needsResolution'] != true),
      ];
      final json = jsonEncode(sorted);
      final etag = '"${json.hashCode}"';
      if (r.headers['If-None-Match'] == etag) return http.Response('', 304);
      return http.Response(
        json,
        200,
        headers: {'content-type': 'application/json; charset=utf-8', 'etag': etag},
      );
    }
    final ticketAction = RegExp(r'^/station/tickets/(\d+)/(resolve|reprint)$').firstMatch(path);
    if (ticketAction != null) {
      final id = int.parse(ticketAction.group(1)!);
      final entry = stationTickets.entries.firstWhere((e) => e.value.any((t) => t['id'] == id));
      final ticket = entry.value.firstWhere((t) => t['id'] == id);
      final reprint = ticketAction.group(2) == 'reprint' || body?['resolution'] == 'reprint';
      if (ticketAction.group(2) == 'resolve') {
        if (ticket['needsResolution'] != true) {
          return _problem(409, 'The ticket was already resolved');
        }
        ticket
          ..['needsResolution'] = false
          ..['resolution'] = body!['resolution'];
        if (!reprint) ticket['status'] = 'printed';
      }
      if (reprint) {
        ticket['reprinted'] = true;
        entry.value.insert(0, {
          ...ticket,
          'id': _nextTicketId++,
          'kind': 'reprint',
          'status': 'pending',
          'needsResolution': false,
          'reprinted': false,
          'resolution': null,
        });
      }
      return _json(200, {'id': ticket['id'], 'status': ticket['status']});
    }
    final orderMatch = RegExp(r'^/station/orders/(\d+)(?:/lines/(\d+)/cancel|/(void))?$')
        .firstMatch(path);
    if (orderMatch == null) return null;
    final o = order(int.parse(orderMatch.group(1)!));
    if (r.method == 'GET') return _json(200, _orderJson(o));
    final who = staff.where(
      (s) =>
          s.username == body!['username'] &&
          s.pin == body['pin'] &&
          s.active &&
          s.role != 'station',
    );
    if (who.isEmpty) return _problem(400, 'Validation failed', {'pin': 'Wrong username or PIN'});
    final lines = (o['lines'] as List).cast<Map<String, dynamic>>();
    final reason = body!['reason'] as String;
    void cancel(Map<String, dynamic> l) => l
      ..['status'] = 'cancelled'
      ..['cancelReason'] = reason
      ..['cancelledBy'] = who.first.displayName
      ..['cancelledAtStation'] = me.displayName;
    if (orderMatch.group(2) != null) {
      cancel(lines.firstWhere((l) => l['id'] == int.parse(orderMatch.group(2)!)));
    } else {
      lines.where((l) => l['status'] == 'sent').forEach(cancel);
      o
        ..['status'] = 'voided'
        ..['voidReason'] = reason
        ..['voidedBy'] = who.first.displayName
        ..['voidedAtStation'] = me.displayName;
    }
    o['version'] = (o['version'] as int) + 1;
    return _json(200, _orderJson(o));
  }

  // --- export

  /// Query parameters of every export request.
  final exportQueries = <Map<String, String>>[];

  http.Response? _exportRoute(http.Request r, FakeStaff me) {
    if (r.url.path != '/exports/orders.csv') return null;
    if (me.role != 'admin') return _problem(403, 'Forbidden');
    final q = r.url.queryParameters;
    exportQueries.add(q);
    if (q['from']!.compareTo(q['to']!) > 0) {
      return _problem(400, 'Validation failed', {
        'from': 'The start date must not be after the end date',
      });
    }
    return http.Response.bytes(
      utf8.encode('\uFEFForder_id,table\r\n'),
      200,
      headers: {
        'content-type': 'text/csv; charset=UTF-8',
        'content-disposition': 'attachment; filename="orders_${q['from']}_${q['to']}.csv"',
      },
    );
  }

  // --- tables

  final tables = <Map<String, dynamic>>[];
  int _nextTableId = 500;

  int addTable(String number, {String? name, bool active = true, int? groupId}) {
    final id = _nextTableId++;
    tables.add({'id': id, 'number': number, 'name': name, 'active': active, 'groupId': groupId});
    return id;
  }

  /// Table groups in display order (change add-table-groups).
  final tableGroups = <Map<String, dynamic>>[];
  int _nextGroupId = 900;

  int addTableGroup(String name) {
    final id = _nextGroupId++;
    tableGroups.add({'id': id, 'name': name, 'displayOrder': tableGroups.length});
    return id;
  }

  http.Response? _tableGroupRoutes(http.Request r, Map<String, dynamic>? body) {
    final path = r.url.path;
    if (path == '/table-groups') {
      return _json(200, [
        for (final g in tableGroups) {'id': g['id'], 'name': g['name']},
      ]);
    }
    if (path == '/admin/table-groups' && r.method == 'GET') return _json(200, tableGroups);
    if (path == '/admin/table-groups/order' && r.method == 'PUT') {
      final ids = (body!['ids'] as List).cast<int>();
      final byId = {for (final g in tableGroups) g['id'] as int: g};
      if (ids.length != byId.length || !ids.every(byId.containsKey)) {
        return _problem(400, 'Validation failed', {'ids': 'Must list every entry exactly once'});
      }
      tableGroups
        ..clear()
        ..addAll([for (final id in ids) byId[id]!]);
      for (final (i, g) in tableGroups.indexed) {
        g['displayOrder'] = i;
      }
      return _json(200, tableGroups);
    }
    final match = RegExp(r'^/admin/table-groups(?:/(\d+))?$').firstMatch(path);
    if (match == null) return null;
    final id = match.group(1) == null ? null : int.parse(match.group(1)!);
    if (id != null && !tableGroups.any((g) => g['id'] == id)) {
      return _problem(404, 'Table group not found');
    }
    if (r.method == 'DELETE') {
      tableGroups.removeWhere((g) => g['id'] == id);
      for (final t in tables.where((t) => t['groupId'] == id)) {
        t['groupId'] = null;
      }
      return http.Response('', 204);
    }
    final name = (body!['name'] as String? ?? '').trim();
    if (name.isEmpty || name.length > 60) {
      return _problem(400, 'Validation failed', {'name': 'Name must be 1 to 60 characters'});
    }
    if (tableGroups.any(
        (g) => (g['name'] as String).toLowerCase() == name.toLowerCase() && g['id'] != id)) {
      return _problem(400, 'Validation failed', {'name': 'A group with this name already exists'});
    }
    if (id == null) {
      final newId = addTableGroup(name);
      return _json(201, tableGroups.firstWhere((g) => g['id'] == newId));
    }
    final g = tableGroups.firstWhere((g) => g['id'] == id)..['name'] = name;
    return _json(200, g);
  }

  /// Numeric numbers first in numeric order, then the rest, like the backend.
  int _byNumber(Map<String, dynamic> a, Map<String, dynamic> b) {
    final x = a['number'] as String, y = b['number'] as String;
    final nx = int.tryParse(x), ny = int.tryParse(y);
    if (nx != null && ny != null) return nx.compareTo(ny);
    if (nx != null) return -1;
    if (ny != null) return 1;
    return x.compareTo(y);
  }

  http.Response? _tableRoutes(http.Request r, Map<String, dynamic>? body) {
    final path = r.url.path;
    if (path == '/tables') {
      return _json(200, [
        for (final t in tables.where((t) => t['active'] == true).toList()..sort(_byNumber))
          {'id': t['id'], 'number': t['number'], 'name': t['name'], 'groupId': t['groupId']},
      ]);
    }
    if (path == '/admin/tables' && r.method == 'GET') {
      return _json(200, tables.toList()..sort(_byNumber));
    }
    if (path == '/admin/tables/delete' && r.method == 'POST') {
      final ids = (body?['ids'] as List?) ?? const [];
      if (ids.isEmpty) return _problem(400, 'Validation failed', {'ids': 'Choose at least one table'});
      tables.removeWhere((t) => ids.contains(t['id']));
      return http.Response('', 204);
    }
    final match = RegExp(r'^/admin/tables(?:/(\d+))?$').firstMatch(path);
    if (match == null) return null;
    final id = match.group(1) == null ? null : int.parse(match.group(1)!);
    if (r.method == 'DELETE') {
      tables.removeWhere((t) => t['id'] == id);
      return http.Response('', 204);
    }
    final number = (body!['number'] as String? ?? '').trim().toUpperCase();
    if (!RegExp(r'^[A-Z0-9]{1,10}$').hasMatch(number)) {
      return _problem(400, 'Validation failed', {
        'number': 'Number must be 1 to 10 letters or digits',
      });
    }
    if (tables.any((t) => t['number'] == number && t['id'] != id)) {
      return _problem(400, 'Validation failed', {'number': 'This number is already in use'});
    }
    final groupId = body['groupId'] as int?;
    if (groupId != null && !tableGroups.any((g) => g['id'] == groupId)) {
      return _problem(400, 'Validation failed', {'groupId': 'This group does not exist'});
    }
    if (id == null) {
      final newId = addTable(number, name: body['name'] as String?, groupId: groupId);
      return _json(201, tables.firstWhere((t) => t['id'] == newId));
    }
    final t = tables.firstWhere((t) => t['id'] == id)
      ..['number'] = number
      ..['name'] = body['name']
      ..['active'] = body['active']
      ..['groupId'] = groupId;
    return _json(200, t);
  }

  /// Settings, customers, invoices, and the sales report (add-salon-mode).
  late final salon = FakeSalon(this);

  late final http.Client client = MockClient(_handle);

  Future<http.Response> _handle(http.Request r) async {
    if (offline) throw http.ClientException('Server unreachable', r.url);
    final path = r.url.path;
    if (path == '/admin/printers/discover') {
      await discoveryGate?.future;
    }
    final isJson = r.headers['Content-Type']?.startsWith('application/json') ?? false;
    final body = isJson && r.body.isNotEmpty ? jsonDecode(r.body) as Map<String, dynamic> : null;

    // Business name for the app's code check (change cloud-hosting).
    if (r.method == 'GET' && path == '/installation') {
      if (suspended) return _problem(503, 'Not available');
      return _json(200, {'businessName': businessName});
    }

    if (r.method == 'POST' && path == '/auth/login') {
      final match = staff.where(
        (s) =>
            s.username.toLowerCase() == (body!['username'] as String).toLowerCase() &&
            s.pin == body['pin'] &&
            s.active,
      );
      if (match.isEmpty) return _problem(401, 'Invalid credentials');
      final token = 'token-${sessions.length + 1}-${match.first.username}';
      sessions[token] = match.first;
      return _json(200, {
        'token': token,
        'expiresAt': '2030-01-01T00:00:00Z',
        'staff': match.first.toJson(),
      });
    }

    final auth = r.headers['Authorization'];
    final me = auth == null ? null : sessions[auth.substring('Bearer '.length)];
    if (me == null) return _problem(401, 'Authentication required');

    if (path == '/auth/me') return _json(200, me.toJson());
    if (path == '/auth/logout') {
      sessions.remove(auth!.substring('Bearer '.length));
      return http.Response('', 204);
    }

    if (path.startsWith('/admin/') && me.role != 'admin') {
      return _problem(403, 'Forbidden');
    }
    final salonResponse = salon._routes(r, body, me);
    if (salonResponse != null) return salonResponse;
    final stationResponse = _stationRoutes(r, body, me);
    if (stationResponse != null) return stationResponse;
    final exportResponse = _exportRoute(r, me);
    if (exportResponse != null) return exportResponse;
    final printerResponse = _printerRoutes(r, body);
    if (printerResponse != null) return printerResponse;
    final tableResponse = _tableRoutes(r, body) ?? _tableGroupRoutes(r, body);
    if (tableResponse != null) return tableResponse;
    final menuResponse = _menuRoutes(r, body);
    if (menuResponse != null) return menuResponse;
    final orderResponse = _orderRoutes(r, body, me);
    if (orderResponse != null) return orderResponse;
    if (path == '/admin/staff' && r.method == 'GET') {
      return _json(200, [for (final s in staff) s.toJson()]);
    }
    if (path.startsWith('/admin/staff') && body?['role'] == 'station') {
      if ((body!['printerIds'] as List? ?? const []).isEmpty) {
        return _problem(400, 'Validation failed', {
          'printerIds': 'A station needs at least one printer',
        });
      }
    }
    if (path == '/admin/staff' && r.method == 'POST') {
      final username = body!['username'] as String;
      if (staff.any((s) => s.username.toLowerCase() == username.toLowerCase())) {
        return _problem(400, 'Validation failed', {'username': 'Username already exists'});
      }
      final s = addStaff(
        username,
        body['role'] as String,
        body['pin'] as String,
        displayName: body['displayName'] as String,
      )..printerIds = [for (final id in body['printerIds'] as List? ?? const []) id as int];
      return _json(201, s.toJson());
    }
    final idMatch = RegExp(r'^/admin/staff/(\d+)(/pin)?$').firstMatch(path);
    if (idMatch != null) {
      final s = staff.firstWhere((s) => s.id == int.parse(idMatch.group(1)!));
      if (idMatch.group(2) != null) {
        s.pin = body!['pin'] as String;
        return http.Response('', 204);
      }
      s
        ..displayName = body!['displayName'] as String
        ..role = body['role'] as String
        ..active = body['active'] as bool
        ..printerIds = s.role == 'station'
            ? [for (final id in body['printerIds'] as List? ?? const []) id as int]
            : [];
      if (!s.active) sessions.removeWhere((_, v) => v == s);
      return _json(200, s.toJson());
    }
    return _problem(404, 'Not found');
  }

  static http.Response _json(int status, Object body) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  static http.Response _problem(int status, String detail, [Map<String, String>? errors]) =>
      _json(status, {'status': status, 'detail': detail, 'errors': ?errors});
}
