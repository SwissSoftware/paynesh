# Spec Delta

## MODIFIED Requirements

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

## ADDED Requirements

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
