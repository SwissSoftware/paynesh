# Tasks

## 1. Phone theme (design D1)

- [ ] 1.1 Create `app/lib/ui/phone_theme.dart` with `phoneBreakpoint = 720`, `isPhone(BuildContext)` and `phoneTheme(ThemeData base)` (text sizes, standard density, padded tap targets, list tile, chip and filled-button themes as in D1); verify with a unit test that `phoneTheme` gives `bodySmall`/`labelSmall` ≥ 14, `titleMedium` ≥ 16 and `MaterialTapTargetSize.padded`
- [ ] 1.2 Apply the theme in `MaterialApp.builder` in `app/lib/main.dart` based on `MediaQuery.sizeOf(context).width`; verify with a widget test that a 390 px view gets the phone text theme, a 1280 px view the base theme, and that narrowing the view from 1000 to 400 px keeps a draft order's items (spec "Window resized during an order")
- [ ] 1.3 Add the test helpers `pumpPhone(tester, width)` and `expectMinFontSize(tester, 14)` (walks all `RenderParagraph`s) in `app/test/support/`; verify they fail on the current tile price before 3.1 is done

## 2. Order screen (design D2, D3)

- [ ] 2.1 Make `_DraftLineTile` in `app/lib/orders/order_screen.dart` use the two-row layout on phones (name and note on top, −/qty/+/note/remove below with 4 px gaps) and remove `VisualDensity.compact`; verify in `orders_test.dart` at 360 px that each line button is ≥ 48 × 48, buttons do not overlap, tapping "One more" only increments, and a line "Spaghetti Carbonara grande" with qty 12 causes no overflow
- [ ] 2.2 Drop `dense: true` from the table line on phones and show "Table N" and the total in the summary bar at ≥ 16 px; verify in `orders_test.dart` that "Table 12" and the total render at ≥ 16 px and the table line is ≥ 48 px high
- [ ] 2.3 Enlarge the send button label to 16 px on phones (keep ≥ 48 px height and full width); verify the send-button size test and the existing "Send while collapsed" test pass
- [ ] 2.4 Update existing `orders_test.dart`/`salon_orders_test.dart` expectations broken by the new sizes; verify `cd app && flutter test test/orders_test.dart test/salon_orders_test.dart` passes

## 3. Menu tiles (design D4)

- [ ] 3.1 Replace the `compactTileHeight` constant in `app/lib/menu/menu_browser.dart` with a function of the text theme and `TextScaler`, and use `bodyMedium` for the tile price; verify in `menu_view_test.dart` that at 360 px a compact tile shows name ≥ 16 px over two lines and price ≥ 14 px without overflow, and at 1280 px the height is still 76
- [ ] 3.2 Update `menu_view_test.dart` assertions to use the height function; verify `flutter test test/menu_view_test.dart` passes

## 4. Table picker, order details and other screens (design D2)

- [ ] 4.1 Ensure table chips and group tabs in `app/lib/orders/table_picker_widgets.dart` are ≥ 48 px high on phones (table name via theme `labelSmall`, now 14 px); verify in `tables_test.dart` at 400 px with `meetsGuideline(androidTapTargetGuideline)`
- [ ] 4.2 Remove `dense: true` from ticket rows in `app/lib/orders/order_detail_screen.dart` on phones; verify the ticket row and "Reprint" button are ≥ 48 px high in `printing_test.dart` at 400 px
- [ ] 4.3 Replace `fontSize: 12` in `app/lib/admin/printers_screen.dart` with the theme's `bodySmall` in error colour, and remove `dense: true` on phones in `invoices/invoice_screen.dart` and `report/report_screen.dart`; verify `printers_api_test.dart`, `invoices_test.dart` and `report_test.dart` pass and the address warning renders at ≥ 14 px on a phone
- [ ] 4.4 Check `order_history_screen.dart` and `settings/settings_screen.dart` at 360 px for overflow and small text; verify with `expectMinFontSize` and `tester.takeException()` being null in `settings_test.dart` and an order history test

## 5. Integration checks

- [ ] 5.1 Add `app/test/phone_usability_test.dart` that pumps order screen, table picker, order details and settings at 360 × 780 and 390 × 844 with 100 % and 130 % text scale, asserting `androidTapTargetGuideline`, `labeledTapTargetGuideline`, min font size 14 and no exceptions; verify it passes
- [ ] 5.2 Run `cd app && flutter analyze && flutter test`; verify no warnings and all tests pass, including the unchanged 1280 × 900 tests
- [ ] 5.3 Run the web app (`flutter run -d chrome --web-port 5173`) in Chrome device mode at 360 px and 390 px and on one real Android phone; verify order taking, table picking, sending and reprinting are comfortable and screenshots show no clipped text
