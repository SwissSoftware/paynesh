import 'package:flutter/material.dart';

/// Screens narrower than this get the phone layout and sizing (bottom
/// navigation, collapsible order, phone theme).
const phoneBreakpoint = 720.0;

/// Whether the current screen is phone-width (spec phone-usability).
bool isPhone(BuildContext context) => MediaQuery.sizeOf(context).width < phoneBreakpoint;

/// [base] with the phone sizing of change phone-friendly-ui (design D1): no
/// readable text below 14 px, larger titles, standard density and 48 px tap
/// targets even in a desktop browser.
ThemeData phoneTheme(ThemeData base) {
  TextStyle? size(TextStyle? style, double fontSize) =>
      (style ?? const TextStyle()).copyWith(fontSize: fontSize);
  final text = base.textTheme;
  return base.copyWith(
    textTheme: text.copyWith(
      bodySmall: size(text.bodySmall, 14),
      bodyMedium: size(text.bodyMedium, 15),
      bodyLarge: size(text.bodyLarge, 16),
      labelSmall: size(text.labelSmall, 14),
      // Not named in the design, but Material's 12 px default would break
      // the 14 px minimum (navigation bar labels use it).
      labelMedium: size(text.labelMedium, 14),
      labelLarge: size(text.labelLarge, 16),
      titleSmall: size(text.titleSmall, 16),
      titleMedium: size(text.titleMedium, 18),
      titleLarge: size(text.titleLarge, 22),
    ),
    visualDensity: VisualDensity.standard,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    listTileTheme: base.listTileTheme.copyWith(
      minTileHeight: 48,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
    ),
    chipTheme: base.chipTheme.copyWith(labelPadding: const EdgeInsets.symmetric(horizontal: 10)),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
    ),
  );
}
