import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// The PayNesh POS product logo (change add-app-logo, design D1–D3).
///
/// The mark comes from the same SVG as the app icons; the wordmark is text so
/// it stays sharp and follows the background brightness. Screen readers hear
/// "PayNesh POS" once for the whole logo.
///
/// This is the product logo, not the business logo printed on receipts.
class PayneshLogo extends StatelessWidget {
  /// Mark above "PayNesh POS", for the login and business-code screens.
  const PayneshLogo.full({super.key = const Key('app-logo'), this.height = 96})
      : _layout = _Layout.full;

  /// Mark + "PayNesh" in one row, for the app bar. On screens narrower than
  /// [compactBreakpoint] only the mark is shown.
  const PayneshLogo.compact({super.key = const Key('app-logo'), this.height = 28})
      : _layout = _Layout.compact;

  /// The mark alone, e.g. while the app starts.
  const PayneshLogo.mark({super.key = const Key('app-logo'), this.height = 64})
      : _layout = _Layout.mark;

  /// Height of the mark in logical pixels.
  final double height;
  final _Layout _layout;

  static const semanticsLabel = 'PayNesh POS';
  static const markAsset = 'assets/branding/paynesh_mark.svg';
  static const compactBreakpoint = 400.0;

  /// The seed of the app theme. The brand blue is the primary colour this
  /// seed gives, so logo and app use the same blue.
  static const brandSeed = Colors.lightBlueAccent;

  /// Brand blue: `ColorScheme.fromSeed(seedColor: brandSeed).primary`. Also
  /// the badge colour in the SVGs, the web manifest and the Android icon
  /// background (tool/generate_icons.sh).
  static const brandBlue = Color(0xFF1C6585);

  /// Wordmark colours on light backgrounds: "Pay", "Nesh" (primary), "POS"
  /// (secondary of the seeded scheme).
  static const lightColors = (pay: Color(0xFF0B2540), nesh: brandBlue, pos: Color(0xFF4E616D));

  /// Wordmark colours on dark backgrounds (primary and secondary of the dark
  /// seeded scheme).
  static const darkColors = (pay: Color(0xFFFFFFFF), nesh: Color(0xFF8FCEF3), pos: Color(0xFFB5C9D7));

  static ({Color pay, Color nesh, Color pos}) colorsFor(Brightness brightness) =>
      brightness == Brightness.dark ? darkColors : lightColors;

  @override
  Widget build(BuildContext context) {
    final colors = colorsFor(Theme.of(context).brightness);
    final mark = SvgPicture.asset(markAsset, width: height, height: height);
    final Widget child = switch (_layout) {
      _Layout.mark => mark,
      _Layout.full => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            mark,
            SizedBox(height: height * 0.14),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: _wordmark(colors, fontSize: height * 0.4, withPos: true),
            ),
          ],
        ),
      _Layout.compact => MediaQuery.sizeOf(context).width < compactBreakpoint
          ? mark
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                mark,
                SizedBox(width: height * 0.3),
                _wordmark(colors, fontSize: height * 0.72, withPos: false),
              ],
            ),
    };
    return Semantics(
      label: semanticsLabel,
      image: true,
      container: true,
      child: ExcludeSemantics(child: child),
    );
  }

  static Widget _wordmark(
    ({Color pay, Color nesh, Color pos}) colors, {
    required double fontSize,
    required bool withPos,
  }) {
    final bold = TextStyle(fontWeight: FontWeight.w700, fontSize: fontSize, letterSpacing: -fontSize * 0.02, height: 1.1);
    return Text.rich(
      key: const Key('app-logo-wordmark'),
      TextSpan(
        style: bold,
        children: [
          TextSpan(text: 'Pay', style: TextStyle(color: colors.pay)),
          TextSpan(text: 'Nesh', style: TextStyle(color: colors.nesh)),
          if (withPos)
            TextSpan(text: ' POS', style: TextStyle(color: colors.pos, fontWeight: FontWeight.w400)),
        ],
      ),
      maxLines: 1,
      softWrap: false,
    );
  }
}

enum _Layout { full, compact, mark }
