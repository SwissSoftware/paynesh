import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paynesh_pos/bridge/bridge_controller.dart';
import 'package:paynesh_pos/bridge/bridge_screen.dart';
import 'package:paynesh_pos/bridge/bridge_store.dart';

import 'support/app_harness.dart';
import 'support/fake_usb_port.dart';

/// Change add-escpos-printers, task 6.4; spec print-bridge "Print bridge
/// screen", "Bridge access".
void main() {
  const usb = (vendorId: 0x0dd4, productId: 0x0205, serial: 'TD1');
  final counter = PairedPrinter(printerId: 5, name: 'Counter', token: 'tok-5', usb: usb);

  late InMemoryBridgeStore store;
  late FakeUsbPort port;
  late FakeStationDevices devices;
  late BridgeController controller;

  /// The server: [poll] answers each poll; results are recorded.
  late http.Response Function() poll;
  late List<({String path, String auth, Map<String, dynamic> body})> requests;
  late http.Client client;

  setUp(() {
    store = InMemoryBridgeStore();
    port = FakeUsbPort(devices: [(identity: usb, name: 'Custom TD80')]);
    devices = FakeStationDevices();
    requests = [];
    poll = () => http.Response(jsonEncode({'waiting': 0}), 200);
    client = MockClient((r) async {
      requests.add((path: r.url.path, auth: r.headers['Authorization']!, body: jsonDecode(r.body) as Map<String, dynamic>));
      return r.url.path == '/bridge/poll' ? poll() : http.Response('', 204);
    });
    controller = BridgeController(
      store: store,
      port: port,
      httpClient: client,
      pollInterval: const Duration(seconds: 2),
    );
  });

  tearDown(() {
    controller.dispose();
  });


  /// Lets a loop round finish (USB and HTTP answer at once in tests).
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 1));
    }
  }

  Future<void> show(WidgetTester tester) async {
    controller.setContext(baseUrl: 'http://pos', businessCode: null, enabled: true);
    await settle(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: BridgeScreen(
          controller: controller,
          keepAwake: devices,
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  }

  Future<void> stopController(WidgetTester tester) async {
    final stopping = controller.setContext(baseUrl: 'http://pos', businessCode: null, enabled: false);
    await settle(tester);
    await stopping;
  }

  testWidgets('without a paired printer it says so and keeps the display awake while open', (tester) async {
    await show(tester);

    expect(find.byKey(const Key('bridge-empty')), findsOneWidget);
    expect(devices.awake, isTrue);
    await close(tester);
    expect(devices.awake, isFalse);
  });

  testWidgets('prints the job it gets and shows status, waiting tickets, and the last result', (tester) async {
    await store.save(counter);
    var polls = 0;
    poll = () => http.Response(
      jsonEncode({
        'waiting': ++polls == 1 ? 1 : 0,
        if (polls == 1)
          'job': {
            'id': 42,
            'attempt': 1,
            'data': base64Encode([0x1b, 0x40, 0x41]),
          },
      }),
      200,
    );
    await show(tester);

    expect(find.text('Counter'), findsOneWidget);
    expect(port.printed.toBytes(), [0x1b, 0x40, 0x41]);
    final result = requests.firstWhere((r) => r.path == '/bridge/jobs/42/result');
    expect(result.auth, 'Bridge tok-5');
    expect(result.body, {'attempt': 1, 'outcome': 'PRINTED'});
    expect(tester.widget<Text>(find.byKey(const Key('bridge-status-5'))).data, 'Status: ready');
    expect(tester.widget<Text>(find.byKey(const Key('bridge-waiting-5'))).data, 'Waiting: 1');
    expect(tester.widget<Text>(find.byKey(const Key('bridge-last-5'))).data, startsWith('Ticket printed at '));

    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    expect(tester.widget<Text>(find.byKey(const Key('bridge-waiting-5'))).data, 'Waiting: 0');
    expect(requests.where((r) => r.path == '/bridge/poll'), hasLength(2));
    await close(tester);
    await stopController(tester);
  });

  testWidgets('continues printing after leaving the bridge screen', (tester) async {
    await store.save(counter);
    await show(tester);
    await close(tester);
    poll = () => http.Response(jsonEncode({
      'waiting': 1,
      'job': {'id': 42, 'attempt': 1, 'data': base64Encode([65, 66])},
    }), 200);

    await tester.pump(const Duration(seconds: 2));
    await settle(tester);

    expect(port.printed.toBytes(), [65, 66]);
    expect(requests.any((r) => r.path == '/bridge/jobs/42/result' && r.body['outcome'] == 'PRINTED'), isTrue);
    await stopController(tester);
  });

  testWidgets('a printer that is not plugged in is reported offline', (tester) async {
    await store.save(counter);
    port.connected = false;
    await show(tester);

    expect(
      tester.widget<Text>(find.byKey(const Key('bridge-status-5'))).data,
      'Status: offline: USB printer not connected',
    );
    expect(requests.first.body, {'status': 'offline', 'statusDetail': 'USB printer not connected'});
    await close(tester);
    await stopController(tester);
  });

  testWidgets('keeps trying while the server is unreachable', (tester) async {
    await store.save(counter);
    poll = () => http.Response(jsonEncode({'detail': 'down'}), 503);
    await show(tester);

    expect(find.byKey(const Key('bridge-server-5')), findsOneWidget);
    poll = () => http.Response(jsonEncode({'waiting': 0}), 200);
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    expect(find.byKey(const Key('bridge-server-5')), findsNothing);
    await close(tester);
    await stopController(tester);
  });

  testWidgets('a deleted printer stops and can be removed from this device', (tester) async {
    await store.save(counter);
    poll = () => http.Response('', 401);
    await show(tester);

    expect(find.byKey(const Key('bridge-removed-5')), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
    expect(requests.where((r) => r.path == '/bridge/poll'), hasLength(1));

    await tester.tap(find.byKey(const Key('bridge-forget-5')));
    await tester.pump();
    await tester.pump();
    expect(await store.list(), isEmpty);
    expect(find.byKey(const Key('bridge-empty')), findsOneWidget);
    expect(find.byKey(const Key('bridge-printer-5')), findsNothing);
    await close(tester);
    await stopController(tester);
  });

  testWidgets('warns after the screen was hidden', (tester) async {
    await show(tester);
    await store.save(counter);
    await close(tester);
    await show(tester);
    expect(find.byKey(const Key('bridge-hidden-warning')), findsNothing);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();

    expect(find.byKey(const Key('bridge-hidden-warning')), findsOneWidget);
    await close(tester);
    await stopController(tester);
  });

  group('entry', () {
    testWidgets('prints from app startup before login without opening the bridge screen', (tester) async {
      final requests = <String>[];
      final app = AppHarness(tester, bridgeClient: MockClient((request) async {
        requests.add(request.url.path);
        if (request.url.path == '/bridge/poll') {
          return http.Response(jsonEncode({
            'waiting': 1,
            'job': {'id': 42, 'attempt': 1, 'data': base64Encode([65, 66])},
          }), 200);
        }
        return http.Response('', 204);
      }));
      await app.bridgeStore.save(counter);
      await app.start();
      await settle(tester);

      expect(find.byKey(const Key('login-username')), findsOneWidget);
      expect(find.byType(BridgeScreen), findsNothing);
      expect(app.usbPort.printed.toBytes(), [65, 66]);
      expect(requests, contains('/bridge/jobs/42/result'));
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });
    testWidgets('login updates when pairings change without reopening the app', (tester) async {
      final app = AppHarness(tester);
      await app.start();
      expect(find.byKey(const Key('login-bridge')), findsNothing);

      await app.bridgeStore.save(counter);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('login-bridge')), findsOneWidget);

      await app.bridgeStore.remove(counter.printerId);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('login-bridge')), findsNothing);
    });
    testWidgets('a paired device opens the print bridge from the login screen without a PIN', (tester) async {
      final app = AppHarness(tester);
      await app.bridgeStore.save(counter);
      await app.start();
      expect(app.usbPort.opened, 1);

      await tester.tap(find.byKey(const Key('login-bridge')));
      await tester.pumpAndSettle();

      expect(find.text('Print bridge'), findsWidgets);
      expect(find.byKey(const Key('bridge-printer-5')), findsOneWidget);
      expect(app.station.awake, isTrue);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('login-username')), findsOneWidget);
      expect(app.station.awake, isFalse);
      expect(app.usbPort.opened, 1);
    });

    testWidgets('other devices show no print bridge on the login screen', (tester) async {
      final app = AppHarness(tester);
      await app.start();

      expect(find.byKey(const Key('login-bridge')), findsNothing);
    });

    testWidgets('admins open the print bridge from the printer page after pairing', (tester) async {
      final app = AppHarness(tester);
      app.backend.addStaff('boss', 'admin', '1111');
      await app.bridgeStore.save(counter);
      await app.start();
      await app.login('boss', '1111');
      await tester.tap(find.text('Printers'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('open-bridge')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('bridge-printer-5')), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
    });
  });
}
