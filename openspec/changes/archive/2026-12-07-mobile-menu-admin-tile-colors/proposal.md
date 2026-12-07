# Proposal

## Why

The menu admin screen puts the categories in a fixed 280 px column next to the items. On a smartphone this column takes almost the whole width, so admins see only the categories and cannot open, add, or edit items. Admins also cannot influence the fill colour of compact tiles: it is picked automatically by position, which works well as a default, but admins want to change it for single items afterwards (for example to make all "Beer" tiles yellow).

## What Changes

- On narrow screens (below 720 px, the same breakpoint the home shell uses), the menu admin screen shows categories and items one after the other instead of side by side: the category list fills the screen, tapping a category opens its items with a back button, add, edit, reorder, delete, and image upload work as on wide screens.
- The item dialog fits a phone screen without overflow.
- Each item gets an optional fill colour, chosen from the existing fill palette. Without a choice the item keeps today's automatic colour by position.
- The item dialog shows a colour picker next to the image upload, with the palette colours and "Automatic". Choosing "Automatic" removes the custom colour.
- The waiter menu view (and every other view built on the menu tiles) uses the chosen colour for compact tiles; category border colours stay automatic.
- The menu admin shows each item's effective tile colour when it has no image: the thumbnail in the item list and the preview in the item dialog use the chosen colour, or the automatic colour by position, so admins see which colour the waiter view uses. Inactive items without a chosen colour stay neutral, since they are not in the waiter view.
- The admin and waiter menu APIs return the colour; the admin API accepts it on create and update.

Out of scope: free colour choice outside the palette (contrast must stay guaranteed), choosing category border colours, colours for image tiles.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `menu-catalog`: "Admin manages items" gains the optional fill colour and use on smartphones; the admin shows the effective tile colour; "Compact coloured tiles without image" uses a chosen colour before the automatic one.

## Impact

- Backend: new nullable column `menu_item.fill_color` (Flyway migration V22), `MenuItem`, `MenuRepository`, `MenuAdminService` (validation), `MenuAdminController` and `WaiterMenuController` views; tests in `ItemAdminTest`, `WaiterMenuTest`, `MenuSchemaTest`.
- App: `admin/menu_admin_screen.dart` (narrow layout, colour picker in `ItemDialog`), `admin/menu_admin_api.dart` (`AdminItem`, `ItemInput`), `menu/menu_models.dart` and `menu/menu_browser.dart` (use the chosen fill); `test/support/fake_backend.dart`, `menu_admin_test.dart`, `menu_view_test.dart`.
- API: additive, optional field `fillColor`; older apps ignore it.
