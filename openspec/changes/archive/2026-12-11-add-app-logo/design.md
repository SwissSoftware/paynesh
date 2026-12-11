# Design

## Context

- The Flutter app (`app/`) targets Android, iOS and web only. `main.dart` builds one `MaterialApp` titled "PayNesh POS" with `ThemeData(colorSchemeSeed: Colors.lightBlueAccent, useMaterial3: true)`; there is no dark theme today.
- `LoginScreen` and `BusinessCodeScreen` render the title as `Text('PayNesh POS', headlineMedium)` inside `Center > ConstrainedBox(maxWidth 360) > Column`. Neither screen scrolls, so a taller header can overflow on a phone with the keyboard open.
- `HomeShell` sets `AppBar(title: Text(section label))` with the user name and logout as actions; `_loading` shows an empty AppBar. The restoring state in `main.dart` is a bare `CircularProgressIndicator`.
- Platform icons are the Flutter defaults; `web/manifest.json` uses `#0175C2`; `web/index.html` has `apple-mobile-web-app-title` = `paynesh_pos`.
- `pubspec.yaml` declares no assets. `rsvg-convert` is available on the dev machine; no ImageMagick/Inkscape.
- The in-progress change `phone-friendly-ui` edits the theme in `main.dart` and widgets in `home_shell.dart`.

## Goals / Non-Goals

**Goals:**
- One vector source for the mark, from which both the in-app logo and all platform icons come.
- A reusable logo widget with a full and a compact lock-up, a single semantics label, and readable on light and dark backgrounds.

**Non-Goals:**
- No re-theme of the app (seed colour, button styles, typography stay as they are).
- No dark mode for the app itself; the dark logo variant only ensures the logo is ready for dark surfaces.
- No native splash screen (`flutter_native_splash`); only the in-app restoring screen gets the mark.
- No change to the business logo or to printing.

## Decisions

### D1 — Logo concept and colours
Mark: a rounded-square badge (corner radius ≈ 22 % of the side) in brand blue `#1C6585` (the light `primary` of `ColorScheme.fromSeed(Colors.lightBlueAccent)`, i.e. the colour of the app's filled buttons). Inside, a white "P": the stem is a receipt strip ending in a zig-zag tear at the bottom, the bowl is a coin-shaped circle with a blue inner ring and a blue "N" inside it (P + N for PayNesh). A small accent-green (`#2BC48A`) badge with a white check sits on the coin's upper-right rim and stands for "paid". At 16 px the N and the check blur away and the mark reads as the blue P; that is accepted for the favicon. Wordmark: "PayNesh" in bold + " POS" in regular weight, letter-spacing slightly tightened. On light backgrounds "Pay" is `#0B2540`, "Nesh" brand blue `#1C6585` and "POS" the scheme's secondary `#4E616D`; on dark backgrounds "Pay" is white, "Nesh" the dark primary `#8FCEF3` and "POS" the dark secondary `#B5C9D7`. `PayneshLogo.brandSeed` is the seed `main.dart` uses for its theme, and a test checks that the logo colours equal the seeded scheme, so the two cannot drift.
*Why:* receipt + coin tie the brand to what the app does (ordering, paying, printing) and stay recognisable at 16 px. The blue is the theme's own primary colour, so the logo matches the app's buttons.
*Alternatives:* abstract monogram only (less meaningful), coloured wordmark-only logo (unreadable as an icon).

### D2 — Mark as SVG rendered with `flutter_svg`; wordmark as Flutter text
The mark lives as `app/assets/branding/paynesh_mark.svg` (pure geometry, no text, no fonts) and is drawn in the app with `flutter_svg`. The wordmark is a `Text.rich` in the app's font with fixed weights, so it needs no outlined-font SVG and follows the theme brightness for its colour.
*Why:* a single SVG feeds both the app and the icon export, so the two cannot drift. Text stays crisp and accessible without hand-outlining glyphs.
*Alternatives:* `CustomPainter` (no dependency, but a second source of the geometry next to the SVG used for icons); PNG at 1x/2x/3x (blurry when scaled, more files).

### D3 — `PayneshLogo` widget
`app/lib/branding/paynesh_logo.dart` exposes `PayneshLogo.full({double height})` (mark above wordmark, for login/business-code) and `PayneshLogo.compact({double height})` (mark + "PayNesh" in one row, for the app bar; mark only below a width threshold). The whole widget is wrapped in `Semantics(label: 'PayNesh POS', image: true)` with `ExcludeSemantics` for its children, and carries `Key('app-logo')` so tests can find it.

### D4 — Screen placement
- Login and business-code screens: replace the title `Text` with `PayneshLogo.full(height: ~96)`; wrap the `Column` in a `SingleChildScrollView` so the keyboard cannot cause an overflow. Existing keys and texts stay.
- `HomeShell`: `AppBar(title: Row[PayneshLogo.compact(height: 28), gap, Text(label)])`; on widths < 400 px only the mark is shown so user name and logout keep their space. `_loading` shows the compact logo as title.
- Restoring screen in `main.dart`: mark (64 px) above the progress indicator.

### D5 — Icon export by script, not `flutter_launcher_icons`
`app/tool/generate_icons.sh` uses `rsvg-convert` to render, from two extra SVGs:
- `paynesh_icon_fullbleed.svg` (square blue background, glyph inside the 66 % safe zone): iOS AppIcon set (no alpha), web maskable 192/512, Android legacy `ic_launcher.png` per density.
- `paynesh_icon_foreground.svg` (glyph only, transparent): Android adaptive icon foreground in `mipmap-anydpi-v26/ic_launcher.xml` with a `#1C6585` background colour resource.
- `paynesh_mark.svg`: `web/favicon.png` and `web/icons/Icon-192/512.png`; `web/icons/apple-touch-icon.png` (180 px, opaque) comes from the full-bleed SVG so iOS shows no black corners.
- The script adds a content hash (`?v=…`) to the favicon and apple-touch-icon links in `web/index.html`, so browsers that cached the old Flutter favicon load the new one.
Generated PNGs are committed so builds need no tooling.
*Why:* `rsvg-convert` is already installed; the script is short, keeps exact control of safe zones and avoids a dev dependency that needs a 1024 PNG input anyway.
*Alternative:* `flutter_launcher_icons` — fine too, but needs a PNG master and a config block; can be swapped in later without changing the spec.

### D6 — Web metadata
`manifest.json`: `#1C6585` for `theme_color`/`background_color`, set `description` to "PayNesh POS – Kasse und Bestellungen" (replacing "A new Flutter project."). `index.html`: `apple-mobile-web-app-title` → "PayNesh POS". `pubspec.yaml` description updated likewise.

## Risks / Trade-offs

- [New dependency `flutter_svg`] → widely used, supports web/Android/iOS; pin to the current major. If unwanted, D2 can fall back to a `CustomPainter` without spec changes.
- [Logo design taste is subjective] → first implementation step renders a preview sheet (mark, full, compact, light/dark, icon at 16/48/192 px) for the user to approve before screens and icons are changed.
- [Merge conflicts with `phone-friendly-ui` in `main.dart`/`home_shell.dart`] → the logo touches only the AppBar title and the restoring screen; rebase whichever lands second.
- [Tests that find the title text "PayNesh POS"] → none today (checked `app/test/`); new tests use `Key('app-logo')` and the semantics label.
- [iOS rejects icons with alpha] → the iOS set comes from the full-bleed SVG with an opaque background; the script checks with `sips -g hasAlpha` on macOS.
