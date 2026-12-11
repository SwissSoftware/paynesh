import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paynesh_pos/ui/phone_theme.dart';

import 'support/app_harness.dart';
import 'support/phone.dart';

/// Anna logged in on the New order tab, with Cola, Beer, and Margherita.
Future<(AppHarness, List<int>)> _start(WidgetTester tester) async {
  final app = AppHarness(tester);
  final b = app.backend;
  b.addStaff('anna', 'waiter', '4711', displayName: 'Anna');
  final drinks = b.addCategory('Drinks');
  final items = [
    b.addItem(drinks, 'Cola', '4.50'),
    b.addItem(drinks, 'Beer', '6.00'),
    b.addItem(drinks, 'Margherita', '18.00'),
  ];
  await app.start();
  await app.login('anna', '4711');
  return (app, items);
}

double _bodySmall(WidgetTester tester) =>
    Theme.of(tester.element(find.byKey(const Key('order-panel')))).textTheme.bodySmall!.fontSize!;

void main() {
  // Change phone-friendly-ui, design D1.
  test('the phone theme has readable text and padded tap targets', () {
    final theme = phoneTheme(
      ThemeData(colorSchemeSeed: Colors.lightBlueAccent, useMaterial3: true),
    );
    final text = theme.textTheme;

    expect(text.bodySmall!.fontSize, greaterThanOrEqualTo(14));
    expect(text.labelSmall!.fontSize, greaterThanOrEqualTo(14));
    expect(text.labelMedium!.fontSize, greaterThanOrEqualTo(14));
    expect(text.titleSmall!.fontSize, greaterThanOrEqualTo(16));
    expect(text.titleMedium!.fontSize, greaterThanOrEqualTo(16));
    expect(theme.materialTapTargetSize, MaterialTapTargetSize.padded);
    expect(theme.visualDensity, VisualDensity.standard);
    expect(theme.listTileTheme.minTileHeight, 48);
  });

  test('the phone theme keeps the colours of the base theme', () {
    final base = ThemeData(colorSchemeSeed: Colors.lightBlueAccent, useMaterial3: true);
    expect(phoneTheme(base).colorScheme, base.colorScheme);
  });

  group('phone sizing applies below 720 pixels', () {
    // Spec phone-usability, "Phone layout applies below 720 pixels".
    testWidgets('a phone gets the phone text theme', (tester) async {
      await _start(tester);
      await pumpPhone(tester, 390, height: 844);

      expect(_bodySmall(tester), 14);
    });

    testWidgets('a tablet keeps the regular sizes', (tester) async {
      await _start(tester);

      expect(_bodySmall(tester), 12);
    });

    testWidgets('narrowing the window keeps the order being built', (tester) async {
      final (_, items) = await _start(tester);
      tester.view.physicalSize = const Size(1000, 800);
      await tester.pumpAndSettle();
      for (final id in items) {
        await tester.tap(find.byKey(Key('menu-tile-$id')));
        await tester.pumpAndSettle();
      }

      await pumpPhone(tester, 400);

      expect(_bodySmall(tester), 14);
      expect(tester.widget<Text>(find.byKey(const Key('order-count'))).data, '3 items');
      expect(tester.takeException(), isNull);
    });
  });
}
