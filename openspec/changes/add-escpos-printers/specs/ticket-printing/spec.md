# Spec Delta

## MODIFIED Requirements

### Requirement: Printers and category routing
Admins SHALL configure printers. Each printer has a name, a connection, a paper width, an active flag, a "tickets" switch with the menu categories whose lines it prints, and a "receipts" switch for invoice receipts. A category MAY be assigned to several printers, and several printers MAY have receipts on. The "tickets" switch SHALL be available with any features. The "receipts" switch SHALL be shown only while `invoices` is on. Admins SHALL be able to send a test print.

#### Scenario: Configure bar printer
- **WHEN** an admin adds the printer "Bar" at 192.168.1.50 with tickets on and the categories "Beer" and "Soft drinks"
- **THEN** future lines of "Beer" and "Soft drinks" are routed to "Bar"

#### Scenario: Test print
- **WHEN** an admin triggers a test print for "Kitchen"
- **THEN** the printer prints a test ticket, and the admin sees whether it succeeded or failed

#### Scenario: Missing routing
- **WHEN** the category "Pizza" is assigned only to inactive printers and an order with food lines of "Pizza" is sent
- **THEN** the order is still saved, the tickets for those printers are marked failed with "no active printer", and the waiter is warned

#### Scenario: Category on two printers
- **WHEN** an admin assigns the category "Pizza" to both "Kitchen" and "Pass"
- **THEN** the system accepts it, and both printers list "Pizza"

#### Scenario: Configure a salon receipt printer
- **WHEN** an admin of a salon with `invoices` on adds the printer "Counter" at 192.168.1.60 with receipts on and tickets off
- **THEN** the printer is saved, and future invoice receipts are printed on "Counter"

#### Scenario: Second active receipt printer accepted
- **WHEN** an admin activates a second printer with receipts on
- **THEN** the system accepts it, and both printers print future receipts

#### Scenario: Ticket printer in salon mode
- **WHEN** an admin of a salon with `tables` off adds a printer with tickets on and the category "Hair"
- **THEN** the printer is saved, and lines of "Hair" print tickets on it

#### Scenario: Deleted category
- **WHEN** an admin deletes the category "Specials", which was assigned to "Kitchen"
- **THEN** "Kitchen" no longer lists "Specials", and the printer is otherwise unchanged

### Requirement: Direct printing only in the restaurant network
Only an installation that runs in the restaurant's network SHALL send tickets, receipts and test prints to printer addresses, check printer status, and search networks for printers. A hosted installation SHALL do none of these: it SHALL keep tickets and receipts of network printers queued, and SHALL tell admins that printing needs a device in the restaurant. Printer configuration and routing SHALL work the same in both.

#### Scenario: Order on a hosted installation
- **WHEN** a waiter sends an order with food lines on a hosted installation and the kitchen printer is a network printer
- **THEN** the order is saved, its kitchen ticket stays queued, and the hosted server sends nothing to the printer's address

#### Scenario: Test print on a hosted installation
- **WHEN** an admin of a hosted installation triggers a test print on a network printer
- **THEN** nothing is sent to the printer, and the admin sees that printing needs a device in the restaurant

#### Scenario: Printer search on a hosted installation
- **WHEN** an admin of a hosted installation starts the printer search
- **THEN** no network is searched, and the admin sees that the search is only available on a device in the restaurant

#### Scenario: On-site installation unchanged
- **WHEN** a waiter sends an order on an installation in the restaurant's network
- **THEN** the server prints the tickets on the printers as before

### Requirement: Find printers in the network
An admin SHALL be able to search the local network for receipt printers from the printer configuration. The result SHALL show each printer found with its address and state: ready (ePOS-Print), ePOS-Print off, ESC/POS ready, or already added with the name of the configured printer. A ready or ESC/POS ready printer SHALL be addable with its connection and address filled in. Other devices SHALL NOT be listed. The search SHALL print nothing, and only admins SHALL be able to start it.

#### Scenario: Add a found printer
- **WHEN** an Epson printer with ePOS-Print enabled is at 192.168.1.115, the admin's phone is at 192.168.1.23, and the admin starts a search
- **THEN** the result shows network 192.168.1.x and 192.168.1.115 as ready, and adding it opens the printer form with address 192.168.1.115 and device ID `local_printer`

#### Scenario: Printer with ePOS-Print off
- **WHEN** an Epson printer at 192.168.1.77 has ePOS-Print disabled and the admin searches
- **THEN** 192.168.1.77 is shown as "ePOS-Print off" with a link to its web configuration, and it cannot be added from the result

#### Scenario: Already configured printer
- **WHEN** the printer "Bar" at 192.168.1.50 is configured and the admin searches
- **THEN** 192.168.1.50 is shown as already added as "Bar"

#### Scenario: Other devices are not listed
- **WHEN** a router and a laptop with web servers are in the network
- **THEN** they are not shown in the result

#### Scenario: Nothing is printed
- **WHEN** the admin searches a network with two ready printers
- **THEN** neither printer prints anything

#### Scenario: Only admins search
- **WHEN** a waiter tries to start a search
- **THEN** the system rejects the request with 403 Forbidden and searches nothing

