# app-branding Specification

## Purpose

Gives PayNesh POS a recognisable product identity: one logo shown on the app's entry screens and inside the app, and matching app icons on Android, iOS and the web.

## Requirements

### Requirement: Logo on the login screen
The login screen SHALL show the full PayNesh POS logo (mark and wordmark) above the login form in place of the text title. The business name, notices, form fields and buttons SHALL keep their current behaviour.

#### Scenario: Login screen of a chosen business
- **WHEN** the login screen of `baeren` ("Restaurant Bären") is shown
- **THEN** the PayNesh POS logo appears at the top, followed by "Restaurant Bären" and the username and PIN fields

#### Scenario: Login screen on a phone
- **WHEN** the login screen is shown on a 360 px wide phone with the keyboard open
- **THEN** the logo and the login button are reachable without the logo overlapping the form, and the screen scrolls instead of overflowing

### Requirement: Logo on the business-code screen
The business-code screen SHALL show the same full logo above the code prompt in place of the text title.

#### Scenario: First start of the store app
- **WHEN** a waiter opens the newly installed store app
- **THEN** the screen asking for the business code shows the PayNesh POS logo above the prompt

### Requirement: Logo inside the app
While the app restores a session it SHALL show the logo mark with a progress indicator, and the home screen SHALL show the compact logo in its top bar next to the section title, for every role including stations.

#### Scenario: App start with a kept session
- **WHEN** the app starts and restores the session
- **THEN** the logo mark is visible until the home screen or login screen appears

#### Scenario: Home screen
- **WHEN** a waiter is logged in and on "Orders"
- **THEN** the top bar shows the compact PayNesh POS logo and the title "Orders", and the user name and logout button remain visible on a 360 px wide phone

### Requirement: Logo legibility and accessibility
The logo SHALL stay sharp at every display size and pixel density, SHALL have sufficient contrast on light and dark backgrounds, and SHALL be announced by screen readers as "PayNesh POS" exactly once.

#### Scenario: Screen reader on the login screen
- **WHEN** a screen reader reads the login screen
- **THEN** it announces "PayNesh POS" for the logo and does not read its parts separately

#### Scenario: Dark background
- **WHEN** the logo is shown on a dark background
- **THEN** the wordmark uses its light variant and remains readable

### Requirement: App icons
The Android and iOS launcher icons, the web favicon and the web app's install icons (including maskable icons) SHALL show the PayNesh POS logo mark instead of the default Flutter icon, and the installed web app SHALL use the logo's brand colour as theme colour.

#### Scenario: Android home screen
- **WHEN** the app is installed on an Android phone with round icon masks
- **THEN** the launcher shows the PayNesh POS mark fully inside the mask, without cut-off parts

#### Scenario: Browser tab
- **WHEN** a user opens the web app in a browser
- **THEN** the tab shows the PayNesh POS favicon and the title "PayNesh POS"

### Requirement: Product logo separate from business logo
The product logo SHALL NOT replace or alter the business logo that admins upload for receipts and tickets, and SHALL NOT be printed on receipts or tickets.

#### Scenario: Business with its own logo
- **WHEN** a business has uploaded its own logo and logo printing on receipts is on
- **THEN** receipts print the business logo only, and the app screens still show the PayNesh POS logo
