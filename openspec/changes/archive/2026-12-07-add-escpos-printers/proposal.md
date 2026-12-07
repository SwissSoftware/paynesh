# Proposal

## Why

paynesh prints only to Epson printers with ePOS-Print, over HTTP from the server. Many restaurants have cheaper receipt printers that speak plain ESC/POS, connected by USB or by network (raw TCP, port 9100). On 2026-12-07 a TD80 (USB, vendor "Ninestar", 0x36FC:0x8002) printed a test receipt correctly from the dev Mac with raw ESC/POS: centering, bold, double size, feed, and cut all worked, at 48 characters per line. Supporting such printers widens the hardware paynesh runs on.

A USB printer cannot be reached by the server: the server is a mini PC or a hosted machine, and the printer is plugged into a device in the restaurant (a tablet or a PC at the counter). That device has to forward the server's print jobs to its USB printer, while orders keep coming from every device (waiters' phones, other tablets).

## What Changes

- **ESC/POS printers in the network**: a printer can be configured as "ESC/POS (network)" with an address and port (default 9100). The server prints to it directly, like to an Epson printer, with the same queueing, ordering, retry, and "unclear" rules. Its status (offline, paper end, cover open, paper near end) is read with ESC/POS real-time status requests.
- **USB printers through a print bridge**: a printer can be configured as "USB on a device". An admin pairs it on the device it is plugged into (web app in Chrome/Edge via WebUSB, or the Android app via USB host). While the device shows the new **Print bridge** screen, it takes the printer's jobs from the server, prints them over USB, and reports the result. All print kinds work: production tickets, cancellations, reprints, receipts, test prints, and the logo.
- Print jobs keep their guarantees with a bridge: in order per printer, never sent twice automatically, "unclear" when the result is unknown (also when the bridge stops while printing), waiting without time limit while the bridge or printer is away. The printer shows "offline: print bridge not connected" when no bridge is connected.
- **Hosted installations** can print to bridge printers (the server contacts no printer address; the bridge device fetches the jobs). ESC/POS network printers stay on-site only, like Epson printers.
- **Finding printers**: the network search also finds ESC/POS printers on port 9100; the Printers page on a bridge device lists the USB printers connected to that device.
- **Paper width** per printer: 80 mm (48 characters, default, unchanged for existing printers) or 58 mm (32 characters).
- One server-side ESC/POS encoder renders tickets for both network and USB printers (text, double size, logo as raster image, feed, cut, Western European characters).

Not in this change: iOS as a bridge (Apple allows no generic USB printers), bridge printing while the app is in the background or closed, serial (RS-232) printers, cash drawer opening.

## Capabilities

### New Capabilities

- `print-bridge`: a device with the paynesh app that prints the server's jobs on its USB printers: pairing, the Print bridge screen, job delivery and results, status reporting, and what happens when the bridge goes away.

### Modified Capabilities

- `ticket-printing`: "Printers and category routing" (printer connection types and paper width), "Direct printing only in the restaurant network" (bridge printers also print on hosted installations), "Find printers in the network" (ESC/POS network printers are found); new requirements for ESC/POS network printers and ESC/POS ticket content.

## Impact

- Backend: printer model and migration (connection type, port, paper width, USB identity, bridge token hash), an ESC/POS encoder next to `EposClient`, a raw-TCP ESC/POS client, a transport abstraction in `PrintWorker`, bridge endpoints (`/bridge/**`, token-authenticated) with job claim/result and status heartbeat, `PrinterStatusMonitor` for bridge printers, discovery on port 9100, `DirectPrinting` rules, test print through the bridge.
- App: printer form (connection type, port, paper width), USB pairing on the device, Print bridge screen, USB transport for web (WebUSB via `package:web`) and Android (Kotlin platform channel, USB host), bridge token storage.
- Android: `android.hardware.usb.host` feature, USB permission handling.
- Docs: `docs/printing.md` (ESC/POS printers, bridge setup, supported browsers, Windows driver note), `docs/operations.md`.
- Depends on `improve-printer-discovery` (search changes); archive that change first.