#### Scenario: ESC/POS network printer found
- **WHEN** an ESC/POS printer at 192.168.1.120 answers real-time status requests on port 9100 and has no ePOS-Print, and the admin searches
- **THEN** 192.168.1.120 is shown as "ESC/POS ready", and adding it opens the printer form with connection "ESC/POS in the network", address 192.168.1.120, and port 9100

#### Scenario: Epson printer listed once
- **WHEN** an Epson printer at 192.168.1.115 answers both ePOS-Print and port 9100
- **THEN** it is listed once, as ready with ePOS-Print

## ADDED Requirements

### Requirement: Printer connections
A printer's connection SHALL be one of: Epson ePOS-Print with a network address (IP or hostname) and the ePOS device ID; ESC/POS in the network with an address and a port (default 9100); or USB on a device, printed through that device's print bridge (see spec print-bridge). Printers configured before connections existed SHALL be Epson ePOS-Print printers.

#### Scenario: Existing printers unchanged
- **WHEN** the system is updated and "Kitchen" was configured at 192.168.1.107 with device ID `local_printer`
- **THEN** "Kitchen" is an Epson ePOS-Print printer with paper width 80 mm and prints as before

#### Scenario: ESC/POS network printer
- **WHEN** an admin adds the printer "Bar" as ESC/POS in the network at 192.168.1.120 without a port
- **THEN** the printer is saved with port 9100

#### Scenario: Same category on different printer kinds
- **WHEN** "Pizza" is assigned to the Epson printer "Kitchen" and to the USB printer "Pass"
- **THEN** a line of "Pizza" prints a ticket on both

### Requirement: Paper width
Each printer SHALL have a paper width of 80 mm (default) or 58 mm, which sets how many characters fit on a row of its tickets and receipts.

#### Scenario: Default paper width
- **WHEN** an admin adds a printer without choosing a paper width
- **THEN** the printer has 80 mm paper

### Requirement: USB printers print on hosted installations
Printers with the connection "USB on a device" SHALL print on hosted installations too, because their print bridge fetches the jobs from the server; the server contacts no printer address for them.

#### Scenario: USB printer on a hosted installation
- **WHEN** a waiter sends an order on a hosted installation, the kitchen printer is "USB on a device", and its print bridge is connected
- **THEN** the bridge prints the kitchen ticket

### Requirement: Printing to ESC/POS network printers
The server SHALL print tickets, receipts, and test prints to an ESC/POS network printer over a TCP connection to its address and port, with the same queueing, order, retry, and unclear rules as for Epson printers. Before sending, it SHALL ask the printer's real-time status; when the printer is offline, out of paper, or has its cover open, the job SHALL wait without being sent.

#### Scenario: ESC/POS kitchen ticket
- **WHEN** an order with 2 × "Margherita" is sent and "Pizza" is routed to the ESC/POS printer "Kitchen" at 192.168.1.120:9100
- **THEN** "Kitchen" prints the kitchen ticket with its ticket number, and the ticket is printed

#### Scenario: Paper end before sending
- **WHEN** the ESC/POS printer "Kitchen" reports paper end and a ticket is due
- **THEN** nothing is sent, the ticket waits with "paper end", and it prints by itself after the paper is changed

#### Scenario: Connection lost while sending
- **WHEN** the connection to the ESC/POS printer breaks after part of a ticket was sent
- **THEN** the ticket becomes unclear and is not sent again automatically

#### Scenario: Printer not reachable
- **WHEN** the ESC/POS printer "Bar" cannot be connected to
- **THEN** its tickets wait with "printer offline" and its status is offline

#### Scenario: Status of an idle ESC/POS printer
- **WHEN** the ESC/POS printer "Bar" has no ticket to send and its cover is opened
- **THEN** within 15 seconds its status is cover open

### Requirement: ESC/POS ticket content
Tickets, receipts, and test prints on ESC/POS printers SHALL have the same content and layout as on Epson printers: normal and large (double width and height) rows, the logo as a black-and-white image, then a feed and a cut. Rows SHALL fit the printer's paper width: 48 characters on 80 mm paper, 32 on 58 mm. German, French, and Italian letters SHALL print correctly, the euro sign SHALL print as "EUR", and other characters SHALL print as "?".

#### Scenario: Large ticket number
- **WHEN** the kitchen ticket "KITCHEN 0142" is printed on an ESC/POS printer
- **THEN** the ticket number prints in double width and height, and the order lines in normal size

#### Scenario: Umlauts
- **WHEN** a line "1 × Rösti mit Spiegelei, Café crème" prints on an ESC/POS printer
- **THEN** "Rösti", "Café", and "crème" print with their accents

#### Scenario: Euro sign
- **WHEN** a line "Gutschein € 20" prints on an ESC/POS printer
- **THEN** it prints as "Gutschein EUR 20"

#### Scenario: 58 mm paper
- **WHEN** the printer "Counter" has paper width 58 mm and prints a receipt
- **THEN** no row is longer than 32 characters, and prices stay right-aligned

#### Scenario: Logo on an ESC/POS printer
- **WHEN** a logo is set, "Logo on receipts" is on, and a receipt prints on an ESC/POS printer
- **THEN** the logo prints centered, at most the printable width, before the receipt content
