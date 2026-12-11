import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paynesh_pos/admin/menu_admin_api.dart';
import 'package:paynesh_pos/api/api_client.dart';
import 'package:paynesh_pos/auth/token_store.dart';
import 'package:paynesh_pos/settings/settings_api.dart';
import 'package:paynesh_pos/settings/settings_controller.dart';
import 'package:paynesh_pos/settings/settings_models.dart';
import 'package:paynesh_pos/settings/settings_screen.dart';

import 'support/app_harness.dart';
import 'support/fake_backend.dart';
import 'support/phone.dart';
import 'support/test_image.dart';

/// A fake backend with admin "boss" logged in as token "t", and its settings API.
(FakeBackend, SettingsApi) logoBackend({String template = 'event'}) {
  final backend = FakeBackend()..addStaff('boss', 'admin', '1111');
  backend.sessions['t'] = backend.staff.first;
  if (template == 'salon') {
    backend.salon.useSalon();
  } else {
    backend.salon.useTemplate(template);
  }
  final api = SettingsApi(ApiClient(
    baseUrl: 'http://backend',
    tokenStore: InMemoryTokenStore()..token = 't',
    httpClient: backend.client,
  ));
  return (backend, api);
}

/// Shows only the settings screen, tall enough that every section is built.
Future<FakeBackend> pumpLogoSettings(WidgetTester tester,
    {String template = 'event', ImagePicker? picker}) async {
  tester.view.physicalSize = const Size(1400, 4000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final (backend, api) = logoBackend(template: template);
  final controller = SettingsController(api);
  await controller.load();
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: SettingsScreen(api: api, controller: controller, pickImage: picker ?? () async => null),
    ),
  ));
  await tester.pumpAndSettle();
  return backend;
}

/// Anna is staff, Boss an admin. [template] is applied before login.
Future<AppHarness> start(WidgetTester tester, {required String user, String? template}) async {
  final app = AppHarness(tester);
  final b = app.backend;
  b.addStaff('anna', 'waiter', '4711', displayName: 'Anna');
  b.addStaff('boss', 'admin', '1111', displayName: 'Boss');
  b.addItem(b.addCategory('Drinks'), 'Cola', '4.50');
  if (template == 'salon') {
    b.salon.useSalon();
  } else if (template == 'custom') {
    // No template applied yet, e.g. an installation switched to Custom before
    // change keep-template-after-adjustments.
    b.salon.settings = {...b.salon.settings, 'template': 'custom'};
  } else if (template != null) {
    b.salon.useTemplate(template);
  }
  await app.start();
  await app.login(user, user == 'boss' ? '1111' : '4711');
  return app;
}

Finder navLabel(String label) =>
    find.descendant(of: find.byType(NavigationRail), matching: find.text(label));

Future<void> openSettings(WidgetTester tester) async {
  await tester.tap(navLabel('Settings'));
  await tester.pumpAndSettle();
}

Future<void> scrollTo(WidgetTester tester, Key key, {bool up = false}) async {
  await tester.scrollUntilVisible(
    find.byKey(key),
    up ? -200 : 200,
    scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first,
  );
  await tester.pumpAndSettle();
}

/// The template chip with [name], e.g. `salon`.
ChoiceChip chip(WidgetTester tester, String name) =>
    tester.widget<ChoiceChip>(find.byKey(Key('template-$name')));

/// The names of the selected template chips.
List<String> selectedChips(WidgetTester tester) => [
  for (final name in ['event', 'restaurant', 'salon', 'counter'])
    if (chip(tester, name).selected) name,
];

Future<void> confirm(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('settings-confirm')));
  await tester.pumpAndSettle();
}

