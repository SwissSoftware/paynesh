# ticket-printing Specification

## Purpose

Delivers sent orders to the right production station. Drink lines print on the bar's Epson TM-m30III and food lines print on the kitchen's Epson TM-m30III. Failures are detected, retried, and visible to staff.

## Requirements

### Requirement: Route lines by category
For each sent order, the system SHALL create at most one ticket per printer, holding the order's lines whose category is assigned to that printer. A line SHALL be printed on every active printer that has tickets on and its category assigned. A line whose category is assigned to no printer SHALL NOT be printed, and no error SHALL be shown. If all printers assigned to a line's category are inactive, the system SHALL create a `failed` ticket "no active printer" for each of them.

#### Scenario: Mixed order
- **WHEN** "Soft drinks" is assigned to "Bar", "Pizza" to "Kitchen", and an order contains 2 × "Cola" and 1 × "Margherita"
- **THEN** "Bar" prints one ticket with "2 × Cola", and "Kitchen" prints one ticket with "1 × Margherita"

#### Scenario: Drinks only
- **WHEN** an order contains only lines of categories assigned to "Bar"
- **THEN** only "Bar" prints, and "Kitchen" receives nothing

#### Scenario: Category on two printers
- **WHEN** "Pizza" is assigned to "Kitchen" and "Pass", both active, and an order with 1 × "Margherita" is sent
- **THEN** "Kitchen" and "Pass" each print a ticket with "1 × Margherita"

#### Scenario: Category not printed
- **WHEN** the category "Entrance" is assigned to no printer and an order with 1 × "Entry fee" and 1 × "Cola" is sent
- **THEN** only the "Cola" line is printed, no ticket is created for "Entry fee", and no warning is shown

#### Scenario: Assigned printer inactive
- **WHEN** "Soft drinks" is assigned only to "Bar", "Bar" is inactive, and an order with 1 × "Cola" is sent
- **THEN** the order is still saved, a ticket for "Bar" is marked `failed` with "no active printer", and the waiter is warned

#### Scenario: One of two printers inactive
- **WHEN** "Pizza" is assigned to "Kitchen" (active) and "Pass" (inactive), and an order with 1 × "Margherita" is sent
- **THEN** only "Kitchen" prints the line, and no failed ticket is created

#### Scenario: Printer with tickets off
- **WHEN** "Pizza" is assigned to "Kitchen", "Kitchen" is active but its tickets switch is off, and an order with 1 × "Margherita" is sent
- **THEN** the line is treated as not printed: no ticket and no error

### Requirement: Ticket content
Each production ticket SHALL show, in large readable text, the printer's ticket number, the table label, the waiter name, the date and time sent, the order number, and each line with quantity, item name, and note. After printing, the ticket SHALL be cut. Prices are not required on production tickets.

#### Scenario: Ticket with note
- **WHEN** a line "1 × Margherita" with the note "extra spicy" is printed
- **THEN** the ticket shows the note directly below that line, together with the ticket number, table, waiter, time, and order number

### Requirement: Cancellation tickets
When a sent line is cancelled, including when its order is voided, the system SHALL print a ticket marked clearly as a cancellation ("STORNO") on each printer the line was routed to when it was sent, following the same rules for inactive printers as sent orders. Changing a category's printers later SHALL NOT change where its sent lines are cancelled. If a printer the line was routed to was deleted, the STORNO ticket SHALL go to the printers its category is assigned to at the time of the cancellation instead. The ticket SHALL show the table, the order number, the quantity, the item, and the reason. Voiding an order SHALL create at most one cancellation ticket per printer.

#### Scenario: Cancel drink
- **WHEN** a sent "Beer" line is cancelled
- **THEN** the bar printer prints a STORNO ticket for "1 × Beer" with the table and reason

#### Scenario: Cancel line printed on two printers
- **WHEN** a sent "Margherita" line that was printed on "Kitchen" and "Pass" is cancelled
- **THEN** both "Kitchen" and "Pass" print a STORNO ticket for it

#### Scenario: Assignment changed after sending
- **WHEN** a "Margherita" line was sent while "Pizza" was assigned to "Kitchen", "Pizza" is then moved to "Pass", and the line is cancelled
- **THEN** the STORNO ticket is printed on "Kitchen"

#### Scenario: Cancel a line that was not printed
- **WHEN** a sent line of a category that was assigned to no printer is cancelled
- **THEN** no STORNO ticket is created

