import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paynesh_pos/api/api_client.dart';
import 'package:paynesh_pos/auth/business.dart';
import 'package:paynesh_pos/auth/session.dart';
import 'package:paynesh_pos/auth/token_store.dart';
import 'package:paynesh_pos/bridge/bridge_screen.dart';
import 'package:paynesh_pos/bridge/bridge_store.dart';
import 'package:paynesh_pos/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_harness.dart';
import 'support/fake_backend.dart';
import 'support/fake_usb_port.dart';

/// Spec app-business-connection (change cloud-hosting).
///
/// Business codes resolve to hosts `<code>.test`; `baeren` and `sonne` are
/// running businesses, every other code has no site. `probe.test` answers
/// while there is a connection.
class _Cloud {
  _Cloud() {
    sonne.businessName = 'Gasthof Sonne';
  }

  final baeren = FakeBackend();
  final sonne = FakeBackend();
  bool online = true;

  FakeBackend? backendOf(String host) => switch (host) {
    'baeren.test' => baeren,
    'sonne.test' => sonne,
    _ => null,
  };

  /// Lookups and the connection probe.
  late final http.Client lookupClient = MockClient((r) async {
    if (!online) throw http.ClientException('offline', r.url);
    if (r.url.host == 'probe.test') {
      return http.Response('{"status":"UP"}', 200);
    }
    final backend = backendOf(r.url.host);
    if (backend == null) throw http.ClientException('no site', r.url);
    return backend.client.get(
      Uri.parse('http://backend${r.url.path.replaceFirst('/api', '')}'),
    );
  });

  /// The API calls of the app, routed by host like the real subdomains.
  late final http.Client apiClient = MockClient((r) async {
    final backend = backendOf(r.url.host)!;
    final forwarded =
        http.Request(
            r.method,
            r.url.replace(
              scheme: 'http',
              host: 'backend',
              path: r.url.path.replaceFirst('/api', ''),
            ),
          )
          ..headers.addAll(r.headers)
          ..bodyBytes = r.bodyBytes;
    return http.Response.fromStream(await backend.client.send(forwarded));
  });
}

class _StoreApp {
  _StoreApp(this.tester, [Map<String, Object> stored = const {}]) {
    SharedPreferences.setMockInitialValues(stored);
  }

  final WidgetTester tester;
  final cloud = _Cloud();
  final tokens = InMemoryTokenStore();
  late ApiClient api;
  late BusinessController business;

  Future<void> start() async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    api = ApiClient(
      baseUrl: 'http://unused',
      tokenStore: tokens,
      httpClient: cloud.apiClient,
    );
    business = BusinessController.byCode(
      api,
      baseUrlFor: (code) => 'https://$code.test/api',
      probeUrl: Uri.parse('https://probe.test/health'),
      httpClient: cloud.lookupClient,
    );
    final session = SessionController(api);
    await tester.pumpWidget(
      PosApp(
        session: session,
        business: business,
        stationDevices: FakeStationDevices().devices,
        bridge: BridgeSetup(store: InMemoryBridgeStore(), port: FakeUsbPort()),
      ),
    );
    await business.restore();
    await session.restore();
    await tester.pumpAndSettle();
  }

  Future<void> enterCode(String code) async {
    await tester.enterText(find.byKey(const Key('business-code')), code);
    await tester.tap(find.byKey(const Key('business-code-submit')));
    await tester.pumpAndSettle();
  }

  Future<void> confirm() async {
    await tester.tap(find.byKey(const Key('business-confirm')));
    await tester.pumpAndSettle();
  }

  Finder get codeScreen => find.byKey(const Key('business-code'));

  Finder get loginScreen => find.byKey(const Key('login-submit'));

  Finder error(String message) => find.text(message);

  Finder businessOnLogin(String name) => find.byWidgetPredicate(
    (w) =>
        w is Text &&
        w.key == const Key('login-business-name') &&
        w.data == name,
  );
}

