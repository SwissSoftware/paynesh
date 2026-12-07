# Design

## Context

See proposal.md – Why. Current state (from change `add-printer-discovery`, archived 2026-12-01):

- `PrinterDiscovery.probeAll` probes `.1`–`.254` on virtual threads, at most 64 at a time (`PARALLEL`), with `CONNECT_TIMEOUT` 400 ms, `REQUEST_TIMEOUT` 2 s, ePOS `timeout=1000`, exactly one attempt. Every exception (including `HttpConnectTimeoutException`) means "not a printer".
- `DiscoveryNetwork.resolve` picks the network from the `network` field, else from `X-Forwarded-For` / remote address; loopback, IPv6 and public addresses end in the field error "Enter the network to search". The app's search dialog starts a search on open with an empty field, so on `localhost` the first thing the admin sees is that error.
- `EposClient` (printing, test print, status) is not affected: 3 s connect timeout, retries with backoff in `PrintWorker`.

Measurements on 2026-12-07 (dev Mac at 192.168.1.104, five Epson printers, JDK 21 `HttpClient` with the same settings as `PrinterDiscovery`):

| Setup | Missed printers per run |
|---|---|
| Each printer alone | 0 (100–350 ms) |
| 64 parallel, 400 ms connect | 3, 1, 1 (always `HttpConnectTimeoutException`) |
| 64 parallel, 1500 ms connect | 1, 0 |
| 16 parallel, 400 ms connect (warm ARP cache) | 0 |

Single successful connects inside a scan took up to ~810 ms. Unused addresses mostly fail fast (host down / ARP negative cache), so the whole scan took 0.3–1.7 s, except one run at 6 s.

## Goals / Non-Goals

**Goals:**
- A ready printer that accepts a connection within ~3 s is found in every search.
- Worst-case search of one /24 stays under 15 s; the typical case stays a few seconds.
- Local single-machine setup (app on `localhost`) searches the right network without typing.

**Non-Goals:**
- No broadcast discovery (Epson ENPC UDP 3289, SNMP, mDNS): still does not leave the Docker bridge (see archived design D1). Paymash likely uses the Epson SDK's broadcast discovery; this is the main reason it finds printers that a unicast scan with tight timeouts misses, but reliable unicast is enough.
- No change to printing, the status monitor, or stored printer data.
- No periodic background search.

## Decisions

### D1: Two-pass probing
Pass 1: all targets, at most 32 in parallel, connect timeout 1000 ms, request timeout 2 s. Each probe returns one of `FOUND(state, hint)`, `NOT_PRINTER` (HTTP answer that is not ePOS / not Epson), `REFUSED` (connection refused, host down, no route), or `TIMED_OUT` (connect or request timeout).
Pass 2: the `TIMED_OUT` addresses of configured printers and of a single checked address always; the other `TIMED_OUT` addresses only if at most 16 (`RETRY_ALL_UP_TO`) of them timed out. At most 8 in parallel, connect timeout 3000 ms (same as `EposClient`), request timeout 3 s. A printer found here counts toward `retried`.

*Adaptive (decided during apply, 2026-12-07):* in the dev network 164 of 254 addresses time out instead of being refused. Retrying them all made every search last the full 15 s deadline although pass 1 alone found all five printers in 5 of 5 runs. With the limit, the same network searched in 2–7 s with all five printers found every time; networks whose unused addresses are refused still get the full retry.

*Why:* The measurements show that the misses are connect timeouts of live printers; lower parallelism reduces ARP contention, and a second, patient attempt catches printers waking from power saving without making every unused address wait 3 s. Unused addresses on the local /24 usually fail with "host down" (→ `REFUSED`) and are not retried.
*Bound:* pass 1 ≤ ceil(254/32) × 2 s ≈ 16 s in theory, but connect failures dominate; to guarantee the 15 s limit, the search has an overall deadline of 15 s: probes still running at the deadline are cancelled and counted as `TIMED_OUT`, and pass 2 gets whatever time is left (at least 3 s reserved by starting pass 2 no later than 12 s).
*Alternatives:* (a) only raise the connect timeout to 1500 ms – still missed a printer in measurement; (b) retry every failed address – doubles time on networks where unused addresses time out instead of failing fast; (c) broadcast discovery – see Non-Goals.

