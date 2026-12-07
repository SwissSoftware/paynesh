# print-bridge Specification

## Purpose

Lets a device with the paynesh app print the server's jobs on receipt printers plugged into it by USB, so USB printers work like network printers while orders come from every device.

## Requirements

### Requirement: Pair a USB printer with a device
An admin SHALL be able to add a printer with the connection "USB on a device" only on the device it is plugged into, from the printer configuration: in the web app in a browser with WebUSB (Chrome or Edge), or in the Android app. The device SHALL list the USB printers connected to it; choosing one SHALL open the printer form. Saving SHALL pair the printer with this device; only a paired device SHALL print its jobs.

#### Scenario: Add the TD80 on the counter PC
- **WHEN** an admin opens the printer configuration in Chrome on the counter PC, chooses "USB printer on this device", and selects the connected "TD80"
- **THEN** the printer form opens with connection "USB on a device", and after saving the printer "Counter" is paired with this browser

#### Scenario: Browser without USB
- **WHEN** an admin opens the printer configuration in Safari or on iPhone
- **THEN** "USB printer on this device" is not offered, and a hint names Chrome, Edge, or the Android app

#### Scenario: Pair again on another device
- **WHEN** an admin chooses "Pair again" for "Counter" on a new tablet and selects the printer there
- **THEN** the new tablet prints the jobs of "Counter", and the old device no longer can

#### Scenario: Only admins pair
- **WHEN** a waiter opens the printer configuration
- **THEN** no USB printer can be added or paired

### Requirement: Print bridge screen
A paired device SHALL print only while its Print bridge screen is open. The screen SHALL show each paired printer with its status, the number of waiting jobs, and the last result, SHALL keep the display awake, and SHALL keep working when the server is briefly unreachable. It SHALL open without a staff login on a paired device.

#### Scenario: Bridge running
- **WHEN** the Print bridge screen is open on the counter PC and a waiter on a phone sends an order with a line routed to "Counter"
- **THEN** "Counter" prints the ticket within a few seconds

#### Scenario: Screen closed
- **WHEN** the browser tab with the Print bridge screen is closed and an order for "Counter" is sent
- **THEN** the ticket waits, and it prints by itself after the screen is opened again

#### Scenario: Reopen after restart
- **WHEN** the counter PC restarts and the paired browser opens the paynesh address
- **THEN** the Print bridge screen can be opened without entering a PIN

### Requirement: Bridge job delivery
The jobs of a USB printer SHALL be delivered through its print bridge with the same guarantees as for network printers: one at a time in creation order, the oldest pending job first, never sent twice automatically. A job SHALL be printed when the printer accepted all its data, SHALL wait when it was not sent, and SHALL become unclear when the result is unknown. A job taken by a bridge that reports no result within 60 seconds SHALL become unclear.

#### Scenario: Two orders in a row
- **WHEN** two orders with lines for "Counter" are sent one after the other
- **THEN** "Counter" prints the first ticket before the second

#### Scenario: Paper end
- **WHEN** "Counter" reports paper end and a ticket is due
- **THEN** the bridge sends nothing, the ticket waits with "paper end", and it prints by itself after the paper is changed

#### Scenario: USB cable pulled while printing
- **WHEN** the USB cable of "Counter" is pulled while a ticket is being sent
- **THEN** the ticket becomes unclear, the station and admins see it, and it is not sent again automatically

#### Scenario: Bridge closed while printing
- **WHEN** the Print bridge screen is closed after it took a ticket and before it reported the result
- **THEN** after 60 seconds the ticket becomes unclear with "print bridge stopped while printing"

#### Scenario: Reprint on a USB printer
- **WHEN** an admin reprints a ticket of "Counter"
- **THEN** the bridge prints it marked "REPRINT"

### Requirement: Bridge printer status
The status of a USB printer SHALL come from its bridge and SHALL be updated at least every 15 seconds while the bridge runs: ready, offline, paper end, cover open, or paper near end. When no bridge has reported for 15 seconds, the printer SHALL be offline with "print bridge not connected".

#### Scenario: Bridge not running
- **WHEN** the Print bridge screen for "Counter" has been closed for 20 seconds
- **THEN** admins and the station see "Counter" as offline with "print bridge not connected"

#### Scenario: Printer switched off
- **WHEN** the bridge runs and "Counter" is switched off
- **THEN** within 15 seconds "Counter" is offline, and its tickets wait

### Requirement: Test print on a USB printer
A test print on a USB printer SHALL be printed by its bridge, and the admin SHALL see within 30 seconds whether it succeeded, failed, or that the bridge is not connected.

#### Scenario: Test print from a phone
- **WHEN** an admin triggers a test print for "Counter" on a phone while the bridge runs on the counter PC
- **THEN** "Counter" prints the test ticket, and the phone shows that it succeeded

#### Scenario: Test print without bridge
- **WHEN** an admin triggers a test print for "Counter" while no bridge is connected
- **THEN** nothing is printed, and the admin sees that the print bridge is not connected

### Requirement: Bridge access
A print bridge SHALL be able to fetch and report only the jobs and status of the printers paired with it, and nothing else. Deleting a printer or pairing it again SHALL end the old device's access to it.

#### Scenario: Bridge cannot read orders
- **WHEN** a paired device's bridge credentials are used to request the order list
- **THEN** the system rejects the request

#### Scenario: Deleted printer
- **WHEN** an admin deletes "Counter" while its bridge runs
- **THEN** the bridge receives no more jobs for "Counter" and shows that the printer was removed
