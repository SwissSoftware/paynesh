# Spec Delta

## ADDED Requirements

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

## MODIFIED Requirements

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