#### Scenario: Printer of the line was deleted
- **WHEN** a "Beer" line was printed on "Bar", "Bar" was deleted, "Beer" is now assigned to "Bar 2", and the line is cancelled
- **THEN** "Bar 2" prints the STORNO ticket

### Requirement: Print status, retry, and failure visibility
Each ticket SHALL have a status: `pending`, `printing`, `printed`, `unclear`, or `failed`. A ticket SHALL be `unclear` when the printer may have printed it, and `failed` only when it certainly did not print and cannot print without a configuration change. Unclear and failed tickets SHALL be shown to waiters, admins, and the stations with the printer's error. Printing SHALL NOT block or undo saving the order.

#### Scenario: Printer offline
- **WHEN** the kitchen printer is unreachable while an order is sent
- **THEN** the order is saved, the kitchen ticket stays `pending` with the reason "printer offline", and the kitchen station shows it as waiting

#### Scenario: No answer after sending
- **WHEN** the printer accepted the ticket data but did not answer
- **THEN** the ticket is marked `unclear` with "check the ticket and reprint if needed" and is not sent again automatically

#### Scenario: Wrong device ID
- **WHEN** the printer reports that the configured device ID does not exist
- **THEN** the ticket is marked `failed` with "device ID not found on the printer"

#### Scenario: Paper end
- **WHEN** the printer reports paper end
- **THEN** the ticket stays `pending` with the reason "paper end" and is printed automatically once paper is loaded

### Requirement: Reprint
Waiters, admins, and stations SHALL be able to reprint any ticket that is not `pending` or `printing`. A reprinted ticket SHALL be marked "REPRINT" and keep the original ticket number, so it is not mistaken for a new order.

#### Scenario: Reprint after paper change
- **WHEN** a waiter reprints a failed kitchen ticket after the problem was fixed
- **THEN** the kitchen printer prints the same content marked "REPRINT" with the original ticket number, and the reprint's status becomes `printed`

### Requirement: No duplicate production tickets
A ticket that was confirmed as printed, or whose outcome is unclear, SHALL NOT be printed again automatically. Only an explicit reprint or the "reprint" resolution of an unclear ticket prints it again.

#### Scenario: Retry after confirmed print
- **WHEN** the printer confirmed a ticket as printed
- **THEN** the retry mechanism does not send it again

#### Scenario: Unclear ticket
- **WHEN** a ticket's outcome is unclear
- **THEN** it is not sent again until staff choose "reprint"

### Requirement: Wait for the printer instead of failing
When a ticket certainly did not print because the printer is offline, out of paper, or has its cover open, the ticket SHALL stay `pending` and be retried without a time limit, with pauses of at most 16 seconds. Later tickets for the same printer SHALL wait behind it and SHALL print in their original order once the printer is ready.

#### Scenario: Long paper change
- **WHEN** the bar printer runs out of paper and the roll is replaced after 4 minutes, during which 5 drink tickets were created
- **THEN** none of them is marked failed, and all 5 print by themselves in their original order once the paper is in

#### Scenario: Other printer unaffected
- **WHEN** the bar printer is offline
- **THEN** food tickets still print on the kitchen printer without delay

### Requirement: Crash-safe delivery
A ticket SHALL be marked `printing` before it is sent to the printer. A ticket that is still `printing` when the system starts SHALL be marked `unclear` with "system restarted while printing" and SHALL NOT be sent again automatically.

#### Scenario: Backend restarts while printing
- **WHEN** the system stops after sending a ticket to the printer but before the printer's answer was recorded
- **THEN** after the restart the ticket is `unclear` and shown at the station, and it is not printed a second time

### Requirement: Running ticket number per printer
Each ticket SHALL get the next number of its printer's counter when it is created, so numbers follow the printing order. Cancellation tickets SHALL use the same counter. The ticket number SHALL be shown with the printer's name, for example "BAR 0142".

#### Scenario: Consecutive numbers
- **WHEN** three drink tickets are created one after another
- **THEN** they carry three consecutive bar ticket numbers, and the kitchen counter is unchanged

#### Scenario: Cancellation numbered
- **WHEN** a drink line is cancelled after ticket "BAR 0142"
- **THEN** the STORNO ticket carries "BAR 0143"

### Requirement: Printer status monitoring
The system SHALL check each active printer's status at least every 15 seconds while it has no ticket to send, and SHALL keep the latest result: ready, offline, paper end, cover open, or paper near end. Offline SHALL always be detected. The other states SHALL be reported when the printer provides them.

