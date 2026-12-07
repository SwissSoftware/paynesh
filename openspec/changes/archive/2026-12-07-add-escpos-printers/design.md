# Design

## Context

See proposal.md – Why. Current state:

- `printer` (V8 and later) has `address`, `device_id`, switches, `last_ticket_no`. All printers are Epson ePOS-Print.
- `PrintWorker.drain` takes the oldest pending job per printer (`findNextPending`), calls `jobs.startAttempt` (status `printing`), sends with `EposClient.print`, and maps `EposClient.Result` (`Printed`, `NotPrinted`, `Unclear`, `Failed`) to printed / wait with backoff / unclear / failed. `recoverInterrupted` marks jobs left in `printing` unclear at startup.
- `PrinterStatusMonitor` keeps `PrinterState` per printer in memory, from worker results and from a TCP reachability check of idle printers every 10 s.
- `TicketRenderer.WIDTH = 48`; `Ticket` rows are normal, large, or image (logo ref); `MonoRaster.MAX_WIDTH = 384` dots.
- `DirectPrinting` (`pos.printing.direct=false` on hosted installations) blocks sending, status checks, test prints, and search.
- Test print is synchronous: `PrinterService.testPrint` → `EposClient.print` → HTTP answer.
- Auth: staff sessions with roles `admin`, `waiter`, `station`; `/admin/**` needs admin.
- App: Flutter for Android, iOS, and web (no desktop targets). `package:web` is already a dependency. Production web is served over HTTPS by Caddy; dev on `http://localhost` (WebUSB needs a secure context; localhost counts).
- Verified 2026-12-07: TD80 (USB class 7/1/2, bidirectional) prints ESC/POS `ESC @`, `ESC a`, `GS !`, `ESC E`, `ESC d`, `GS V 65 0` correctly, 48 columns at 80 mm.

## Goals / Non-Goals

**Goals:**
- ESC/POS network and USB printers with every print kind and the existing job guarantees (order, no automatic duplicates, unclear, waiting).
- One ESC/POS encoder on the server; bridges only move bytes and read status.
- USB bridge in the web app (Chrome/Edge, WebUSB) and the Android app.

**Non-Goals:**
- iOS bridge; bridge in the background or with the app closed; serial printers; cash drawer; printer-specific code pages beyond one Western European table; multiple server instances per installation.

## Decisions

### D1: Printer connections and transports on the server
`printer` gets `connection` (`epos` | `escpos` | `usb`), `port` (escpos), `paper_width` (80 | 58), the USB identity (`usb_vendor_id`, `usb_product_id`, `usb_serial`), and `bridge_token_hash`. `address` becomes nullable (required for `epos`/`escpos`, empty for `usb`). Existing rows become `epos`, 80 mm.

`EposClient.Result` moves to a shared sealed `PrintResult` (same four cases). A `PrinterTransport` interface (`PrintResult print(Printer, Ticket)`, `PrinterState status(Printer)`) is implemented by `EposClient` and the new `EscPosNetworkClient`; `PrintWorker` and `PrinterStatusMonitor` pick the transport by connection. `usb` printers are never dispatched by the worker: `findPrintersWithDueJobs` excludes them, and their jobs are claimed by the bridge (D5).

*Alternative:* render ESC/POS in the bridge. Rejected: two encoders (Dart and Java) would drift; the server already owns rendering and the logo raster.

### D2: ESC/POS encoder
`EscPosEncoder.encode(Ticket, PaperWidth, rasters)` → bytes:
`ESC @`, `FS .` (cancel Chinese/Kanji mode, which Chinese-capable clones start in; ignored by others), `ESC t 2` (code page 850: German/French/Italian letters), then per text row `GS ! 0x11` for large / `GS ! 0x00` for normal, the text encoded in CP850 with `€` written as `EUR` (CP850 has no euro sign) and other unmappable characters → `?`, `LF`; image rows as `GS v 0` raster, centered with `ESC a 1`, split into bands of at most 128 rows (small buffers on clones); finally `ESC d 3` and `GS V 65 0` (feed and cut, as verified on the TD80).

Paper width: `TicketRenderer` takes the printer's columns (80 mm → 48, 58 mm → 32) instead of the constant; the logo's maximum width becomes 384 dots on 80 mm and 256 on 58 mm. Rendering already happens per printer when a job is queued, so stored content matches the printer's width. Epson printers use the same columns.

### D3: ESC/POS network client
Per job: TCP connect to `address:port` (connect timeout `pos.printing.connect-timeout`, 3 s). Status before sending with `DLE EOT 1`, `2`, `4` (one byte each, 1 s read timeout); a byte is valid when `(b & 0x93) == 0x12`.

