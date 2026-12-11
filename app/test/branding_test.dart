import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paynesh_pos/branding/paynesh_logo.dart';

/// The PayNesh POS logo widget (change add-app-logo, spec app-branding).

Future<void> _pump(WidgetTester tester, Widget logo,
    {Brightness brightness = Brightness.light, double width = 1024}) async {
  tester.view.physicalSize = Size(width, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: ThemeData(brightness: brightness, useMaterial3: true),
    home: Scaffold(body: Center(child: logo)),
  ));
  await tester.pumpAndSettle();
}

/// Colours of the "Pay", "Nesh" and "POS" spans of the wordmark.
List<Color?> _wordmarkColors(WidgetTester tester) {
  final text = tester.widget<Text>(find.byKey(const Key('app-logo-wordmark')));
  return [for (final span in (text.textSpan! as TextSpan).children!) (span as TextSpan).style!.color];
}

void main() {
  testWidgets('screen readers announce "PayNesh POS" once, not the parts',
      (tester) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester, const PayneshLogo.full());

    expect(find.bySemanticsLabel('PayNesh POS'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'^(Pay|Nesh|PayNesh| ?POS)$')), findsNothing);
    expect(find.byKey(const Key('app-logo')), findsOneWidget);
    expect(find.byType(SvgPicture), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('full logo shows the mark and "PayNesh POS" in light colours',
      (tester) async {
    await _pump(tester, const PayneshLogo.full());

    expect(find.text('PayNesh POS'), findsOneWidget);
    final c = PayneshLogo.lightColors;
    expect(_wordmarkColors(tester), [c.pay, c.nesh, c.pos]);
  });

  testWidgets('on a dark background the wordmark uses its light variant',
      (tester) async {
    await _pump(tester, const PayneshLogo.full(), brightness: Brightness.dark);

    final c = PayneshLogo.darkColors;
    expect(_wordmarkColors(tester), [c.pay, c.nesh, c.pos]);
  });

  testWidgets('compact logo shows mark and "PayNesh" from 400 px', (tester) async {
    await _pump(tester, const PayneshLogo.compact(), width: 400);

    expect(find.byType(SvgPicture), findsOneWidget);
    expect(find.text('PayNesh'), findsOneWidget);
  });

  testWidgets('compact logo shows only the mark below 400 px', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester, const PayneshLogo.compact(), width: 399);

    expect(find.byType(SvgPicture), findsOneWidget);
    expect(find.byKey(const Key('app-logo-wordmark')), findsNothing);
    expect(find.bySemanticsLabel('PayNesh POS'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('the mark asset loads', (tester) async {
    await _pump(tester, const PayneshLogo.mark());

    expect(tester.takeException(), isNull);
    final svg = tester.widget<SvgPicture>(find.byType(SvgPicture));
    expect((svg.bytesLoader as SvgAssetLoader).assetName, PayneshLogo.markAsset);
  });

  test('logo colours are the colours of the seeded app theme', () {
    final light = ColorScheme.fromSeed(seedColor: PayneshLogo.brandSeed);
    final dark = ColorScheme.fromSeed(
        seedColor: PayneshLogo.brandSeed, brightness: Brightness.dark);

    expect(PayneshLogo.brandBlue, light.primary);
    expect(PayneshLogo.lightColors.nesh, light.primary);
    expect(PayneshLogo.lightColors.pos, light.secondary);
    expect(PayneshLogo.darkColors.nesh, dark.primary);
    expect(PayneshLogo.darkColors.pos, dark.secondary);
  });

  test('SVG masters and web manifest use the brand blue', () {
    final hex = '#${PayneshLogo.brandBlue.toARGB32().toRadixString(16).substring(2).toUpperCase()}';
    for (final path in [
      'assets/branding/paynesh_mark.svg',
      'assets/branding/paynesh_icon_fullbleed.svg',
      'assets/branding/paynesh_icon_foreground.svg',
      'web/manifest.json',
      'tool/generate_icons.sh',
    ]) {
      final text = File(path).readAsStringSync();
      expect(text, contains(hex), reason: path);
      expect(RegExp(r'#0175C2', caseSensitive: false).hasMatch(text), isFalse, reason: path);
    }
  });
}
