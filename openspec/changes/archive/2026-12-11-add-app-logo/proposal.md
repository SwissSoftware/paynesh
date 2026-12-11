# Proposal

## Why

PayNesh POS has no visual identity: the login and business-code screens show the plain text "PayNesh POS" in `headlineMedium`, the home screen shows no product mark at all, and the Android/iOS launcher icons, web favicon and PWA icons are still Flutter's default placeholder. A product logo makes the app recognisable on a waiter's home screen and in the browser tab, and gives the login screen a finished, trustworthy look before staff enter their PIN.

## What Changes

- Create the PayNesh POS product logo: a square **mark** (rounded-square badge with a "P" whose stem is a receipt strip with a torn edge and whose bowl is a coin carrying an "N" for PayNesh and a small green "paid" check) and a **wordmark** ("PayNesh" in bold — "Pay" dark, "Nesh" brand blue — + "POS" in a lighter weight). The logo is kept as a vector master (SVG) in the repository.
- Two lock-ups: **full** (mark above or beside the wordmark) for the login screen, and **compact** (mark only, or mark + "PayNesh") for small spaces like the app bar.
- Login screen and business-code screen: the text title "PayNesh POS" is replaced by the full logo. Business name, notice, form and buttons stay as they are.
- In the app: the startup/restoring screen shows the mark instead of a bare spinner only, and the home screen's app bar shows the compact mark next to the section title.
- App icon: Android and iOS launcher icons, the web favicon and the PWA manifest icons (incl. maskable) are generated from the same mark; the web manifest's theme/background colours match the logo.
- The logo has a light and a dark variant (contrast on light and dark backgrounds) and an accessible label "PayNesh POS".
- The product logo is separate from the **business logo** that admins upload for receipts and tickets (change add-business-logo); that feature is not touched.

Assumptions (can be changed in review):
- The product name is spelled "PayNesh POS" everywhere it is shown to users (app title, launcher label, web title/manifest, iOS permission text, API title, docs); package and code identifiers (`paynesh_pos`, `ch.paynesh`) stay unchanged.
- Brand colours: brand blue `#1C6585` — the primary colour the app theme derives from its seed `Colors.lightBlueAccent`, so logo, buttons and icons share one blue (replaces the earlier manifest blue `#0175C2`) and an accent green for the "paid" coin; the app's Material colour scheme stays seeded as today (no re-theme of buttons and screens).

## Capabilities

### New Capabilities
- `app-branding`: The product identity the app shows — the PayNesh POS logo on the login, business-code, startup and home screens, and the app icons on Android, iOS and the web.

### Modified Capabilities
<!-- None: login and business-code behaviour (app-business-connection, staff-access) is unchanged; only the title presentation changes. -->

## Impact

- New assets: `app/assets/branding/` (SVG masters, PNG exports), declared in `app/pubspec.yaml`.
- New widget for the logo in `app/lib/` (e.g. `app/lib/branding/`), used by `auth/login_screen.dart`, `auth/business_code_screen.dart`, `home/home_shell.dart` and the restoring screen in `main.dart`.
- Platform icons: `app/android/app/src/main/res/mipmap-*/ic_launcher.png` (+ adaptive icon), `app/ios/Runner/Assets.xcassets/AppIcon.appiconset/*`, `app/web/favicon.png`, `app/web/icons/*`, `app/web/manifest.json`, `app/web/index.html`.
- Dev tooling: `flutter_launcher_icons` (dev dependency) or a script using `rsvg-convert` to export the PNG sizes.
- Overlaps with the in-progress change `phone-friendly-ui` in `main.dart` (theme) and `home_shell.dart`; the logo does not change text sizes or touch targets.
- No backend, API or data changes.