| Status bit | Meaning |
|---|---|
| n=1 bit 3 | offline |
| n=2 bit 2 | cover open |
| n=2 bit 5 / n=4 bits 5–6 | paper end |
| n=4 bits 2–3 | paper near end (prints anyway) |

- Connect fails → `NotPrinted("printer offline")`. Cover open / paper end / offline → `NotPrinted(reason)` without sending.
- No valid status answer (some printers do not answer on TCP) → send anyway; status `UNKNOWN`.
- Write all bytes, flush, then ask `DLE EOT 4` again: error-free → `Printed`; paper end now → `Unclear("paper end while printing")`; I/O error after the first byte was written → `Unclear(no answer)`.

ESC/POS has no "this document was printed" answer like ePOS; "all bytes accepted and no error afterwards" is the closest and is documented as such. Idle status check: the same three status requests every 10 s (replaces the plain TCP check for `escpos`).

### D4: Pairing and bridge credentials
Adding or re-pairing a `usb` printer (`POST /admin/printers`, `POST /admin/printers/{id}/pair`) returns a random 32-byte `bridgeToken` once; the server stores only its SHA-256. The device stores the token with the printer id and USB identity (web: `shared_preferences`/localStorage; Android: `flutter_secure_storage`). Pairing again replaces the hash, so the old device gets 401. Deleting the printer removes the hash.

Bridge requests carry `Authorization: Bridge <token>`. A security filter resolves the token to a `BridgePrincipal(printerId)` that may only call `/bridge/**`; the controller only serves that printer. No staff session is needed, so the bridge screen survives restarts and does not depend on the `stations` feature.

*Alternative:* use a station login. Rejected: stations are optional (feature flag), expire with sessions, and a station sees more than a bridge needs.

### D5: Bridge protocol (short polling)
- `POST /bridge/poll` with `{status, statusDetail}` every 2 s per paired printer. Answer: `{job: {id, attempt, data (base64 ESC/POS)} | null, test: {id, data} | null, removed: false}`. When a job is due, the poll claims it in the same transaction as the worker would (`findNextPending`, respecting `next_attempt_at`, then `startAttempt`, which also sets the new column `print_job.claimed_at`). At most one claimed job per printer.
- `POST /bridge/jobs/{id}/result` with `{attempt, outcome: PRINTED | NOT_SENT | UNCLEAR, reason, status}` → `markPrinted` / `waitFor(reason, backoff)` / `markUnclear(reason)`. Accepted only if the job is still `printing` with that attempt; otherwise 409 (logged, no change).
- `PrintScheduler` marks `usb` jobs `printing` with `claimed_at` older than 60 s as unclear "print bridge stopped while printing". `recoverInterrupted` at startup skips `usb` jobs younger than 60 s, so a server restart does not turn a running bridge job unclear.
- A deleted or re-paired printer answers 401; the bridge shows "printer removed or paired elsewhere" and stops polling it.

*Why short polling:* 2 s latency is fine for kitchen tickets, and it doubles as heartbeat. Long polling or WebSockets would need async request handling and proxy settings in Caddy for little gain.

### D6: Bridge outcome rules on the device
Per job the bridge: (1) reads status (`DLE EOT 1/2/4` over the bulk IN endpoint, 1 s timeout; no IN endpoint or no answer → unknown); offline/cover/paper end → `NOT_SENT(reason)`. (2) Writes the data in chunks of 4 KB; any transfer error after the first chunk → `UNCLEAR`, before → `NOT_SENT("printer offline")`. (3) Reads `DLE EOT 4`; paper end → `UNCLEAR("paper end while printing")`, else `PRINTED`. The status table is implemented in Dart and Java; both test suites use the same byte vectors.

### D7: Status of bridge printers
Each poll reports the state; `PrinterStatusMonitor` stores it for `usb` printers instead of checking itself. No poll for 15 s → `OFFLINE` with detail "print bridge not connected". `PrinterStatusMonitor.Status` gets an optional `detail`, shown by the admin and station views.

### D8: Test print through the bridge
`POST /admin/printers/{id}/test` for a `usb` printer: if the last poll is older than 15 s → `{success:false, error:"print bridge not connected"}` at once. Otherwise an in-memory `BridgeTestPrints` slot holds the encoded test ticket and a `CompletableFuture`; the next poll returns it as `test`, the bridge reports via `POST /bridge/tests/{id}/result`, and the admin request waits at most 25 s (then "no answer from print bridge"). In-memory is fine: one server process per installation (Non-Goals), and a lost test print is simply retried by the admin.

