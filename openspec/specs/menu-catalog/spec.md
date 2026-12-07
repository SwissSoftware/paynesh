# menu-catalog Specification

## Purpose

Defines the menu items (food, drinks, and services) that staff can order. It covers category, price, VAT rate, optional duration, availability, display order, and an optional image that makes items easy to recognize in the order screen.

## Requirements

### Requirement: Admin manages items
Admins SHALL create and edit menu items. Each item has a name (required, at most 80 characters), a category, a price in CHF with exactly two decimals and a value of at least 0.00, a VAT rate, an optional short description, an optional duration in minutes, a display order, and an active flag. Items have no type: food, drinks, and services are all plain items, told apart only by their category, name, and image. They MAY be mixed in one menu, independent of the enabled features.

#### Scenario: Create a drink item
- **WHEN** an admin creates an item "Espresso" in category "Hot drinks" with price 4.50
- **THEN** the item is stored and appears in the waiter app under "Hot drinks"

#### Scenario: Invalid price rejected
- **WHEN** an admin saves an item with a negative price or more than two decimals
- **THEN** the system rejects it with a validation error

#### Scenario: No type asked
- **WHEN** an admin opens the dialog to create an item
- **THEN** the dialog asks for no type, and the item is saved with name, category, and price alone

#### Scenario: Create a service
- **WHEN** an admin creates the item "Facial" in category "Face" with price 120.00 and a duration of 60 minutes
- **THEN** the item is stored and appears in the order screen under "Face"

#### Scenario: Hair salon with drinks
- **WHEN** an admin creates the item "Haircut" in category "Hair" and the item "Espresso" in category "Drinks"
- **THEN** both are stored, and both appear in the order screen

### Requirement: Categories
Admins SHALL create, rename, reorder, and delete categories. A category SHALL NOT be deleted while it still contains items.

#### Scenario: Delete non-empty category
- **WHEN** an admin deletes a category that still contains items
- **THEN** the system rejects the deletion and names the remaining items

### Requirement: Delete unused items, deactivate ordered ones
Admins SHALL be able to delete an item of any type that has never been ordered. An item that appears in any order line, including cancelled lines and lines of voided orders, SHALL NOT be deleted; admins SHALL deactivate it instead, so past orders stay intact. Deactivated items SHALL NOT be offered in the waiter app, but SHALL remain visible in existing orders and exports. Admins SHALL be able to reactivate them.

#### Scenario: Item sold out for the day
- **WHEN** an admin deactivates "Tiramisu"
- **THEN** waiters can no longer add it to orders, and existing orders that contain it are unchanged

#### Scenario: Delete an item that was never ordered
- **WHEN** an admin deletes the drink "Espreso", which was created by mistake and never ordered
- **THEN** the item and its image are removed, and it no longer appears in the admin list or the waiter app

#### Scenario: Delete a service that was never ordered
- **WHEN** an admin deletes the service "Test service", which was never ordered
- **THEN** the service is removed, and it no longer appears in the admin list or the order screen

#### Scenario: Delete an ordered item rejected
- **WHEN** an admin deletes "Margherita", which appears in at least one order line
- **THEN** the system rejects the deletion, tells the admin that the item was already ordered and can be deactivated instead, and the item and all orders that contain it stay unchanged

#### Scenario: Item ordered only in a voided order
- **WHEN** an admin deletes an item whose only order line belongs to a voided order
- **THEN** the system rejects the deletion, because the voided order still references the item

#### Scenario: Category empty after deletion
- **WHEN** an admin deletes the only item of the category "Test", and that item was never ordered
- **THEN** the category "Test" is empty and can be deleted

### Requirement: Price snapshot
A change to an item's name or price SHALL NOT change existing order lines. Each order line SHALL keep the name and unit price that were valid when it was added.

#### Scenario: Price change after ordering
- **WHEN** an item's price changes from 4.50 to 5.00 after it was ordered
- **THEN** the existing order line still shows 4.50, and new lines use 5.00

### Requirement: Item images
Admins SHALL be able to upload, replace, and remove one image per item. Accepted formats are JPEG, PNG, and WebP up to 5 MB. The system SHALL store a resized version for display, and the waiter app SHALL show it as the item's tile.

