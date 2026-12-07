# Tasks

## 1. Reliable two-pass probing (backend)

- [x] 1.1 In `PrinterDiscovery`, replace the `Optional<Found>` probe result with an outcome type (`FOUND`, `NOT_PRINTER`, `REFUSED`, `TIMED_OUT`) that maps `HttpConnectTimeoutException`/`HttpTimeoutException` to `TIMED_OUT` and `ConnectException`/other `IOException` to `REFUSED`; verify with a unit test against a fake server that never accepts (timeout) and a closed port (refused)
- [x] 1.2 Implement pass 1 (32 parallel, 1000 ms connect, 2 s request) and pass 2 for `TIMED_OUT` addresses (configured/checked always, others only if ≤ 16 timed out; 8 parallel, 3000 ms connect, 3 s request) with an overall 15 s deadline (pass 2 starts no later than 12 s); keep timeouts package-private so tests can shrink them; verify with a `PrinterDiscoveryTest` case where a fake printer delays `accept` beyond the pass-1 timeout and is still found with `retried = 1`
- [x] 1.3 Add a test that a whole unused network (all targets refused or timing out with shrunk timeouts) finishes within the deadline and returns no printers; update `anUnusedNetworkIsSearchedQuickly` accordingly; run `mvn -q test -Dtest='PrinterDiscovery*'` green
- [x] 1.4 Manually verify against the real network: run the search 5× against 192.168.1 (192.168.1.100, .106, .107, .110, .111) and confirm all five are listed every time; note durations in the PR (2026-12-07: 5/5 runs found all five, 2.1–7.0 s)

## 2. Configured printers always checked (backend)

- [x] 2.1 Pass the hosts of all configured printers (via `Printer.host`, deduplicated against the network targets, private IPv4 or host names resolving to private IPv4 only) into the search from `PrinterAdminController.discover`; verify with `PrinterDiscoveryAdminTest`: a configured fake printer outside the searched network is listed as ready and "configured"
- [x] 2.2 Add state `NO_ANSWER` for configured printers whose outcome is `REFUSED`/`TIMED_OUT`, with `reason` "no connection" / "no answer in time"; sort network hosts by last octet, then other configured hosts; verify with an admin test where a configured printer points at a closed port

## 3. Single-address check (backend)

- [x] 3.1 Change `DiscoveryNetwork.resolve` to return `Target.Network` or `Target.Single`; accept a full private IPv4 address; update the validation message per design D3; verify with new `DiscoveryNetworkTest` cases (`192.168.1.107` → Single, `8.8.8.8` → 400, `192.168.1.256` → 400)
- [x] 3.2 For `Single`, probe only that address and always return it with `READY`, `EPOS_OFF`, `NO_ANSWER` or `NOT_EPSON` plus `reason`; add `kind` and `retried` to `DiscoveryView`; update the OpenAPI description on `discover`; verify with admin tests for ready, closed port, and a non-Epson fake web server

## 4. Loopback client uses the server's own network (backend)

- [x] 4.1 Add a `LocalNetworks` bean listing private IPv4 /24 networks of interfaces that are up, not loopback/virtual/point-to-point, and not named `docker*`, `br-*`, `veth*`, `bridge*`, `vmnet*`, `vboxnet*`; verify with a unit test of the filtering logic on fake interface data
- [x] 4.2 In `DiscoveryNetwork`, for loopback clients (`127.x`, `::1`, `0:0:0:0:0:0:0:1`) use the single candidate, or return the field error listing all candidates; verify with `DiscoveryNetworkTest` cases for one, two, and zero candidates, and that a non-loopback client is unaffected
- [x] 4.3 Manually verify on the dev Mac (en0 192.168.1.104, VPN utun4 172.31.29.73): opening the search dialog in the app on `localhost` searches 192.168.1.x without typing

## 5. App search dialog

- [x] 5.1 Extend `printers_api.dart` (`PrinterSearch`: `kind`, `retried`; found printer: `reason`, states `NO_ANSWER`, `NOT_EPSON`, unknown state tolerated); verify with `app/test/printers_api_test.dart`
- [x] 5.2 Update `_SearchDialog` in `printers_screen.dart` per design D6: new hint text, "Not answering" rows (error color, configured name, reason), `NOT_EPSON` rows with reason, "(n answered slowly)" in the summary, tappable network chips from a field error listing networks; verify with widget tests in `app/test/printing_test.dart` and `flutter test` green

## 6. Documentation

- [x] 6.1 Add a "Printer not found" troubleshooting section to `docs/printing.md` (check one address in the search, power saving / Wi-Fi wake-up, reserve the IP in the router, ePOS-Print enabled, device ID, app on the server machine searches its own network); verify the steps against the current dialog texts

## 7. Integration check

- [x] 7.1 Run backend (`mvn -q verify`) and app (`flutter test`) test suites green, then do one end-to-end search in the real network from the app on `localhost` and add a found printer; confirm a test print succeeds
- [x] 7.2 Run `openspec validate improve-printer-discovery --strict` and fix any findings

## Workflow follow-up

- Archive the change after review (`/opsx:archive`), which merges the delta into `openspec/specs/ticket-printing/spec.md`.