#### Scenario: Idle printer unplugged
- **WHEN** the kitchen printer loses its connection while no ticket is waiting
- **THEN** within 15 seconds its status is offline, and admins and the kitchen station see it

### Requirement: Printers on WiFi
Printers connected over WiFi SHALL be supported with the same statuses and the same guarantees as wired printers.

#### Scenario: WiFi drops while sending
- **WHEN** the connection to a WiFi printer drops after the ticket data was sent
- **THEN** the ticket is marked `unclear` and shown at the station, and it is not printed twice automatically

#### Scenario: WiFi drops before sending
- **WHEN** a WiFi printer cannot be reached before the ticket is sent
- **THEN** the ticket stays `pending` and prints by itself once the printer is reachable again

### Requirement: Receipt print jobs
Invoice receipts SHALL be print jobs with the same statuses and guarantees as production tickets: they wait for the printer instead of failing, are not printed twice automatically, and become `unclear` if the system restarts while printing. Each receipt SHALL be printed once on every active printer with receipts on, as a separate job per printer. If printers have receipts on but all are inactive, a `failed` job "no active printer" SHALL be created for each of them. If no printer has receipts on, no receipt job SHALL be created.

#### Scenario: Receipt printer out of paper
- **WHEN** an invoice is issued while the receipt printer has no paper, and the roll is replaced 3 minutes later
- **THEN** the receipt prints by itself once the paper is in

#### Scenario: Unclear receipt
- **WHEN** the receipt printer accepted a receipt but did not answer
- **THEN** the receipt is `unclear`, is not printed again automatically, and the invoice shows "check the receipt and print a copy if needed"

#### Scenario: Two receipt printers
- **WHEN** "Counter" and "Office" are active with receipts on and an invoice is issued
- **THEN** each of them prints the receipt once

#### Scenario: Receipt printer inactive
- **WHEN** only "Counter" has receipts on, "Counter" is inactive, and an invoice is issued
- **THEN** the invoice is issued, and its receipt job for "Counter" is `failed` with "no active printer"

#### Scenario: No printer with receipts on
- **WHEN** no printer has receipts on and an invoice is issued
- **THEN** the invoice is issued, and no receipt job is created

### Requirement: Receipt status on the invoice
While `invoices` is on, the invoice view SHALL show, for each printer that received the invoice's receipt, the status of its latest receipt job and the printer's error if it is waiting, unclear, or failed. Staff and admins SHALL be able to print a copy from there.

#### Scenario: Receipt failed
- **WHEN** the receipt of invoice "2026-0042" failed with "no active printer"
- **THEN** the invoice view shows the error, and after an admin activated a receipt printer, staff can print a copy

#### Scenario: One of two receipts unclear
- **WHEN** the receipt of an invoice printed on "Counter" but is `unclear` on "Office"
- **THEN** the invoice view shows "Counter" as printed and "Office" as unclear

### Requirement: Receipt content
A receipt SHALL contain the full invoice content in a layout for 80 mm paper: business details, invoice number and date, customer, lines with quantity, name, and amount, total, and the VAT breakdown and UID if the invoice has VAT. If the invoice was issued with a logo and with "Logo on receipts" on, the receipt SHALL start with the logo in black and white, centered and at most the printable width, above the business details. After printing, the paper SHALL be cut.

#### Scenario: Receipt with VAT
- **WHEN** the receipt of an invoice with VAT is printed
- **THEN** it shows the UID and the gross, net, and VAT amounts per rate below the total

#### Scenario: Receipt with logo
- **WHEN** an invoice is issued while a logo is set and "Logo on receipts" is on
- **THEN** its receipt prints the logo in black and white above the business name

#### Scenario: Receipt without logo by default
- **WHEN** an invoice is issued while a logo is set and "Logo on receipts" is off
- **THEN** its receipt prints no logo

#### Scenario: Copy keeps the logo choice
- **WHEN** an invoice was issued with "Logo on receipts" on, an admin then turns it off, and a staff member prints a copy
- **THEN** the copy prints the logo, marked "KOPIE"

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

### Requirement: Categories that are not printed
The printer configuration SHALL show the menu categories that no active printer with tickets on prints, as neutral information and not as an error.

#### Scenario: Unassigned category listed
- **WHEN** the category "Entrance" is assigned to no printer
- **THEN** the printer page lists "Entrance" under the categories that are not printed

