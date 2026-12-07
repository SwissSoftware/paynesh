import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paynesh_pos/admin/printers_api.dart';
import 'package:paynesh_pos/api/api_client.dart';
import 'package:paynesh_pos/auth/token_store.dart';

void main() {
  test('found printers with and without a configured printer and hint parse', () {
    final ready = FoundPrinter.fromJson({
      'address': '192.168.1.115',
      'state': 'READY',
      'hint': null,
      'configuredPrinter': null,
    });
    final other = FoundPrinter.fromJson({
      'address': '192.168.1.116',
      'state': 'READY',
      'hint': 'The device ID is not local_printer',
    });
    final off = FoundPrinter.fromJson({'address': '192.168.1.77', 'state': 'EPOS_OFF'});
    final bar = FoundPrinter.fromJson({
      'address': '192.168.1.50',
      'state': 'READY',
      'configuredPrinter': {'id': 3, 'name': 'Bar'},
    });

    expect((ready.ready, ready.hint, ready.configured), (true, null, false));
    expect(other.hint, 'The device ID is not local_printer');
    expect((off.ready, off.configured), (false, false));
    expect((bar.configured, bar.configuredId, bar.configuredName), (true, 3, 'Bar'));
  });

  test('not answering, not Epson, and unknown states parse with their reason', () {
    final gone = FoundPrinter.fromJson({
      'address': '192.168.1.50',
      'state': 'NO_ANSWER',
      'reason': 'no connection',
      'configuredPrinter': {'id': 3, 'name': 'Bar'},
    });
    final router = FoundPrinter.fromJson({
      'address': '192.168.1.1',
      'state': 'NOT_EPSON',
      'reason': 'not an Epson printer',
    });
    final future = FoundPrinter.fromJson({'address': '192.168.1.9', 'state': 'SOMETHING_NEW'});

    expect(
      (gone.state, gone.ready, gone.reason, gone.configuredName),
      (FoundState.notAnswering, false, 'no connection', 'Bar'),
    );
    expect((router.state, router.reason), (FoundState.notEpson, 'not an Epson printer'));
    expect((future.state, future.ready), (FoundState.other, false));
  });

  test('the search result tells a checked address and slow printers', () async {
    final api = PrintersApi(
      ApiClient(
        baseUrl: 'http://pos',
        tokenStore: InMemoryTokenStore(),
        httpClient: MockClient(
          (r) async => http.Response(
            jsonEncode({
              'network': '192.168.1.107',
              'kind': 'ADDRESS',
              'durationMs': 1200,
              'retried': 1,
              'printers': [
                {'address': '192.168.1.107', 'state': 'READY'},
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          ),
        ),
      ),
    );

    final result = await api.discover(network: ' 192.168.1.107 ');

    expect((result.network, result.singleAddress, result.retried), ('192.168.1.107', true, 1));
    expect(result.printers.single.ready, isTrue);
  });

  test('the server networks to choose from are read from the error', () {
    expect(
      searchNetworkChoices(
        ApiError(
          400,
          'Validation failed',
          {'network': 'Enter the network'},
          {
            'networks': ['192.168.1', '10.0.5'],
          },
        ),
      ),
      ['192.168.1', '10.0.5'],
    );
    expect(searchNetworkChoices(ApiError(400, 'Validation failed')), isEmpty);
  });

  group('open tickets', () {
    final requests = <http.Request>[];
    var answer = http.Response('', 204);

    PrintersApi api() {
      requests.clear();
      return PrintersApi(
        ApiClient(
          baseUrl: 'http://pos',
          tokenStore: InMemoryTokenStore(),
          httpClient: MockClient((r) async {
            requests.add(r);
            return answer;
          }),
        ),
      );
    }

    Future<OpenTicketsRequired?> deactivate(
      PrintersApi api, [
      OpenTicketsChoice? choice,
    ]) => api.update(
      7,
      name: 'Bar',
      address: '192.168.1.50',
      deviceId: 'local_printer',
      printsTickets: true,
      printsReceipts: false,
      categoryIds: const [],
      active: false,
      openTickets: choice,
    );

    test('the 409 open-tickets answer becomes a result', () async {
      answer = http.Response(
        jsonEncode({
          'status': 409,
          'detail': 'The printer has 4 open tickets (1 unclear)',
          'code': 'open-tickets',
          'pending': 3,
          'unclear': 1,
          'suggestedTarget': {'id': 9, 'name': 'Kitchen'},
        }),
        409,
      );
      final asked = await api().delete(7);

      expect(asked, isNotNull);
      expect((asked!.pending, asked.unclear, asked.total), (3, 1, 4));
      expect(
        (asked.suggestedTargetId, asked.suggestedTargetName),
        (9, 'Kitchen'),
      );

      answer = http.Response(
        jsonEncode({
          'status': 409,
          'code': 'open-tickets',
          'pending': 1,
          'unclear': 0,
          'suggestedTarget': null,
        }),
        409,
      );
      final none = await deactivate(api());
      expect(none!.suggestedTargetId, isNull);
    });

    test('other errors are thrown', () async {
      answer = http.Response(
        jsonEncode({
          'status': 409,
          'detail': 'The target printer is not active',
          'errors': {'target': 'x'},
        }),
        409,
      );
      await expectLater(
        api().delete(7, openTickets: const OpenTicketsChoice.redirect(9)),
        throwsA(isA<ApiError>()),
      );
    });

    test('delete sends the choice as query and update in the body', () async {
      answer = http.Response('', 204);
      final client = api();
      expect(
        await client.delete(
          7,
          openTickets: const OpenTicketsChoice.redirect(9),
        ),
        isNull,
      );
      await client.delete(8, openTickets: const OpenTicketsChoice.discard());
      await client.delete(10);
      expect(requests.map((r) => r.url.toString()), [
        'http://pos/admin/printers/7?openTickets=redirect&target=9',
        'http://pos/admin/printers/8?openTickets=discard',
        'http://pos/admin/printers/10',
      ]);

      answer = http.Response(jsonEncode({}), 200);
      await deactivate(client, const OpenTicketsChoice.redirect(9));
      await deactivate(client, const OpenTicketsChoice.discard());
      await deactivate(client);
      final bodies = [
        for (final r in requests.skip(3))
          jsonDecode(r.body) as Map<String, dynamic>,
      ];
      expect(bodies[0]['openTickets'], {'action': 'redirect', 'target': 9});
      expect(bodies[1]['openTickets'], {'action': 'discard'});
      expect(bodies[2].containsKey('openTickets'), isFalse);
    });
  });

  group('printer connections (change add-escpos-printers)', () {
    test('printers of every connection parse; old answers are Epson on 80 mm', () {
      final old = PrinterData.fromJson({
        'id': 1,
        'name': 'Kitchen',
        'address': '192.168.1.107',
        'deviceId': 'local_printer',
        'active': true,
      });
      final bar = PrinterData.fromJson({
        'id': 2,
        'name': 'Bar',
        'connection': 'escpos',
        'address': '192.168.1.120',
        'port': 9100,
        'deviceId': 'local_printer',
        'paperWidth': 58,
        'active': true,
      });
      final counter = PrinterData.fromJson({
        'id': 3,
        'name': 'Counter',
        'connection': 'usb',
        'address': null,
        'usb': {'vendorId': 0x36FC, 'productId': 0x8002, 'serial': null},
        'active': true,
        'status': 'offline',
        'statusDetail': 'print bridge not connected',
      });

      expect((old.connection, old.paperWidth, old.port), ('epos', 80, null));
      expect((bar.connection, bar.address, bar.port, bar.paperWidth), ('escpos', '192.168.1.120', 9100, 58));
      expect((counter.isUsb, counter.address, counter.statusDetail), (true, '', 'print bridge not connected'));
      expect(usbIdentityLabel(counter.usb!), '36FC:8002');
    });

    test('create sends the connection fields; update leaves out the ones not given', () async {
      final bodies = <Map<String, dynamic>>[];
      final api = PrintersApi(
        ApiClient(
          baseUrl: 'http://pos',
          tokenStore: InMemoryTokenStore(),
          httpClient: MockClient((r) async {
            bodies.add(jsonDecode(r.body) as Map<String, dynamic>);
            return http.Response(jsonEncode({'id': 9, 'bridgeToken': 'abc'}), 200,
                headers: {'content-type': 'application/json'});
          }),
        ),
      );

      final created = await api.create(
        name: 'Counter',
        address: '',
        deviceId: 'local_printer',
        printsTickets: false,
        printsReceipts: true,
        categoryIds: const [],
        active: true,
        connection: 'usb',
        paperWidth: 58,
        usb: (vendorId: 14076, productId: 32770, serial: 'A1'),
      );
      await api.update(
        9,
        name: 'Counter',
        address: '',
        deviceId: 'local_printer',
        printsTickets: false,
        printsReceipts: true,
        categoryIds: const [],
        active: true,
      );

      expect(created['bridgeToken'], 'abc');
      expect(bodies[0], containsPair('connection', 'usb'));
      expect(bodies[0], containsPair('paperWidth', 58));
      expect(bodies[0]['usb'], {'vendorId': 14076, 'productId': 32770, 'serial': 'A1'});
      expect(bodies[0].containsKey('port'), isFalse);
      expect(bodies[1].keys, isNot(anyElement(isIn(['connection', 'port', 'paperWidth', 'usb']))));
    });
  });
}