void main() {
  group('start paths', () {
    test('a build with a fixed address never asks for a code', () async {
      final api = ApiClient(
        baseUrl: 'https://pos.local/api',
        tokenStore: InMemoryTokenStore(),
      );
      final business = BusinessController.forBuild(
        api,
        cloudDomain: 'paynesh.ch',
        hasFixedAddress: true,
      );
      await business.restore();

      expect(business.chooses, isFalse);
      expect(business.needsCode, isFalse);
      expect(api.baseUrl, 'https://pos.local/api');
    });

    test('a build without cloud domain uses its default address', () async {
      final api = ApiClient(
        baseUrl: 'http://localhost:8081',
        tokenStore: InMemoryTokenStore(),
      );
      final business = BusinessController.forBuild(
        api,
        cloudDomain: '',
        hasFixedAddress: false,
      );

      expect(business.needsCode, isFalse);
      expect(api.baseUrl, 'http://localhost:8081');
    });

    test('a store build without a business asks for a code', () async {
      SharedPreferences.setMockInitialValues({});
      final api = ApiClient(
        baseUrl: 'http://localhost:8081',
        tokenStore: InMemoryTokenStore(),
      );
      final business = BusinessController.forBuild(
        api,
        cloudDomain: 'paynesh.ch',
        hasFixedAddress: false,
      );
      await business.restore();

      expect(business.needsCode, isTrue);
    });

    test('a store build connects to the remembered business', () async {
      SharedPreferences.setMockInitialValues({
        'business_code': 'baeren',
        'business_name': 'Restaurant Bären',
      });
      final api = ApiClient(
        baseUrl: 'http://localhost:8081',
        tokenStore: InMemoryTokenStore(),
      );
      final business = BusinessController.forBuild(
        api,
        cloudDomain: 'paynesh.ch',
        hasFixedAddress: false,
      );
      await business.restore();

      expect(business.needsCode, isFalse);
      expect(business.name, 'Restaurant Bären');
      expect(api.baseUrl, 'https://baeren.paynesh.ch/api');
    });

    test('codes are trimmed and lower-cased, invalid ones rejected', () {
      expect(normalizeBusinessCode(' Baeren '), 'baeren');
      expect(normalizeBusinessCode('Bären 1'), isNull);
      expect(normalizeBusinessCode('ab'), isNull);
      expect(normalizeBusinessCode('1abc'), isNull);
    });
  });

  testWidgets('first start asks for the code before the login screen', (
    tester,
  ) async {
    final app = _StoreApp(tester);
    await app.start();

    expect(app.codeScreen, findsOneWidget);
    expect(app.loginScreen, findsNothing);
  });

  testWidgets('the code screen shows the PayNesh POS logo above the prompt', (
    tester,
  ) async {
    final app = _StoreApp(tester);
    await app.start();

    final logo = find.byKey(const Key('app-logo'));
    final prompt = find.text(
      'Enter the code of your business. Your admin knows it.',
    );
    expect(logo, findsOneWidget);
    expect(prompt, findsOneWidget);
    expect(
      tester.getBottomLeft(logo).dy,
      lessThanOrEqualTo(tester.getTopLeft(prompt).dy),
    );
  });

  testWidgets('restores a legacy USB pairing only for the remembered business before login', (tester) async {
    SharedPreferences.setMockInitialValues({'business_code': 'baeren', 'business_name': 'Bären'});
    final requests = <({String host, String token})>[];
    final bridgeClient = MockClient((request) async {
      requests.add((host: request.url.host, token: request.headers['Authorization']!));
      return http.Response('{"waiting":0}', 200);
    });
    final store = InMemoryBridgeStore();
    await store.save(PairedPrinter(
      printerId: 5,
      name: 'Counter',
      token: 'legacy-token',
      usb: (vendorId: 1, productId: 2, serial: null),
    ));
    final cloud = _Cloud();
    final api = ApiClient(baseUrl: 'http://unused', tokenStore: InMemoryTokenStore(), httpClient: cloud.apiClient);
    final business = BusinessController.byCode(
      api,
      baseUrlFor: (code) => 'https://$code.test/api',
      probeUrl: Uri.parse('https://probe.test/health'),
      httpClient: cloud.lookupClient,
    );
    await tester.pumpWidget(PosApp(
      session: SessionController(api),
      business: business,
      stationDevices: FakeStationDevices().devices,
      bridge: BridgeSetup(store: store, port: FakeUsbPort(), httpClient: bridgeClient),
    ));
    await tester.pumpAndSettle();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 1));
    }

    expect(find.byKey(const Key('login-username')), findsOneWidget);
    expect(find.byType(BridgeScreen), findsNothing);
    expect(requests, [(host: 'baeren.test', token: 'Bridge legacy-token')]);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets(
    'a confirmed code shows the login screen with the business name and is remembered',
    (tester) async {
      final app = _StoreApp(tester);
      app.cloud.baeren.addStaff('anna', 'waiter', '4711', displayName: 'Anna');
      await app.start();

      await app.enterCode(' Baeren ');
      expect(find.byKey(const Key('business-confirm-name')), findsOneWidget);
      expect(find.text('Restaurant Bären'), findsOneWidget);
      await app.confirm();

      expect(app.loginScreen, findsOneWidget);
      expect(app.businessOnLogin('Restaurant Bären'), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('business_code'), 'baeren');

      await tester.enterText(find.byKey(const Key('login-username')), 'anna');
      await tester.enterText(find.byKey(const Key('login-pin')), '4711');
      await tester.tap(find.byKey(const Key('login-submit')));
      await tester.pumpAndSettle();
      expect(app.cloud.baeren.sessions, hasLength(1));
    },
  );

  testWidgets('cancelling the confirmation saves nothing', (tester) async {
    final app = _StoreApp(tester);
    await app.start();

    await app.enterCode('baeren');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(app.codeScreen, findsOneWidget);
    expect(
      (await SharedPreferences.getInstance()).getString('business_code'),
      isNull,
    );
  });

  testWidgets('an unknown code is reported and nothing is saved', (
    tester,
  ) async {
    final app = _StoreApp(tester);
    await app.start();

    await app.enterCode('nirgends');

    expect(app.error('Business code not found'), findsOneWidget);
    expect(app.codeScreen, findsOneWidget);
    expect(
      (await SharedPreferences.getInstance()).getString('business_code'),
      isNull,
    );
  });

  testWidgets('a suspended business is reported as not available', (
    tester,
  ) async {
    final app = _StoreApp(tester);
    app.cloud.baeren.suspended = true;
    await app.start();

    await app.enterCode('baeren');

    expect(
      app.error('This business is currently not available'),
      findsOneWidget,
    );
    expect(app.codeScreen, findsOneWidget);
  });

  testWidgets('without connection the app says so and lets the user retry', (
    tester,
  ) async {
    final app = _StoreApp(tester);
    app.cloud.online = false;
    await app.start();

    await app.enterCode('baeren');
    expect(
      app.error('No connection. Check the internet connection and try again.'),
      findsOneWidget,
    );
    expect(
      (await SharedPreferences.getInstance()).getString('business_code'),
      isNull,
    );

    app.cloud.online = true;
    await app.enterCode('baeren');
    await app.confirm();
    expect(app.loginScreen, findsOneWidget);
  });

  testWidgets(
    'after a restart the remembered business is used without asking',
    (tester) async {
      final app = _StoreApp(tester, {
        'business_code': 'baeren',
        'business_name': 'Restaurant Bären',
      });
      await app.start();

      expect(app.codeScreen, findsNothing);
      expect(app.businessOnLogin('Restaurant Bären'), findsOneWidget);
    },
  );

  testWidgets(
    'changing the business ends the session on the device and asks for a new code',
    (tester) async {
      final app = _StoreApp(tester, {
        'business_code': 'baeren',
        'business_name': 'Restaurant Bären',
      });
      await app.start();
      app.tokens.token = 'stale-token-of-baeren';

      await tester.tap(find.byKey(const Key('change-business')));
      await tester.pumpAndSettle();

      expect(app.tokens.token, isNull);
      expect(app.codeScreen, findsOneWidget);

      await app.enterCode('sonne');
      await app.confirm();
      expect(app.businessOnLogin('Gasthof Sonne'), findsOneWidget);
      expect(app.api.baseUrl, 'https://sonne.test/api');
    },
  );

  testWidgets(
    'the login screen of a fixed-address build shows no business choice',
    (tester) async {
      final app = AppHarness(tester);
      await app.start();

      expect(app.loginScreen, findsOneWidget);
      expect(find.byKey(const Key('change-business')), findsNothing);
      expect(find.byKey(const Key('business-code')), findsNothing);
    },
  );
}
