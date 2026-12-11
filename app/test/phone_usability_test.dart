import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_harness.dart';
import 'support/phone.dart';
import 'support/table_picker.dart';

/// Spec phone-usability across the main phone screens (change
/// phone-friendly-ui, design D5): 48 px tap targets, labelled targets, no text
/// below 14 px, and no overflow, on 360 and 390 px phones at 100 % and 130 %
/// text.

class _Setup {
  late AppHarness app;
  late int pasta, cola;
  late Map<String, dynamic> order;
}

Future<_Setup> _start(WidgetTester tester, Size size, double scale, {bool admin = false}) async {
  final s = _Setup()..app = AppHarness(tester);
  final b = s.app.backend;
  b.addStaff('anna', 'waiter', '4711', displayName: 'Anna');
  b.addStaff('boss', 'admin', '1111', displayName: 'Boss');
  final terrace = b.addTableGroup('Terrace');
  b
    ..addTable('1', groupId: terrace)
    ..addTable('12', name: 'Window', groupId: terrace)
    ..addTable('3');
  s.pasta = b.addItem(b.addCategory('Pasta'), 'Spaghetti Carbonara grande', '24.00');
  s.cola = b.addItem(b.addCategory('Drinks'), 'Cola', '4.50');
  await s.app.start();
  await s.app.login(admin ? 'boss' : 'anna', admin ? '1111' : '4711');
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await pumpPhone(tester, size.width, height: size.height);
  s.order = b.addSentOrder('12', b.staff.first, [(s.pasta, 12), (s.cola, 1)]);
  b.addTicket(s.order, status: 'failed', error: 'paper end');
  return s;
}

Future<void> _expectUsable(WidgetTester tester) async {
  await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
  await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
  expectMinFontSize(tester, 14);
  expect(tester.takeException(), isNull);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  for (final size in const [Size(360, 780), Size(390, 844)]) {
    for (final scale in const [1.0, 1.3]) {
      final variant = '${size.width.toInt()} px at ${(scale * 100).round()} % text';

      group(variant, () {
        testWidgets('order screen with an expanded long line', (tester) async {
          final semantics = tester.ensureSemantics();
          final s = await _start(tester, size, scale);
          await enterTable(tester, '12');
          await _tap(tester, find.byKey(Key('menu-tile-${s.pasta}')));
          await _tap(tester, find.byKey(const Key('order-expand')));
          for (var i = 0; i < 11; i++) {
            await tester.tap(find.byKey(const Key('line-inc-0')));
            await tester.pump();
          }
          await tester.pumpAndSettle();

          expect(tester.widget<Text>(find.byKey(const Key('line-qty-0'))).data, '12');
          await _expectUsable(tester);
          semantics.dispose();
        });

        testWidgets('table picker', (tester) async {
          final semantics = tester.ensureSemantics();
          await _start(tester, size, scale);
          await openPicker(tester);

          expect(pickerOpen(), isTrue);
          await _expectUsable(tester);
          semantics.dispose();
        });

        testWidgets('order details with a ticket', (tester) async {
          final semantics = tester.ensureSemantics();
          final s = await _start(tester, size, scale);
          await _tap(tester, find.text('History'));
          final row = find.byKey(Key('history-order-${s.order['id']}'));
          await tester.ensureVisible(row);
          await tester.pumpAndSettle();
          // The title: with 130 % text the row can be taller than the list.
          await _tap(tester, find.descendant(of: row, matching: find.byType(Wrap)).first);

          final ticket = find.byKey(Key('ticket-${s.order['tickets'][0]['id']}'));
          await tester.scrollUntilVisible(ticket, 100, scrollable: find.byType(Scrollable).last);
          await tester.pumpAndSettle();
          expect(find.descendant(of: ticket, matching: find.text('Reprint')), findsOneWidget);
          await _expectUsable(tester);
          semantics.dispose();
        });

        testWidgets('settings', (tester) async {
          final semantics = tester.ensureSemantics();
          await _start(tester, size, scale, admin: true);
          await _tap(tester, find.byKey(const Key('nav-more')));
          await _tap(tester, find.text('Settings'));

          await _expectUsable(tester);
          semantics.dispose();
        });
      });
    }
  }
}
