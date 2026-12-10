import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paynesh_pos/bridge/bridge_api.dart';
import 'package:paynesh_pos/bridge/bridge_loop.dart';
import 'package:paynesh_pos/bridge/bridge_store.dart';
import 'package:paynesh_pos/bridge/escpos_status.dart';

import 'support/fake_usb_port.dart';

/// Change add-escpos-printers, tasks 5.1 and 5.2 (design D5, D6).
void main() {
  test('the status table matches the vectors shared with the server', () {
    final file = jsonDecode(File('../testdata/escpos_status_vectors.json').readAsStringSync()) as Map;
    final vectors = file['vectors'] as List;
    expect(vectors.length, greaterThan(5));
    for (final v in vectors) {
      final expected = (v['state'] as String).toLowerCase().replaceAll('_', ' ');
      expect(interpretStatus(v['n1'] as int?, v['n2'] as int?, v['n4'] as int?), expected, reason: v['name'] as String);
    }
  });

  group('BridgeApi', () {
    test('polls with the bridge token and decodes job and test data', () async {
      late http.Request seen;
      final api = BridgeApi(
        baseUrl: () => 'http://pos',
        httpClient: MockClient((r) async {
          seen = r;
          return http.Response(
            jsonEncode({
              'job': {'id': 7, 'attempt': 2, 'data': base64Encode([1, 2, 3])},
              'test': {'id': 'abc', 'data': base64Encode([4])},
              'waiting': 3,
            }),
            200,
          );
        }),
      );

      final poll = await api.poll('tok', status: 'paper near end');

      expect(seen.url.toString(), 'http://pos/bridge/poll');
      expect(seen.headers['Authorization'], 'Bridge tok');
      expect(jsonDecode(seen.body), {'status': 'paper near end'});
      expect((poll.job!.id, poll.job!.attempt), ('7', 2));
      expect(poll.job!.data, [1, 2, 3]);
      expect((poll.test!.id, poll.test!.attempt), ('abc', null));
      expect(poll.test!.data, [4]);
      expect(poll.waiting, 3);
    });

    test('reports results and tells 401 and unreachable servers apart', () async {
      final bodies = <String, Object?>{};
      var status = 204;
      final api = BridgeApi(
        baseUrl: () => 'http://pos',
        httpClient: MockClient((r) async {
          if (r.url.host == 'down') throw const SocketException('down');
          bodies[r.url.path] = jsonDecode(r.body);
          return http.Response('', status);
        }),
      );

      await api.jobResult('t', '7', attempt: 1, outcome: BridgeOutcome.notSent, reason: 'paper end');
      await api.testResult('t', 'abc', outcome: BridgeOutcome.printed);
      expect(bodies['/bridge/jobs/7/result'], {'attempt': 1, 'outcome': 'NOT_SENT', 'reason': 'paper end'});
      expect(bodies['/bridge/tests/abc/result'], {'outcome': 'PRINTED'});

      status = 401;
      expect(() => api.poll('t', status: 'ready'), throwsA(isA<BridgeUnauthorized>()));
      final down = BridgeApi(baseUrl: () => 'http://down', httpClient: MockClient((r) async => throw const SocketException('x')));
      expect(
        () => down.poll('t', status: 'ready'),
        throwsA(isA<BridgeServerError>().having((e) => e.status, 'status', 0)),
      );
    });
  });

  group('bridge loop', () {
    late FakeUsbPort port;
    late List<({String path, Map<String, dynamic> body})> requests;
    late List<Map<String, dynamic>?> jobs;
    late int pollStatus;

    BridgeLoop loop({int chunkSize = 4096}) {
      final api = BridgeApi(
        baseUrl: () => 'http://pos',
        httpClient: MockClient((r) async {
          requests.add((path: r.url.path, body: jsonDecode(r.body) as Map<String, dynamic>));
          if (r.url.path == '/bridge/poll') {
            if (pollStatus != 200) return http.Response('', pollStatus);
            final job = jobs.isEmpty ? null : jobs.removeAt(0);
            return http.Response(jsonEncode({'job': job, 'test': null, 'waiting': job == null ? 0 : 1}), 200);
          }
          return http.Response('', 204);
        }),
      );
      return BridgeLoop(
        printer: PairedPrinter(
          printerId: 1,
          name: 'Counter',
          token: 'tok',
          usb: (vendorId: 0x36FC, productId: 0x8002, serial: null),
        ),
        api: api,
        port: port,
        chunkSize: chunkSize,
      );
    }

    Map<String, dynamic> job(List<int> data) => {'id': 5, 'attempt': 1, 'data': base64Encode(data)};

    Map<String, dynamic>? resultBody() =>
        requests.where((r) => r.path == '/bridge/jobs/5/result').map((r) => r.body).firstOrNull;

    setUp(() {
      port = FakeUsbPort();
      requests = [];
      jobs = [];
      pollStatus = 200;
    });

    test('prints a job and reports it printed', () async {
      jobs.add(job([0x1B, 0x40, 65, 66]));
      final l = loop();

      await l.runOnce();

      expect(port.printed.toBytes(), [0x1B, 0x40, 65, 66]);
      expect(resultBody(), {'attempt': 1, 'outcome': 'PRINTED'});
      expect(requests.first.body, {'status': 'ready'});
      expect(l.state.lastResult, startsWith('Ticket printed at'));
    });

    test('stop waits for an active USB transfer before closing the connection', () async {
      jobs.add(job([1, 2, 3]));
      final writeStarted = Completer<void>();
      final allowWrite = Completer<void>();
      port
        ..dataWriteStarted = writeStarted
        ..blockDataWrite = allowWrite;
      final l = loop();

      final round = l.runOnce();
      await writeStarted.future;
      var stopped = false;
      final stopping = l.stop().then((_) => stopped = true);
      await Future<void>.delayed(Duration.zero);

      expect(stopped, isFalse);
      expect(port.closed, 0);
      allowWrite.complete();
      await round;
      await stopping;

      expect(port.printed.toBytes(), [1, 2, 3]);
      expect(port.closed, 1);
    });

    test('paper end before sending sends nothing', () async {
      port.n4 = 0x72;
      jobs.add(job([1, 2, 3]));
      final l = loop();

      await l.runOnce();

      expect(port.printed.toBytes(), isEmpty);
      expect(requests.first.body, {'status': 'paper end'});
      expect(resultBody(), {'attempt': 1, 'outcome': 'NOT_SENT', 'reason': 'paper end'});
      expect(l.state.status, 'paper end');
    });

    test('paper end after sending is unclear', () async {
      port.n4After = 0x72;
      jobs.add(job([1, 2, 3]));

      await loop().runOnce();

      expect(resultBody(), {'attempt': 1, 'outcome': 'UNCLEAR', 'reason': 'paper end while printing'});
    });

    test('a transfer error after the first chunk is unclear', () async {
      port.failWrite = 2;
      jobs.add(job(List.filled(10, 7)));

      await loop(chunkSize: 4).runOnce();

      expect(port.printed.toBytes(), hasLength(4));
      expect(resultBody(), {'attempt': 1, 'outcome': 'UNCLEAR', 'reason': 'USB connection lost while printing'});
    });

    test('a transfer error on the first chunk sent nothing', () async {
      port.failWrite = 1;
      jobs.add(job(List.filled(10, 7)));

      await loop(chunkSize: 4).runOnce();

      expect(resultBody(), {'attempt': 1, 'outcome': 'NOT_SENT', 'reason': 'printer offline'});
    });

    test('an unplugged printer is reported offline and its job waits', () async {
      port.connected = false;
      jobs.add(job([1]));
      final l = loop();

      await l.runOnce();

      expect(requests.first.body, {'status': 'offline', 'statusDetail': 'USB printer not connected'});
      expect(resultBody(), {'attempt': 1, 'outcome': 'NOT_SENT', 'reason': 'printer offline'});
    });

    test('a printer without status answers prints and is reported ready', () async {
      port
        ..n1 = null
        ..n2 = null
        ..n4 = null;
      jobs.add(job([9]));
      final l = loop();

      await l.runOnce();

      expect(requests.first.body, {'status': 'ready'});
      expect(port.printed.toBytes(), [9]);
      expect(resultBody(), {'attempt': 1, 'outcome': 'PRINTED'});
    });

    test('401 stops the loop and marks the printer removed', () async {
      pollStatus = 401;
      final l = loop();
      l.start();
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(l.state.removed, isTrue);
      expect(l.running, isFalse);
      await l.runOnce();
      expect(requests, hasLength(1));
    });

    test('an unreachable server is shown and the loop keeps the printer', () async {
      pollStatus = 503;
      final l = loop();

      await l.runOnce();

      expect(l.state.serverError, isNotNull);
      expect(l.state.removed, isFalse);
      pollStatus = 200;
      await l.runOnce();
      expect(l.state.serverError, isNull);
    });
  });

  test('the bridge store keeps pairings by printer', () async {
    final store = InMemoryBridgeStore();
    final usb = (vendorId: 1, productId: 2, serial: null);
    await store.save(PairedPrinter(printerId: 1, name: 'A', token: 'a', usb: usb));
    await store.save(PairedPrinter(printerId: 2, name: 'B', token: 'b', usb: usb));
    await store.save(PairedPrinter(printerId: 1, name: 'A', token: 'a2', usb: usb));
    await store.remove(2);

    final list = await store.list();
    expect([for (final p in list) (p.printerId, p.token)], [(1, 'a2')]);
    expect(Uint8List(0), isEmpty);
  });
}