### D9: USB access in the app
A Dart interface `UsbPrinterPort` (`list()`, `requestNew()`, `open(UsbIdentity)`, `write(bytes)`, `read(n, timeout)`, `close()`), selected by conditional import:
- **Web:** WebUSB via `package:web` interop. `navigator.usb.getDevices()` lists already allowed printers; "USB printer on this device" calls `requestDevice({filters: [{classCode: 7}]})` (browser chooser, needs a user tap). Open, `selectConfiguration(1)`, claim the interface with class 7, use its bulk OUT/IN endpoints. Offered only when `navigator.usb` exists.
- **Android:** Kotlin `MethodChannel('paynesh/usb')` with `UsbManager`: list devices with an interface of class 7, `requestPermission`, `openDevice`, `claimInterface(force)`, `bulkTransfer` out/in with timeouts. `uses-feature android.hardware.usb.host` (not required, so phones without USB host still install).
- **iOS / others:** a stub that reports "not supported".

A device is matched to its paired printer by vendor id, product id, and serial (serial may be empty on cheap printers; then the first device with the same vendor/product).

### D10: Bridge screen and entry
Route `/bridge`, available when the device holds at least one bridge token: the login screen shows "Print bridge" (no PIN), and the admin printer page offers "Open print bridge" after pairing. The screen runs one loop per paired printer (D5/D6), keeps the display awake (`wakelock_plus`, as the station does), shows status, waiting count (from the poll answer), last result, and reconnects with backoff when the server is unreachable. Browsers throttle hidden tabs: the screen warns when it is hidden ("keep this tab visible") and the docs recommend a dedicated window/kiosk.

### D11: Finding ESC/POS printers
`PrinterDiscovery.probe` additionally connects to port 9100 and sends `DLE EOT 1`, concurrently with the HTTP probe in the same slot, so a pass does not take longer. A valid status byte → state `ESCPOS_READY` unless the HTTP probe found ePOS (`READY`/`EPOS_OFF`), so Epson printers are listed once. The search result gains the state and the app's "Add" prefills connection `escpos`, address, and port 9100. USB printers are listed on the device itself (D9), not by the server.

### D12: Hosted installations
`DirectPrinting` keeps blocking `epos`/`escpos` sending, status checks, test prints, and search. `/bridge/**` and test prints of `usb` printers are allowed on hosted installations.

## Risks / Trade-offs

- [WebUSB on Windows: the built-in `usbprint` driver claims class-7 devices, so Chrome cannot open them] → Docs: use the Android app, or install the WinUSB driver for that printer (Zadig), which removes it from Windows printing. Mac and Linux need no driver; on the Mac, remove CUPS queues that hold the device (e.g. the `TD80_test` queue created during analysis).
- [Hidden browser tabs are throttled, the bridge slows to one poll per minute] → Visibility warning on the screen, kiosk recommendation; the 60 s claim timeout keeps jobs safe (unclear rather than lost).
- ["Printed" for ESC/POS means "accepted without error", not confirmed on paper] → Status check after sending; documented; paper end during printing becomes unclear.
- [Code page numbering differs between clones] → Verified in task 2.4 (2026-12-07) on the TD80: `ESC t 19` (PC858 by the Epson numbering) and `ESC t 16` (WPC1252) print wrong letters, `ESC t 2` (PC850) and `ESC t 0` (PC437) after `FS .` print ä ö ü Ä é è à ç correctly; no tried page printed € together with ä. So the encoder uses PC850, which Epson printers number the same way, and prints € as "EUR" (amounts are in CHF anyway). A per-printer code page setting stays out of scope until a printer needs it.
- [USB disconnect during a transfer] → `UNCLEAR`, as specified; reconnect handled by re-opening the device on the next job.
- [Bridge token on a shared PC] → Grants only printing for that printer; re-pairing or deleting revokes it.
- [Polling load: 0.5 requests/s per USB printer] → Negligible for a restaurant (a few printers).

## Migration Plan

- Flyway migration: new printer columns with defaults (`epos`, 80) and `print_job.claimed_at`; existing printers and jobs unchanged.
- Deploy backend and app together; older apps show USB/ESC/POS printers in the list but cannot edit their connection (the form keeps unknown fields).
- Rollback: previous build; the new columns are ignored by it, but `usb`/`escpos` printers would then be treated as Epson and fail. Delete or deactivate them before rolling back.
