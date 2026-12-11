import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// Helpers for phone-width tests (change phone-friendly-ui).

/// Resizes the test view to a phone [width] × [height] and lets the app lay
/// out again. The size is reset when the test ends.
Future<void> pumpPhone(WidgetTester tester, double width, {double height = 800}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpAndSettle();
}

/// The rendered text below [min] logical pixels (before the system text
/// scale), as "text (size)". Icons are glyphs, not text, and are skipped.
List<String> smallTexts(WidgetTester tester, double min, {Finder? within}) {
  final found = <String>[];
  final paragraphs = within == null
      ? find.byType(RichText)
      : find.descendant(of: within, matching: find.byType(RichText));
  for (final element in paragraphs.evaluate()) {
    final paragraph = element.renderObject! as RenderParagraph;
    void visit(InlineSpan span, TextStyle? inherited) {
      final style = inherited?.merge(span.style) ?? span.style;
      if (span is TextSpan) {
        final text = span.text ?? '';
        final size = style?.fontSize ?? 14;
        final icon = style?.fontFamily == 'MaterialIcons';
        if (text.trim().isNotEmpty && !icon && size < min) found.add('"$text" ($size)');
        for (final child in span.children ?? const <InlineSpan>[]) {
          visit(child, style);
        }
      }
    }

    visit(paragraph.text, null);
  }
  return found;
}

/// Fails when any shown text is smaller than [min] logical pixels (spec
/// phone-usability, "Minimum text size on phones").
void expectMinFontSize(WidgetTester tester, double min, {Finder? within}) {
  final small = smallTexts(tester, min, within: within);
  expect(small, isEmpty, reason: 'text smaller than $min px: ${small.join(', ')}');
}

/// The rendered font size of the [Text] or [RichText] found by [finder].
double fontSizeOf(WidgetTester tester, Finder finder) {
  final paragraph = tester.renderObject<RenderParagraph>(
    find.descendant(of: finder, matching: find.byType(RichText), matchRoot: true).first,
  );
  return paragraph.text.style!.fontSize!;
}
