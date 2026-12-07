import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paynesh_pos/admin/menu_admin_api.dart';
import 'package:paynesh_pos/admin/menu_admin_screen.dart';
import 'package:paynesh_pos/api/api_client.dart';
import 'package:paynesh_pos/auth/token_store.dart';
import 'package:paynesh_pos/menu/menu_browser.dart' show itemFillColors;
import 'package:paynesh_pos/settings/settings_models.dart';

import 'support/fake_backend.dart';
import 'support/test_image.dart';

Future<FakeBackend> pumpAdmin(WidgetTester tester, void Function(FakeBackend) seed,
    {ImagePicker? picker, bool salon = false, bool vat = false, Size size = const Size(1400, 1000)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final backend = FakeBackend()..addStaff('boss', 'admin', '1111');
  backend.sessions['t'] = backend.staff.first;
  if (salon) backend.salon.useSalon(vat: vat);
  seed(backend);
  final api = MenuAdminApi(ApiClient(
      baseUrl: 'http://backend',
      tokenStore: InMemoryTokenStore()..token = 't',
      httpClient: backend.client));
  await tester.pumpWidget(MaterialApp(
      home: Scaffold(
          body: MenuAdminScreen(
              api: api,
              pickImage: picker ?? () async => null,
              terms: salon ? const Terms(waiter: 'Staff', items: 'Services', send: 'Confirm') : Terms.standard,
              vatEnabled: vat))));
  await tester.pumpAndSettle();
  return backend;
}

Future<void> fillItem(WidgetTester tester, {required String name, required String price}) async {
  await tester.tap(find.byKey(const Key('item-add')));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('item-name')), name);
  await tester.enterText(find.byKey(const Key('item-price')), price);
}

