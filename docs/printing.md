# Printing

Production tickets go to receipt printers: e.g. the **kitchen** printer gets food lines, the **bar** printer gets
drink lines. Each printer has one of three **connections** (change `add-escpos-printers`):

| Connection | Printers | How tickets get there |
|---|---|---|
| **Epson ePOS-Print** | Epson TM-m30III and other Epson printers with ePOS-Print | The server sends them over HTTP in the restaurant LAN (design D2, D3); see *Printer setup* below |
| **ESC/POS in the network** | Network receipt printers that accept raw data on port 9100, e.g. Custom TD80 with LAN | The server sends ESC/POS over TCP; see [ESC/POS network printers](#escpos-network-printers) |
| **USB on a device** | ESC/POS printers plugged into a PC, Mac, or Android tablet by USB | The app on the paired device fetches the tickets from the server; see [USB printers](#usb-printers-and-the-print-bridge) |

For the first two, the server running the backend must reach the printers' IP addresses. Printers set up before
connections existed are Epson ePOS-Print printers.

A hosted installation ([cloud-operations.md](cloud-operations.md)) does not send tickets to network printers, test
them, or search for them: their tickets stay queued, and the Printers screen says "Printing needs a device in the
restaurant". **USB printers work on hosted installations too**, because their print bridge fetches the tickets.

## Printer setup

Do this once per printer, e.g. after unpacking or after a factory reset.

1. **Connect the printer to the LAN** with a network cable (or set up WiFi with the Epson TM Utility app).
2. **Give it a fixed address.** Either reserve its IP in the router's DHCP settings (preferred; the printer's MAC
   address is on the status sheet, see step 3) or set a static IP in the printer's web configuration under
   *Network → TCP/IP*. Use an address outside the router's DHCP pool. Example: kitchen `192.168.1.51`, bar
   `192.168.1.50`.
3. **Print the status sheet** to check the address: switch the printer off, hold the *Feed* button, switch it on, and
   release *Feed* when printing starts. The sheet shows the IP address, subnet, and MAC address.
4. **Open the web configuration** at `http://<printer-ip>/` in a browser on the same network. Instead of typing the
   address, you can use **Find printers in the network** in the app (see below): a printer with ePOS-Print still off
   is listed with **Open setup**, which opens this page. The default login is
   user `epson`; the default password is printed on the label on the bottom of the printer (on older firmware it is
   the printer's serial number). Change the password when asked.
5. **Enable ePOS-Print:** *Configuration → ePOS-Print → Enable*, then *Send* / restart the printer if asked.
6. **Note the device ID:** under *Configuration → ePOS-Print → Device ID* (or *Device Admin*). The built-in printer
   is `local_printer` by default; keep it unless you have a reason to change it.
7. **Check from the server** that ePOS answers (replace the IP):

   ```sh
   curl -s -X POST "http://192.168.1.51/cgi-bin/epos/service.cgi?devid=local_printer&timeout=10000" \
     -H 'Content-Type: text/xml; charset=utf-8' -H 'SOAPAction: ""' \
     --data '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body><epos-print xmlns="http://www.epson-pos.com/schemas/2011/03/epos-print"><text>curl test&#10;</text><cut type="feed"/></epos-print></s:Body></s:Envelope>'
   ```

   The printer prints "curl test" and the answer contains `success="true"`. A `404` means ePOS-Print is not enabled;
   `DeviceNotFound` means the device ID in the URL is wrong.

## Configuration in the app

As admin, open **Printers**:

1. **Find printers in the network** (optional) searches the network of the device you use, or the network you enter
   (its first three numbers, e.g. `192.168.1`), for Epson printers and ESC/POS printers on port 9100 (listed as
   *ESC/POS ready (port 9100)*, see [ESC/POS network printers](#escpos-network-printers)). When you use the app on the server machine
   itself (e.g. `localhost`, or a phone connected with `adb reverse`), it searches the server's own network; if the
   server is in several networks, tap the one to search. Enter a full address (e.g. `192.168.1.107`) to check only
   that printer. The search takes a few seconds (at most 15) and prints nothing; printers that answer only on a
   second, more patient attempt are counted as "answered slowly". Each printer found is listed with its address,
   and every configured printer is always listed too:
   - *ePOS-Print ready*: **Add** opens the printer form with the address filled in; continue with the next step.
   - *ePOS-Print off*: **Open setup** opens the printer's web configuration; enable ePOS-Print (step 5 above) and
     search again.
   - *Added as …*: the printer is already configured and answers.
   - *… · Not answering: no connection / no answer in time*: a configured printer (or the checked address) does not
     answer; see "Printer not found" below.
   - *not an Epson printer*: the checked address belongs to another device, e.g. the router.

   The search shows the printer's current address. Still give the printer a fixed address (printer setup, step 2),
   otherwise the printer can get another address later and the server no longer reaches it. If the app asks for the
   network (for example when the server runs in Docker Desktop on a Mac or Windows), enter the network of the
   printers.
2. **Add printer** with a name (e.g. "Kitchen"), the address from step 2 (an IP, optionally with `:port`, or a full
   `http://` / `https://` URL), the device ID from step 6, and the type: **Food (kitchen)** or **Drinks (bar)**.
   The form warns, without preventing saving, when the address is an IPv4 address outside the local networks
   (10.x.x.x, 172.16.x.x to 172.31.x.x, 192.168.x.x), which is usually a typo such as `192.1.168.106` instead of
   `192.168.1.106`, and when another printer, active or not, already has the same address.
3. Press **Test print**. The printer prints a test ticket with umlauts, and the app says whether it worked or shows
   the printer's error.

Each type is printed by at most one active printer. To swap a printer, deactivate the old one first, then activate the
new one. While no printer is active for a type, those tickets fail at once with "no printer configured"; the order is
still saved and the ticket can be reprinted once a printer is set up. A red banner on the Printers screen shows a
missing type.

**Paper width:** each printer has a paper width, **80 mm** (48 characters per line, the default) or **58 mm** (32
characters). Tickets, receipts, the VAT table, and the logo follow it; long lines wrap. Set it in the printer form.

## ESC/POS network printers

For network printers without ePOS-Print that print raw ESC/POS data on TCP port 9100 (most LAN receipt printers):

1. Give the printer a fixed address as in *Printer setup*, step 2; its status sheet (usually printed by holding
   *Feed* while switching it on) shows the IP address.
2. **Find printers in the network** lists it as *ESC/POS ready (port 9100)*; **Add** opens the form with connection
   **ESC/POS in the network**, the address, and port 9100. Or add it by hand: choose the connection, enter the address
   and, if it is not 9100, the port.
3. Choose the paper width and press **Test print**.

The server asks the printer for its status before every ticket (`DLE EOT`): offline, paper end, or cover open sends
nothing and the ticket **waits** as with Epson printers; paper end while the ticket was being sent makes it
**unclear** ("paper end while printing"). A printer that does not answer status requests still prints; then the
server only knows whether the data arrived. Setting: `pos.printing.escpos-status-timeout` (default `1s`).

**Characters:** tickets use code page 850 (`FS .`, `ESC t 2`), so ä, ö, ü, é, è, à, ç print correctly. The
printers tested have no code page with both € and umlauts, so **€ prints as "EUR"**. Other characters that the code
page lacks (e.g. emoji, arrows) print as `?`.

## USB printers and the print bridge

A USB printer is plugged into a device that runs the paynesh app: a PC or Mac with **Chrome or Edge** (WebUSB), or
the **Android app** on a tablet with USB host (OTG adapter). Safari, Firefox, and iPhone/iPad cannot use USB printers;
there the Printers screen says so. While the app runs on the paired device, it asks the server every 2 seconds for
the printer's next ticket and prints it, so orders from every phone print there, including before staff log in.

**Pair the printer** (as admin, on the device the printer is plugged into):

1. Open **Printers**. The section **USB printers on this device** lists the USB printers this device may use. In
   Chrome or Edge, press **USB printer on this device** the first time and choose the printer in the browser's
   window; on Android, allow the app to use the printer when asked.
2. Press **Add** next to the printer. The form opens with connection **USB on a device**; enter the name, choose
   what it prints and the paper width, and save. The printer is now **paired with this device**: this device's bridge
   talks to the USB printer, while tickets from every device logged into the same business are routed to it.
3. On any device logged into the same business, an admin can see the configured USB printer on **Printers**; it is
   listed separately from network search and does not need to be paired again on the phone. Press **Test print**
   there to send a test through the existing bridge; the result shows within 30 seconds.
4. Optionally press **Open print bridge**, or on the login screen **Print bridge** (no PIN needed on a paired device),
   to check the printer's status.

**The Print bridge screen does not need to stay open.** Keep the app running on the device connected to the printer.
After a restart, open the paynesh app or browser page again; saved pairings start automatically. Printing cannot run
while the app or browser is closed, and Android may suspend an app in the background. Browsers can delay hidden tabs,
so keep the app in the foreground and its tab visible for reliable printing. The bridge status screen keeps the display
awake while it is open.

The screen shows each paired printer with its status, the number of waiting tickets, and the last result. When the
server is unreachable it keeps trying. Tickets follow the same rules as for network printers (one at a time, oldest
first, waiting while offline, never printed twice by themselves):

- Not sent (printer not connected, paper end, cover open): the ticket **waits** and prints once the printer is ready.
- USB cable pulled or paper end while sending: **unclear**, check the pile.
- The app stopped after it took a ticket: after 60 seconds the ticket becomes **unclear** ("print
  bridge stopped while printing").
- No bridge has asked for 15 seconds: the printer is **offline: print bridge not connected** for admins and stations.

**Pair again** (in the printer's form, on the new device) moves the printer to another device, e.g. a new tablet;
the old device stops printing it and its Print bridge screen says the printer was removed. Deleting the printer does
the same. Pairing normally does not need to be repeated after a restart. If an older app has a saved pairing but no
remembered business, the pairing cannot safely be assigned to a newly selected business; pair the printer again.

**Computer notes:**

- **Windows:** Chrome can use a USB printer only if Windows has not given it to a printer driver. If the printer is
  not listed or cannot be opened, install the WinUSB driver for it with [Zadig](https://zadig.akeo.ie/) (choose the
  printer, driver *WinUSB*, *Replace Driver*) and plug it in again. Printing from other Windows programs to that
  printer then no longer works.
- **macOS:** if the printer was added under *System Settings → Printers & Scanners* (a CUPS queue), macOS may hold
  it. Remove it there, then plug the printer in again.
- **Android:** USB printers need a tablet or phone with USB host (most tablets; an OTG adapter for USB-C/micro-USB).
  Keep the app in the foreground; the Print bridge screen is optional. Android may ask for USB permission again
  when the printer is reconnected or the device restarts.

## Deactivating or deleting a printer

An inactive printer receives nothing: the server sends no tickets or receipts to its address. When you deactivate
(switch off **Active** and save) or delete a printer that still has **open tickets** (waiting, or unclear and not
resolved), the app asks what happens to them:

- **Redirect** to another active printer. The app suggests an active printer with the same address, otherwise one that
  prints the same categories, and you can pick any active printer. Waiting tickets print there in their original
  order, with that printer's name and next numbers (e.g. `KITCHEN OLD 0003` becomes `KITCHEN 0017`); waiting reprints
  keep their number. Unclear tickets move there unchanged and are not printed: the stations of that printer show them,
  and staff choose "was printed" or "reprint" there. A later STORNO of a line on a redirected ticket also prints there.
- **Discard** them. Waiting tickets are marked failed with "no active printer" (deactivate) or "printer was deleted"
  (delete); waiters see them as failed. A reprint goes to the same printer, so it works only after the printer is
  active again, and never for a deleted printer. When deactivating, unclear tickets stay with the
  printer. A printer with unclear tickets cannot be deleted by discarding: redirect them, or resolve them at the
  station first.

Without another active printer, only **Discard** is offered. A printer without open tickets is deactivated or deleted
without asking. If a ticket is being printed at that moment, try again a few seconds later.

**Replacing a printer entered with a wrong address:** add the printer again with the correct address (or correct the
address of the existing one), then delete the wrong entry and redirect its open tickets to the new one, which the app
suggests when it has the same address. Waiting tickets of printers that were already inactive before this version are
marked failed "no active printer" at the next start.

**Prevent changing addresses:** a printer that gets its address by DHCP can get another one after a restart, and the
server no longer reaches it. Reserve its address in the router (printer setup, step 2) instead of adding the printer a
second time.

## How printing behaves

- Sending an order saves it and queues at most one ticket per printer in the same database transaction. Printing never
  delays or undoes saving an order.
- A worker sends queued tickets every second, one at a time per printer, oldest first, so tickets arrive in order. A
  printer that is down does not hold up the other one.
- **Waiting instead of failing:** when the printer certainly printed nothing (offline, paper end, cover open), the
  ticket stays **pending** with that reason and is tried again with pauses of 2, 4, 8, then 16 seconds, **without a
  time limit**. Later tickets for the same printer wait behind it. Once the printer is ready (paper in, cover closed,
  back online), all waiting tickets print by themselves in their original order; nobody has to reprint them.
  Settings: `pos.printing.connect-timeout` (default `3s`), `pos.printing.epos-timeout` (`10s`).
- **Unclear tickets:** when the printer may have printed the ticket (it took the data but did not answer, the
  connection broke while sending, or it reported a cutter or mechanical error), the ticket is marked **unclear** with
  "check the ticket and reprint if needed". It is never sent again by itself. Staff check the pile and reprint it only
  if it is missing. Unclear tickets do not hold up the tickets behind them.
- **Restart while printing:** a ticket is marked *printing* before it goes to the printer. If the backend stops before
  the printer's answer is recorded, the ticket becomes **unclear** ("system restarted while printing") at the next
  start instead of being printed a second time.
- **Failed tickets:** a ticket is **failed** only when it certainly did not print and cannot print until the
  configuration is fixed (no printer configured, wrong device ID, ePOS-Print disabled, invalid print data).
- **No automatic duplicates:** a ticket confirmed as printed, or unclear, is never sent again by itself. Only an explicit
  reprint prints it again.
- Waiting, unclear, and failed tickets are flagged in the order history and in the order. Waiters and admins can
  **Reprint** any ticket that is not waiting or printing; the reprint carries a `*** REPRINT ***` banner and goes to the
  printer that serves the ticket's type now.

## Receipts for invoices

While **Invoices** is on (templates Salon and Restaurant, or switched on in any template, change
`configurable-business-features`), a **receipt printer** (also an Epson TM-m30III, set up as in *Printer setup*)
prints the invoice. An invoice without customer (up to CHF 400.00, change `invoices-without-customer`) prints the same
receipt without the customer block. Kitchen and bar
tickets follow the category assignment as everywhere; a salon simply assigns no categories to its printers.

- Under **Printers**, add the printer and switch on **Receipts**. The switch is only shown while **Invoices** is on.
  Several printers may print receipts, and one printer may print both tickets and receipts.
- **Issuing an invoice** queues its receipt in the same transaction. It goes through the same queue as tickets, so all
  rules above apply: it **waits** while the printer is offline, out of paper, or open, becomes **unclear** if the printer
  may have printed it, and is never printed twice by itself. The receipt carries the printer's running number on top
  (e.g. `COUNTER 0012`), the invoice in German, and the VAT breakdown if the invoice has VAT.
- The invoice view shows the latest receipt's status and error. **Print copy** prints the receipt again marked
  `*** KOPIE ***` (and `*** STORNIERT ***` for a cancelled invoice). A copy also resolves an unclear receipt. It is
  refused while a receipt of the invoice is still waiting or printing.
- Without an active printer with receipts on, the invoice is still issued and its receipt is **failed: no active
  printer**.
  After adding the printer, print a copy.

## Company logo on receipts and tickets

Admins upload the company logo under **Settings → Business details → Logo** (PNG, JPEG, or WebP, at most 5 MB; change
`add-business-logo`). The A4 invoice PDF always shows a logo that is set. On paper it prints only where it is switched
on; both switches are **off by default** and apply to all printers:

- **Logo on receipts** (shown while **Invoices** is on): invoice receipts start with the logo, above the business
  name. The switch is stored with each invoice, so a copy prints like the original even after the switch or the logo
  changed.
- **Logo on tickets** (available with any features): kitchen, bar, and STORNO tickets print the logo directly below
  the ticket number. Whether a ticket has the logo is decided when it is created: a reprint, a ticket moved to another
  printer, or a ticket waiting for paper prints as it was created.

The printer prints the logo in black and white, centered, at most 48 mm wide and 25 mm high. Colours and grey are
turned into dots, so thin lines and pale colours may look poor: upload a **black-and-white version** with clear shapes
for the best result. Switch one of the switches on and press **Test print** under **Printers** to check the quality;
the test ticket shows the logo while a logo is set and either switch is on. Each logo adds about 13 KB to a ticket;
the festival load test passes with the logo on every ticket, but the logo also uses paper on every ticket.

Replacing or removing the logo affects only invoices and tickets created afterwards. Old logo files stay on the server
so old invoices and reprints keep their logo. If a logo file is missing (for example after a manual cleanup), the PDF,
receipt, or ticket is printed without it and the server logs a warning.

## Troubleshooting

| Status and message | Meaning | What to do |
|---|---|---|
| pending: printer offline | The server cannot reach the printer; nothing printed | Check power, cable/WiFi, and the IP (status sheet). Waiting tickets print by themselves once it is reachable |
| pending: paper end | Paper roll is empty; nothing printed | Insert a new roll. Waiting tickets print by themselves |
| pending: cover open | Printer cover is open; nothing printed | Close the cover. Waiting tickets print by themselves |
| unclear: no answer from printer; check the ticket and reprint if needed | Unclear whether it printed | Check at the printer; reprint only if the ticket is missing |
| unclear: cutter error / mechanical error / printer timeout ... | The printer reported an error while it may have been printing | Fix the printer, check the pile, reprint only if the ticket is missing |
| unclear: system restarted while printing ... | The backend stopped while the ticket was at the printer | Check the pile; reprint only if the ticket is missing |
| failed: no printer configured | No active printer for this type (or no receipt printer in a salon) | Add or activate the printer under Printers, then reprint (receipts: print a copy) |
| failed: no active printer | The printer was inactive when the ticket was queued, or its waiting tickets were discarded when it was deactivated | A reprint goes to the same printer: activate it, then reprint |
| failed: printer was deleted | The printer's waiting tickets were discarded when it was deleted | The ticket cannot be reprinted; pass the order on by hand. Redirect instead of discarding to keep tickets printing |
| failed: device ID not found on the printer | Device ID in the app does not match the printer | Correct the device ID (step 6), then reprint |
| failed: ePOS-Print is not enabled on the printer | The printer answered 404 | Enable ePOS-Print (step 5), then reprint |
| unclear: paper end while printing ... | An ESC/POS or USB printer ran out of paper while the ticket was being sent | Insert paper, check the pile, reprint only if the ticket is missing |
| offline: print bridge not connected | No device has shown the Print bridge screen for this USB printer in the last 15 seconds; its tickets wait | Open **Print bridge** on the device the printer is plugged into and keep it visible. Waiting tickets then print by themselves |
| offline: USB printer not connected | The bridge runs, but the printer is not plugged in, switched off, or held by another program | Check power and the USB cable; see the computer notes under *USB printers* |
| unclear: print bridge stopped while printing ... | The Print bridge screen was closed or lost the connection after it took the ticket | Check the pile; reprint only if the ticket is missing |
| unclear: USB connection lost while printing ... | The USB cable was pulled or the printer switched off while the ticket was sent | Check the pile; reprint only if the ticket is missing |
| Test print: no answer from print bridge | The bridge took the test ticket but did not report within 25 seconds | Check the Print bridge screen and the printer, then try again |
| Print bridge: "This printer was deleted or paired with another device" | The printer was deleted, or paired with another device | Press **Remove from this device**; pair again if this device should print it |

### Printer not found

The search does not list a printer, or lists a configured printer as *Not answering*:

1. **Check the one address**: enter the printer's IP (from its status sheet) in the search field and search. The
   result says *no connection* (nothing at that address, or it is blocked), *no answer in time*, *not an Epson
   printer*, or *ePOS-Print off*.
2. **Power saving / WiFi**: a printer waking from power saving can take a few seconds to answer. Search again; if it
   then appears as "answered slowly", it is fine. Turn off deep sleep in the printer's web configuration if it keeps
   happening.
3. **Address changed**: the router gave the printer another address. Reserve a fixed IP in the router (printer
   setup, step 2) and correct the address under Printers.
4. **ePOS-Print or device ID**: enable ePOS-Print (step 5) and check the device ID `local_printer` (step 6).
5. **Server on a Mac**: macOS lets a program reach devices in the local network only with the permission *Local
   Network* (System Settings → Privacy & Security → Local Network). If the server is started from an IDE or terminal
   without it, every printer is *no connection* and tickets stay *printer offline*, although other apps print. Turn
   the permission on for the program that starts the server (e.g. IntelliJ IDEA) and restart the server.
6. **Wrong network**: the result names the network searched. If it is not the printers' network (e.g. with Docker
   Desktop), enter the printers' network.

## Hardware test

Run the test print on a real TM-m30III, check that umlauts (ä, ö, ü, é) print correctly, the cut, and readability,
and try paper end and cover open. Record the results and photos of the test tickets here. If umlauts print wrong, the
ticket text needs a different code page or transliteration (design D3, Risks).

| Check | Result | Date |
|---|---|---|
| Printing over ePOS (test print, tickets, receipt) | OK, after the HTTP/1.1 fix (`fix-epos-http-version`) | 2026-11-30 |
| Umlauts and accents (test print line `ä ö ü Ä Ö Ü é è à ç`) | OK, printed cleanly; no code page change needed | 2026-11-30 |
| Cut | open | |
| Readability (font size, layout) | open | |
| Paper end | open | |
| Cover open | open | |
| Photos of the test tickets | open | |

**Custom TD80 (ESC/POS, change `add-escpos-printers`), 2026-12-07:** with code page 858 (`ESC t 19`) umlauts printed
wrong. A scan of the code pages showed that after `FS .` (leave Chinese/Kanji mode) PC850 (`ESC t 2`) and PC437 print
ä, ö, ü, é correctly, and that no page tested prints both € and umlauts. Tickets therefore use PC850 and print € as
"EUR"; the retest printed all characters correctly.
