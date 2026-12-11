# Proposal

## Why

Waiters mostly take orders on their phones, but the Flutter app still uses Material's default desktop-oriented sizing: item prices, table names, hints and ticket statuses are set in `bodySmall`/`labelSmall` (11–12 px), the order lines use `VisualDensity.compact` and `dense: true` list tiles, and the quantity buttons sit tightly next to each other. On a 360–400 px phone held in one hand during service, this text is hard to read and buttons are easy to miss or hit the wrong one.

## What Changes

- Phone typography: on screens narrower than 720 px (the app's existing phone breakpoint) the app uses a phone text theme in which no readable text is smaller than 14 px, and item names, prices, totals and table numbers are larger than today.
- Touch targets: on phones every tappable control (icon buttons, chips, list rows, menu tiles, the send button) is at least 48 × 48 px, and adjacent controls in a row (−, quantity, +, note, remove) keep a gap so they are not tapped by mistake.
- Order screen on phones: order lines are no longer compact; the quantity stepper, note and remove buttons get full-size targets, and the send button (already full-width and 48 px high) gets a larger label and stays at least 48 px high.
- Menu tiles on phones: compact (image-less) tiles get more height so the larger name and price fit in two lines; the price is no longer `bodySmall`.
- Table picker, order details and tickets: table chips, group tabs and the ticket "Reprint" action are sized as touch targets; the ticket list and table line drop `dense: true` on phones.
- Small visual polish where it supports readability: consistent 16 px side padding and stronger contrast for secondary text on phones. No colour scheme, branding or navigation-structure change.
- Wide screens (≥ 720 px, tablets/desktop/web on PC) keep today's sizes.

## Capabilities

### New Capabilities
- `phone-usability`: Minimum text sizes, touch-target sizes and spacing the app guarantees on phone-width screens, across all sections.

### Modified Capabilities
<!-- None: existing phone requirements (collapsible order, menu admin on smartphones, bottom navigation) keep their behaviour; this change only sets sizing rules they must follow. -->

## Impact

- `app/lib/main.dart`: theme built per screen width (phone text theme, tap-target and density settings).
- `app/lib/orders/order_screen.dart` (`_DraftLineTile`, table line, summary/send bar), `orders/table_picker_widgets.dart`, `orders/order_detail_screen.dart`, `orders/order_history_screen.dart`.
- `app/lib/menu/menu_browser.dart` (`MenuTile`, `compactTileHeight`, grid tile width).
- Secondary screens that hard-code small styles: `settings/settings_screen.dart`, `invoices/invoice_screen.dart`, `report/report_screen.dart`, `admin/printers_screen.dart` (`fontSize: 12`), `admin/menu_admin_screen.dart`.
- Widget tests in `app/test/` that measure heights/positions (e.g. menu and orders tests) may need updated expectations; new tests at 360 px and 390 px widths.
- No backend, API or data changes.