void main() {
  testWidgets('admin creates a category', (tester) async {
    final backend = await pumpAdmin(tester, (_) {});

    await tester.tap(find.byKey(const Key('category-add')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('category-name')), findsOneWidget, reason: 'dialog open');
    await tester.enterText(find.byKey(const Key('category-name')), 'Hot drinks');
    await tester.tap(find.byKey(const Key('category-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('category-name')), findsNothing, reason: 'dialog closed');

    expect(backend.categories.single['name'], 'Hot drinks');
    expect(find.text('Hot drinks'), findsOneWidget);
  });

  testWidgets('admin creates an item with an image, shown with preview and thumbnail',
      (tester) async {
    final backend = await pumpAdmin(tester, (b) => b.addCategory('Pizzas'),
        picker: () async => PickedImage(onePixelPng, 'pizza.png'));

    await fillItem(tester, name: 'Margherita', price: '18.00');
    await tester.tap(find.byKey(const Key('image-choose')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('image-preview')), findsOneWidget);
    await tester.tap(find.byKey(const Key('item-save')));
    await tester.pumpAndSettle();

    final item = backend.items.single;
    expect(item['name'], 'Margherita');
    expect(item.containsKey('type'), isFalse);
    expect(item['price'], '18.00');
    expect(item['imageUrl'], '/images/upload-1.webp');
    final thumb = tester.widget<Image>(find.byKey(Key('thumb-${item['id']}')));
    expect((thumb.image as NetworkImage).url, 'http://backend/images/upload-1.webp');
  });

  testWidgets('the item dialog asks for no type', (tester) async {
    // Spec menu-catalog, "No type asked".
    final backend = await pumpAdmin(tester, (b) => b.addCategory('Pizzas'));

    await fillItem(tester, name: 'Margherita', price: '18.00');
    expect(find.byKey(const Key('item-type')), findsNothing);
    await tester.tap(find.byKey(const Key('item-save')));
    await tester.pumpAndSettle();

    expect(backend.items.single['name'], 'Margherita');
    expect(backend.items.single.containsKey('type'), isFalse);
  });

  testWidgets('price field accepts at most two decimals', (tester) async {
    await pumpAdmin(tester, (b) => b.addCategory('Pizzas'));
    await fillItem(tester, name: 'X', price: '4.505');
    final field = tester.widget<TextField>(find.byKey(const Key('item-price')));
    expect(field.controller!.text, isNot('4.505'));
  });

  testWidgets('admin removes an image', (tester) async {
    late int id;
    final backend = await pumpAdmin(tester, (b) {
      id = b.addItem(b.addCategory('Pizzas'), 'Margherita', '18.00',
          imageUrl: '/images/old.webp');
    });

    await tester.tap(find.byKey(Key('item-$id')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('image-remove')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('image-placeholder')), findsOneWidget);
    await tester.tap(find.byKey(const Key('item-save')));
    await tester.pumpAndSettle();

    expect(backend.items.single['imageUrl'], isNull);
  });

  testWidgets('admin deactivates an item', (tester) async {
    late int id;
    final backend = await pumpAdmin(tester, (b) {
      id = b.addItem(b.addCategory('Desserts'), 'Tiramisu', '9.00');
    });

    await tester.tap(find.byKey(Key('item-$id')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('item-active')));
    await tester.tap(find.byKey(const Key('item-save')));
    await tester.pumpAndSettle();

    expect(backend.items.single['active'], false);
    expect(find.text('CHF 9.00 · inactive'), findsOneWidget);
  });

  testWidgets('deleting a non-empty category shows the blocking items', (tester) async {
    late int cat;
    final backend = await pumpAdmin(tester, (b) {
      cat = b.addCategory('Pizzas');
      b.addItem(cat, 'Margherita', '18.00');
    });

    await tester.tap(find.descendant(
        of: find.byKey(Key('category-$cat')), matching: find.byType(PopupMenuButton<String>)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();

    expect(find.text('The category still contains items: Margherita'), findsOneWidget);
    expect(backend.categories, hasLength(1));
  });

  Future<void> deleteViaMenu(WidgetTester tester, int id) async {
    await tester.tap(find.byKey(Key('item-menu-$id')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
  }

  testWidgets('admin deletes an item that was never ordered', (tester) async {
    late int id;
    final backend = await pumpAdmin(tester, (b) {
      final cat = b.addCategory('Hot drinks');
      id = b.addItem(cat, 'Espreso', '4.50');
      b.addItem(cat, 'Tea', '4.00');
    });

    await deleteViaMenu(tester, id);
    expect(find.text('Delete Espreso?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('item-delete-confirm')));
    await tester.pumpAndSettle();

    expect(backend.items.map((i) => i['name']), ['Tea']);
    expect(find.text('Espreso'), findsNothing);
  });

  testWidgets('cancelling the confirmation keeps the item', (tester) async {
    late int id;
    final backend = await pumpAdmin(tester, (b) {
      id = b.addItem(b.addCategory('Hot drinks'), 'Espresso', '4.50');
    });

    await deleteViaMenu(tester, id);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(backend.items, hasLength(1));
    expect(find.text('Espresso'), findsOneWidget);
  });

  testWidgets('an ordered item cannot be deleted and can be deactivated instead', (tester) async {
    late int id;
    final backend = await pumpAdmin(tester, (b) {
      id = b.addItem(b.addCategory('Pizzas'), 'Margherita', '18.00');
      b.addSentOrder('12', b.staff.first, [(id, 1)]);
    });

    await deleteViaMenu(tester, id);
    await tester.tap(find.byKey(const Key('item-delete-confirm')));
    await tester.pumpAndSettle();

    expect(find.text('Margherita was already ordered and cannot be deleted. Deactivate it instead.'),
        findsOneWidget);
    await tester.tap(find.byKey(const Key('item-deactivate-instead')));
    await tester.pumpAndSettle();

    expect(backend.items.single['active'], false);
    expect(find.text('CHF 18.00 · inactive'), findsOneWidget);
  });

  testWidgets('deactivating instead of deleting keeps the chosen colour', (tester) async {
    late int id;
    final backend = await pumpAdmin(tester, (b) {
      id = b.addItem(b.addCategory('Beer'), 'Lager', '6.00', fillColor: 8);
      b.addSentOrder('12', b.staff.first, [(id, 1)]);
    });

    await deleteViaMenu(tester, id);
    await tester.tap(find.byKey(const Key('item-delete-confirm')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('item-deactivate-instead')));
    await tester.pumpAndSettle();

    expect(backend.items.single['active'], false);
    expect(backend.items.single['fillColor'], 8);
  });

  testWidgets('an inactive ordered item only offers OK', (tester) async {
    late int id;
    final backend = await pumpAdmin(tester, (b) {
      id = b.addItem(b.addCategory('Pizzas'), 'Funghi', '20.00', active: false);
      b.addSentOrder('12', b.staff.first, [(id, 1)]);
    });

    await deleteViaMenu(tester, id);
    await tester.tap(find.byKey(const Key('item-delete-confirm')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('item-deactivate-instead')), findsNothing);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(backend.items, hasLength(1));
  });

  group('salon services', () {
    testWidgets('admin creates a service with a duration', (
      tester,
    ) async {
      final backend = await pumpAdmin(
        tester,
        (b) => b.addCategory('Face'),
        salon: true,
      );
      expect(find.text('Add service'), findsOneWidget);
      await tester.tap(find.byKey(const Key('item-add')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('item-type')), findsNothing);
      expect(
        find.byKey(const Key('item-vat-rate')),
        findsNothing,
        reason: 'VAT is off',
      );
      await tester.enterText(find.byKey(const Key('item-name')), 'Facial');
      await tester.enterText(find.byKey(const Key('item-price')), '120.00');
      await tester.enterText(find.byKey(const Key('item-duration')), '60');
      await tester.tap(find.byKey(const Key('item-save')));
      await tester.pumpAndSettle();

      final item = backend.items.single;
      expect(item.containsKey('type'), isFalse);
      expect(item['durationMin'], 60);
      expect(find.text('Facial'), findsOneWidget);
    });

    testWidgets('invalid duration shows the server error', (tester) async {
      await pumpAdmin(
        tester,
        (b) => b.addCategory('Face'),
        salon: true,
      );
      await tester.tap(find.byKey(const Key('item-add')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('item-name')), 'Facial');
      await tester.enterText(find.byKey(const Key('item-price')), '120.00');
      await tester.enterText(find.byKey(const Key('item-duration')), '900');
      await tester.tap(find.byKey(const Key('item-save')));
      await tester.pumpAndSettle();
      expect(
        find.text('Duration must be between 5 and 600 minutes'),
        findsOneWidget,
      );
    });

    testWidgets('with VAT on, the admin picks the VAT rate', (tester) async {
      final backend = await pumpAdmin(
        tester,
        (b) => b.addCategory('Face'),
        salon: true,
        vat: true,
      );
      await tester.tap(find.byKey(const Key('item-add')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('item-name')),
        'Eyebrow tint',
      );
      await tester.enterText(find.byKey(const Key('item-price')), '25.00');
      await tester.tap(find.byKey(const Key('item-vat-rate')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('2.6 %').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('item-save')));
      await tester.pumpAndSettle();
      expect(backend.items.single['vatRate'], '2.6');
    });

    testWidgets('any item can get a duration, outside a salon too', (
      tester,
    ) async {
      // Spec menu-catalog, "Duration on any item".
      final backend = await pumpAdmin(tester, (b) => b.addCategory('Food'));
      await fillItem(tester, name: 'Brunch buffet', price: '39.00');
      expect(find.byKey(const Key('item-type')), findsNothing);
      await tester.enterText(find.byKey(const Key('item-duration')), '90');
      await tester.tap(find.byKey(const Key('item-save')));
      await tester.pumpAndSettle();
      expect(backend.items.single['durationMin'], 90);
    });
  });

  group('tile colour', () {
    Future<void> openItem(WidgetTester tester, int id) async {
      await tester.tap(find.byKey(Key('item-$id')));
      await tester.pumpAndSettle();
    }

    Future<void> save(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('item-save')));
      await tester.pumpAndSettle();
    }

    Finder checkIn(String key) =>
        find.descendant(of: find.byKey(Key(key)), matching: find.byIcon(Icons.check));

    testWidgets('admin chooses colour 3 next to the image upload', (tester) async {
      // Spec menu-catalog, "Choose a colour".
      late int id;
      final backend = await pumpAdmin(tester, (b) {
        id = b.addItem(b.addCategory('Soft drinks'), 'Cola', '4.50');
      });

      await openItem(tester, id);
      expect(checkIn('item-color-auto'), findsOneWidget, reason: 'automatic by default');
      await tester.tap(find.byKey(const Key('item-color-3')));
      await tester.pumpAndSettle();
      expect(checkIn('item-color-3'), findsOneWidget);
      final placeholder = tester.widget<ColoredBox>(find.byKey(const Key('image-placeholder')));
      expect(placeholder.color, itemFillColors[3], reason: 'preview shows the chosen fill');
      await save(tester);

      expect(backend.items.single['fillColor'], 3);
    });

    testWidgets('an item with colour 3 opens with circle 3 selected', (tester) async {
      late int id;
      await pumpAdmin(tester, (b) {
        id = b.addItem(b.addCategory('Soft drinks'), 'Cola', '4.50', fillColor: 3);
      });

      await openItem(tester, id);

      expect(checkIn('item-color-3'), findsOneWidget);
      expect(checkIn('item-color-auto'), findsNothing);
    });

    testWidgets('choosing Automatic removes the colour', (tester) async {
      // Spec menu-catalog, "Back to automatic".
      late int id;
      final backend = await pumpAdmin(tester, (b) {
        id = b.addItem(b.addCategory('Soft drinks'), 'Cola', '4.50', fillColor: 3);
      });

      await openItem(tester, id);
      await tester.tap(find.byKey(const Key('item-color-auto')));
      await tester.pumpAndSettle();
      await save(tester);

      expect(backend.items.single['fillColor'], isNull);
    });

    testWidgets('a new item without a choice is automatic', (tester) async {
      // Spec menu-catalog, "New item without choice".
      final backend = await pumpAdmin(tester, (b) => b.addCategory('Soft drinks'));

      await fillItem(tester, name: 'Fanta', price: '4.50');
      await save(tester);

      expect(backend.items.single['name'], 'Fanta');
      expect(backend.items.single['fillColor'], isNull);
    });
  });

  group('effective colour in the admin', () {
    Color thumbFill(WidgetTester tester, int id) =>
        tester.widget<ColoredBox>(find.byKey(Key('thumb-fill-$id'))).color;

    // Categories in display order "Beer" then "Food", although "Food" has the
    // lower id; "Pils" is inactive. Waiter menu: Lager 0, Stout 1, Burger 2.
    late int food, beer, burger, lager, pils, stout;
    void seed(FakeBackend b) {
      food = b.addCategory('Food');
      beer = b.addCategory('Beer');
      b.categories.insert(0, b.categories.removeLast());
      burger = b.addItem(food, 'Burger', '22.00');
      lager = b.addItem(beer, 'Lager', '6.00');
      pils = b.addItem(beer, 'Pils', '6.00', active: false);
      stout = b.addItem(beer, 'Stout', '7.00');
    }

    testWidgets('automatic items show the colour of their waiter tile', (tester) async {
      // Spec menu-catalog, "Automatic colour visible in the menu admin".
      await pumpAdmin(tester, seed);

      expect(thumbFill(tester, lager), itemFillColors[0]);
      expect(thumbFill(tester, stout), itemFillColors[1], reason: 'the inactive Pils takes no position');
      await tester.tap(find.byKey(Key('category-$food')));
      await tester.pumpAndSettle();
      expect(thumbFill(tester, burger), itemFillColors[2]);
    });

    testWidgets('an inactive item without colour stays neutral', (tester) async {
      // Spec menu-catalog, "Inactive item without colour".
      await pumpAdmin(tester, seed);

      expect(itemFillColors, isNot(contains(thumbFill(tester, pils))));
    });

    testWidgets('a chosen colour shows on the thumbnail', (tester) async {
      // Spec menu-catalog, "Chosen colour visible in the menu admin".
      await pumpAdmin(tester, (b) {
        seed(b);
        b.items.firstWhere((i) => i['id'] == lager)['fillColor'] = 8;
        b.items.firstWhere((i) => i['id'] == pils)['fillColor'] = 4;
      });

      expect(thumbFill(tester, lager), itemFillColors[8]);
      expect(thumbFill(tester, stout), itemFillColors[1], reason: 'neighbours keep their position');
      expect(thumbFill(tester, pils), itemFillColors[4], reason: 'chosen colour also when inactive');
    });

    testWidgets('the dialog preview of an automatic item shows its automatic colour', (tester) async {
      await pumpAdmin(tester, seed);

      await tester.tap(find.byKey(Key('item-$stout')));
      await tester.pumpAndSettle();

      final preview = tester.widget<ColoredBox>(find.byKey(const Key('image-placeholder')));
      expect(preview.color, itemFillColors[1]);
      final auto = find.descendant(
          of: find.byKey(const Key('item-color-auto')), matching: find.byIcon(Icons.check));
      expect(auto, findsOneWidget, reason: 'still automatic');
    });

    testWidgets('a new item shows the neutral preview', (tester) async {
      await pumpAdmin(tester, seed);

      await tester.tap(find.byKey(const Key('item-add')));
      await tester.pumpAndSettle();

      final preview = tester.widget<ColoredBox>(find.byKey(const Key('image-placeholder')));
      expect(itemFillColors, isNot(contains(preview.color)));
    });
  });

  group('on a phone', () {
    const phone = Size(390, 844);

    testWidgets('tapping a category shows its items, which open the dialog', (tester) async {
      // Spec menu-catalog, "Open items on a phone".
      late int pizzas, id;
      await pumpAdmin(tester, size: phone, (b) {
        b.addCategory('Drinks');
        pizzas = b.addCategory('Pizzas');
        id = b.addItem(pizzas, 'Margherita', '18.00');
      });
      expect(find.byKey(Key('category-$pizzas')), findsOneWidget);
      expect(find.byKey(Key('item-$id')), findsNothing, reason: 'categories fill the screen');

      await tester.tap(find.byKey(Key('category-$pizzas')));
      await tester.pumpAndSettle();

      expect(find.byKey(Key('category-$pizzas')), findsNothing);
      expect(find.text('Pizzas'), findsOneWidget, reason: 'header names the category');
      expect(tester.getSize(find.byKey(Key('item-$id'))).width, phone.width);
      await tester.tap(find.byKey(Key('item-$id')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('item-name')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('back shows the categories again', (tester) async {
      // Spec menu-catalog, "Back to the categories".
      late int pizzas, id;
      await pumpAdmin(tester, size: phone, (b) {
        pizzas = b.addCategory('Pizzas');
        id = b.addItem(pizzas, 'Margherita', '18.00');
      });
      await tester.tap(find.byKey(Key('category-$pizzas')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('menu-admin-back')));
      await tester.pumpAndSettle();

      expect(find.byKey(Key('category-$pizzas')), findsOneWidget);
      expect(find.byKey(Key('item-$id')), findsNothing);
    });

    testWidgets('system back shows the categories again', (tester) async {
      late int pizzas;
      await pumpAdmin(tester, size: phone, (b) {
        pizzas = b.addCategory('Pizzas');
        b.addItem(pizzas, 'Margherita', '18.00');
      });
      await tester.tap(find.byKey(Key('category-$pizzas')));
      await tester.pumpAndSettle();

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(find.byKey(Key('category-$pizzas')), findsOneWidget);
    });

    testWidgets('admin adds an item to the open category', (tester) async {
      // Spec menu-catalog, "Add an item on a phone".
      late int pizzas;
      final backend = await pumpAdmin(tester, size: phone, (b) {
        b.addCategory('Drinks');
        pizzas = b.addCategory('Pizzas');
      });
      await tester.tap(find.byKey(Key('category-$pizzas')));
      await tester.pumpAndSettle();

      await fillItem(tester, name: 'Diavola', price: '19.50');
      await tester.tap(find.byKey(const Key('item-save')));
      await tester.pumpAndSettle();

      final item = backend.items.single;
      expect(item['categoryId'], pizzas);
      expect(item['price'], '19.50');
      expect(find.text('Diavola'), findsOneWidget);
    });

    testWidgets('the item dialog fits a 360 px phone', (tester) async {
      // Spec menu-catalog, "Item dialog fits the phone".
      late int pizzas;
      await pumpAdmin(tester, size: const Size(360, 740), (b) {
        pizzas = b.addCategory('Pizzas');
      });
      await tester.tap(find.byKey(Key('category-$pizzas')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('item-add')));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull, reason: 'no overflow');
      for (final key in ['image-choose', 'item-color-0', 'item-color-9', 'item-active']) {
        await tester.ensureVisible(find.byKey(Key(key)));
        await tester.pumpAndSettle();
        expect(find.byKey(Key(key)).hitTestable(), findsOneWidget, reason: key);
      }
      expect(find.byKey(const Key('item-save')).hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('at 1024 px categories and items are side by side', (tester) async {
      // Spec menu-catalog, "Wide screens unchanged".
      late int pizzas, id;
      await pumpAdmin(tester, size: const Size(1024, 768), (b) {
        pizzas = b.addCategory('Pizzas');
        id = b.addItem(pizzas, 'Margherita', '18.00');
      });

      expect(find.byKey(Key('category-$pizzas')), findsOneWidget);
      expect(find.byKey(Key('item-$id')), findsOneWidget);
      expect(find.byKey(const Key('menu-admin-back')), findsNothing);
      expect(
        tester.getTopLeft(find.byKey(Key('item-$id'))).dx,
        greaterThan(tester.getTopRight(find.byKey(Key('category-$pizzas'))).dx),
      );
    });
  });
}