#### Scenario: Category only on inactive printer
- **WHEN** "Soft drinks" is assigned only to the inactive printer "Bar"
- **THEN** the printer page lists "Soft drinks" under the categories that are not printed

### Requirement: Delete printers
An admin SHALL be able to delete a printer after confirming it, also when it has printed tickets. Its category and station assignments SHALL be removed with it. Tickets it printed SHALL keep showing its name. A printer with open tickets SHALL be deleted only after the admin chose to redirect or discard them (see "Open tickets of a deactivated or deleted printer"). Only admins SHALL be able to delete printers.

#### Scenario: Delete a printer added by mistake
- **WHEN** an admin deletes the printer "Test" that never printed a ticket
- **THEN** "Test" disappears from the printer list

#### Scenario: Delete a used printer
- **WHEN** "Bar" printed tickets for table 12 and an admin deletes "Bar"
- **THEN** "Bar" disappears from the printer list, its categories show up as not printed unless another printer has them, and the order history still shows the tickets as printed on "Bar"

#### Scenario: Open tickets block the delete
- **WHEN** "Kitchen" has a pending ticket and an admin deletes "Kitchen" without choosing what happens to its open tickets
- **THEN** the system rejects it, says how many open tickets the printer has, suggests a target printer, and nothing changes

#### Scenario: Reprint a ticket of a deleted printer
- **WHEN** "Bar" was deleted and a waiter reprints a ticket that was printed on "Bar"
- **THEN** the reprint fails with "printer was deleted" and nothing is printed

#### Scenario: Only admins delete printers
- **WHEN** a waiter tries to delete a printer
- **THEN** the system rejects the request with 403 Forbidden and nothing changes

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

### Requirement: Inactive printers receive nothing
The system SHALL NOT send tickets or receipts to an inactive printer. A pending ticket whose printer is inactive SHALL be marked failed with "no active printer".

#### Scenario: Pending ticket on a printer deactivated earlier
- **WHEN** "Bar" is inactive and still has a pending ticket from before this rule
- **THEN** the ticket is marked failed with "no active printer", and nothing is sent to the address of "Bar"

### Requirement: Open tickets of a deactivated or deleted printer
When an admin deactivates or deletes a printer that has open tickets (pending, or unclear and not resolved), the system SHALL ask whether to redirect them to another active printer or discard them, and SHALL suggest a target: an active printer with the same address, else one that prints the same categories. Without a choice, the change SHALL be rejected and nothing SHALL change.

#### Scenario: Suggested target with the same address
- **WHEN** "Kitchen old" at 192.168.1.106 has 3 pending tickets, "Kitchen" is active at the same address, and an admin deletes "Kitchen old"
- **THEN** the admin is told that 3 tickets are open, and "Kitchen" is suggested as the target

#### Scenario: Suggested target by categories
- **WHEN** "Bar" has a pending ticket, no other printer has its address, "Bar 2" is active and prints the same categories, and an admin deactivates "Bar"
- **THEN** "Bar 2" is suggested as the target

#### Scenario: No active target
- **WHEN** "Bar" has a pending ticket and no other printer is active
- **THEN** the admin can only discard the open tickets

#### Scenario: Deactivate without open tickets
- **WHEN** an admin deactivates "Bar", which has no open tickets
- **THEN** "Bar" is saved as inactive without asking

### Requirement: Redirect open tickets
Redirecting SHALL move every pending ticket to the target printer, in its original order, with the target's name and next ticket number, and print it there. Unresolved unclear tickets SHALL move to the target unchanged and SHALL NOT be sent: the target's stations show them for "was printed" or "reprint". Lines on redirected tickets SHALL count as routed to the target for cancellation tickets.

#### Scenario: Pending tickets print on the target
- **WHEN** "Kitchen old" has pending tickets "KITCHEN OLD 0003" and "KITCHEN OLD 0004", the last "Kitchen" ticket is "KITCHEN 0016", and an admin deletes "Kitchen old" with "Kitchen" as target
- **THEN** "Kitchen" prints them as "KITCHEN 0017" and "KITCHEN 0018", in that order, and "Kitchen old" is deleted

#### Scenario: Unclear ticket moves without printing
- **WHEN** "Bar old" has an unresolved unclear ticket "BAR OLD 0042" and an admin deletes "Bar old" with "Bar" as target
- **THEN** nothing is printed, the stations of "Bar" show "BAR OLD 0042" as unclear, and "reprint" prints it on "Bar" marked "REPRINT" with the number "BAR OLD 0042"