Constants stay package-private in `PrinterDiscovery` so tests can shrink them (as today).

### D2: Configured printers are always probed
`PrinterDiscovery.search` receives, in addition to the network hosts, the hosts of all configured printers (via `Printer.host(address)`, deduplicated, port kept if configured). They go through the same two passes. A configured printer that ends `REFUSED` or `TIMED_OUT` is returned with state `NO_ANSWER` (new enum value) so the admin sees it; other addresses with those outcomes are still omitted. Sort order: searched network by last octet, then other configured addresses by string.

*Why:* The most common question is "does paynesh reach my configured printers?"; the search becomes the place to answer it in one click.

### D3: Single-address check
`DiscoveryNetwork.resolve` returns a `Target` instead of a string: either `Network("192.168.1")` or `Single("192.168.1.107")`. A full private IPv4 address in the `network` field yields `Single`; validation errors stay on the `network` field with the message "Enter a private network (e.g. 192.168.1) or a printer address (e.g. 192.168.1.107)".
For `Single`, the search probes only that address (two passes) and always returns it, with state `READY`, `EPOS_OFF`, or `NO_ANSWER`/`NOT_EPSON` and a `reason`: `no connection`, `no answer in time`, `not an Epson printer`.
The response field `network` holds the address for a single check; a new `kind` field (`NETWORK` | `ADDRESS`) tells the app which one.

### D4: Loopback client → server's own network
When the resolved client address is loopback (`127.0.0.0/8`, `::1`, `0:0:0:0:0:0:0:1`), `DiscoveryNetwork` asks a new `LocalNetworks` component for candidate networks: all `NetworkInterface`s that are up, not loopback, not virtual, not point-to-point (excludes VPN `utun*`), with a private IPv4 address and prefix length ≥ 16; names starting with `docker`, `br-`, `veth`, `bridge`, `vmnet`, `vboxnet` are skipped. Their /24 networks (first three octets) are deduplicated.
- One candidate → search it.
- Several → field error "Enter the network to search, e.g. 192.168.1 or 10.0.5" listing all candidates.
- None → today's error.

`LocalNetworks` is a Spring bean so tests replace it. In the Docker production setup the client is never loopback (requests arrive via Caddy with `X-Forwarded-For`), so the behavior there does not change.

*Alternative:* always use the server's interfaces. Rejected (as in the archived D3): inside Docker they show only the bridge network.

### D5: API changes (backward compatible)
`POST /admin/printers/discover` response:
```
{ network, kind: NETWORK|ADDRESS, durationMs, retried,
  printers: [{ address, state: READY|EPOS_OFF|NO_ANSWER|NOT_EPSON, hint, reason, configuredPrinter }] }
```
`NO_ANSWER` appears only for configured printers or single-address checks; `NOT_EPSON` only for single-address checks. Old apps ignore unknown fields; the app is deployed together with the backend, and task 5.1 makes the app tolerate unknown states.

### D6: App
- Network field hint: "This device's network, e.g. 192.168.1, or one printer address".
- `NO_ANSWER` rows: "Not answering" in the error color, with the configured printer's name if any and the reason; `NOT_EPSON` rows: the reason.
- Summary adds "(n answered slowly)" when `retried > 0`.
- A field error that lists networks shows them as tappable chips that fill the field and search.

## Risks / Trade-offs

- [Searches get slower on networks where unused addresses time out instead of failing fast (e.g. some Wi-Fi setups or routed subnets)] → Hard 15 s deadline; the UI already shows a progress indicator and "nothing is printed".
- [Probing configured printers outside the network extends the scan beyond one /24; configured addresses are not restricted to private ranges today] → Only addresses an admin configured, and D2 skips hosts that are not private IPv4 or resolve to non-private addresses, so the server still never probes outside the restaurant.
- [`NetworkInterface` flags differ per OS (macOS `utun`, Linux `tun`/`wg`)] → Name-prefix denylist plus `isPointToPoint`/`isVirtual`; unit-tested with a fake `LocalNetworks`, manually verified on the dev Mac (task 4.3).
- [Still flaky if a printer needs > 3 s to accept a connection] → Then printing is affected too (`EposClient` uses 3 s); the single-address check shows "no answer in time" and the docs explain power-saving and IP reservation.

## Migration Plan

- No database change. Deploy backend and app together. Rollback: previous build.
