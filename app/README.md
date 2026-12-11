# paynesh_pos

The PayNesh POS Flutter app (Android, iOS, web).

## Logo and app icons

The PayNesh POS logo is kept as SVG in `assets/branding/`: `paynesh_mark.svg` is the mark shown in the app
(through `lib/branding/paynesh_logo.dart`), and `paynesh_icon_fullbleed.svg` and `paynesh_icon_foreground.svg` are
the icon versions with the mark inside the safe zone. After changing one of them, regenerate the Android launcher
and adaptive icons, the iOS app icons, the web favicon and the web install icons with `tool/generate_icons.sh`
(run from `app/`; needs `rsvg-convert`, e.g. `brew install librsvg`) and commit the generated PNGs.