#### Scenario: Cancellation after redirect
- **WHEN** a "Beer" line was on a ticket redirected from "Bar old" to "Bar", and the line is cancelled
- **THEN** "Bar" prints the STORNO ticket

#### Scenario: Target became unavailable
- **WHEN** an admin chose "Bar" as target, but "Bar" was deactivated or deleted before the request arrived
- **THEN** the system rejects the request and nothing changes

### Requirement: Discard open tickets
Discarding SHALL mark every pending ticket of the printer as failed, with "no active printer" when deactivating and "printer was deleted" when deleting. When deactivating, unresolved unclear tickets SHALL stay with the printer. A printer with unresolved unclear tickets SHALL NOT be deleted by discarding: those need a target or a resolution at the station.

#### Scenario: Discard when deactivating
- **WHEN** an admin deactivates "Bar" with 2 pending tickets and chooses to discard them
- **THEN** both tickets are failed with "no active printer", are shown as failed to waiters and stations, and "Bar" is inactive

#### Scenario: Discard when deleting
- **WHEN** an admin deletes "Bar" with a pending ticket and chooses to discard it
- **THEN** the ticket is failed with "printer was deleted", and "Bar" is deleted

#### Scenario: Unclear ticket blocks discarding on delete
- **WHEN** "Bar" has an unresolved unclear ticket and an admin deletes it choosing to discard
- **THEN** the system rejects it, says that the unclear ticket needs a target printer or a resolution at the station, and nothing changes

### Requirement: Printer address warnings
The printer form SHALL warn, without preventing saving, when the address is an IPv4 address outside the private networks 10.0.0.0/8, 172.16.0.0/12, and 192.168.0.0/16, or when another printer has the same address. Hostnames SHALL NOT get the network warning.

#### Scenario: Typo in the address
- **WHEN** an admin enters the address 192.1.168.106
- **THEN** the form warns that the address is not in a local network, and the admin can still save it

#### Scenario: Address already used
- **WHEN** an admin enters 192.168.1.106 and the inactive printer "Kitchen old" has the same address
- **THEN** the form warns that "Kitchen old" already uses this address

### Requirement: Printer status colors
The printer page SHALL show the status of each active printer, "ready" in green and every other known state except "unknown" in the error color. Inactive printers SHALL show no status.

#### Scenario: Ready printer
- **WHEN** "Kitchen" is active and its last check found it ready
- **THEN** the printer page shows "Status: ready" in green

#### Scenario: Offline printer
- **WHEN** "Bar" is active and offline
- **THEN** the printer page shows "Status: offline" in the error color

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

### Requirement: Network searched for printers
By default the printer search SHALL cover the private /24 network of the admin's device. When the admin's device is the server itself, the search SHALL cover the private /24 network of the server's local network connection; when the server has several, it SHALL ask for the network and name them. The admin SHALL be able to choose another private /24 network instead. The result SHALL name the network searched.

#### Scenario: Another network
- **WHEN** the admin enters the network 10.0.5 and searches
- **THEN** the system searches 10.0.5.1 to 10.0.5.254 and shows that network in the result

#### Scenario: Public or invalid network rejected
- **WHEN** the admin enters a network that is not private, such as 8.8.8, or is not a /24 network
- **THEN** the system rejects it with a validation error and searches nothing

#### Scenario: Network of the admin's device unknown
- **WHEN** the admin's device has no private address the server can see and no network is entered
- **THEN** the system asks for the network instead of searching

#### Scenario: App on the server machine
- **WHEN** the admin uses the app on the machine that runs the server, that machine is connected to 192.168.1.104/24, and no network is entered
- **THEN** the system searches 192.168.1.1 to 192.168.1.254 and shows network 192.168.1.x in the result

#### Scenario: Server in several networks
- **WHEN** the admin uses the app on the server machine, the machine is connected to 192.168.1.0/24 and 10.0.5.0/24, and no network is entered
- **THEN** the system asks for the network and names 192.168.1 and 10.0.5 as choices

### Requirement: Slow printers are found
The printer search SHALL NOT miss a printer only because it is slow to accept a connection. A configured printer or checked address that does not answer in time SHALL be tried once more with a longer wait; other addresses too, unless more than 16 of them did not answer in time. The result SHALL tell how many printers answered only on the second attempt. A /24 search SHALL finish within 15 seconds.

