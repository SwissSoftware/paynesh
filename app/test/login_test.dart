import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paynesh_pos/api/api_client.dart';
import 'package:paynesh_pos/auth/business.dart';
import 'package:paynesh_pos/auth/login_screen.dart';
import 'package:paynesh_pos/auth/session.dart';
import 'package:paynesh_pos/auth/token_store.dart';
import 'package:paynesh_pos/bridge/bridge_screen.dart';
import 'package:paynesh_pos/bridge/bridge_store.dart';
import 'package:paynesh_pos/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_harness.dart';
import 'support/fake_usb_port.dart';

/// A token store that has not answered yet, so the session stays restoring.
class _PendingTokenStore extends InMemoryTokenStore {
  final pending = Completer<String?>();

  @override
  Future<String?> read() => pending.future;
}

/// The login screen of the store app for the remembered business `baeren`.
Future<void> _pumpBaerenLogin(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({
    'business_code': 'baeren',
    'business_name': 'Restaurant Bären',
  });
  final api = ApiClient(baseUrl: 'http://unused', tokenStore: InMemoryTokenStore());
  final business = BusinessController.byCode(
    api,
    baseUrlFor: (code) => 'https://$code.test/api',
    probeUrl: Uri.parse('https://probe.test/health'),
  );
  await business.restore();
  await tester.pumpWidget(MaterialApp(
    home: LoginScreen(session: SessionController(api), business: business),
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('waiter logs in, sees name, and has no admin sections',
      (tester) async {
    final app = AppHarness(tester);
    app.backend.addStaff('anna', 'waiter', '4711', displayName: 'Anna');
    await app.start();

    await app.login('anna', '4711');

    expect(app.currentUser('Anna'), findsOneWidget);
    expect(find.byKey(const Key('table-line')), findsOneWidget);
    expect(find.text('Staff'), findsNothing);
    expect(app.tokens.token, isNotNull);
  });

  testWidgets('wrong PIN shows the generic error and stays on login',
      (tester) async {
    final app = AppHarness(tester);
    app.backend.addStaff('anna', 'waiter', '4711');
    await app.start();

    await app.login('anna', '0000');

    expect(find.text('Invalid credentials'), findsOneWidget);
    expect(app.loginScreen, findsOneWidget);
    expect(app.tokens.token, isNull);
  });

  testWidgets('logout ends the session on the server and locally',
      (tester) async {
    final app = AppHarness(tester);
    app.backend.addStaff('anna', 'waiter', '4711', displayName: 'Anna');
    await app.start();
    await app.login('anna', '4711');

    await app.logout();

    expect(app.loginScreen, findsOneWidget);
    expect(app.tokens.token, isNull);
    expect(app.backend.sessions, isEmpty);
  });

  testWidgets('a 401 from the server returns to the login screen',
      (tester) async {
    final app = AppHarness(tester);
    app.backend.addStaff('boss', 'admin', '1111', displayName: 'Boss');
    await app.start();
    await app.login('boss', '1111');

    app.backend.expireAllSessions();
    await tester.tap(find.text('Staff'));
    await tester.pumpAndSettle();

    expect(app.loginScreen, findsOneWidget);
    expect(find.text('Your session has ended. Please log in again.'),
        findsOneWidget);
    expect(app.tokens.token, isNull);
  });

  testWidgets('a saved valid session is restored on start', (tester) async {
    final app = AppHarness(tester);
    app.backend.addStaff('anna', 'waiter', '4711', displayName: 'Anna');
    app.backend.sessions['saved'] = app.backend.staff.first;
    app.tokens.token = 'saved';

    await app.start();

    expect(app.currentUser('Anna'), findsOneWidget);
  });

  testWidgets('a saved expired session leads to the login screen',
      (tester) async {
    final app = AppHarness(tester);
    app.tokens.token = 'stale';

    await app.start();

    expect(app.loginScreen, findsOneWidget);
    expect(app.tokens.token, isNull);
  });

  group('logo (spec app-branding)', () {
    testWidgets('the logo is shown above the business name and the form',
        (tester) async {
      await _pumpBaerenLogin(tester);

      final logo = find.byKey(const Key('app-logo'));
      final name = find.byKey(const Key('login-business-name'));
      expect(logo, findsOneWidget);
      expect(find.text('Restaurant Bären'), findsOneWidget);
      expect(tester.getBottomLeft(logo).dy,
          lessThanOrEqualTo(tester.getTopLeft(name).dy));
      expect(tester.getBottomLeft(name).dy,
          lessThan(tester.getTopLeft(find.byKey(const Key('login-username'))).dy));
    });

    testWidgets('on a 360×560 phone with the keyboard open the form scrolls',
        (tester) async {
      tester.view.physicalSize = const Size(360, 560);
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.reset);
      await _pumpBaerenLogin(tester);

      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('app-logo')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('login-submit')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final submit = tester.getRect(find.byKey(const Key('login-submit')));
      expect(submit.bottom, lessThanOrEqualTo(560 - 300));
      expect(submit.top, greaterThanOrEqualTo(0));
    });
  });

  testWidgets('while the session is restored the logo mark is shown',
      (tester) async {
    final tokens = _PendingTokenStore();
    final session = SessionController(
        ApiClient(baseUrl: 'http://unused', tokenStore: tokens));
    await tester.pumpWidget(PosApp(
      session: session,
      stationDevices: FakeStationDevices().devices,
      bridge: BridgeSetup(store: InMemoryBridgeStore(), port: FakeUsbPort()),
    ));
    await tester.pump();

    expect(session.status, SessionStatus.restoring);
    final restoring = find.byKey(const Key('restoring'));
    expect(find.descendant(of: restoring, matching: find.byKey(const Key('app-logo'))),
        findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    tokens.pending.complete(null);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('restoring')), findsNothing);
    expect(find.byKey(const Key('login-submit')), findsOneWidget);
  });
}
