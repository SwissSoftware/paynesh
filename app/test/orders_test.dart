import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paynesh_pos/orders/order_screen.dart';
import 'package:paynesh_pos/orders/polling.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_harness.dart';
import 'support/fake_backend.dart';
import 'support/phone.dart';
import 'support/table_picker.dart';

class _Menu {
  late int drinks, cola, beer, pizza;
}

/// Logs in as Anna (or as an admin) on the Order tab, with Cola, Beer, and
/// Margherita on the menu.
Future<(AppHarness, _Menu)> start(
  WidgetTester tester, {
  Size size = const Size(1280, 900),
  bool admin = false,
  void Function(FakeBackend backend)? setup,
}) async {
  final app = AppHarness(tester);
  final menu = _Menu();
  final b = app.backend;
  b.addStaff('anna', 'waiter', '4711', displayName: 'Anna');
  b.addStaff('boss', 'admin', '1111', displayName: 'Boss');
  setup?.call(b);
  menu.drinks = b.addCategory('Drinks');
  menu.cola = b.addItem(menu.drinks, 'Cola', '4.50');
  menu.beer = b.addItem(menu.drinks, 'Beer', '6.00');
  menu.pizza = b.addItem(b.addCategory('Pizzas'), 'Margherita', '18.00');
  await app.start();
  if (size != const Size(1280, 900)) tester.view.physicalSize = size;
  await app.login(admin ? 'boss' : 'anna', admin ? '1111' : '4711');
  return (app, menu);
}

Future<void> tapTile(WidgetTester tester, int itemId) async {
  await closePicker(tester);
  await tester.tap(find.byKey(Key('menu-tile-$itemId')));
  await tester.pumpAndSettle();
}

Future<void> send(WidgetTester tester) async {
  await closePicker(tester);
  await tester.tap(sendButton());
  await tester.pumpAndSettle();
}

Future<void> openHistory(WidgetTester tester) async {
  await tester.tap(find.text('History'));
  await tester.pumpAndSettle();
}

Future<void> enterReason(WidgetTester tester, String reason) async {
  await tester.enterText(find.byKey(const Key('dialog-text')), reason);
  await tester.tap(find.byKey(const Key('dialog-submit')));
  await tester.pumpAndSettle();
}

/// Table groups for the order screen: "Row 1" (1, 2), "Row 2" (3, 4),
/// "Row 3" (31), "Terrace" (only the inactive T5), and the ungrouped T9.
class _Rows {
  late int row1, row2, row3, terrace;

  void addTo(FakeBackend b) {
    row1 = b.addTableGroup('Row 1');
    row2 = b.addTableGroup('Row 2');
    row3 = b.addTableGroup('Row 3');
    terrace = b.addTableGroup('Terrace');
    b
      ..addTable('1', groupId: row1)
      ..addTable('2', groupId: row1)
      ..addTable('3', groupId: row2)
      ..addTable('4', groupId: row2)
      ..addTable('31', groupId: row3)
      ..addTable('T5', groupId: terrace, active: false)
      ..addTable('T9');
  }
}

/// The user id of [username], for the favorite stored on the device.
int userId(AppHarness app, String username) =>
    app.backend.staff.firstWhere((s) => s.username == username).id;

/// Anna's stored favorite; Anna is always the first staff member added.
String annaFavoriteKey(FakeBackend b) =>
    'favoriteTableGroup.${b.staff.firstWhere((s) => s.username == 'anna').id}';

Finder groupTab(int? id) => find.byKey(Key(id == null ? 'table-group-all' : 'table-group-$id'));

bool tabSelected(WidgetTester tester, int? id) => tester.widget<ChoiceChip>(groupTab(id)).selected;

Finder tableChip(String number) => find.byKey(Key('table-chip-$number'));

List<String> shownChips(WidgetTester tester) => [
  for (final e
      in find
          .byWidgetPredicate((w) => w is ChoiceChip && '${w.key}'.contains('table-chip-'))
          .evaluate())
    '${e.widget.key}'.replaceAll(RegExp(r"^\[<'table-chip-|'>\]$"), ''),
];

Future<int?> storedFavorite(AppHarness app, String username) async =>
    (await SharedPreferences.getInstance()).getInt('favoriteTableGroup.${userId(app, username)}');

/// Tabs are in the picker and scroll horizontally, so the picker is opened
/// and the tab scrolled into view first.
Future<void> selectTab(WidgetTester tester, int? id) async {
  await openPicker(tester);
  await tester.ensureVisible(groupTab(id));
  await tester.pumpAndSettle();
  await tester.tap(groupTab(id));
  await tester.pumpAndSettle();
}

/// Marks the group as favorite with a long press on its tab.
Future<void> favoriteTab(WidgetTester tester, int id) async {
  await openPicker(tester);
  await tester.ensureVisible(groupTab(id));
  await tester.pumpAndSettle();
  await tester.longPress(groupTab(id));
  await tester.pumpAndSettle();
}

Map<String, dynamic> lineOf(Map<String, dynamic> order, String name) =>
    (order['lines'] as List).cast<Map<String, dynamic>>().firstWhere((l) => l['name'] == name);

String total(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const Key('order-total'))).data!;

Finder sendButton() => find.byKey(const Key('order-send'));

/// Answers the question asked when the chosen table has lines and another
/// table is picked: take the lines along, or leave them.
Future<void> answerSwitch(WidgetTester tester, {required bool takeAlong}) async {
  expect(find.byKey(const Key('table-switch')), findsOneWidget);
  await tester.tap(find.byKey(Key(takeAlong ? 'table-switch-take' : 'table-switch-leave')));
  await tester.pumpAndSettle();
}

/// Picks the configured table [number] from the picker's chips.
Future<void> pickTable(WidgetTester tester, String number) async {
  await openPicker(tester);
  await tester.tap(tableChip(number));
  await tester.pumpAndSettle();
}

/// The item names of the shown draft lines, in order.
List<String> draftNames(WidgetTester tester) => [
  for (var i = 0; find.byKey(Key('draft-line-$i')).evaluate().isNotEmpty; i++)
    tester
        .widget<Text>(
          find.descendant(of: find.byKey(Key('draft-line-$i')), matching: find.byType(Text)).first,
        )
        .data!,
];

Future<void> openNewOrder(WidgetTester tester) async {
  await tester.tap(find.text('Order'));
  await tester.pumpAndSettle();
}

/// Phone layout: shows or hides the order lines.
Future<void> toggleLines(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('order-expand')));
  await tester.pumpAndSettle();
}

String itemCount(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const Key('order-count'))).data!;

bool sendEnabled(WidgetTester tester) => tester.widget<FilledButton>(sendButton()).enabled;

String sendLabel(WidgetTester tester) =>
    tester.widget<Text>(find.descendant(of: sendButton(), matching: find.byType(Text))).data!;

