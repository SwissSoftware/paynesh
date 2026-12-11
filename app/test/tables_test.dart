import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paynesh_pos/orders/polling.dart';

import 'support/app_harness.dart';
import 'support/phone.dart';
import 'support/table_picker.dart';

/// Logs in with a Cola on the menu; Anna is a waiter, Boss an admin.
Future<(AppHarness, int)> start(WidgetTester tester,
    {bool admin = false, Size? size}) async {
  final app = AppHarness(tester);
  final b = app.backend;
  b.addStaff('anna', 'waiter', '4711', displayName: 'Anna');
  b.addStaff('boss', 'admin', '1111', displayName: 'Boss');
  final cola = b.addItem(b.addCategory('Drinks'), 'Cola', '4.50');
  await app.start();
  if (size != null) tester.view.physicalSize = size;
  await app.login(admin ? 'boss' : 'anna', admin ? '1111' : '4711');
  return (app, cola);
}

Future<void> openTables(WidgetTester tester) async {
  await tester.tap(find.text('Tables'));
  await tester.pumpAndSettle();
}

Future<void> saveTable(WidgetTester tester, {String? number, String? name}) async {
  if (number != null) {
    await tester.enterText(find.byKey(const Key('table-number')), number);
  }
  if (name != null) await tester.enterText(find.byKey(const Key('table-name')), name);
  await tester.tap(find.byKey(const Key('table-save')));
  await tester.pumpAndSettle();
}

Future<void> addTable(WidgetTester tester, String number, [String? name]) async {
  await tester.tap(find.byKey(const Key('table-add')));
  await tester.pumpAndSettle();
  await saveTable(tester, number: number, name: name);
}

Future<void> addGroup(WidgetTester tester, String name) async {
  await tester.tap(find.byKey(const Key('group-add')));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('group-name')), name);
  await tester.tap(find.byKey(const Key('group-save')));
  await tester.pumpAndSettle();
}