void main() {
  // Spec business-features, "Functions follow the features".
  group('navigation per template', () {
    testWidgets('event shows tables and the menu, no customer functions', (tester) async {
      await start(tester, user: 'boss');
      expect(navLabel('Tables'), findsOneWidget);
      expect(navLabel('Menu'), findsOneWidget);
      expect(navLabel('Menu setup'), findsOneWidget);
      expect(navLabel('Customers'), findsNothing);
      expect(navLabel('Invoices'), findsNothing);
      expect(navLabel('Report'), findsNothing);
    });

    testWidgets('salon hides tables and uses salon terms', (tester) async {
      await start(tester, user: 'boss', template: 'salon');
      expect(navLabel('Tables'), findsNothing);
      expect(navLabel('Services'), findsOneWidget);
      expect(navLabel('Services setup'), findsOneWidget);
      expect(navLabel('Menu'), findsNothing);
      expect(navLabel('Customers'), findsOneWidget);
      expect(navLabel('Invoices'), findsOneWidget);
      expect(navLabel('Report'), findsOneWidget);
    });

    testWidgets('counter sales show neither tables nor customers', (tester) async {
      await start(tester, user: 'boss', template: 'counter');
      expect(navLabel('Tables'), findsNothing);
      expect(navLabel('Customers'), findsNothing);
      expect(navLabel('Invoices'), findsNothing);
      expect(navLabel('Menu'), findsOneWidget);
    });

    testWidgets('restaurant shows tables and the customer functions', (tester) async {
      await start(tester, user: 'boss', template: 'restaurant');
      expect(navLabel('Tables'), findsOneWidget);
      expect(navLabel('Customers'), findsOneWidget);
      expect(navLabel('Invoices'), findsOneWidget);
      expect(navLabel('Report'), findsOneWidget);
    });

    testWidgets('staff do not see settings or the report', (tester) async {
      await start(tester, user: 'anna', template: 'salon');
      expect(navLabel('Settings'), findsNothing);
      expect(navLabel('Report'), findsNothing);
      expect(navLabel('Customers'), findsOneWidget);
    });

    testWidgets('settings are loaded again when the app resumes', (tester) async {
      final app = await start(tester, user: 'boss');
      expect(navLabel('Tables'), findsOneWidget);
      app.backend.salon.useSalon();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(navLabel('Tables'), findsNothing);
      expect(navLabel('Services'), findsOneWidget);
    });
  });

  group('settings screen', () {
    testWidgets('admin applies a template, also after orders exist', (tester) async {
      final app = await start(tester, user: 'boss');
      app.backend.addSentOrder('12', app.backend.staff.first, const []);
      await openSettings(tester);
      await tester.tap(find.byKey(const Key('template-salon')));
      await tester.pumpAndSettle();
      await confirm(tester);
      expect(app.backend.salon.settings['template'], 'salon');
      expect(app.backend.salon.has('customers'), isTrue);
      expect(navLabel('Tables'), findsNothing);
      expect(find.textContaining('Current: Salon'), findsOneWidget);
    });

    testWidgets('switching a feature off asks first and keeps the template', (tester) async {
      final app = await start(tester, user: 'boss');
      await openSettings(tester);
      await scrollTo(tester, const Key('feature-tables'));
      await tester.tap(find.byKey(const Key('feature-tables')));
      await tester.pumpAndSettle();
      expect(find.textContaining('all data is kept'), findsOneWidget);
      await confirm(tester);
      expect(app.backend.salon.has('tables'), isFalse);
      expect(app.backend.salon.settings['template'], 'event');
      expect(navLabel('Tables'), findsNothing);
      await scrollTo(tester, const Key('settings-template-current'), up: true);
      expect(find.textContaining('Current: Event'), findsOneWidget);
      expect(selectedChips(tester), ['event']);
    });

    // Spec business-features, "Active template is visible".
    testWidgets('the chip of the active template is selected', (tester) async {
      await start(tester, user: 'boss', template: 'salon');
      await openSettings(tester);
      expect(find.textContaining('Current: Salon'), findsOneWidget);
      expect(selectedChips(tester), ['salon']);
    });

    testWidgets('applying another template moves the selection', (tester) async {
      final app = await start(tester, user: 'boss', template: 'salon');
      await openSettings(tester);
      await tester.tap(find.byKey(const Key('template-restaurant')));
      await tester.pumpAndSettle();
      await confirm(tester);
      expect(app.backend.salon.settings['template'], 'restaurant');
      expect(find.textContaining('Current: Restaurant'), findsOneWidget);
      expect(selectedChips(tester), ['restaurant']);
    });

    testWidgets('tapping the selected chip asks first and applies the template again', (tester) async {
      final app = await start(tester, user: 'boss', template: 'salon');
      final salon = app.backend.salon;
      salon.settings = {
        ...salon.settings,
        'features': {...salon.settings['features'] as Map, 'tables': true},
      };
      await openSettings(tester);
      await tester.tap(find.byKey(const Key('template-salon')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('settings-confirm')), findsOneWidget);
      await confirm(tester);
      expect(salon.has('tables'), isFalse);
      expect(salon.settings['template'], 'salon');
      expect(selectedChips(tester), ['salon']);
    });

    testWidgets('without an applied template no chip is selected', (tester) async {
      await start(tester, user: 'boss', template: 'custom');
      await openSettings(tester);
      expect(find.textContaining('Current: Custom'), findsOneWidget);
      expect(find.byKey(const Key('template-custom')), findsNothing);
      expect(selectedChips(tester), isEmpty);
    });

    testWidgets('dependencies are explained and block the switch', (tester) async {
      final app = await start(tester, user: 'boss');
      await openSettings(tester);
      await scrollTo(tester, const Key('feature-sales-report'));
      expect(find.text('Needs invoices'), findsOneWidget);
      await tester.tap(find.byKey(const Key('feature-sales-report')));
      await tester.pumpAndSettle();
      expect(app.backend.salon.has('sales-report'), isFalse);

      // Invoices work without customers (change invoices-without-customer).
      await scrollTo(tester, const Key('feature-invoices'), up: true);
      await tester.tap(find.byKey(const Key('feature-invoices')));
      await tester.pumpAndSettle();
      expect(app.backend.salon.has('invoices'), isTrue);
      expect(app.backend.salon.has('customers'), isFalse);
      expect(find.text('Needs invoices'), findsNothing);
    });

    testWidgets('admin renames the terms', (tester) async {
      final app = await start(tester, user: 'boss');
      await openSettings(tester);
      await scrollTo(tester, const Key('term-items'));
      await tester.enterText(find.byKey(const Key('term-items')), 'Speisen');
      await scrollTo(tester, const Key('terms-save'));
      await tester.tap(find.byKey(const Key('terms-save')));
      await tester.pumpAndSettle();
      expect(find.text('Terms saved'), findsOneWidget);
      expect((app.backend.salon.settings['terms'] as Map)['items'], 'Speisen');
      expect(navLabel('Speisen'), findsOneWidget);
    });

    testWidgets('saves business details and shows server validation errors', (tester) async {
      final app = await start(tester, user: 'boss', template: 'salon');
      await openSettings(tester);
      await scrollTo(tester, const Key('settings-street'));
      await tester.enterText(find.byKey(const Key('settings-street')), '');
      await scrollTo(tester, const Key('settings-vat'));
      await tester.tap(find.byKey(const Key('settings-vat')));
      await tester.pumpAndSettle();
      await scrollTo(tester, const Key('settings-save'));
      await tester.tap(find.byKey(const Key('settings-save')));
      await tester.pumpAndSettle();
      expect(find.text('A VAT number is required when VAT is turned on'), findsOneWidget);
      // The logo section sits between the address and the save button.
      await scrollTo(tester, const Key('settings-street'), up: true);
      expect(find.text('Required while invoices are on'), findsOneWidget);

      await scrollTo(tester, const Key('settings-vatUid'));
      await tester.enterText(find.byKey(const Key('settings-vatUid')), 'CHE-116.281.710 MWST');
      await scrollTo(tester, const Key('settings-street'), up: true);
      await tester.enterText(find.byKey(const Key('settings-street')), 'Marktgasse 9');
      await scrollTo(tester, const Key('settings-save'));
      await tester.tap(find.byKey(const Key('settings-save')));
      await tester.pumpAndSettle();
      expect(find.text('Settings saved'), findsOneWidget);
      expect(app.backend.salon.settings['street'], 'Marktgasse 9');
      expect(app.backend.salon.settings['vatEnabled'], isTrue);
    });
  });

  testWidgets('salon staff administration says "staff" and offers no station role', (tester) async {
    await start(tester, user: 'boss', template: 'salon');
    await tester.tap(navLabel('Staff'));
    await tester.pumpAndSettle();
    expect(find.text('anna · staff'), findsOneWidget);
    await tester.tap(find.text('Anna'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: find.byType(AlertDialog), matching: find.text('Staff')),
      findsOneWidget,
    );
    expect(find.text('Station'), findsNothing);
  });

  // Change add-business-logo, task 5.1.
  group('logo settings API', () {
    test('parses the logo fields and defaults them when missing', () {
      final full = AppSettings.fromJson({
        'features': {'invoices': true},
        'logoUrl': '/logos/abc.png',
        'logoOnReceipts': true,
        'logoOnTickets': true,
      });
      expect(full.logoUrl, '/logos/abc.png');
      expect(full.logoOnReceipts, isTrue);
      expect(full.logoOnTickets, isTrue);

      final old = AppSettings.fromJson({'features': <String, dynamic>{}});
      expect(old.logoUrl, isNull);
      expect(old.logoOnReceipts, isFalse);
      expect(old.logoOnTickets, isFalse);
    });

    test('save sends both flags, upload and remove change the logo', () async {
      final (backend, api) = logoBackend();
      final saved = await api.save({
        'businessName': 'Festival',
        'vatEnabled': false,
        'logoOnReceipts': false,
        'logoOnTickets': true,
      });
      expect(backend.salon.lastSettingsBody, containsPair('logoOnTickets', true));
      expect(backend.salon.lastSettingsBody, containsPair('logoOnReceipts', false));
      expect(saved.logoOnTickets, isTrue);

      final uploaded = await api.uploadLogo(PickedImage(onePixelPng, 'aurora-logo.png'));
      expect(uploaded.logoUrl, '/logos/logo-1.png');
      expect(api.resolve(uploaded.logoUrl!), 'http://backend/logos/logo-1.png');

      await expectLater(
        api.uploadLogo(PickedImage(const [1, 2, 3], 'logo.pdf')),
        throwsA(isA<ApiError>().having((e) => e.fieldErrors['file'], 'file error',
            'Only JPEG, PNG and WebP images are accepted')),
      );
      expect(backend.salon.settings['logoUrl'], '/logos/logo-1.png');

      expect((await api.removeLogo()).logoUrl, isNull);
    });
  });

  // Change add-business-logo, task 5.2.
  group('logo section', () {
    testWidgets('upload shows the preview, replace and remove change it', (tester) async {
      final backend = await pumpLogoSettings(tester,
          picker: () async => PickedImage(onePixelPng, 'aurora-logo.png'));
      expect(find.byKey(const Key('logo-placeholder')), findsOneWidget);
      expect(find.text('Upload logo'), findsOneWidget);
      expect(find.byKey(const Key('logo-remove')), findsNothing);

      await tester.tap(find.byKey(const Key('logo-upload')));
      await tester.pumpAndSettle();
      final preview = tester.widget<Image>(find.byKey(const Key('logo-preview')));
      expect((preview.image as NetworkImage).url, 'http://backend/logos/logo-1.png');
      expect(find.text('Replace'), findsOneWidget);

      await tester.tap(find.byKey(const Key('logo-upload')));
      await tester.pumpAndSettle();
      expect(backend.salon.settings['logoUrl'], '/logos/logo-2.png');

      await tester.tap(find.byKey(const Key('logo-remove')));
      await tester.pumpAndSettle();
      expect(backend.salon.settings['logoUrl'], isNull);
      expect(find.byKey(const Key('logo-placeholder')), findsOneWidget);
    });

    testWidgets('a rejected file shows the error inline and keeps the logo', (tester) async {
      var name = 'aurora-logo.png';
      final backend = await pumpLogoSettings(tester, picker: () async => PickedImage(onePixelPng, name));
      await tester.tap(find.byKey(const Key('logo-upload')));
      await tester.pumpAndSettle();

      name = 'logo.svg';
      await tester.tap(find.byKey(const Key('logo-upload')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('logo-error')), findsOneWidget);
      expect(find.text('Only JPEG, PNG and WebP images are accepted'), findsOneWidget);
      expect(backend.salon.settings['logoUrl'], '/logos/logo-1.png');
      expect(find.byKey(const Key('logo-preview')), findsOneWidget);
    });

    testWidgets('without invoices only the tickets switch is shown and saved', (tester) async {
      final backend = await pumpLogoSettings(tester);
      expect(find.byKey(const Key('settings-logoOnTickets')), findsOneWidget);
      expect(find.byKey(const Key('settings-logoOnReceipts')), findsNothing);

      await tester.enterText(find.byKey(const Key('settings-businessName')), 'Festival');
      await tester.tap(find.byKey(const Key('settings-logoOnTickets')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings-save')));
      await tester.pumpAndSettle();

      expect(backend.salon.lastSettingsBody, containsPair('logoOnTickets', true));
      expect(backend.salon.settings['logoOnTickets'], isTrue);
    });

    testWidgets('with invoices both switches are shown and saved', (tester) async {
      final backend = await pumpLogoSettings(tester, template: 'salon');
      expect(find.byKey(const Key('settings-logoOnTickets')), findsOneWidget);
      expect(find.byKey(const Key('settings-logoOnReceipts')), findsOneWidget);

      await tester.tap(find.byKey(const Key('settings-logoOnReceipts')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings-save')));
      await tester.pumpAndSettle();

      expect(backend.salon.lastSettingsBody, containsPair('logoOnReceipts', true));
      expect(backend.salon.lastSettingsBody, containsPair('logoOnTickets', false));
      expect(backend.salon.settings['logoOnReceipts'], isTrue);
    });
  });

  testWidgets('on a narrow phone settings fit and every text is readable', (tester) async {
    // Spec phone-usability, "Hint and error text readable" and "No horizontal overflow".
    await start(tester, user: 'boss', template: 'salon');
    // Tall, so every section is built at once.
    await pumpPhone(tester, 360, height: 4000);
    await tester.tap(find.byKey(const Key('nav-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();

    expect(find.byType(SettingsScreen), findsOneWidget);
    expectMinFontSize(tester, 14);
    expect(tester.takeException(), isNull);
  });
}