void main() {
  group('Order', () {
    testWidgets('tapping tiles builds the draft on the device with a running total', (
      tester,
    ) async {
      final (app, menu) = await start(tester);
      expect(sendEnabled(tester), isFalse);

      await tapTile(tester, menu.cola);
      await tapTile(tester, menu.cola);
      await tapTile(tester, menu.pizza);

      expect(tester.widget<Text>(find.byKey(const Key('line-qty-0'))).data, '2');
      expect(total(tester), 'CHF 27.00');
      expect(sendLabel(tester), 'Send (3)');
      expect(app.backend.orders, isEmpty, reason: 'nothing is stored before sending');
    });

    testWidgets('fixed product layout still adds a tapped item to the draft', (tester) async {
      final (_, menu) = await start(tester, size: const Size(400, 800));

      await tester.tap(find.byKey(const Key('menu-columns-selector')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('3').last);
      await tester.pumpAndSettle();
      expect(
        tester.widget<DropdownButton<int>>(find.byKey(const Key('menu-columns-selector'))).value,
        3,
      );
      await tapTile(tester, menu.cola);

      expect(itemCount(tester), '1 item');
      await toggleLines(tester);
      expect(draftNames(tester), ['Cola']);
    });

    testWidgets('quantity and note can be changed and a line removed', (tester) async {
      final (_, menu) = await start(tester);
      await tapTile(tester, menu.pizza);

      await tester.tap(find.byKey(const Key('line-inc-0')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('line-inc-0')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('line-dec-0')));
      await tester.pump();
      expect(tester.widget<Text>(find.byKey(const Key('line-qty-0'))).data, '2');

      await tester.tap(find.byKey(const Key('line-note-0')));
      await tester.pumpAndSettle();
      await enterReason(tester, 'extra spicy');
      expect(find.text('extra spicy'), findsOneWidget);
      expect(total(tester), 'CHF 36.00');

      // A tile tap does not merge into a line with a note.
      await tapTile(tester, menu.pizza);
      expect(find.byKey(const Key('draft-line-1')), findsOneWidget);

      await tester.tap(find.byKey(const Key('line-remove-0')));
      await tester.pump();
      expect(find.text('extra spicy'), findsNothing);
      expect(total(tester), 'CHF 18.00');
    });

    testWidgets('sending saves the whole order and empties the screen', (tester) async {
      final (app, menu) = await start(tester);
      await enterTable(tester, 't12');
      await tapTile(tester, menu.cola);
      await tapTile(tester, menu.pizza);
      await tester.tap(find.byKey(const Key('line-note-1')));
      await tester.pumpAndSettle();
      await enterReason(tester, 'extra spicy');

      await send(tester);

      final order = app.backend.orders.single;
      expect(order['tableLabel'], 'T12');
      expect(order['status'], 'sent');
      expect(lineOf(order, 'Cola')['qty'], 1);
      expect(lineOf(order, 'Margherita')['note'], 'extra spicy');
      expect(find.text('Order for table T12 sent'), findsOneWidget);
      expect(find.byKey(const Key('draft-line-0')), findsNothing);
      expect(tableLineLabel(tester), 'Choose table');
      expect(pickerOpen(), isFalse);
      expect(total(tester), 'CHF 0.00');
    });

    testWidgets('a follow-up for the same table is a new order', (tester) async {
      final (app, menu) = await start(tester);
      await enterTable(tester, '12');
      await tapTile(tester, menu.cola);
      await send(tester);
      await enterTable(tester, '12');
      await tapTile(tester, menu.beer);
      await send(tester);

      expect(app.backend.orders, hasLength(2));
      expect((app.backend.orders.last['lines'] as List).single['name'], 'Beer');
    });

    testWidgets('the table is required and checked in the app', (tester) async {
      final (app, menu) = await start(tester);
      await tapTile(tester, menu.cola);

      await send(tester);
      expect(pickerOpen(), isTrue);
      expect(find.text('Choose a table'), findsWidgets);

      // An invalid label keeps the picker open with the error.
      await enterTable(tester, 'T-1');
      expect(pickerOpen(), isTrue);
      expect(find.text('1 to 10 letters or digits'), findsWidgets);
      // An unconfirmed label chooses no table.
      await send(tester);
      expect(pickerOpen(), isTrue);
      expect(find.text('Choose a table'), findsWidgets);
      expect(app.backend.orders, isEmpty);
      await closePicker(tester);
      expect(find.byKey(const Key('draft-line-0')), findsOneWidget);
    });

    testWidgets('a lost answer is retried with the same key and the order saved once', (
      tester,
    ) async {
      final (app, menu) = await start(tester);
      await enterTable(tester, '12');
      await tapTile(tester, menu.cola);
      app.backend.loseSendAnswers = 1;

      await send(tester);

      expect(find.text('Order for table 12 sent'), findsOneWidget);
      expect(app.backend.orders, hasLength(1));
      final keys = app.backend.orderWrites.map((w) => w.key).toList();
      expect(keys, hasLength(2));
      expect(keys.toSet(), hasLength(1));
      expect(
        keys.first,
        matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')),
      );
    });

    testWidgets('a send that fails keeps the draft, and sending again uses the same key', (
      tester,
    ) async {
      final (app, menu) = await start(tester);
      await enterTable(tester, '12');
      await tapTile(tester, menu.cola);
      app.backend.loseSendAnswers = 2;

      await send(tester);
      expect(find.text(sendMaybeFailedMessage), findsOneWidget);
      expect(find.byKey(const Key('draft-line-0')), findsOneWidget);
      expect(find.byKey(const Key('no-connection')), findsOneWidget);
      expect(sendEnabled(tester), isFalse);

      // The next poll finds the server again. The order had reached it, so
      // sending again is answered from the first request.
      await tester.pump(Polling.pollInterval);
      await tester.pumpAndSettle();
      await send(tester);

      expect(app.backend.orders, hasLength(1));
      expect(find.byKey(const Key('draft-line-0')), findsNothing);
      expect(app.backend.orderWrites.map((w) => w.key).toSet(), hasLength(1));
    });

    testWidgets('changing the draft after a failed send uses a new key', (tester) async {
      final (app, menu) = await start(tester);
      await enterTable(tester, '12');
      await tapTile(tester, menu.cola);
      app.backend.loseSendAnswers = 2;
      await send(tester);
      await tester.pump(Polling.pollInterval);
      await tester.pumpAndSettle();

      await tapTile(tester, menu.beer);
      await send(tester);

      expect(app.backend.orderWrites.map((w) => w.key).toSet(), hasLength(2));
      expect((app.backend.orders.last['lines'] as List).map((l) => l['name']), ['Cola', 'Beer']);
    });

    testWidgets('changing the table after a failed send uses a new key', (tester) async {
      final (app, menu) = await start(tester);
      await enterTable(tester, '12');
      await tapTile(tester, menu.cola);
      app.backend.loseSendAnswers = 2;
      await send(tester);
      await tester.pump(Polling.pollInterval);
      await tester.pumpAndSettle();

      await enterTable(tester, '14');
      await answerSwitch(tester, takeAlong: true);
      await send(tester);

      expect(app.backend.orderWrites.map((w) => w.key).toSet(), hasLength(2));
      expect(app.backend.orders.map((o) => o['tableLabel']), ['12', '14']);
      expect(find.text('Order for table 14 sent'), findsOneWidget);
    });

    testWidgets('a deactivated item is removed from the draft and the rest kept', (tester) async {
      final (app, menu) = await start(tester);
      await enterTable(tester, '12');
      await tapTile(tester, menu.cola);
      await tapTile(tester, menu.beer);
      app.backend.items.firstWhere((i) => i['id'] == menu.beer)['active'] = false;

      await send(tester);

      expect(find.text('Beer no longer available'), findsOneWidget);
      expect(app.backend.orders, isEmpty);
      expect(find.byKey(Key('menu-tile-${menu.beer}')), findsNothing);
      expect(find.byKey(const Key('draft-line-0')), findsOneWidget);
      expect(find.byKey(const Key('draft-line-1')), findsNothing);
      expect(total(tester), 'CHF 4.50');
    });

    testWidgets('a deleted item is removed from the draft and the rest kept', (tester) async {
      final (app, menu) = await start(tester);
      await enterTable(tester, '12');
      await tapTile(tester, menu.cola);
      await tapTile(tester, menu.beer);
      app.backend.items.removeWhere((i) => i['id'] == menu.beer);

      await send(tester);

      expect(find.text('Deleted items no longer available'), findsOneWidget);
      expect(app.backend.orders, isEmpty);
      expect(find.byKey(Key('menu-tile-${menu.beer}')), findsNothing);
      expect(find.byKey(const Key('draft-line-0')), findsOneWidget);
      expect(find.byKey(const Key('draft-line-1')), findsNothing);
      expect(total(tester), 'CHF 4.50');
    });

    testWidgets('without a connection a banner shows and sending is blocked', (tester) async {
      final (app, menu) = await start(tester);
      await enterTable(tester, '12');
      await tapTile(tester, menu.cola);
      expect(sendEnabled(tester), isTrue);

      app.backend.offline = true;
      await tester.pump(Polling.pollInterval);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('no-connection')), findsOneWidget);
      expect(sendEnabled(tester), isFalse);

      app.backend.offline = false;
      await tester.pump(Polling.pollInterval);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('no-connection')), findsNothing);
      expect(sendEnabled(tester), isTrue);
    });

    testWidgets('works on a phone-sized screen', (tester) async {
      final (app, menu) = await start(tester, size: const Size(400, 800));
      await enterTable(tester, '3');
      await tapTile(tester, menu.cola);
      await send(tester);

      expect(app.backend.orders.single['status'], 'sent');
      expect(tester.takeException(), isNull);
    });

    testWidgets('on a phone a long draft scrolls and keeps the newest line in view', (
      tester,
    ) async {
      final (app, _) = await start(tester, size: const Size(400, 800));
      final mains = app.backend.addCategory('Mains');
      final ids = [
        for (var i = 1; i <= 8; i++)
          app.backend.addItem(mains, 'Zürcher Geschnetzeltes mit Rösti $i', '38.50'),
      ];
      await tester.pump(Polling.pollInterval);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(Key('category-chip-$mains')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('category-chip-$mains')));
      await tester.pumpAndSettle();

      await enterTable(tester, '3');
      await toggleLines(tester);
      for (final id in ids) {
        await tester.scrollUntilVisible(
          find.byKey(Key('menu-tile-$id')),
          100,
          scrollable: find.descendant(
            of: find.byKey(const Key('menu-tiles')),
            matching: find.byType(Scrollable),
          ),
        );
        // Fully into view, so the tap does not land on the order panel below.
        await tester.ensureVisible(find.byKey(Key('menu-tile-$id')));
        await tester.pumpAndSettle();
        await tapTile(tester, id);
      }

      final list = tester.getRect(find.byKey(const Key('draft-lines')));
      expect(list.height, lessThanOrEqualTo(800 * 0.5));
      final newest = tester.getRect(find.byKey(const Key('draft-line-7')));
      expect(newest.top, greaterThanOrEqualTo(list.top));
      expect(newest.bottom, lessThanOrEqualTo(list.bottom + 0.5));
      expect(sendLabel(tester), 'Send (8)');

      await send(tester);
      expect((app.backend.orders.single['lines'] as List).length, 8);
      expect(tester.takeException(), isNull);
    });

    testWidgets('on a phone an empty draft leaves the space to the menu', (tester) async {
      await start(tester, size: const Size(400, 800));

      expect(find.byKey(const Key('draft-lines')), findsNothing);
      expect(
        tester.getSize(find.byKey(const Key('menu-tiles'))).height,
        greaterThan(tester.getSize(find.byKey(const Key('order-panel'))).height),
      );
    });
  });

  group('table groups', () {
    testWidgets('selecting a group shows only its tables', (tester) async {
      final rows = _Rows();
      await start(tester, setup: rows.addTo);
      await openPicker(tester);

      expect(tabSelected(tester, null), isTrue);
      await selectTab(tester, rows.row2);

      expect(tabSelected(tester, rows.row2), isTrue);
      expect(shownChips(tester), ['3', '4']);
    });

    testWidgets('"All" shows every active table, ungrouped ones included', (tester) async {
      final rows = _Rows();
      await start(tester, setup: rows.addTo);
      await selectTab(tester, rows.row1);
      await selectTab(tester, null);

      expect(shownChips(tester), ['1', '2', '3', '4', '31', 'T9']);
    });

    testWidgets('groups get tabs in admin order, a group without active tables none', (
      tester,
    ) async {
      final rows = _Rows();
      await start(tester, setup: rows.addTo);
      await openPicker(tester);

      expect(groupTab(rows.row1), findsOneWidget);
      expect(groupTab(rows.terrace), findsNothing);
      final xs = [
        for (final id in [null, rows.row1, rows.row2, rows.row3])
          tester.getTopLeft(groupTab(id)).dx,
      ];
      expect(xs, orderedEquals([...xs]..sort()));
    });

    testWidgets('without groups the screen shows all tables without tabs', (tester) async {
      await start(
        tester,
        setup: (b) => b
          ..addTable('1')
          ..addTable('2'),
      );
      await openPicker(tester);

      expect(groupTab(null), findsNothing);
      expect(find.byKey(const Key('table-group-favorite')), findsNothing);
      expect(shownChips(tester), ['1', '2']);
    });

    testWidgets('the next order opens on the favorite again after sending', (tester) async {
      // Spec order-taking, "Favorite again after sending".
      final rows = _Rows();
      final (app, menu) = await start(tester, setup: rows.addTo);
      await favoriteTab(tester, rows.row1);
      await selectTab(tester, rows.row2);

      await tester.tap(tableChip('3'));
      await tapTile(tester, menu.cola);
      await send(tester);

      expect(app.backend.orders.single['tableLabel'], '3');
      await openPicker(tester);
      expect(tabSelected(tester, rows.row1), isTrue);
      expect(shownChips(tester), ['1', '2']);
    });

    testWidgets('a new order opens on the favorite, not on the last selected tab', (tester) async {
      // Spec order-taking, "Order opens on the favorite".
      final rows = _Rows();
      await start(tester, setup: rows.addTo);
      await favoriteTab(tester, rows.row2);
      await selectTab(tester, rows.row3);

      await closePicker(tester);
      expect(tableLineLabel(tester), 'Choose table');
      await openPicker(tester);

      expect(tabSelected(tester, rows.row2), isTrue);
      expect(shownChips(tester), ['3', '4']);
    });

    testWidgets('without a favorite the picker opens on "All"', (tester) async {
      // Spec order-taking, "No favorite".
      final rows = _Rows();
      await start(tester, setup: rows.addTo);
      await selectTab(tester, rows.row3);

      await closePicker(tester);
      await openPicker(tester);

      expect(tabSelected(tester, null), isTrue);
    });

    testWidgets('opens on the stored favorite', (tester) async {
      final rows = _Rows();
      final (app, _) = await start(
        tester,
        setup: (b) {
          rows.addTo(b);
          SharedPreferences.setMockInitialValues({annaFavoriteKey(b): rows.row2});
        },
      );
      await openPicker(tester);

      expect(tabSelected(tester, rows.row2), isTrue);
      expect(shownChips(tester), ['3', '4']);
      final star = tester.widget<IconButton>(find.byKey(const Key('table-group-favorite')));
      expect((star.icon as Icon).icon, Icons.star);
      expect(await storedFavorite(app, 'anna'), rows.row2);
    });

    testWidgets('the star sets the favorite, which applies on the next app start', (tester) async {
      final rows = _Rows();
      final (app, _) = await start(tester, setup: rows.addTo);
      await selectTab(tester, rows.row3);
      await tester.tap(find.byKey(const Key('table-group-favorite')));
      await tester.pumpAndSettle();
      expect(await storedFavorite(app, 'anna'), rows.row3);

      // App restart: the stored session logs Anna in again on a new screen.
      await app.start();
      await openPicker(tester);

      expect(tabSelected(tester, rows.row3), isTrue);
      expect(shownChips(tester), ['31']);
    });

    testWidgets('changing the favorite keeps the order being built', (tester) async {
      final rows = _Rows();
      final (app, menu) = await start(tester, setup: rows.addTo);
      await favoriteTab(tester, rows.row2);
      await tester.tap(tableChip('3'));
      await tapTile(tester, menu.cola);
      await tapTile(tester, menu.pizza);

      await favoriteTab(tester, rows.row3);

      expect(await storedFavorite(app, 'anna'), rows.row3);
      expect(tabSelected(tester, rows.row3), isTrue);
      expect(find.byKey(const Key('draft-line-0')), findsOneWidget);
      expect(find.byKey(const Key('draft-line-1')), findsOneWidget);
      expect(tester.widget<TextField>(find.byKey(const Key('table-input'))).controller!.text, '3');
      await send(tester);
      expect(app.backend.orders.single['tableLabel'], '3');
      expect(app.backend.orders.single['lines'], hasLength(2));
    });

    testWidgets('selecting a tab keeps the favorite', (tester) async {
      final rows = _Rows();
      final (app, _) = await start(tester, setup: rows.addTo);
      await favoriteTab(tester, rows.row2);

      await selectTab(tester, rows.row1);
      await selectTab(tester, null);

      expect(await storedFavorite(app, 'anna'), rows.row2);
    });

    testWidgets('each user opens on their own favorite', (tester) async {
      final rows = _Rows();
      final (app, _) = await start(
        tester,
        setup: (b) {
          rows.addTo(b);
          b.addStaff('ben', 'waiter', '2222', displayName: 'Ben');
        },
      );
      await favoriteTab(tester, rows.row2);
      await closePicker(tester);
      await app.logout();

      await app.login('ben', '2222');
      await openPicker(tester);
      expect(tabSelected(tester, null), isTrue);
      await favoriteTab(tester, rows.row1);
      await closePicker(tester);
      await app.logout();

      await app.login('anna', '4711');
      await openPicker(tester);
      expect(tabSelected(tester, rows.row2), isTrue);
      expect(await storedFavorite(app, 'ben'), rows.row1);
    });

    testWidgets('opens on "All" when the favorite was deleted or has no active tables', (
      tester,
    ) async {
      final rows = _Rows();
      final (app, _) = await start(tester, setup: rows.addTo);
      await favoriteTab(tester, rows.row3);

      // The only table of "Row 3" is deactivated: back to "All" on the next
      // poll, also in the open picker.
      app.backend.tables.firstWhere((t) => t['number'] == '31')['active'] = false;
      await tester.pump(Polling.pollInterval);
      await tester.pumpAndSettle();
      expect(groupTab(rows.row3), findsNothing);
      expect(tabSelected(tester, null), isTrue);

      // The favorite is kept, but the next start opens on "All".
      await app.start();
      await openPicker(tester);
      expect(tabSelected(tester, null), isTrue);
      expect(await storedFavorite(app, 'anna'), rows.row3);

      // A deleted favorite group also opens on "All".
      await selectTab(tester, rows.row1);
      await tester.tap(find.byKey(const Key('table-group-favorite')));
      await tester.pumpAndSettle();
      app.backend.tableGroups.removeWhere((g) => g['id'] == rows.row1);
      for (final t in app.backend.tables.where((t) => t['groupId'] == rows.row1)) {
        t['groupId'] = null;
      }
      await app.start();
      await openPicker(tester);
      expect(groupTab(rows.row1), findsNothing);
      expect(tabSelected(tester, null), isTrue);
    });

    for (final (name, size) in [
      ('phone', const Size(400, 800)),
      ('tablet', const Size(1280, 900)),
    ]) {
      testWidgets(
        'on a $name the field in the picker is narrow and a typed table of another group is sent',
        (tester) async {
          final rows = _Rows();
          final (app, menu) = await start(tester, size: size, setup: rows.addTo);
          await selectTab(tester, rows.row1);

          expect(tester.getSize(find.byKey(const Key('table-input'))).width, 110);
          expect(
            find.descendant(
              of: find.byKey(const Key('table-input')),
              matching: find.byIcon(Icons.table_restaurant),
            ),
            findsNothing,
          );
          // The tabs sit above the field in the picker.
          expect(
            tester.getCenter(groupTab(rows.row1)).dy,
            lessThan(tester.getCenter(find.byKey(const Key('table-input'))).dy),
          );

          await enterTable(tester, '31');
          expect(pickerOpen(), isFalse);
          expect(tableLineLabel(tester), 'Table 31 · Row 3');
          await tapTile(tester, menu.cola);
          await send(tester);

          expect(app.backend.orders.single['tableLabel'], '31');
          // No favorite: the next order opens on "All", not on the last tab.
          await openPicker(tester);
          expect(tabSelected(tester, null), isTrue);
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets('on a $name a chosen table leaves only the table line', (tester) async {
        final rows = _Rows();
        await start(tester, size: size, setup: rows.addTo);
        expect(tableLineLabel(tester), 'Choose table');
        expect(shownChips(tester), isEmpty);

        await selectTab(tester, rows.row2);
        await tester.tap(tableChip('3'));
        await tester.pumpAndSettle();

        expect(pickerOpen(), isFalse);
        expect(tableLineLabel(tester), 'Table 3 · Row 2');
        expect(shownChips(tester), isEmpty);
        expect(groupTab(null), findsNothing);
        expect(find.byKey(const Key('table-input')), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('changing the table asks whether to take the lines along', (tester) async {
      // Spec order-taking, "Change the table".
      final rows = _Rows();
      final (app, menu) = await start(tester, setup: rows.addTo);
      await selectTab(tester, rows.row2);
      await tester.tap(tableChip('3'));
      await tapTile(tester, menu.cola);
      await tapTile(tester, menu.pizza);

      await tester.tap(tableLine());
      await tester.pumpAndSettle();
      await selectTab(tester, null);
      await tester.tap(tableChip('T9'));
      await tester.pumpAndSettle();
      expect(find.text('Take along to table T9'), findsOneWidget);
      expect(find.text('Leave at table 3'), findsOneWidget);
      await answerSwitch(tester, takeAlong: true);

      expect(tableLineLabel(tester), 'Table T9');
      expect(find.byKey(const Key('draft-line-1')), findsOneWidget);
      await send(tester);
      expect(app.backend.orders.single['tableLabel'], 'T9');
      expect(app.backend.orders.single['lines'], hasLength(2));
    });

    testWidgets('closing and reopening the picker returns to the starred favorite', (tester) async {
      final rows = _Rows();
      await start(tester, setup: rows.addTo);
      await favoriteTab(tester, rows.row1);
      await selectTab(tester, rows.row2);

      await closePicker(tester);
      await openPicker(tester);

      expect(tabSelected(tester, rows.row1), isTrue);
      expect(
        find.descendant(of: groupTab(rows.row1), matching: find.byIcon(Icons.star)),
        findsOneWidget,
      );
    });

    testWidgets('the open picker shows tables added meanwhile', (tester) async {
      final (app, _) = await start(tester, setup: (b) => b.addTable('1'));
      await openPicker(tester);
      expect(shownChips(tester), ['1']);

      app.backend.addTable('2');
      await tester.pump(Polling.pollInterval);
      await tester.pumpAndSettle();

      expect(shownChips(tester), ['1', '2']);
    });

    testWidgets('the picker closes when the session ends while it is open', (tester) async {
      final (app, _) = await start(tester, setup: (b) => b.addTable('1'));
      await openPicker(tester);

      app.backend.expireAllSessions();
      await tester.pump(Polling.pollInterval);
      await tester.pumpAndSettle();

      expect(app.loginScreen, findsOneWidget);
      expect(pickerOpen(), isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('products can be added first; sending without a table opens the picker', (
      tester,
    ) async {
      final rows = _Rows();
      final (app, menu) = await start(tester, setup: rows.addTo);
      await tapTile(tester, menu.cola);
      await tapTile(tester, menu.beer);
      expect(pickerOpen(), isFalse);
      expect(tableLineLabel(tester), 'Choose table');

      await tester.tap(sendButton());
      await tester.pumpAndSettle();

      expect(pickerOpen(), isTrue);
      expect(app.backend.orders, isEmpty);
      expect(find.byKey(const Key('table-line-error')), findsOneWidget);
      await tester.tap(tableChip('4'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('table-line-error')), findsNothing);
      expect(find.byKey(const Key('draft-line-1')), findsOneWidget);

      await send(tester);
      expect(app.backend.orders.single['tableLabel'], '4');
      expect(pickerOpen(), isFalse);
      expect(tableLineLabel(tester), 'Choose table');
    });
  });

  group('picker opens on the chosen table\'s group', () {
    // Spec order-taking, "Picker opens on the chosen table's group".
    bool chipSelected(WidgetTester tester, String number) =>
        tester.widget<ChoiceChip>(tableChip(number)).selected;

    /// Starts with "Row 1" as Anna's favorite.
    Future<(_Rows, _Menu)> startWithFavorite(WidgetTester tester) async {
      final rows = _Rows();
      final (_, menu) = await start(
        tester,
        setup: (b) {
          rows.addTo(b);
          SharedPreferences.setMockInitialValues({annaFavoriteKey(b): rows.row1});
        },
      );
      return (rows, menu);
    }

    testWidgets('a chosen table in another group opens on its group', (tester) async {
      final (rows, _) = await startWithFavorite(tester);
      await selectTab(tester, rows.row2);
      await tester.tap(tableChip('3'));
      await tester.pumpAndSettle();

      await tester.tap(tableLine());
      await tester.pumpAndSettle();

      expect(tabSelected(tester, rows.row2), isTrue);
      expect(chipSelected(tester, '3'), isTrue);
    });

    testWidgets('a chosen table without group opens on "All"', (tester) async {
      await startWithFavorite(tester);
      await selectTab(tester, null);
      await tester.tap(tableChip('T9'));
      await tester.pumpAndSettle();

      await openPicker(tester);

      expect(tabSelected(tester, null), isTrue);
      expect(chipSelected(tester, 'T9'), isTrue);
    });

    testWidgets('a chosen table in the favorite group opens on the favorite', (tester) async {
      final (rows, _) = await startWithFavorite(tester);
      await pickTable(tester, '2');

      await openPicker(tester);

      expect(tabSelected(tester, rows.row1), isTrue);
      expect(chipSelected(tester, '2'), isTrue);
    });

    testWidgets('a typed label without a table opens on the favorite', (tester) async {
      final (rows, _) = await startWithFavorite(tester);
      await enterTable(tester, '99');
      expect(tableLineLabel(tester), 'Table 99');

      await openPicker(tester);

      expect(tabSelected(tester, rows.row1), isTrue);
    });

    testWidgets('after leaving a parked table for one in the favorite, the favorite opens', (
      tester,
    ) async {
      final (rows, menu) = await startWithFavorite(tester);
      await selectTab(tester, rows.row2);
      await tester.tap(tableChip('3'));
      await tapTile(tester, menu.cola);
      await selectTab(tester, rows.row1);
      await tester.tap(tableChip('1'));
      await tester.pumpAndSettle();
      await answerSwitch(tester, takeAlong: false);
      expect(tableLineLabel(tester), 'Table 1 · Row 1');

      await openPicker(tester);

      expect(tabSelected(tester, rows.row1), isTrue);
      expect(find.byKey(const Key('table-chip-open-3')), findsNothing, reason: 'not in "Row 1"');
    });
  });

  group('open orders per table', () {
    // Spec order-taking, "Open orders kept per table".
    void tables(FakeBackend b) => b
      ..addTable('3')
      ..addTable('5')
      ..addTable('7');

    testWidgets('an open order stays when switching sections', (tester) async {
      final (_, menu) = await start(tester, setup: tables);
      await pickTable(tester, '3');
      await tapTile(tester, menu.cola);
      await tapTile(tester, menu.beer);

      await openHistory(tester);
      await openNewOrder(tester);

      expect(tableLineLabel(tester), 'Table 3');
      expect(draftNames(tester), ['Cola', 'Beer']);
    });

    testWidgets('a parked table shows its order again when picked', (tester) async {
      final (_, menu) = await start(tester, setup: tables);
      await pickTable(tester, '3');
      await tapTile(tester, menu.cola);
      await tapTile(tester, menu.beer);
      await pickTable(tester, '5');
      await answerSwitch(tester, takeAlong: false);
      expect(draftNames(tester), isEmpty);

      await pickTable(tester, '3');

      expect(find.byKey(const Key('table-switch')), findsNothing);
      expect(tableLineLabel(tester), 'Table 3');
      expect(draftNames(tester), ['Cola', 'Beer']);
    });

    testWidgets('tables with an open order are marked in the picker', (tester) async {
      final (_, menu) = await start(tester, setup: tables);
      await pickTable(tester, '3');
      await tapTile(tester, menu.cola);
      await pickTable(tester, '7');
      await answerSwitch(tester, takeAlong: false);
      await tapTile(tester, menu.beer);
      await tapTile(tester, menu.beer);

      await openPicker(tester);

      Finder marker(String n) => find.byKey(Key('table-chip-open-$n'));
      expect(find.descendant(of: marker('3'), matching: find.text('1')), findsOneWidget);
      expect(find.descendant(of: marker('7'), matching: find.text('2')), findsOneWidget);
      expect(marker('5'), findsNothing);
    });

    testWidgets('sending keeps the other open orders', (tester) async {
      final (app, menu) = await start(tester, setup: tables);
      await pickTable(tester, '3');
      await tapTile(tester, menu.cola);
      await tapTile(tester, menu.beer);
      await pickTable(tester, '7');
      await answerSwitch(tester, takeAlong: false);
      await tapTile(tester, menu.pizza);

      await send(tester);

      expect(app.backend.orders.single['tableLabel'], '7');
      expect(app.backend.orders.single['lines'], hasLength(1));
      expect(tableLineLabel(tester), 'Choose table');
      expect(draftNames(tester), isEmpty);
      await openPicker(tester);
      expect(find.byKey(const Key('table-chip-open-3')), findsOneWidget);
      expect(find.byKey(const Key('table-chip-open-7')), findsNothing);
      await tester.tap(tableChip('3'));
      await tester.pumpAndSettle();
      expect(draftNames(tester), ['Cola', 'Beer']);
    });

    testWidgets('logout discards open orders', (tester) async {
      final (app, menu) = await start(tester, setup: tables);
      await pickTable(tester, '3');
      await tapTile(tester, menu.cola);

      await app.logout();
      await app.login('anna', '4711');

      expect(tableLineLabel(tester), 'Choose table');
      expect(draftNames(tester), isEmpty);
      await openPicker(tester);
      expect(find.byKey(const Key('table-chip-open-3')), findsNothing);
    });
  });

  group('ask before moving lines to another table', () {
    // Spec order-taking, "Ask before moving lines to another table".
    void tables(FakeBackend b) => b
      ..addTable('3')
      ..addTable('5');

    testWidgets('take the lines along', (tester) async {
      final (_, menu) = await start(tester, setup: tables);
      await pickTable(tester, '3');
      await tapTile(tester, menu.cola);
      await tapTile(tester, menu.beer);

      await pickTable(tester, '5');
      await answerSwitch(tester, takeAlong: true);

      expect(tableLineLabel(tester), 'Table 5');
      expect(draftNames(tester), ['Cola', 'Beer']);
      await openPicker(tester);
      expect(find.byKey(const Key('table-chip-open-3')), findsNothing);
      expect(find.byKey(const Key('table-chip-open-5')), findsOneWidget);
    });

    testWidgets('leave the lines at the table', (tester) async {
      final (_, menu) = await start(tester, setup: tables);
      await pickTable(tester, '3');
      await tapTile(tester, menu.cola);
      await tapTile(tester, menu.beer);

      await pickTable(tester, '5');
      await answerSwitch(tester, takeAlong: false);

      expect(tableLineLabel(tester), 'Table 5');
      expect(draftNames(tester), isEmpty);
      await openPicker(tester);
      expect(find.byKey(const Key('table-chip-open-3')), findsOneWidget);
    });

    testWidgets('take along to a table with an open order', (tester) async {
      final (_, menu) = await start(tester, setup: tables);
      await pickTable(tester, '5');
      await tapTile(tester, menu.cola);
      await pickTable(tester, '3');
      await answerSwitch(tester, takeAlong: false);
      await tapTile(tester, menu.beer);

      await pickTable(tester, '5');
      await answerSwitch(tester, takeAlong: true);

      expect(tableLineLabel(tester), 'Table 5');
      expect(draftNames(tester), ['Cola', 'Beer']);
      await openPicker(tester);
      expect(find.byKey(const Key('table-chip-open-3')), findsNothing);
    });

    testWidgets('dismissing the question changes nothing', (tester) async {
      final (_, menu) = await start(tester, setup: tables);
      await pickTable(tester, '3');
      await tapTile(tester, menu.cola);
      await tapTile(tester, menu.beer);

      await pickTable(tester, '5');
      expect(find.byKey(const Key('table-switch')), findsOneWidget);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('table-switch')), findsNothing);
      expect(tableLineLabel(tester), 'Table 3');
      expect(draftNames(tester), ['Cola', 'Beer']);
    });

    testWidgets('no question for an empty order', (tester) async {
      await start(tester, setup: tables);
      await pickTable(tester, '3');

      await pickTable(tester, '5');

      expect(find.byKey(const Key('table-switch')), findsNothing);
      expect(tableLineLabel(tester), 'Table 5');
    });

    testWidgets('lines without a table go to the picked table without a question', (tester) async {
      final (_, menu) = await start(tester, setup: tables);
      await tapTile(tester, menu.cola);
      await tapTile(tester, menu.beer);

      await pickTable(tester, '5');

      expect(find.byKey(const Key('table-switch')), findsNothing);
      expect(tableLineLabel(tester), 'Table 5');
      expect(draftNames(tester), ['Cola', 'Beer']);
    });

    testWidgets('a typed table asks the same question once confirmed', (tester) async {
      final (_, menu) = await start(tester, setup: tables);
      await pickTable(tester, '3');
      await tapTile(tester, menu.cola);

      await openPicker(tester);
      await tester.enterText(find.byKey(const Key('table-input')), '9');
      await tester.pump();
      expect(find.byKey(const Key('table-switch')), findsNothing);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await answerSwitch(tester, takeAlong: false);

      expect(tableLineLabel(tester), 'Table 9');
      expect(draftNames(tester), isEmpty);
    });
  });

  group('collapsible order on phones', () {
    // Spec order-taking, "Collapsible order on phones".
    const phone = Size(400, 800);

    Finder menuList() => find.byKey(const Key('menu-tiles'));

    testWidgets('collapsed, only the bar shows and the menu takes the rest', (tester) async {
      final (_, menu) = await start(tester, size: phone);
      await enterTable(tester, '3');
      for (final id in [menu.cola, menu.cola, menu.beer, menu.beer, menu.pizza, menu.pizza]) {
        await tapTile(tester, id);
      }

      expect(find.byKey(const Key('draft-lines')), findsNothing);
      expect(find.byKey(const Key('draft-line-0')), findsNothing);
      expect(itemCount(tester), '6 items');
      expect(total(tester), 'CHF 57.00');
      expect(tableLineLabel(tester), 'Table 3');
      expect(sendLabel(tester), 'Send (6)');
      expect(
        tester.getSize(menuList()).height,
        greaterThan(tester.getSize(find.byKey(const Key('order-panel'))).height),
      );
    });

    testWidgets('the lines expand and collapse with one tap', (tester) async {
      final (_, menu) = await start(tester, size: phone);
      await tapTile(tester, menu.pizza);

      await toggleLines(tester);
      expect(find.byKey(const Key('draft-lines')), findsOneWidget);
      await tester.tap(find.byKey(const Key('line-inc-0')));
      await tester.pump();
      expect(itemCount(tester), '2 items');

      await toggleLines(tester);
      expect(find.byKey(const Key('draft-lines')), findsNothing);
    });

    testWidgets('adding an item keeps the lines collapsed', (tester) async {
      final (_, menu) = await start(tester, size: phone);
      await tapTile(tester, menu.cola);

      expect(find.byKey(const Key('draft-lines')), findsNothing);
      expect(itemCount(tester), '1 item');
      expect(total(tester), 'CHF 4.50');
    });

    testWidgets('sending works while collapsed', (tester) async {
      final (app, menu) = await start(tester, size: phone);
      await enterTable(tester, '3');
      await tapTile(tester, menu.cola);

      await send(tester);

      expect(app.backend.orders.single['tableLabel'], '3');
      expect(find.byKey(const Key('draft-lines')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the expanded state stays while switching sections', (tester) async {
      final (_, menu) = await start(tester, size: phone);
      await tapTile(tester, menu.cola);
      await toggleLines(tester);

      await openHistory(tester);
      await openNewOrder(tester);

      expect(find.byKey(const Key('draft-lines')), findsOneWidget);
    });

    testWidgets('a tablet keeps the lines without a collapse control', (tester) async {
      final (_, menu) = await start(tester);
      await tapTile(tester, menu.cola);

      expect(find.byKey(const Key('order-expand')), findsNothing);
      expect(find.byKey(const Key('draft-line-0')), findsOneWidget);
    });
  });

  group('phone sizing', () {
    // Spec phone-usability.
    const phone = Size(360, 780);

    /// Anna on a phone with "Spaghetti Carbonara grande" (24.00) as first item.
    Future<(AppHarness, int)> startWithPasta(WidgetTester tester, {Size size = phone}) async {
      late int spaghetti;
      final (app, _) = await start(
        tester,
        size: size,
        setup: (b) =>
            spaghetti = b.addItem(b.addCategory('Pasta'), 'Spaghetti Carbonara grande', '24.00'),
      );
      return (app, spaghetti);
    }

    Finder lineButton(String kind) => find.byKey(Key('line-$kind-0'));

    testWidgets('order line buttons are full-size and apart, even for a long line of 12', (
      tester,
    ) async {
      final (_, spaghetti) = await startWithPasta(tester);
      await enterTable(tester, '12');
      await tapTile(tester, spaghetti);
      await toggleLines(tester);
      for (var i = 0; i < 11; i++) {
        await tester.tap(lineButton('inc'));
        await tester.pump();
      }
      await tester.pumpAndSettle();

      expect(tester.widget<Text>(find.byKey(const Key('line-qty-0'))).data, '12');
      expect(draftNames(tester), ['Spaghetti Carbonara grande']);
      final rects = [
        for (final kind in ['dec', 'inc', 'note', 'remove']) tester.getRect(lineButton(kind)),
      ];
      for (final (i, r) in rects.indexed) {
        expect(r.width, greaterThanOrEqualTo(48));
        expect(r.height, greaterThanOrEqualTo(48));
        expect(r.right, lessThanOrEqualTo(phone.width));
        for (final other in rects.skip(i + 1)) {
          expect(r.overlaps(other), isFalse);
        }
      }
      expectMinFontSize(tester, 14, within: find.byKey(const Key('draft-line-0')));
      expect(tester.takeException(), isNull);
    });

    testWidgets('tapping "One more" at its edge only increments', (tester) async {
      final (_, spaghetti) = await startWithPasta(tester);
      await tapTile(tester, spaghetti);
      await toggleLines(tester);

      final inc = tester.getRect(lineButton('inc'));
      await tester.tapAt(inc.centerRight - const Offset(2, 0));
      await tester.pumpAndSettle();

      expect(tester.widget<Text>(find.byKey(const Key('line-qty-0'))).data, '2');
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('table and total are large and the table line a full target', (tester) async {
      final (_, spaghetti) = await startWithPasta(tester);
      await enterTable(tester, '12');
      await tapTile(tester, spaghetti);

      expect(tableLineLabel(tester), 'Table 12');
      expect(
        fontSizeOf(tester, find.byKey(const Key('table-line-label'))),
        greaterThanOrEqualTo(16),
      );
      expect(fontSizeOf(tester, find.byKey(const Key('order-total'))), greaterThanOrEqualTo(16));
      expect(tester.getSize(tableLine()).height, greaterThanOrEqualTo(48));
    });

    testWidgets('the send button spans the order bar with a large label', (tester) async {
      final (_, spaghetti) = await startWithPasta(tester, size: const Size(390, 844));
      await tapTile(tester, spaghetti);

      final button = tester.getRect(sendButton());
      final panel = tester.getRect(find.byKey(const Key('order-panel')));
      expect(button.height, greaterThanOrEqualTo(48));
      expect(button.width, panel.width - 32);
      expect(
        fontSizeOf(tester, find.descendant(of: sendButton(), matching: find.byType(Text))),
        greaterThanOrEqualTo(16),
      );
    });
  });

  group('phone navigation', () {
    Finder destinations() => find.descendant(
      of: find.byType(NavigationBar),
      matching: find.byType(NavigationDestination),
    );

    testWidgets('waiters see their three sections in the bottom bar', (tester) async {
      await start(tester, size: const Size(400, 800));

      expect(destinations(), findsNWidgets(3));
      expect(find.byKey(const Key('nav-more')), findsNothing);
    });

    testWidgets('admins reach the admin sections through More', (tester) async {
      await start(tester, size: const Size(400, 800), admin: true);
      expect(destinations(), findsNWidgets(4));

      await tester.tap(find.byKey(const Key('nav-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tables'));
      await tester.pumpAndSettle();

      expect(
        find.descendant(of: find.byType(AppBar), matching: find.text('Tables')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('history', () {
    testWidgets('selects a table, combines it with amount, and allows partial text search', (
      tester,
    ) async {
      final rows = _Rows();
      final (app, menu) = await start(
        tester,
        setup: (backend) {
          rows.addTo(backend);
          backend.addTable('12');
        },
      );
      app.backend
        ..addSentOrder('1', app.backend.staff.first, [(menu.cola, 2)])
        ..addSentOrder('12', app.backend.staff.first, [(menu.beer, 1)]);
      await openHistory(tester);

      await tester.tap(find.byKey(const Key('history-select-table')));
      await tester.pumpAndSettle();
      expect(find.byKey(Key('table-group-${rows.row1}')), findsOneWidget);
      expect(tableChip('T5'), findsNothing, reason: 'inactive tables are not selectable');

      await tester.tap(find.byKey(Key('table-group-${rows.row1}')));
      await tester.pumpAndSettle();
      expect(tableChip('1'), findsOneWidget);
      expect(tableChip('12'), findsNothing, reason: 'group tabs restrict the visible tables');
      await tester.tap(find.byKey(const Key('table-group-favorite')));
      await tester.pumpAndSettle();
      expect(await storedFavorite(app, 'anna'), rows.row1);

      await tester.tap(tableChip('1'));
      await tester.pumpAndSettle();
      expect(find.text('Table 1'), findsOneWidget);
      expect(find.text('Table 12'), findsNothing);
      await tester.enterText(find.byKey(const Key('history-filter-amount')), '9.00');
      await tester.pumpAndSettle();
      expect(find.text('Table 1'), findsOneWidget);
      expect(find.text('Table 12'), findsNothing);

      await tester.tap(find.byKey(const Key('history-clear-filters')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('history-select-table')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('table-group-all')));
      await tester.pumpAndSettle();
      await tester.tap(tableChip('12'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('history-filter-table')), '1');
      await tester.pumpAndSettle();
      expect(find.text('Table 1'), findsOneWidget);
      expect(find.text('Table 12'), findsOneWidget);
    });

    testWidgets('filters orders by table, local time, and exact amount', (tester) async {
      final (app, menu) = await start(tester);
      final sentAt = '2026-10-29T18:30:00Z';
      final time = DateTime.parse(sentAt).toLocal();
      final timeQuery =
          '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
      app.backend
        ..addSentOrder('AB12', app.backend.staff.first, [(menu.cola, 2)], sentAt: sentAt)
        ..addSentOrder('5', app.backend.staff.first, [
          (menu.beer, 1),
        ], sentAt: '2026-10-29T19:30:00Z')
        ..addSentOrder(null, app.backend.staff.first, [(menu.cola, 1)], sentAt: sentAt);
      await openHistory(tester);

      await tester.enterText(find.byKey(const Key('history-filter-table')), 'ab');
      await tester.pumpAndSettle();
      expect(find.text('Table AB12'), findsOneWidget);
      expect(find.text('Table 5'), findsNothing);
      expect(find.textContaining('Order '), findsNothing);

      await tester.enterText(find.byKey(const Key('history-filter-time')), timeQuery);
      await tester.enterText(find.byKey(const Key('history-filter-amount')), '9,00');
      await tester.pumpAndSettle();
      expect(find.text('Table AB12'), findsOneWidget);
      expect(find.text('Table 5'), findsNothing);

      await tester.enterText(find.byKey(const Key('history-filter-table')), 'missing');
      await tester.pumpAndSettle();
      expect(find.text('No orders match the filters.'), findsOneWidget);
      expect(find.text('No orders sent on this day.'), findsNothing);

      await tester.tap(find.byKey(const Key('history-clear-filters')));
      await tester.pumpAndSettle();
      expect(find.text('Table AB12'), findsOneWidget);
      expect(find.text('Table 5'), findsOneWidget);
      expect(find.text('No orders match the filters.'), findsNothing);
    });

    testWidgets('selects a time by scrolling hours and minutes and combines filters', (
      tester,
    ) async {
      final (app, menu) = await start(tester);
      String localTime(int hour, int minute) =>
          DateTime(2026, 10, 29, hour, minute).toUtc().toIso8601String();
      final matching = app.backend.addSentOrder('AB12', app.backend.staff.first, [
        (menu.cola, 2),
      ], sentAt: localTime(13, 35));
      final wrongMinute = app.backend.addSentOrder('AB12', app.backend.staff.first, [
        (menu.cola, 2),
      ], sentAt: localTime(13, 34));
      app.backend.addSentOrder('5', app.backend.staff.first, [
        (menu.cola, 2),
      ], sentAt: localTime(13, 35));
      await openHistory(tester);

      await tester.enterText(find.byKey(const Key('history-filter-table')), 'ab');
      await tester.enterText(find.byKey(const Key('history-filter-amount')), '9.00');
      await tester.enterText(find.byKey(const Key('history-filter-time')), '12:34');
      await tester.tap(find.byKey(const Key('history-select-time')));
      await tester.pumpAndSettle();

      final picker = tester.widget<CupertinoDatePicker>(
        find.byKey(const Key('history-time-picker')),
      );
      expect(picker.initialDateTime.hour, 12);
      expect(picker.initialDateTime.minute, 34);
      expect(find.byType(CupertinoPicker), findsNWidgets(2));
      await tester.drag(find.byType(CupertinoPicker).at(0), const Offset(0, -32));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(CupertinoPicker).at(1), const Offset(0, -32));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('history-time-confirm')));
      await tester.pumpAndSettle();

      expect(
        (tester.widget<TextField>(find.byKey(const Key('history-filter-time'))).controller!).text,
        '13:35',
      );
      expect(find.byKey(Key('history-order-${matching['id']}')), findsOneWidget);
      expect(find.byKey(Key('history-order-${wrongMinute['id']}')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('canceling the time picker preserves incomplete manual input', (tester) async {
      await start(tester);
      await openHistory(tester);
      final timeField = find.byKey(const Key('history-filter-time'));
      await tester.enterText(timeField, '18:');

      await tester.tap(find.byKey(const Key('history-select-time')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('history-time-cancel')));
      await tester.pumpAndSettle();

      expect(tester.widget<TextField>(timeField).controller!.text, '18:');
      expect(tester.takeException(), isNull);
    });

    testWidgets('keeps filters while polling new orders', (tester) async {
      final (app, _) = await start(tester);
      app.backend.addSentOrder('8', app.backend.staff.first, const []);
      await openHistory(tester);
      await tester.enterText(find.byKey(const Key('history-filter-table')), '7');
      await tester.pumpAndSettle();
      expect(find.text('No orders match the filters.'), findsOneWidget);

      app.backend.addSentOrder('7', app.backend.staff.first, const []);
      await tester.pump(Polling.pollInterval);
      await tester.pumpAndSettle();

      expect(find.text('Table 7'), findsOneWidget);
      expect(find.text('No orders match the filters.'), findsNothing);
    });

    testWidgets('on a 360 px phone the history and an order fit with readable text', (
      tester,
    ) async {
      // Spec phone-usability, "No horizontal overflow on phones".
      final (app, menu) = await start(tester, size: const Size(360, 780));
      final order = app.backend.addSentOrder('12', app.backend.staff.first, [
        (menu.pizza, 12),
        (menu.cola, 1),
      ]);
      app.backend.addTicket(order, status: 'failed', error: 'paper end');
      await openHistory(tester);

      expectMinFontSize(tester, 14);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(Key('history-order-${order['id']}')));
      await tester.pumpAndSettle();
      expectMinFontSize(tester, 14);
      expect(tester.takeException(), isNull);
    });

    testWidgets('filters fit on a narrow screen', (tester) async {
      await start(tester, size: const Size(400, 800), setup: (backend) => backend.addTable('1'));
      await openHistory(tester);
      expect(tester.takeException(), isNull);

      expect(find.byKey(const Key('history-filter-table')), findsOneWidget);
      expect(find.byKey(const Key('history-filter-time')), findsOneWidget);
      expect(find.byKey(const Key('history-filter-amount')), findsOneWidget);
      expect(find.byKey(const Key('history-select-time')), findsOneWidget);
      await tester.tap(find.byKey(const Key('history-select-time')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('history-time-picker')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const Key('history-time-cancel')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('history-select-table')));
      await tester.pumpAndSettle();
      expect(tableChip('1'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('retries table loading when the picker is offline', (tester) async {
      final (app, _) = await start(tester, setup: (backend) => backend.addTable('1'));
      await openHistory(tester);

      app.backend.offline = true;
      await tester.tap(find.byKey(const Key('history-select-table')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('history-table-picker-error')), findsOneWidget);
      expect(find.byKey(const Key('history-table-picker-retry')), findsOneWidget);

      app.backend.offline = false;
      await tester.tap(find.byKey(const Key('history-table-picker-retry')));
      await tester.pumpAndSettle();
      expect(tableChip('1'), findsOneWidget);
    });

    testWidgets('does not offer table selection when tables are disabled', (tester) async {
      await start(
        tester,
        setup: (backend) {
          backend.salon.settings = {
            ...backend.salon.settings,
            'features': {...backend.salon.settings['features'] as Map, 'tables': false},
          };
        },
      );
      await openHistory(tester);

      expect(find.byKey(const Key('history-select-table')), findsNothing);
    });

    testWidgets('lists sent orders newest first with time, waiter, total, and state', (
      tester,
    ) async {
      final (app, menu) = await start(tester);
      final ben = app.backend.staff.firstWhere((s) => s.username == 'boss');
      app.backend.addSentOrder('12', ben, [(menu.cola, 2)], sentAt: '2026-10-29T18:30:00Z');
      final voided = app.backend.addSentOrder('5', ben, [(menu.pizza, 1)]);
      voided
        ..['status'] = 'voided'
        ..['voidReason'] = 'test';
      await openHistory(tester);

      expect(
        tester.getTopLeft(find.text('Table 5')).dy,
        lessThan(tester.getTopLeft(find.text('Table 12')).dy),
      );
      expect(find.textContaining('Boss · Voided'), findsOneWidget);
      expect(find.text('CHF 9.00'), findsOneWidget);
    });

    testWidgets('an order sent on another device appears within one poll', (tester) async {
      final (app, menu) = await start(tester);
      await openHistory(tester);
      expect(find.text('No orders sent on this day.'), findsOneWidget);

      app.backend.addSentOrder('7', app.backend.staff.first, [(menu.beer, 1)]);
      await tester.pump(Polling.pollInterval);
      await tester.pumpAndSettle();
      expect(find.text('Table 7'), findsOneWidget);
    });

    testWidgets('another day can be selected', (tester) async {
      final (app, menu) = await start(
        tester,
        setup: (backend) {
          backend
            ..addTable('9')
            ..addTable('19');
        },
      );
      final now = DateTime.now();
      final yesterday = DateTime(now.year, now.month, now.day - 1);
      final date =
          '${yesterday.year}-${yesterday.month.toString().padLeft(2, '0')}-'
          '${yesterday.day.toString().padLeft(2, '0')}';
      app.backend.addSentOrder('9', app.backend.staff.first, [
        (menu.cola, 1),
      ], sentAt: '${date}T12:00:00Z');
      app.backend.addSentOrder('19', app.backend.staff.first, [
        (menu.beer, 1),
      ], sentAt: '${date}T11:00:00Z');
      await openHistory(tester);
      await tester.tap(find.byKey(const Key('history-select-table')));
      await tester.pumpAndSettle();
      await tester.tap(tableChip('9'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('history-prev-day')));
      await tester.pumpAndSettle();

      expect(find.text('Table 9'), findsOneWidget);
      expect(find.text('Table 19'), findsNothing);
      expect(
        tester.widget<TextField>(find.byKey(const Key('history-filter-table'))).controller!.text,
        '9',
      );
      expect(find.text('Today'), findsNothing);
      await tester.tap(find.byKey(const Key('history-next-day')));
      await tester.pumpAndSettle();
      expect(find.text('Today'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byKey(const Key('history-filter-table'))).controller!.text,
        '9',
      );
    });

    testWidgets('waiters see the order lines but cannot cancel or void', (tester) async {
      final (app, menu) = await start(tester);
      final order = app.backend.addSentOrder('12', app.backend.staff.first, [
        (menu.cola, 2),
        (menu.pizza, 1),
      ]);
      await openHistory(tester);
      await tester.tap(find.text('Table 12'));
      await tester.pumpAndSettle();

      expect(find.text('Table 12 · #${order['id']}'), findsOneWidget);
      expect(find.text('2 × Cola'), findsOneWidget);
      expect(total(tester), 'CHF 27.00');
      expect(find.byKey(Key('line-cancel-${lineOf(order, 'Cola')['id']}')), findsNothing);
      expect(find.byKey(const Key('order-void')), findsNothing);
    });

    testWidgets('an admin cancels a line with a reason', (tester) async {
      final (app, menu) = await start(tester, admin: true);
      final order = app.backend.addSentOrder('12', app.backend.staff.first, [
        (menu.cola, 2),
        (menu.pizza, 1),
      ]);
      final pizza = lineOf(order, 'Margherita')['id'];
      await openHistory(tester);
      await tester.tap(find.text('Table 12'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(Key('line-cancel-$pizza')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('dialog-submit')));
      await tester.pumpAndSettle();
      expect(find.text('Reason is required'), findsOneWidget);
      await enterReason(tester, 'guest changed mind');

      expect(find.textContaining('Cancelled by Boss: guest changed mind'), findsOneWidget);
      expect(total(tester), 'CHF 9.00');
      expect(find.byKey(Key('line-cancel-$pizza')), findsNothing);
      expect(
        tester.widget<Text>(find.text('1 × Margherita')).style?.decoration,
        TextDecoration.lineThrough,
      );
      final write = app.backend.orderWrites.single;
      expect(write.path, '/admin/orders/${order['id']}/lines/$pizza/cancel');
      expect(write.key, isNotNull);
    });

    testWidgets('an admin voids an order', (tester) async {
      final (app, menu) = await start(tester, admin: true);
      final order = app.backend.addSentOrder('12', app.backend.staff.first, [(menu.cola, 2)]);
      await openHistory(tester);
      await tester.tap(find.text('Table 12'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('order-void')));
      await tester.pumpAndSettle();
      await enterReason(tester, 'wrong table');

      expect(order['status'], 'voided');
      expect(find.text('Voided by Boss: wrong table'), findsOneWidget);
      expect(total(tester), 'CHF 0.00');
      expect(find.byKey(const Key('order-void')), findsNothing);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.textContaining('Voided'), findsOneWidget);
    });
  });

  group('app bar logo (spec app-branding)', () {
    for (final width in const [360.0, 1024.0]) {
      for (final (user, pin, name, title) in const [
        ('anna', '4711', 'Anna', 'Order'),
        ('station-bar', '5555', 'Station Bar', 'Station'),
      ]) {
        testWidgets('$user at $width px sees logo, title, name and logout', (tester) async {
          final app = AppHarness(tester);
          app.backend
            ..addStaff('anna', 'waiter', '4711', displayName: 'Anna')
            ..addStaff('station-bar', 'station', '5555', displayName: 'Station Bar');
          await app.start();
          await app.login(user, pin);
          await pumpPhone(tester, width);

          final bar = find.byType(AppBar);
          final logo = find.descendant(of: bar, matching: find.byKey(const Key('app-logo')));
          final heading = find.descendant(of: bar, matching: find.text(title));
          final current = app.currentUser(name);
          final logout = find.byKey(const Key('logout'));
          for (final f in [logo, heading, current, logout]) {
            expect(f, findsOneWidget);
          }
          expect(tester.takeException(), isNull);
          final rects = [
            for (final f in [logo, heading, current, logout]) tester.getRect(f),
          ];
          for (final r in rects) {
            expect(r.left, greaterThanOrEqualTo(0));
            expect(r.right, lessThanOrEqualTo(width));
          }
          // Left to right, without overlapping.
          for (var i = 1; i < rects.length; i++) {
            expect(rects[i - 1].right, lessThanOrEqualTo(rects[i].left));
          }
          // The wordmark only from 400 px on.
          expect(
            find.descendant(of: bar, matching: find.text('PayNesh')),
            width < 400 ? findsNothing : findsOneWidget,
          );
        });
      }
    }
  });
}
