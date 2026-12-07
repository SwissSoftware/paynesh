# Tasks

## 1. Printer connections and paper width (backend + app form)

- [ ] 1.1 Add Flyway migration `V23__printer_connections.sql`: `printer.connection` (`epos`|`escpos`|`usb`, default `epos`), `port`, `paper_width` (80|58, default 80), `usb_vendor_id`, `usb_product_id`, `usb_serial`, `bridge_token_hash`, `address` nullable with a check (required unless `usb`); `print_job.claimed_at`. Extend `Printer`, `PrinterRepository`, and `PrinterService.PrinterInput`; verify with a migration test that existing printers read back as `epos`/80 and with `PrinterAdminTest` cases for creating each connection (escpos without port → 9100, usb without address accepted, epos without address → 400)
- [ ] 1.2 Extend `PrinterAdminController` views and requests (`connection`, `port`, `paperWidth`, `usb` identity; no token in list views) and the OpenAPI descriptions; verify with `PrinterAdminTest` JSON assertions
- [ ] 1.3 Extend the app's printer model and form (`printers_api.dart`, `_PrinterFormDialog`): connection selector (Epson ePOS / ESC/POS network / USB on a device, the last only via pairing, see 6.x), port field, paper width; keep unknown fields when editing; verify with `printers_api_test.dart` and widget tests in `printing_test.dart`

## 2. ESC/POS encoding and paper width

- [ ] 2.1 Introduce shared `PrintResult` (moved from `EposClient.Result`) and `PrinterTransport`; `EposClient` implements it; `PrintWorker`/`PrinterStatusMonitor` select the transport by connection and skip `usb` printers in `findPrintersWithDueJobs`; verify the existing `PrintWorkerTest`, `EposClientTest`, `PrinterStatusTest` stay green and a new test shows a `usb` printer's jobs are not dispatched by the worker
- [ ] 2.2 Make `TicketRenderer` columns and the logo's maximum width depend on the printer's paper width (48/384 for 80 mm, 32/256 for 58 mm); verify with `TicketRenderingTest` cases for a 58 mm receipt (no row > 32 characters, prices right-aligned) and unchanged 80 mm output
- [ ] 2.3 Implement `EscPosEncoder` per design D2 (init, CP858, large/normal, raster bands ≤ 128 rows, feed and cut); verify with byte-level unit tests for a ticket with large number, umlauts (ä ö ü é è à €), unmappable character → `?`, and a logo raster split into bands
- [ ] 2.4 Verify on the TD80 (Mac, existing CUPS queue `TD80_test`, `lp -o raw`) that an encoded test ticket prints with correct umlauts, € sign, large rows, logo, and cut; record the result in the PR; if umlauts fail, stop and update design D2/spec "ESC/POS ticket content" before continuing

## 3. ESC/POS network printers (backend)

- [ ] 3.1 Implement `EscPosNetworkClient` per design D3 (connect, status bytes, send, status after send, outcome mapping) plus status table shared test vectors; verify with a `FakeEscPosPrinter` (TCP server on localhost) covering printed, offline (no listener), cover open, paper end before send, paper end after send → unclear, connection dropped mid-write → unclear, no status answer → sent
- [ ] 3.2 Wire it into `PrintWorker`, test print, and the idle status check (`PrinterStatusMonitor` uses `DLE EOT` for `escpos`); verify with an integration test: order → ESC/POS kitchen ticket printed with ticket number, and an idle printer reporting cover open shows `COVER_OPEN` within one check
- [ ] 3.3 Extend `PrinterDiscovery` with the concurrent port-9100 probe and state `ESCPOS_READY` (Epson listed once) per design D11; extend `FakeDiscoveryTargets`/fakes to point 9100 probes at localhost; verify with `PrinterDiscoveryTest` and `PrinterDiscoveryAdminTest` cases, and the app's "Add" prefill (connection, address, port 9100) with a widget test
- [ ] 3.4 Keep hosted rules: `escpos` sending, status, test print, and search blocked when `pos.printing.direct=false`; verify with `HostedPrintingTest`

## 4. Print bridge (backend)