#### Scenario: Upload image
- **WHEN** an admin uploads a 2 MB JPEG for "Margherita"
- **THEN** the image is stored, and the waiter app shows it on the "Margherita" tile

#### Scenario: Unsupported file rejected
- **WHEN** an admin uploads a PDF or a file larger than 5 MB
- **THEN** the system rejects it with a clear error, and the existing image stays unchanged

#### Scenario: Item without image
- **WHEN** an item has no image
- **THEN** the waiter app shows a compact tile with the item's name and price, filled with a colour, as described in "Compact coloured tiles without image"

### Requirement: Waiter menu view
The waiter app SHALL show active items grouped by category, ordered by display order, with image, name, and price. Tiles SHALL NOT show a type badge; the image identifies the item. Each tile's border SHALL have the colour of its category, picked automatically from a fixed palette by the category's position in the menu, so the same category has the same colour with or without a filter. Users SHALL be able to filter by category.

#### Scenario: Browse by category
- **WHEN** a waiter selects the category "Pizzas"
- **THEN** only the active items in "Pizzas" are shown as tiles with name and price, with image where one was uploaded

#### Scenario: No type badge
- **WHEN** a waiter views the tiles "Cola" and "Margherita"
- **THEN** both tiles show name and price, and no food or drink badge

#### Scenario: Border colour per category
- **WHEN** a waiter views "All", and "Cola" and "Fanta" are in "Soft drinks" and "Margherita" is in "Pizza"
- **THEN** "Cola" and "Fanta" have the same border colour, "Margherita" has a different one, and filtering by "Pizza" keeps the colour of "Margherita"

### Requirement: Item duration
Any item MAY have a duration. The duration SHALL be a whole number of minutes from 5 to 600. It SHALL be shown on the item's tile and SHALL NOT affect prices or invoices. An item without a duration SHALL show no duration.

#### Scenario: Invalid duration rejected
- **WHEN** an admin saves an item with a duration of 0 or 900 minutes
- **THEN** the system rejects it with a validation error

#### Scenario: Duration on the tile
- **WHEN** staff open the order screen and "Facial" has a duration of 60 minutes
- **THEN** the tile shows "Facial", "120.00", and "60 min"

#### Scenario: Duration on any item
- **WHEN** an admin gives the item "Brunch buffet" in category "Food" a duration of 90 minutes
- **THEN** the duration is saved and the tile shows "90 min"

### Requirement: VAT rate per item
Each item SHALL have a VAT rate of 8.1 %, 2.6 %, 3.8 %, or 0 %. New items SHALL get 8.1 % unless the admin chooses another rate. The VAT rate SHALL be shown and editable only while VAT is turned on. Each order line SHALL keep the VAT rate that was valid when the line was added.

#### Scenario: Default rate
- **WHEN** an admin with VAT turned on creates a service without choosing a rate
- **THEN** the service gets the VAT rate 8.1 %

#### Scenario: Rate change after selling
- **WHEN** a service's VAT rate changes from 8.1 % to 0 % after it was sold
- **THEN** the existing order line and its invoice keep 8.1 %, and new lines use 0 %

#### Scenario: Invalid rate rejected
- **WHEN** an admin saves an item with the VAT rate 7.7 %
- **THEN** the system rejects it with a validation error

### Requirement: Compact coloured tiles without image
In the waiter menu view, an item without an image SHALL get a compact tile, clearly lower than an image tile, filled with a colour from a fixed palette. An item with a chosen fill colour SHALL use it; otherwise the colour SHALL be picked by position so that items next to each other differ. An item SHALL keep its fill colour with or without a filter. The category border colour SHALL stay. Name and price SHALL stay readable on every fill colour.

#### Scenario: Compact tiles without image
- **WHEN** "Cola", "Fanta", and "Sprite" in "Soft drinks" have no image and "Margherita" has one
- **THEN** the three soft drinks are shown as compact tiles, lower than the "Margherita" tile, so more of them fit on the screen

#### Scenario: Neighbours differ in colour
- **WHEN** "Cola" and "Fanta" are next to each other in "Soft drinks", have no image, and use "Automatic"
- **THEN** their tiles are filled with different colours, and both keep the "Soft drinks" border colour