Future<void> chooseGroup(WidgetTester tester, String label) async {
  await tester.tap(find.byKey(const Key('table-group')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

/// The key of the section header right above table [number]: `group-<id>` or
/// `group-none`.
String sectionOf(WidgetTester tester, String number) {
  final y = tester.getTopLeft(find.byKey(Key('table-$number'))).dy;
  String? best;
  var bestY = double.negativeInfinity;
  for (final e in find
      .byWidgetPredicate((w) => w is ListTile && RegExp(r"^\[<'group-(\d+|none)'>\]$").hasMatch('${w.key}'))
      .evaluate()) {
    final key = (e.widget.key! as ValueKey<String>).value;
    final top = tester.getTopLeft(find.byKey(Key(key))).dy;
    if (top < y && top > bestY) {
      bestY = top;
      best = key;
    }
  }
  return best!;
}

Future<void> tapKey(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(Key(key)));
  await tester.pumpAndSettle();
}

Finder chip(String number) => find.byKey(Key('table-chip-$number'));

bool chipSelected(WidgetTester tester, String number) =>
    tester.widget<ChoiceChip>(chip(number)).selected;

Future<void> sendCola(WidgetTester tester, int cola) async {
  await closePicker(tester);
  await tester.tap(find.byKey(Key('menu-tile-$cola')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('order-send')));
  await tester.pumpAndSettle();
}

void main() {
  group('admin', () {
    testWidgets('creates tables with and without a name', (tester) async {
      final (app, _) = await start(tester, admin: true);
      await openTables(tester);

      await addTable(tester, '12', 'Terrace window');
      await addTable(tester, 't5');

      expect(find.byKey(const Key('table-12')), findsOneWidget);
      expect(find.text('Terrace window'), findsOneWidget);
      expect(find.byKey(const Key('table-T5')), findsOneWidget);
      expect(app.backend.tables.map((t) => (t['number'], t['name'])),
          [('12', 'Terrace window'), ('T5', null)]);
    });

    testWidgets('table form keeps its group and save reachable with the keyboard on a phone', (tester) async {
      final (app, _) = await start(tester, admin: true);
      app.backend.addTableGroup('Terrace');
      await openTables(tester);
      tester.view.physicalSize = const Size(400, 720);
      await tester.pumpAndSettle();
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      await tester.tap(find.byKey(const Key('table-add')));
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.byKey(const Key('table-group')));
      await tester.tap(find.byKey(const Key('table-group')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Terrace').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('table-number')), 'T1');
      await tester.ensureVisible(find.byKey(const Key('table-save')));
      await tester.tap(find.byKey(const Key('table-save')));
      await tester.pumpAndSettle();

      expect(app.backend.tables.single['groupId'], app.backend.tableGroups.single['id']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a duplicate number shows the field error', (tester) async {
      final (app, _) = await start(tester, admin: true);
      app.backend.addTable('12');
      await openTables(tester);

      await addTable(tester, '12');

      expect(find.text('This number is already in use'), findsOneWidget);
      expect(app.backend.tables, hasLength(1));
    });

    testWidgets('deactivating marks the table and hides it from waiters', (tester) async {
      final (app, _) = await start(tester, admin: true);
      app.backend.addTable('T1');
      await openTables(tester);

      await tester.tap(find.byKey(const Key('table-T1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('table-active')));
      await saveTable(tester);

      expect(app.backend.tables.single['active'], isFalse);
      expect(find.text('inactive'), findsOneWidget);
      await tester.tap(find.text('New order'));
      await tester.pumpAndSettle();
      await openPicker(tester);
      expect(chip('T1'), findsNothing);
    });

    testWidgets('deletes a table only after confirming', (tester) async {
      final (app, _) = await start(tester, admin: true);
      app.backend.addTable('8');
      await openTables(tester);

      await tester.tap(find.byKey(const Key('table-delete-8')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(app.backend.tables, hasLength(1));

      await tester.tap(find.byKey(const Key('table-delete-8')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('table-delete-confirm')));
      await tester.pumpAndSettle();

      expect(app.backend.tables, isEmpty);
      expect(find.byKey(const Key('table-8')), findsNothing);
    });

    testWidgets('creates, renames, and reorders groups', (tester) async {
      final (app, _) = await start(tester, admin: true);
      await openTables(tester);

      await addGroup(tester, 'Row 1');
      await addGroup(tester, 'Terrace');
      expect(app.backend.tableGroups.map((g) => g['name']), ['Row 1', 'Terrace']);
      expect(find.text('Terrace'), findsOneWidget);

      final terrace = app.backend.tableGroups.last['id'] as int;
      await tester.tap(find.byKey(Key('group-up-$terrace')));
      await tester.pumpAndSettle();
      expect(app.backend.tableGroups.map((g) => g['name']), ['Terrace', 'Row 1']);
      expect(tester.getTopLeft(find.text('Terrace')).dy,
          lessThan(tester.getTopLeft(find.text('Row 1')).dy));

      await tester.tap(find.byKey(Key('group-$terrace')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('group-name')), 'Garden');
      await tester.tap(find.byKey(const Key('group-save')));
      await tester.pumpAndSettle();
      expect(app.backend.tableGroups.first['name'], 'Garden');
      expect(find.text('Garden'), findsOneWidget);
    });

    testWidgets('a duplicate group name shows the field error', (tester) async {
      final (app, _) = await start(tester, admin: true);
      app.backend.addTableGroup('Terrace');
      await openTables(tester);

      await addGroup(tester, 'terrace');

      expect(find.text('A group with this name already exists'), findsOneWidget);
      expect(app.backend.tableGroups, hasLength(1));
    });

    testWidgets('assigns a table to a group and shows it in the list', (tester) async {
      final (app, _) = await start(tester, admin: true);
      final row1 = app.backend.addTableGroup('Row 1');
      app.backend.addTable('12');
      await openTables(tester);

      await tester.tap(find.byKey(const Key('table-12')));
      await tester.pumpAndSettle();
      await chooseGroup(tester, 'Row 1');
      await saveTable(tester);

      expect(app.backend.tables.single['groupId'], row1);
      expect(sectionOf(tester, '12'), 'group-$row1');

      await tester.tap(find.byKey(const Key('table-12')));
      await tester.pumpAndSettle();
      await chooseGroup(tester, 'No group');
      await saveTable(tester);
      expect(app.backend.tables.single['groupId'], isNull);
      expect(sectionOf(tester, '12'), 'group-none');
    });

    testWidgets('creates a table in a group', (tester) async {
      final (app, _) = await start(tester, admin: true);
      final terrace = app.backend.addTableGroup('Terrace');
      await openTables(tester);

      await tester.tap(find.byKey(const Key('table-add')));
      await tester.pumpAndSettle();
      await chooseGroup(tester, 'Terrace');
      await saveTable(tester, number: 'T1');

      expect(app.backend.tables.single['groupId'], terrace);
    });

    testWidgets('deleting a group after confirming keeps its table without group', (tester) async {
      final (app, _) = await start(tester, admin: true);
      final terrace = app.backend.addTableGroup('Terrace');
      app.backend.addTable('T1', groupId: terrace);
      await openTables(tester);
      expect(sectionOf(tester, 'T1'), 'group-$terrace');

      await tester.tap(find.byKey(Key('group-delete-$terrace')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(app.backend.tableGroups, hasLength(1));

      await tester.tap(find.byKey(Key('group-delete-$terrace')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('group-delete-confirm')));
      await tester.pumpAndSettle();

      expect(app.backend.tableGroups, isEmpty);
      expect(app.backend.tables.single['groupId'], isNull);
      expect(find.byKey(const Key('table-T1')), findsOneWidget);
      expect(sectionOf(tester, 'T1'), 'group-none');
    });

    testWidgets('lists tables under their group in group order, ungrouped last', (tester) async {
      final (app, _) = await start(tester, admin: true);
      final b = app.backend;
      final row1 = b.addTableGroup('Row 1');
      final row2 = b.addTableGroup('Row 2');
      b
        ..addTable('T1')
        ..addTable('3', groupId: row2)
        ..addTable('2', groupId: row1)
        ..addTable('1', groupId: row1);
      await openTables(tester);

      expect(sectionOf(tester, '1'), 'group-$row1');
      expect(sectionOf(tester, '2'), 'group-$row1');
      expect(sectionOf(tester, '3'), 'group-$row2');
      expect(sectionOf(tester, 'T1'), 'group-none');
      double y(String key) => tester.getTopLeft(find.byKey(Key(key))).dy;
      expect(y('table-1'), lessThan(y('table-2')));
      expect(y('group-$row1'), lessThan(y('group-$row2')));
      expect(y('group-$row2'), lessThan(y('group-none')));
    });

    testWidgets('an empty group is shown and No group only with tables', (tester) async {
      final (app, _) = await start(tester, admin: true);
      final terrace = app.backend.addTableGroup('Terrace');
      final row1 = app.backend.addTableGroup('Row 1');
      app.backend.addTable('1', groupId: row1);
      await openTables(tester);

      expect(find.byKey(Key('group-$terrace')), findsOneWidget);
      expect(find.text('No tables'), findsOneWidget);
      expect(find.byKey(Key('group-delete-$terrace')), findsOneWidget);
      expect(find.byKey(const Key('group-none')), findsNothing);
    });

    testWidgets('moving a group moves its tables', (tester) async {
      final (app, _) = await start(tester, admin: true);
      final row1 = app.backend.addTableGroup('Row 1');
      final row2 = app.backend.addTableGroup('Row 2');
      app.backend
        ..addTable('1', groupId: row1)
        ..addTable('3', groupId: row2);
      await openTables(tester);
      double y(String key) => tester.getTopLeft(find.byKey(Key(key))).dy;
      expect(y('table-1'), lessThan(y('table-3')));

      await tapKey(tester, 'group-up-$row2');

      expect(y('table-3'), lessThan(y('table-1')));
      expect(sectionOf(tester, '3'), 'group-$row2');
    });

    testWidgets('deletes several selected tables after one confirmation', (tester) async {
      final (app, _) = await start(tester, admin: true);
      final b = app.backend;
      final row1 = b.addTableGroup('Row 1');
      for (final n in ['3', '5', '7']) {
        b.addTable(n, groupId: row1);
      }
      b.addTable('T1');
      await openTables(tester);

      await tapKey(tester, 'table-select');
      expect(find.byKey(const Key('table-add')), findsNothing);
      await tapKey(tester, 'table-3');
      await tapKey(tester, 'table-check-7');
      await tapKey(tester, 'table-T1');
      expect(find.text('3 selected'), findsOneWidget);
      // Tapping a row selects it instead of opening the edit dialog.
      expect(find.byKey(const Key('table-save')), findsNothing);

      await tapKey(tester, 'table-delete-selected');
      expect(find.text('Delete 3 tables?'), findsOneWidget);
      await tapKey(tester, 'tables-delete-confirm');

      expect(b.tables.map((t) => t['number']), ['5']);
      expect(find.byKey(const Key('table-5')), findsOneWidget);
      expect(find.byKey(const Key('table-3')), findsNothing);
      expect(find.byKey(const Key('table-delete-selected')), findsNothing);
      expect(find.byKey(const Key('table-add')), findsOneWidget);
    });

    testWidgets('the group checkbox selects all its tables, the group stays', (tester) async {
      final (app, _) = await start(tester, admin: true);
      final b = app.backend;
      final terrace = b.addTableGroup('Terrace');
      for (final n in ['T1', 'T2', 'T3']) {
        b.addTable(n, groupId: terrace);
      }
      b.addTable('1');
      await openTables(tester);

      // A long press also starts selecting.
      await tester.longPress(find.byKey(const Key('table-T1')));
      await tester.pumpAndSettle();
      expect(tester.widget<Checkbox>(find.byKey(Key('group-check-$terrace'))).value, isNull);
      await tapKey(tester, 'group-check-$terrace');
      expect(tester.widget<Checkbox>(find.byKey(Key('group-check-$terrace'))).value, isTrue);
      expect(find.text('3 selected'), findsOneWidget);

      await tapKey(tester, 'table-delete-selected');
      await tapKey(tester, 'tables-delete-confirm');

      expect(b.tables.map((t) => t['number']), ['1']);
      expect(b.tableGroups, hasLength(1));
      expect(find.byKey(Key('group-$terrace')), findsOneWidget);
      expect(find.text('No tables'), findsOneWidget);
    });

    testWidgets('cancelling the confirmation deletes nothing', (tester) async {
      final (app, _) = await start(tester, admin: true);
      app.backend
        ..addTable('1')
        ..addTable('2');
      await openTables(tester);

      await tapKey(tester, 'table-select');
      await tapKey(tester, 'group-check-none');
      await tapKey(tester, 'table-delete-selected');
      await tester.tap(find.text('Cancel').last);
      await tester.pumpAndSettle();

      expect(app.backend.tables, hasLength(2));
      expect(find.text('2 selected'), findsOneWidget);

      await tapKey(tester, 'table-select-cancel');
      expect(find.byKey(const Key('table-delete-selected')), findsNothing);
      await tapKey(tester, 'table-1');
      expect(find.byKey(const Key('table-save')), findsOneWidget);
    });

    testWidgets('waiters do not see the tables section', (tester) async {
      await start(tester);
      expect(find.text('Tables'), findsNothing);
    });
  });

  group('picker', () {
    testWidgets('picking a table sends the order with its number', (tester) async {
      final (app, cola) = await start(tester);
      app.backend
        ..addTable('10')
        ..addTable('2', name: 'Window')
        ..addTable('3', active: false);
      await tester.pump(Polling.pollInterval);
      await tester.pumpAndSettle();
      await openPicker(tester);

      expect(find.text('Window'), findsOneWidget);
      expect(chip('3'), findsNothing);
      expect(tester.getTopLeft(chip('2')).dx, lessThan(tester.getTopLeft(chip('10')).dx));

      await tester.tap(chip('2'));
      await tester.pumpAndSettle();
      expect(pickerOpen(), isFalse);
      expect(tableLineLabel(tester), 'Table 2 · Window');
      expect(await tableFieldText(tester), '2');
      expect(chipSelected(tester, '2'), isTrue);

      await sendCola(tester, cola);

      expect(app.backend.orders.single['tableLabel'], '2');
      await openPicker(tester);
      expect(chipSelected(tester, '2'), isFalse);
    });

    testWidgets('typing a configured number selects its chip', (tester) async {
      final (app, _) = await start(tester);
      app.backend.addTable('T12');
      await tester.pump(Polling.pollInterval);
      await tester.pumpAndSettle();

      await openPicker(tester);
      await tester.enterText(find.byKey(const Key('table-input')), 't12');
      await tester.pump();

      expect(chipSelected(tester, 'T12'), isTrue);
    });

    testWidgets('a typed label without a table is sent unchanged', (tester) async {
      final (app, cola) = await start(tester);
      app.backend.addTable('1');
      await tester.pump(Polling.pollInterval);
      await tester.pumpAndSettle();

      await enterTable(tester, '99');
      expect(tableLineLabel(tester), 'Table 99');
      await sendCola(tester, cola);

      expect(app.backend.orders.single['tableLabel'], '99');
    });

    testWidgets('without tables only the field is shown', (tester) async {
      final (app, cola) = await start(tester);
      await openPicker(tester);
      expect(find.byKey(const Key('table-input')), findsOneWidget);
      expect(find.byWidgetPredicate((w) => '${w.key}'.contains('table-chip-')), findsNothing);

      await enterTable(tester, '4');
      await sendCola(tester, cola);

      expect(app.backend.orders.single['tableLabel'], '4');
    });

    testWidgets('a table deactivated meanwhile disappears on the next poll', (tester) async {
      final (app, _) = await start(tester);
      final id = app.backend.addTable('5');
      await tester.pump(Polling.pollInterval);
      await tester.pumpAndSettle();
      await openPicker(tester);
      expect(chip('5'), findsOneWidget);

      app.backend.tables.firstWhere((t) => t['id'] == id)['active'] = false;
      await tester.pump(Polling.pollInterval);
      await tester.pumpAndSettle();

      expect(chip('5'), findsNothing);
    });

    testWidgets('many tables fit on a phone-sized screen', (tester) async {
      final (app, cola) = await start(tester, size: const Size(400, 800));
      for (var i = 1; i <= 40; i++) {
        app.backend.addTable('$i');
      }
      await tester.pump(Polling.pollInterval);
      await tester.pumpAndSettle();
      await openPicker(tester);

      // The last chip is reachable by scrolling inside the picker.
      await tester.ensureVisible(chip('40'));
      await tester.pumpAndSettle();
      await tester.tap(chip('40'));
      await tester.pumpAndSettle();
      expect(tableLineLabel(tester), 'Table 40');
      await sendCola(tester, cola);

      expect(app.backend.orders.single['tableLabel'], '40');
      expect(tester.takeException(), isNull);
    });

    testWidgets('chips and group tabs are full touch targets on a phone', (tester) async {
      // Spec phone-usability, "Table chips".
      final semantics = tester.ensureSemantics();
      final (app, _) = await start(tester, size: const Size(400, 800));
      final terrace = app.backend.addTableGroup('Terrace');
      app.backend
        ..addTable('1', groupId: terrace)
        ..addTable('2', name: 'Window', groupId: terrace)
        ..addTable('3');
      await tester.pump(Polling.pollInterval);
      await tester.pumpAndSettle();
      await openPicker(tester);

      for (final finder in [
        chip('1'),
        chip('2'),
        chip('3'),
        find.byKey(const Key('table-group-all')),
        find.byKey(Key('table-group-$terrace')),
      ]) {
        expect(tester.getSize(finder).height, greaterThanOrEqualTo(48));
      }
      expect(
        fontSizeOf(tester, find.descendant(of: chip('2'), matching: find.text('Window'))),
        greaterThanOrEqualTo(14),
      );
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      expectMinFontSize(tester, 14, within: tableSheet());
      semantics.dispose();
    });
  });
}