- [ ] 4.1 Pairing: token creation on create/`POST /admin/printers/{id}/pair` (returned once, SHA-256 stored), removal on delete; verify with admin tests (token only in the create/pair answer, pair again invalidates the old token)
- [ ] 4.2 Bridge authentication filter (`Authorization: Bridge <token>` → principal limited to `/bridge/**` and its printer); verify with tests: valid token polls, wrong/old token → 401, bridge token on `/orders` → 401/403, staff session on `/bridge/poll` → 403
- [ ] 4.3 `POST /bridge/poll` (status report, claim oldest due job with `claimed_at`, ESC/POS data, waiting count) and `POST /bridge/jobs/{id}/result` (attempt check, printed / wait with backoff / unclear); verify with integration tests for in-order delivery of two orders, NOT_SENT paper end → waits and is claimed again after the pause, UNCLEAR, stale attempt → 409, reprint printed with "REPRINT"
- [ ] 4.4 Claim timeout (60 s → unclear "print bridge stopped while printing") in `PrintScheduler`, and `recoverInterrupted` skipping young `usb` claims; verify with `MutableClock` tests
- [ ] 4.5 Bridge printer status in `PrinterStatusMonitor` with `detail` ("print bridge not connected" after 15 s without poll), exposed in admin and station views; verify with tests for the 15 s switch and the station view
- [ ] 4.6 Test print relay (`BridgeTestPrints`, design D8) including "print bridge not connected" and 25 s timeout; verify with an integration test that polls from a simulated bridge while the admin request waits
- [ ] 4.7 Hosted installations: `/bridge/**` and `usb` test prints allowed with `pos.printing.direct=false`; verify with `HostedPrintingTest` ("USB printer on a hosted installation" scenario)

## 5. Bridge logic in the app (platform-independent)

- [ ] 5.1 `BridgeApi` (poll, job result, test result, `Authorization: Bridge`) and token store (web: shared_preferences, Android: secure storage); verify with `MockClient` tests
- [ ] 5.2 `UsbPrinterPort` interface, status-byte interpretation (same vectors as 3.1), and the per-printer bridge loop per design D6 (status → write in 4 KB chunks → status → report; reconnect with backoff; stop on 401); verify with unit tests using a fake port: printed, paper end before, error after first chunk → unclear, error before first chunk → not sent, 401 → stopped

## 6. USB transports and pairing UI

- [ ] 6.1 WebUSB implementation (`package:web` interop: getDevices, requestDevice with class 7, open/claim, bulk IN/OUT) behind a conditional import, offered only when `navigator.usb` exists; verify manually in Chrome on the Mac with the TD80 after removing the `TD80_test` CUPS queue: list, pair, print a test ticket
- [ ] 6.2 Android implementation: Kotlin `MethodChannel('paynesh/usb')` with `UsbManager` (list class-7 devices, permission, bulk transfers), manifest `uses-feature android.hardware.usb.host` (not required); verify manually on an Android device with an OTG adapter and the TD80: list, pair, print a test ticket
- [ ] 6.3 Printer page: "USB printers on this device" section (listed devices, "Add" opens the form with connection USB), "Pair again" on a `usb` printer, hint for unsupported browsers/iOS; verify with widget tests using a fake `UsbPrinterPort`
- [ ] 6.4 Print bridge screen and entry (route `/bridge`, login button without PIN when tokens exist, keep awake, per-printer status/waiting/last result, hidden-tab warning, removed-printer message); verify with widget tests using fake API and port

## 7. Documentation

- [ ] 7.1 Update `docs/printing.md`: printer connections, ESC/POS network printers (port 9100), USB printers with the print bridge (supported browsers, Android app, keep the screen visible, Windows WinUSB note, macOS CUPS note), paper width, troubleshooting rows for "print bridge not connected" and "print bridge stopped while printing"; and `docs/operations.md` for hosted installations; verify the steps against the app texts

## 8. Integration check

- [ ] 8.1 End-to-end on the dev setup: TD80 paired in Chrome on the Mac, bridge screen open, an order sent from the phone (adb reverse) prints a kitchen ticket within a few seconds; pulling the USB cable during a long receipt gives an unclear ticket; closing the tab gives "print bridge not connected"; then run `./mvnw verify` and `flutter test` green
- [ ] 8.2 Run `openspec validate add-escpos-printers --strict` and fix any findings

## Workflow follow-up

- Archive `improve-printer-discovery` before applying this change (its search changes are the base for task 3.3).
- Archive this change after review (`/opsx:archive`).
