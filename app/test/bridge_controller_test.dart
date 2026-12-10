import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paynesh_pos/bridge/bridge_controller.dart';
import 'package:paynesh_pos/bridge/bridge_store.dart';

import 'support/fake_usb_port.dart';

class _DelayedStore extends InMemoryBridgeStore {
  final reading = Completer<void>();
  final resume = Completer<void>();

  @override
  Future<List<PairedPrinter>> list() async {
    reading.complete();
    await resume.future;
    return super.list();
  }
}

void main() {
  const usb = (vendorId: 1, productId: 2, serial: 'USB1');

  PairedPrinter printer(String token) => PairedPrinter(printerId: 5, name: 'Counter', token: token, usb: usb);

  Future<void> waitFor(bool Function() condition) async {
    for (var i = 0; i < 100; i++) {
      if (condition()) return;
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    expect(condition(), isTrue, reason: 'Timed out waiting for the bridge controller');
  }

  test('starts after pairing, isolates businesses, and restores pairings after restart', () async {
    final store = InMemoryBridgeStore();
    final port = FakeUsbPort();
    final requests = <({String host, String token})>[];
    final controller = BridgeController(
      store: store,
      port: port,
      pollInterval: const Duration(seconds: 30),
      httpClient: MockClient((request) async {
        if (request.url.path == '/api/bridge/poll') {
          requests.add((host: request.url.host, token: request.headers['Authorization']!.substring(7)));
          return http.Response(jsonEncode({'waiting': 0}), 200);
        }
        return http.Response('', 204);
      }),
    );

    await store.save(printer('legacy-token'));
    await controller.setContext(
      baseUrl: 'https://alpha.test/api', businessCode: 'alpha', enabled: true, migrateLegacy: true,
    );
    await waitFor(() => requests.any((r) => r.host == 'alpha.test' && r.token == 'legacy-token'));
    expect(controller.loops, hasLength(1));

    await controller.setContext(baseUrl: 'https://other.test/api', businessCode: 'alpha', enabled: true);
    expect(await store.list(), isEmpty);
    expect(requests.any((r) => r.host == 'other.test'), isFalse);

    await controller.setContext(baseUrl: 'https://beta.test/api', businessCode: 'beta', enabled: true);
    expect(await store.list(), isEmpty);
    await store.save(printer('beta-token'));
    await waitFor(() => requests.any((r) => r.host == 'beta.test' && r.token == 'beta-token'));
    expect(requests.where((r) => r.token == 'legacy-token').every((r) => r.host == 'alpha.test'), isTrue);

    await controller.setContext(
      baseUrl: 'https://alpha.test/api', businessCode: 'alpha', enabled: true, migrateLegacy: true,
    );
    await waitFor(() => requests.where((r) => r.host == 'alpha.test' && r.token == 'legacy-token').length >= 2);
    expect((await store.list()).single.token, 'legacy-token');

    await controller.setContext(baseUrl: 'https://alpha.test/api', businessCode: 'alpha', enabled: false);
    controller.dispose();

    final restarted = BridgeController(
      store: store,
      port: port,
      pollInterval: const Duration(seconds: 30),
      httpClient: MockClient((request) async {
        if (request.url.path == '/api/bridge/poll') {
          requests.add((host: request.url.host, token: request.headers['Authorization']!.substring(7)));
          return http.Response(jsonEncode({'waiting': 0}), 200);
        }
        return http.Response('', 204);
      }),
    );
    await restarted.setContext(baseUrl: 'https://alpha.test/api', businessCode: 'alpha', enabled: true);
    await waitFor(() => requests.where((r) => r.host == 'alpha.test' && r.token == 'legacy-token').length >= 3);
    expect(restarted.loops, hasLength(1));

    await restarted.setContext(baseUrl: 'https://alpha.test/api', businessCode: 'alpha', enabled: false);
    restarted.dispose();
  });

  test('does not restart a pairing rejected by the server', () async {
    final store = InMemoryBridgeStore();
    final port = FakeUsbPort();
    var polls = 0;
    final controller = BridgeController(
      store: store,
      port: port,
      httpClient: MockClient((request) async {
        if (request.url.path == '/api/bridge/poll') {
          polls++;
          return http.Response('', 401);
        }
        return http.Response('', 204);
      }),
    );
    await store.save(printer('invalid-token'));
    await controller.setContext(
      baseUrl: 'https://alpha.test/api', businessCode: 'alpha', enabled: true, migrateLegacy: true,
    );
    await waitFor(() => controller.loops.single.state.removed);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(polls, 1);
    expect(controller.loops.single.running, isFalse);
    await controller.setContext(baseUrl: 'https://alpha.test/api', businessCode: 'alpha', enabled: false);
    controller.dispose();
  });

  test('never assigns an unowned legacy token to a newly selected business, even after restart', () async {
    final store = InMemoryBridgeStore();
    await store.save(printer('unowned-token'));
    final port = FakeUsbPort();
    final controller = BridgeController(store: store, port: port);
    await controller.setContext(
      baseUrl: '', businessCode: null, enabled: false, quarantineLegacy: true,
    );
    await controller.setContext(baseUrl: 'https://beta.test/api', businessCode: 'beta', enabled: true);
    expect(await store.list(), isEmpty);
    await controller.setContext(baseUrl: 'https://beta.test/api', businessCode: 'beta', enabled: false);
    controller.dispose();

    final restarted = BridgeController(store: store, port: port);
    await restarted.setContext(
      baseUrl: 'https://beta.test/api', businessCode: 'beta', enabled: true, migrateLegacy: true,
    );
    expect(await store.list(), isEmpty);
    expect(restarted.loops, isEmpty);
    await restarted.setContext(baseUrl: 'https://beta.test/api', businessCode: 'beta', enabled: false);
    restarted.dispose();
  });

  test('does not start a loop when disposed while reading pairings', () async {
    final store = _DelayedStore();
    await store.save(printer('token'));
    final controller = BridgeController(store: store, port: FakeUsbPort());
    final starting = controller.setContext(baseUrl: 'http://pos', businessCode: null, enabled: true);
    await store.reading.future;
    controller.dispose();
    store.resume.complete();
    await starting;

    expect(controller.loops, isEmpty);
  });

  test('re-pairing waits for the current ticket before starting the new token', () async {
    final store = InMemoryBridgeStore();
    final writeStarted = Completer<void>();
    final allowWrite = Completer<void>();
    final port = FakeUsbPort()
      ..dataWriteStarted = writeStarted
      ..blockDataWrite = allowWrite;
    final requests = <({String path, String token})>[];
    final controller = BridgeController(
      store: store,
      port: port,
      pollInterval: const Duration(seconds: 30),
      httpClient: MockClient((request) async {
        final token = request.headers['Authorization']!.substring(7);
        requests.add((path: request.url.path, token: token));
        if (request.url.path == '/bridge/poll') {
          return http.Response(jsonEncode({
            'waiting': 0,
            if (token == 'old') 'job': {'id': 42, 'attempt': 1, 'data': base64Encode([1, 2, 3])},
          }), 200);
        }
        return http.Response('', 204);
      }),
    );
    await store.save(printer('old'));
    await controller.setContext(baseUrl: 'http://pos', businessCode: null, enabled: true);
    await writeStarted.future;

    await store.save(printer('new'));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(port.opened, 1);
    expect(port.closed, 0);
    expect(requests.any((r) => r.token == 'new'), isFalse);

    port.dataWriteStarted = null;
    port.blockDataWrite = null;
    allowWrite.complete();
    await waitFor(() => requests.any((r) => r.token == 'new'));
    expect(requests.any((r) => r.path == '/bridge/jobs/42/result' && r.token == 'old'), isTrue);
    expect(port.printed.toBytes(), [1, 2, 3]);
    expect(port.opened, 2);

    await controller.setContext(baseUrl: 'http://pos', businessCode: null, enabled: false);
    controller.dispose();
  });
}