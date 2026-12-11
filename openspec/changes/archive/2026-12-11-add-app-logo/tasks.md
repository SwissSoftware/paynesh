# Tasks

## 1. Logo design

- [x] 1.1 Create `app/assets/branding/paynesh_mark.svg` (badge, receipt-stem "p", coin bowl with "N" and green check badge per design D1) and verify it renders with `rsvg-convert -w 512` without errors
- [x] 1.2 Create `paynesh_icon_fullbleed.svg` (opaque square, glyph inside 66 % safe zone) and `paynesh_icon_foreground.svg` (glyph only, transparent) from the same geometry; verify by rendering both at 512 px and overlaying a circle mask
- [x] 1.3 Render a preview sheet (mark, full and compact lock-up, light/dark background, icon at 16/48/192 px) to the scratchpad and get the user's approval of the design before continuing

## 2. Logo widget

- [x] 2.1 Add `flutter_svg` to `app/pubspec.yaml` and declare `assets/branding/`; verify `flutter pub get` and `flutter analyze` pass
- [x] 2.2 Implement `app/lib/branding/paynesh_logo.dart` with `PayneshLogo.full` and `PayneshLogo.compact` (D3), brightness-aware wordmark colours, `Key('app-logo')` and one `Semantics` label "PayNesh POS"; verify with a new `app/test/branding_test.dart` that checks the label is announced once, the light/dark wordmark colours, and that compact shows only the mark below 400 px

## 3. Logo in the app

- [x] 3.1 Login screen: replace the title text with `PayneshLogo.full` and make the form scrollable (D4); verify in `app/test/login_test.dart` that the logo and business name are shown and that a 360×560 px surface with the form does not overflow
- [x] 3.2 Business-code screen: replace the title text with `PayneshLogo.full` and make it scrollable; verify in `app/test/business_connection_test.dart` that the logo appears above the code prompt
- [x] 3.3 Restoring screen in `main.dart`: show the mark above the progress indicator; verify with a widget test while `SessionStatus.restoring`
- [x] 3.4 `HomeShell` app bar and `_loading`: show `PayneshLogo.compact` before the section title (D4); verify in an existing home/orders test at 360 px and 1024 px widths that the logo, title, user name and logout are all visible without overflow, also for a station user

## 4. App icons and web metadata

- [x] 4.1 Write `app/tool/generate_icons.sh` (D5) and generate Android `mipmap-*/ic_launcher.png`, adaptive icon (`mipmap-anydpi-v26/ic_launcher.xml`, foreground PNGs, `#1C6585` background colour), iOS `AppIcon.appiconset` PNGs, `web/favicon.png` and `web/icons/*`; verify the iOS PNGs have no alpha (`sips -g hasAlpha`) and the PNG sizes match `Contents.json` and `manifest.json`
- [x] 4.2 Update `web/manifest.json` description, `web/index.html` `apple-mobile-web-app-title` and the `pubspec.yaml` description (D6); verify `flutter build web` succeeds and the built `index.html`/manifest contain "PayNesh POS"
- [x] 4.3 Document how to regenerate the icons (one paragraph in `app/README.md`) and verify the documented command runs as written

## 5. Integration check

- [x] 5.1 Run `flutter test` and `flutter analyze` in `app/`; then start the web app and an Android build and visually check the login screen, business-code screen, home app bar, browser tab favicon and launcher icon against the spec scenarios
