# Design

## Context

- `MenuAdminScreen` (`app/lib/admin/menu_admin_screen.dart`) is a `Row` with a fixed `SizedBox(width: 280)` category column and an `Expanded` item list. On a phone the item area is almost zero wide.
- The home shell and the order screen already switch layout at `MediaQuery.sizeOf(context).width >= 720`.
- `ItemDialog` is an `AlertDialog` with a `SizedBox(width: 420)`; the image preview is a `Row` of a 96 px preview and a button column.
- Compact tile fills come from `itemFillColors` (10 light tints, ≥ 4.5:1 with `itemTextColor`) in `app/lib/menu/menu_browser.dart`, picked by the item's position in the full menu (`fillOf`).
- `menu_item` has no colour column. Admin and waiter APIs return `ItemView` / waiter item records built from `MenuItem`.

## Goals / Non-Goals

**Goals:**
- One `MenuAdminScreen` that works from 360 px to desktop, without a second screen to maintain.
- The colour choice is stored on the server so every device shows the same colour.

**Non-Goals:**
- Changing the palette, the category border colours, or the waiter view layout.

## Decisions

### D1 – Narrow layout inside `MenuAdminScreen`, switched by `LayoutBuilder` at 720 px
Below 720 px the screen shows either the category list (full width) or the item list of `_selectedId`, with a header row "← <category name>" to go back. A new state flag `_showItems` decides which; it is set when a category is tapped and cleared by the back button and by Android back (`PopScope`). Wide screens keep the current `Row`. Category and item list widgets are extracted into private methods so both layouts reuse them.
*Alternative:* push a separate route for the items. Rejected: state (`_items`, reload after edits) lives in `MenuAdminScreen`, and the screen sits inside the home shell's `Scaffold`; an inner switch keeps the app bar and navigation as they are.
*Using `LayoutBuilder` instead of `MediaQuery`* measures the space actually available to the screen (inside the shell, next to a `NavigationRail`), and is easy to test with a sized view.

### D2 – Item dialog on phones
Replace the fixed `SizedBox(width: 420)` by `ConstrainedBox(maxWidth: 420)` and reduce `insetPadding` on narrow screens so fields use the width. In the preview row, the button column already sits in `Expanded`; the colour choice is placed in that column under the image buttons, so it is "next to the image upload" on all sizes.

### D3 – Store a palette key, not a free colour
New column `menu_item.fill_color SMALLINT NULL` (migration `V22__item_fill_color.sql`), API field `fillColor: int?` = index into `itemFillColors` (0–9), `null` = automatic. The backend validates `0 <= fillColor < 10` (`ApiException.validation("fillColor", …)`); the palette size is a constant in `MenuAdminService` with a comment pointing to `itemFillColors`.
*Alternative:* hex string (`"FFE0B2"`). More flexible but the backend would have to know the palette to keep contrast guaranteed anyway, and a free colour breaks the "readable on every fill" requirement. Index keeps the API small.
*Consequence:* the palette order becomes part of the data; it must only be appended to, never reordered (comment on `itemFillColors`).

### D4 – Update semantics
`ItemRequest.fillColor` is sent on every create/update by the app (the dialog always knows the current value). A missing field means `null` = automatic, like `description`. The deactivate-instead path in `_offerDeactivation` builds an `ItemInput` from the item and must pass `fillColor` along so it is not reset.

### D5 – Colour picker widget
A `Wrap` of 28 px circles: first an "Automatic" circle (outlined, `Icons.auto_awesome` or `format_color_reset`), then the ten palette colours, selected one with a check mark and thicker border. Keys `item-color-auto` and `item-color-<index>` for tests. Tooltip/semantics label "Automatic" / "Colour <n>". The 96 px preview placeholder shows the effective fill when no image is set, so the admin sees the result immediately; for "Automatic" it shows the automatic colour passed in by the screen (D7). New items and inactive items show the neutral placeholder for "Automatic", since they have no position in the waiter view yet.

### D6 – Waiter view
`MenuItemData` gets `fillColor`; `fillOf` in `MenuBrowser` uses `itemFillColors[item.fillColor]` when set and in range, else the position-based colour. Out-of-range values (newer server, older app) fall back to automatic.

### D7 – Effective colour in the admin
A shared function `fillIndexes(categories)` in `menu_browser.dart` returns, for each item id, its palette index: the chosen `fillColor` when set and in range, else the position among all items in category display order modulo the palette size. `MenuBrowser` and `MenuAdminScreen` both use it, so the admin and the waiter view cannot drift apart. The admin API returns items ordered by `category_id` and includes inactive ones, so `MenuAdminScreen` feeds the function its categories in display order with only their active items in display order. `_Thumbnail` shows the effective fill (no icon change needed) when there is no image; inactive items without a chosen colour stay neutral. `ItemDialog` receives the item's automatic index (`null` for new or inactive items) and uses it in the preview and as the fill of the "Automatic" circle.
*Alternative:* return the effective colour from the backend. Rejected: the palette and the position rule live in the app (D3), and the backend would have to duplicate them.

## Risks / Trade-offs

- [Palette reordered later shifts stored colours] → Comment on `itemFillColors` and the backend constant; append only.
- [Chosen colours remove the "neighbours differ" guarantee] → Intended: the admin decided. Automatic items are unchanged.
- [An item's automatic colour changes when other items are added, moved, or deactivated] → Inherent to "by position"; the admin list reloads after every change, so it always shows the current colour.
- [Reorder by drag on a phone is fiddly] → Drag handles stay as on wide screens; long lists still scroll. Acceptable for now.

## Migration Plan

Flyway adds the nullable column; existing items get `NULL` = automatic, so nothing changes visually. Older apps ignore `fillColor` in responses and do not send it; for them an update would reset the colour to automatic — acceptable since all clients ship together with the web build. Rollback: the column can stay; older backends ignore it.