#### Scenario: Chosen colour wins
- **WHEN** an admin chose the same yellow for "Lager" and "Pils", which are next to each other
- **THEN** both compact tiles are yellow, and both keep their category border colour

#### Scenario: Fill colour stays with a filter
- **WHEN** the waiter switches from "All" to the filter "Soft drinks"
- **THEN** "Fanta" keeps the same fill colour as in "All"

#### Scenario: Readable text on coloured tiles
- **WHEN** a compact tile is filled with any colour of the palette
- **THEN** its name and price are readable with sufficient contrast

#### Scenario: Image cannot be loaded
- **WHEN** an item has an image but it cannot be loaded
- **THEN** the tile keeps the size of an image tile and shows a neutral placeholder in the image area

### Requirement: Menu admin on smartphones
Admins SHALL be able to manage categories and items on screens narrower than 720 px. There, categories and items SHALL be shown one after the other instead of side by side: the category list uses the full width, and choosing a category SHALL show its items with a way back to the categories. Adding, editing, reordering, deleting, and uploading images SHALL work as on wide screens.

#### Scenario: Open items on a phone
- **WHEN** an admin opens the menu admin on a phone 390 px wide and taps the category "Pizzas"
- **THEN** the items of "Pizzas" fill the screen and each item can be tapped to edit it

#### Scenario: Back to the categories
- **WHEN** the admin views the items of "Pizzas" on a phone and taps back
- **THEN** the category list is shown again

#### Scenario: Add an item on a phone
- **WHEN** an admin views the items of "Pizzas" on a phone and adds the item "Diavola" with price 19.50
- **THEN** the item is stored in "Pizzas" and appears in the list

#### Scenario: Item dialog fits the phone
- **WHEN** an admin opens the item dialog on a phone 360 px wide
- **THEN** all fields, the image upload, and the colour choice are reachable without content cut off

#### Scenario: Wide screens unchanged
- **WHEN** an admin opens the menu admin on a screen 1024 px wide
- **THEN** categories and items are shown side by side as before

### Requirement: Item fill colour
Admins SHALL be able to choose a fill colour for each item from the fixed palette of compact tiles, or "Automatic". "Automatic" is the default and keeps the colour picked by position. The choice SHALL be offered in the item dialog next to the image upload and SHALL be saved with the item. A colour outside the palette SHALL be rejected. For an item without image, the menu admin SHALL show its effective fill colour (chosen, or automatic by position) in the item list and in the item dialog, the same colour as in the waiter view. An inactive item without a chosen colour SHALL be shown neutral.

#### Scenario: Choose a colour
- **WHEN** an admin opens "Cola", chooses the yellow palette colour next to the image upload, and saves
- **THEN** "Cola" is stored with that colour, and the waiter app shows its compact tile in yellow

#### Scenario: Back to automatic
- **WHEN** an admin sets the colour of "Cola" back to "Automatic" and saves
- **THEN** "Cola" again gets the colour picked by its position

#### Scenario: New item without choice
- **WHEN** an admin creates "Fanta" without choosing a colour
- **THEN** "Fanta" is stored with "Automatic"

#### Scenario: Invalid colour rejected
- **WHEN** a client saves an item with a colour that is not in the palette
- **THEN** the system rejects it with a validation error, and the item stays unchanged

#### Scenario: Automatic colour visible in the menu admin
- **WHEN** "Cola" is active, has no image, and uses "Automatic"
- **THEN** the menu admin shows "Cola" in the item list and in its item dialog with the same fill colour as its tile in the waiter view

#### Scenario: Chosen colour visible in the menu admin
- **WHEN** an admin chose yellow for "Lager", which has no image
- **THEN** the menu admin shows "Lager" in yellow in the item list

#### Scenario: Inactive item without colour
- **WHEN** "Tiramisu" is inactive, has no image, and uses "Automatic"
- **THEN** the menu admin shows "Tiramisu" with the neutral placeholder

#### Scenario: Colour kept with an image
- **WHEN** "Margherita" has a chosen colour and an image, and the admin later removes the image
- **THEN** the compact tile of "Margherita" shows the chosen colour
