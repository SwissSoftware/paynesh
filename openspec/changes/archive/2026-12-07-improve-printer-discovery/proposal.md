# Proposal

## Why

The printer search misses printers that are online and usable. Measured on 2026-12-07 in the dev network with five Epson printers (192.168.1.100, .106, .107, .110, .111): every printer answered the exact discovery request when asked alone (100–350 ms), and Paymash printed to all of them, but a search run the way `PrinterDiscovery` runs it (254 addresses, 64 in parallel, 400 ms connect timeout, one attempt) missed 3, 1, 1, 1 and 0 of the five printers in five runs. The failures were all `HttpConnectTimeoutException` after 400 ms: single connects to these printers take up to ~800 ms when a printer wakes from power saving or while 64 parallel connects compete for ARP resolution. One attempt with a 400 ms limit is too tight, so the result is random.

A second, smaller problem shows up when the admin uses the app on the same machine as the backend (`http://localhost:8081`, the local dev and single-machine setup): the client address is loopback, so the search cannot pick a network and only answers "Enter the network to search", although the server knows its own LAN.

## What Changes

- The search no longer drops a printer because its first connect was slow: longer connect timeout, lower parallelism, and a second pass that re-probes every address whose first attempt timed out.
- Addresses of configured printers are always probed in the search, even when they are outside the searched network, so the admin sees at a glance whether each configured printer answers.
- When the admin's device is the server itself (loopback), the search uses the server's own private LAN network instead of asking for one. With several candidate networks it asks, naming them.
- The admin can enter a single address (e.g. `192.168.1.107`) in the search field to check one printer; the result then also explains why an address is not a printer (no connection, timed out, not ePOS-Print).
- The search result tells how many addresses only answered on the second pass, so slow printers are visible.
- `docs/printing.md` gets a troubleshooting section for "printer not found".

No change to printing, routing, retries, or the status monitor; those already use a 3 s connect timeout with retries.

## Capabilities

### New Capabilities

(none)

### Modified Capabilities

- `ticket-printing`: "Network searched for printers" is modified (loopback falls back to the server's own network); new requirements "Slow printers are found", "Configured printers are always checked", and "Check a single printer address".

## Impact

- Backend: `PrinterDiscovery`, `DiscoveryNetwork`, `DiscoveryTargets`, `PrinterAdminController` (`POST /admin/printers/discover`: body field `network` also accepts a full address; response gains `retried` count and per-address `reason` for single-address checks). Backward compatible for existing clients.
- App: `printers_api.dart`, search dialog in `printers_screen.dart` (hint text, single-address result, slow-printer note).
- Tests: `PrinterDiscoveryTest`, `DiscoveryNetworkTest`, `PrinterDiscoveryAdminTest`, `app/test/printing_test.dart`, `app/test/printers_api_test.dart`.
- Docs: `docs/printing.md`.
- Search duration: typically still a few seconds; worst case bounded at about 15 s (was ~4 s).
