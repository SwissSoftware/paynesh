# phone-usability Specification

## Purpose

Guarantees that the app stays readable and easy to operate with one hand on phone-width screens: minimum text sizes, minimum touch-target sizes and spacing between adjacent controls, while wider screens keep their denser layout.

## Requirements

### Requirement: Phone layout applies below 720 pixels
The app SHALL use its phone sizing on screens narrower than 720 logical pixels and its regular sizing on wider screens. Resizing a window across the breakpoint SHALL switch the sizing without restarting the app or losing the order being built.

#### Scenario: Phone width uses phone sizing
- **WHEN** the app runs on a screen 390 pixels wide
- **THEN** text and controls use the phone sizes defined in this capability

#### Scenario: Tablet keeps regular sizing
- **WHEN** the app runs on a screen 1280 pixels wide
- **THEN** text and controls keep the sizes they had before this change

#### Scenario: Window resized during an order
- **WHEN** a waiter has 3 items in the draft order and the browser window is narrowed from 1000 to 400 pixels
- **THEN** the phone sizing is applied and the draft still holds the 3 items

### Requirement: Minimum text size on phones
On phones, no text that carries information (labels, prices, hints, statuses, errors, table names) SHALL be smaller than 14 logical pixels at the system's default text scale. The app SHALL honour the system text-scale setting.

#### Scenario: Item price readable
- **WHEN** a waiter on a 360-pixel phone views the "Cola" tile without image
- **THEN** its price "CHF 4.50" is shown at 14 pixels or larger

#### Scenario: Hint and error text readable
- **WHEN** an admin on a phone sees a printer address warning or a settings hint
- **THEN** the text is shown at 14 pixels or larger

#### Scenario: System text scale enlarges text
- **WHEN** the phone's text size is set to 130 %
- **THEN** the app's text is enlarged accordingly and the order screen remains usable without overlapping text

### Requirement: Key order information emphasised on phones
On phones, the item name on a menu tile, the order total and the table number SHALL be shown at least 16 logical pixels high, so the waiter can read them at arm's length.

#### Scenario: Total and table readable
- **WHEN** a waiter on a phone has an order for table "12" with a total of CHF 38.00
- **THEN** "Table 12" and "CHF 38.00" are each shown at 16 pixels or larger

#### Scenario: Long item name fits the tile
- **WHEN** a menu tile without image shows "Spaghetti Carbonara grande" on a 360-pixel phone
- **THEN** the name is shown on up to two lines at 16 pixels or larger, the price stays visible, and nothing overflows the tile

### Requirement: Minimum touch target on phones
On phones, every tappable control SHALL have a touch area of at least 48 × 48 logical pixels, including icon buttons, chips, tabs, list rows, menu tiles and the send button.

#### Scenario: Quantity buttons on an order line
- **WHEN** a waiter on a 360-pixel phone expands the order lines
- **THEN** the "One less", "One more", note and remove buttons of each line each have a touch area of at least 48 × 48 pixels

#### Scenario: Table chips
- **WHEN** a waiter opens the table picker on a phone
- **THEN** every table chip and group tab is at least 48 pixels high

#### Scenario: Reprint a ticket
- **WHEN** a waiter views an order's tickets on a phone
- **THEN** each ticket row and its "Reprint" button are at least 48 pixels high

### Requirement: Spacing between adjacent controls on phones
On phones, the touch areas of adjacent tappable controls SHALL NOT overlap, and a tap SHALL trigger only the control under the finger.

#### Scenario: Tap between plus and note
- **WHEN** a waiter taps the "One more" button of an order line on a phone
- **THEN** the quantity increases by one and the note dialog does not open

### Requirement: Prominent send button on phones
On phones, the button that sends the order SHALL span the width of the order bar and be at least 48 logical pixels high, with its label at 16 logical pixels or larger.

#### Scenario: Send button size
- **WHEN** a waiter on a 390-pixel phone has a draft order with items
- **THEN** the send button spans the order bar and is at least 48 pixels high

#### Scenario: Collapsed order still sends
- **WHEN** the order lines are collapsed and the waiter taps the send button
- **THEN** the order is sent as before this change

### Requirement: No horizontal overflow on phones
On phones as narrow as 360 logical pixels, the order screen, menu, table picker, order history, order details and settings SHALL fit the screen width without horizontal clipping or overflow; long text SHALL wrap or be shortened with an ellipsis.

#### Scenario: Narrow phone order screen
- **WHEN** a waiter uses the order screen on a phone 360 pixels wide with an order line named "Spaghetti Carbonara grande" and quantity 12
- **THEN** the name, quantity and all line buttons are visible and nothing overflows horizontally