#### Scenario: Printer waking from power saving
- **WHEN** the printer at 192.168.1.100 takes 800 ms to accept a connection and the admin searches 192.168.1
- **THEN** 192.168.1.100 is shown as ready, and the result says that one printer answered slowly

#### Scenario: Five printers found every time
- **WHEN** five ready printers are in the network, each accepting a connection within 1 second, and the admin searches five times in a row
- **THEN** every search shows all five printers

#### Scenario: Network where unused addresses do not answer
- **WHEN** 164 unused addresses of 192.168.1 do not answer at all, five printers answer within 1 second, and the admin searches
- **THEN** the unused addresses are not asked a second time, all five printers are shown, and the search takes well under 15 seconds

#### Scenario: Unused network stays fast
- **WHEN** the admin searches a network in which no address answers
- **THEN** the search finishes within 15 seconds and says that no Epson printers were found

### Requirement: Configured printers are always checked
Every printer search SHALL also check the addresses of all configured printers, including those outside the searched network, and SHALL list each configured printer with its state, or as not answering when it does not answer.

#### Scenario: Configured printer in another network
- **WHEN** the printer "Kitchen" is configured at 10.0.5.20, answers ePOS-Print, and the admin searches 192.168.1
- **THEN** the result also shows 10.0.5.20 as ready and already added as "Kitchen"

#### Scenario: Configured printer not answering
- **WHEN** the printer "Bar" is configured at 192.168.1.50, it is switched off, and the admin searches
- **THEN** the result shows "Bar" at 192.168.1.50 as not answering

### Requirement: Check a single printer address
Instead of a network, the admin SHALL be able to enter a single private IPv4 address. The system SHALL then check only that address and SHALL show its state; when the address is not a usable printer, it SHALL show the reason: no connection, no answer in time, ePOS-Print off, or not an Epson printer.

#### Scenario: Single printer ready
- **WHEN** the admin enters 192.168.1.107 and searches, and an Epson printer with ePOS-Print enabled is there
- **THEN** the result shows only 192.168.1.107 as ready, and it can be added

#### Scenario: Nothing at the address
- **WHEN** the admin enters 192.168.1.199 and no device uses that address
- **THEN** the result shows 192.168.1.199 with the reason "no connection" or "no answer in time"

#### Scenario: Other device at the address
- **WHEN** the admin enters 192.168.1.1 and the router's web page is there
- **THEN** the result shows 192.168.1.1 with the reason "not an Epson printer"

#### Scenario: Public address rejected
- **WHEN** the admin enters 8.8.8.8
- **THEN** the system rejects it with a validation error and checks nothing

### Requirement: Logo on production tickets
While a logo is set and "Logo on tickets" is on, each new production ticket and STORNO ticket SHALL print the logo in black and white, centered and at most the printable width, directly below the ticket number. Whether a ticket has the logo SHALL be decided when the ticket is created; a reprint or a ticket moved to another printer SHALL print the same as the original.

#### Scenario: Kitchen ticket with logo
- **WHEN** a logo is set, "Logo on tickets" is on, and an order with 1 × "Margherita" is sent
- **THEN** the kitchen ticket prints "KITCHEN 0142", then the logo, then the order content

#### Scenario: Off by default
- **WHEN** a logo is set, "Logo on receipts" is on, "Logo on tickets" is off, and an order with 1 × "Margherita" is sent
- **THEN** the kitchen ticket prints without a logo

#### Scenario: STORNO ticket
- **WHEN** "Logo on tickets" is on and a sent "Beer" line is cancelled
- **THEN** the bar's STORNO ticket prints the logo below its ticket number

#### Scenario: Reprint keeps the original
- **WHEN** a ticket was printed with the logo, an admin then turns "Logo on tickets" off, and a waiter reprints the ticket
- **THEN** the reprint is marked "REPRINT" and prints the logo

#### Scenario: Ticket waiting while setting changes
- **WHEN** a ticket is created without a logo while the printer is out of paper, and "Logo on tickets" is turned on before the paper is replaced
- **THEN** the ticket prints without the logo

### Requirement: Logo on test prints
A test print SHALL print the logo when a logo is set and "Logo on tickets" or "Logo on receipts" is on, so admins can check the print quality. Otherwise it SHALL print without a logo.

#### Scenario: Check logo quality
- **WHEN** a logo is set, "Logo on tickets" is on, and an admin sends a test print to "Bar"
- **THEN** "Bar" prints the test ticket with the logo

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
