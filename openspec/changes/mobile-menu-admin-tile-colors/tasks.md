# Tasks

## 1. Backend: item fill colour

- [x] 1.1 Add `backend/src/main/resources/db/migration/V22__item_fill_color.sql` with `ALTER TABLE menu_item ADD COLUMN fill_color SMALLINT NULL` and a comment pointing to design D3; extend `MenuSchemaTest` to assert the nullable column, and verify `MigrationTest`/`UpgradeMigrationTest` pass
- [x] 1.2 Add `Integer fillColor` to `MenuItem`, read and write it in `MenuRepository` (select, insert, update); verify with `./mvnw test -Dtest=ItemAdminTest`
- [x] 1.3 Add `fillColor` to `MenuAdminService.ItemInput` with validation `0 <= fillColor < 10` (`ApiException.validation("fillColor", …)`, palette-size constant commented "append only, matches itemFillColors"); add `ItemAdminTest` cases: create with colour, update to colour, update back to null (automatic), create without colour stores null, colour 10 and -1 rejected with field error and item unchanged
- [x] 1.4 Add `fillColor` to `ItemRequest`/`ItemView` in `MenuAdminController` (OpenAPI description: index into the tile palette, null = automatic) and to the waiter item record in `WaiterMenuController`; add a `WaiterMenuTest` case asserting the waiter menu returns `fillColor`, and verify `./mvnw test` passes

## 2. App: data model and waiter tiles

- [x] 2.1 Add `fillColor` to `AdminItem` (`fromJson`), `ItemInput` (`toJson`, always sent, null allowed) and `MenuItemData`; extend `test/support/fake_backend.dart` to store and return `fillColor` on create/update and in the waiter menu, and reject values outside 0–9 with a field error
- [x] 2.2 Pass `fillColor: item.fillColor` in `_offerDeactivation` so deactivating keeps the colour (design D4); add a `menu_admin_test.dart` case that deactivating an item with a colour keeps it
- [x] 2.3 In `MenuBrowser`, use `itemFillColors[item.fillColor]` when set and in range, else the position-based colour; add an "append only" comment to `itemFillColors`; add `menu_view_test.dart` cases: chosen colour used on the compact tile, two neighbours with the same chosen colour both show it, automatic items unchanged, out-of-range value falls back to automatic, colour kept with a category filter

## 3. App: colour choice in the item dialog

- [x] 3.1 Add the colour picker (design D5) in `ItemDialog` in the column next to the image preview, below the image buttons: "Automatic" plus the ten palette circles, keys `item-color-auto` / `item-color-<i>`, selected state with check mark; the preview placeholder shows the chosen fill when no image is set; save sends `fillColor`
- [x] 3.2 Add `menu_admin_test.dart` cases: choose colour 3 and save → backend item has `fillColor` 3; open an item with colour 3 → circle 3 is selected; choose "Automatic" and save → `fillColor` null; new item without choice → null

## 4. App: menu admin on smartphones

- [x] 4.1 Refactor `MenuAdminScreen.build` into `_categoryList()` and `_itemList()` and wrap in a `LayoutBuilder`: at ≥ 720 px keep the current side-by-side `Row`; below, show the category list full width or, after tapping a category, the item list with a back header (`Key('menu-admin-back')`, category name) and the add FAB; handle system back with `PopScope` (design D1); verify existing `menu_admin_test.dart` tests still pass at 1400×1000
- [x] 4.2 Make `ItemDialog` fit phones: `ConstrainedBox(maxWidth: 420)` instead of fixed width and smaller `insetPadding` below 720 px (design D2)
- [x] 4.3 Add `menu_admin_test.dart` cases at 390×844 (helper parameter for the view size in `pumpAdmin`): tap category → items shown and tappable to open the dialog; back → categories shown; add an item on the phone → stored in that category; item dialog at 360×740 opens with no overflow exception and `item-save`, `image-choose` and `item-color-0` reachable by scrolling; at 1024 px categories and items are visible side by side

## 6. App: effective colour in the menu admin

- [x] 6.1 Extract `fillIndexes(categories)` in `menu_browser.dart` (design D7) and use it in `MenuBrowser`; existing `menu_view_test.dart` cases still pass
- [x] 6.2 In `MenuAdminScreen`, compute the indexes from the categories in display order with their active items in display order; `_Thumbnail` shows the effective fill (key `thumb-fill-<id>`) when there is no image, neutral for inactive items without a chosen colour; pass the automatic index to `ItemDialog` (null for new or inactive items), which shows it in the preview and as the fill of the "Automatic" circle
- [x] 6.3 Add `menu_admin_test.dart` cases: the thumbnail of an automatic item has the same colour as its waiter tile (`itemFillColors[position]`), also with two categories whose display order differs from their ids and an inactive item before it; a chosen colour shows on the thumbnail; an inactive item without colour stays neutral; the dialog preview of an automatic item shows its automatic colour; then rerun `flutter analyze` and `flutter test`

## 5. Integration check

- [x] 5.1 Run `flutter analyze` and `flutter test` in `app/` and `./mvnw test` in `backend/`; all pass
- [ ] 5.2 Manually check in the browser with a phone-sized window (e.g. 390×844): open a category, edit an item, choose a colour, save, and confirm the order screen shows the compact tile in that colour and the menu admin shows the same colours as the order screen, also for automatic items

## Workflow follow-up

- Archive the change with `/opsx:archive` after review.
