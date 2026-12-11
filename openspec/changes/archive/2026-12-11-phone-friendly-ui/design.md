# Design

## Context

- The app has one theme for all widths: `ThemeData(colorSchemeSeed: Colors.lightBlueAccent, useMaterial3: true)` in `app/lib/main.dart`. Material 3 defaults put `bodySmall` and `labelSmall` at 11–12 px, and on desktop platforms (including the web app in a narrow desktop browser window) `VisualDensity.adaptivePlatformDensity` resolves to compact, shrinking buttons and chips.
- 720 px is already the phone breakpoint throughout the app (`home_shell.dart`, `order_screen.dart`, `menuAdminWideBreakpoint`), driving bottom navigation, the collapsible order and the menu-admin master/detail layout.
- Small sizes are spread over screens: `bodySmall` prices on `MenuTile`, `labelSmall` table names in `TablePickerChips`, `dense: true` on the table line, ticket rows and report/invoice tiles, `VisualDensity.compact` on `_DraftLineTile`, and a hard-coded `fontSize: 12` for printer address warnings.
- On a phone, `_DraftLineTile` puts four icon buttons plus the quantity in the trailing area, which only leaves room for the item name thanks to the compact density.
- The send button is already full-width and 48 px high on phones; its label uses the default `labelLarge` (14 px).
- Tests set sizes via `tester.view.physicalSize`; `menu_view_test.dart` asserts tile heights against `compactTileHeight`.

## Goals / Non-Goals

**Goals:**
- Make the phone rules in `specs/phone-usability/spec.md` hold mostly through one central phone theme, so new screens inherit them.
- Fix the few places that override the theme locally (dense tiles, compact density, hard-coded font sizes, fixed tile height).
- Back the rules with automated widget tests at 360 and 390 px.

**Non-Goals:**
- No new colour scheme, branding, fonts, or dark mode.
- No changes to navigation structure, the collapsible order behaviour, or screen flows.
- No changes for widths ≥ 720 px; the print-bridge kiosk screen and station screens on tablets stay as they are.

## Decisions

### D1: A phone theme applied in `MaterialApp.builder`
Wrap the app's child in `MaterialApp.builder` with a `Theme` whose data is `phoneTheme(base)` when `MediaQuery.sizeOf(context).width < 720`, else `base`. Routes, dialogs and bottom sheets are built below the builder, so they inherit it, and resizing a browser window rebuilds the theme without touching widget state (the draft order lives in state below the theme).

`phoneTheme` lives in a new `app/lib/ui/phone_theme.dart` together with the shared `phoneBreakpoint = 720` constant, and sets:
- Text theme: `bodySmall` and `labelSmall` 14, `bodyMedium` 15, `bodyLarge` and `labelLarge` 16, `titleSmall` 16, `titleMedium` 18, `titleLarge` 22.
- `visualDensity: VisualDensity.standard` and `materialTapTargetSize: MaterialTapTargetSize.padded`, so icon buttons, chips and checkboxes get 48 px targets even in a desktop browser.
- `listTileTheme` with `minTileHeight: 48` and 16 px horizontal content padding; `chipTheme` with a slightly larger label padding.
- `filledButtonTheme` with `minimumSize: Size(48, 48)` and a 16 px label.
- `colorScheme.onSurfaceVariant` kept as Material's value (already passes contrast), but secondary text that currently uses ad-hoc grey styles switches to it.

*Alternatives:* scaling everything with a `TextScaler` multiplier on phones — rejected because it also enlarges already-large headlines and fights the user's system text scale. Per-widget size checks — rejected; it would have to be repeated on every screen and new screens would regress.

### D2: Local overrides become width-aware or are removed
- `dense: true` / `VisualDensity.compact` on list tiles: dropped where the tile is shown on phones (table line, ticket rows, invoice and report tiles). On wide screens the visual difference is a few pixels and acceptable; where a wide screen needs density for space, keep it behind `!isPhone(context)`.
- `fontSize: 12` in `printers_screen.dart` → `textTheme.bodySmall` with the error colour.
- A small helper `bool isPhone(BuildContext)` in `phone_theme.dart` replaces the ad-hoc `width >= 720` checks touched by this change (others may migrate later; behaviour is identical).

### D3: Order line on phones uses two rows
With 48 px targets, four icon buttons plus the quantity take ≈ 220 px, leaving too little for the name on a 360 px phone. On phones `_DraftLineTile` shows the item name (up to two lines) and note on the first row at full width, and the controls row (−, quantity, +, note, remove) below it, right-aligned, with 4 px gaps between buttons. Wide screens keep the single-row tile.

*Alternatives:* moving note and remove into an overflow menu — rejected because it turns one-tap actions into two taps during service. Swipe-to-delete — not discoverable and still needs a note button.

### D4: Menu tile height follows the text
`compactTileHeight` becomes a function of the current text theme and `TextScaler`: two lines of `titleSmall` plus one line of the price style plus vertical padding (≈ 92 px on phones at 100 %, 76 px unchanged on wide screens). The price uses `bodyMedium` instead of `bodySmall`. Tests read the value through the same function instead of the constant.

### D5: Testing with Flutter's accessibility guidelines
Add `app/test/phone_usability_test.dart` that pumps the order screen, table picker, order details and settings at 360 × 780 and 390 × 844 and asserts:
- `meetsGuideline(androidTapTargetGuideline)` (48 × 48) and `meetsGuideline(labeledTapTargetGuideline)`;
- a helper that walks all `RenderParagraph`s and checks every rendered font size ≥ 14;
- no overflow errors (`tester.takeException()` is null) with long item names and quantity 12;
- at 1280 × 900 the existing tests keep passing unchanged (regression guard for wide screens).

## Risks / Trade-offs

- [Larger text means less fits on screen — fewer menu rows and order lines visible on phones] → The order is already collapsible; menu tiles grow by ~16 px only; the trade-off is the purpose of the change.
- [Existing widget tests that assert exact heights or find widgets by position may fail at phone sizes] → Update them to use the shared height function and keys rather than fixed numbers.
- [Theme switch at the breakpoint re-lays out open dialogs when a desktop window is resized] → Harmless; state is kept because only `Theme` changes above the navigator.
- [Some third-party or rarely used screens (bridge, admin printers) may still contain small text] → The font-size test walks those screens too; anything missed is caught by the test helper when screens are added to it.

## Migration Plan

Client-only change, shipped with the next app build (web, Android, iOS). No data migration; rollback is reverting the app build.
