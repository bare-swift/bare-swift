# Gate 52–53 Retrospective: the HTTP server package (swift-http-server)

**Date:** 2026-12-19
**Status:** Recommendation
**Author:** bare-swift project lead

This document reviews Phase 52 ([RFC-0050](../../rfcs/0050-http-server-package.md)) and Phase 53 (building swift-http-server 0.1.0), and records the next phases.

---

## Verdict at a glance

| # | Criterion | Status |
|---|---|---|
| 1 | All anchored deliverables shipped and merged, with CI green | ✓ PASS |
| 2 | RFC-0050 acceptance criteria (V1–V6) met | ✓ PASS, after one follow-up (item 2, V2) |
| 3 | At least one substantive design decision recorded | ✓ PASS: names and the waiting set (item 3) |
| 4 | CI integrity | ✓ PASS. Every PR merged on full green, macOS included |
| 5 | Next-phase anchor recorded | ✓ PASS: see item 5 |

---

## Item 1: Deliverables

| PR | What | Release |
|---|---|---|
| bare-swift#23 | RFC-0050 | accepted |
| swift-http-server#1 | `HTTPServer`: `Server.serve`, `Server.Request`/`Response`, `Options`, `Shutdown`; `Examples/` (Serve, Fetch, ServeLoad) | 0.1.0 |
| swift-http-server#2 | 431 for too many headers; head-limit edge tests | 0.1.1 (pending) |
| swift-http1#5 | `Examples/` removed; README points to swift-http-server | none (no library change) |
| bare-swift#25 | Index: swift-http-server 0.1.0 (63 packages) | |

bare-swift#24 has the index title but merged a branch head that was already on `main`, so it changed nothing; #25 carries the change. The cause was a stale remote branch from the RFC PR plus a push rejected by `--force-with-lease`, which the script did not stop on. Rule: stop on a failed push before opening a PR.

The package is 563 lines in five files (the examples' shared server code was 452), with 25 tests.

## Item 2: RFC-0050 acceptance criteria

| # | Criterion | Result |
|---|---|---|
| V1 | Every example test passes against the package | Met. The 17 example tests became the package's `ServeTests` and `ShutdownTests`; the examples keep 4 client tests |
| V2 | A test per D4 limit, and a request exactly at each limit | Met in 0.1.1. 0.1.0 tested the body limit at its edge but not the head limits; adding those found that `tooManyHeaders` was answered with 400 instead of the documented 431 (swift-http-server#2) |
| V3 | Shutdown under load; `begin(on:)` on a signal | Met. The load test is deterministic: the handler waits until draining has begun, so every request is in flight when `begin()` runs |
| V4 | Pipelining in order; nothing processed after a 413 | Met |
| V5 | No Foundation; DocC; TSan and ASan; full CI incl. macOS | Met. TSan 3× with 0 warnings |
| V6 | D6 numbers in the PR | Met (item 4) |

## Item 3: Design decisions

**Names.** D3 put `Request` and `Response` at the top level. The `HTTP` module already exports both, and any handler imports both modules, so every use would need qualifying. They are `Server.Request` and `Server.Response` instead. `Options` and `Shutdown` stay top level; nothing clashes.

**The waiting set.** The sweeper and `Shutdown` share one table of connections that are waiting: idle between requests, or partway through a head. Draining closes everything in it; the sweeper closes what has waited too long. Two rules came out of the bugs found while writing it:

1. *Every wait ends by leaving the table,* and a failed leave means someone else already closed the stream. The first draft checked membership instead of leaving. An idle entry then stayed behind while its request ran, and draining closed requests in flight. The shutdown tests caught it.
2. *Only a partial head registers.* Most heads arrive in one read. Registering on every request cost about 8% throughput; registering only when a head needs a second read costs nothing on the fast path.

**Error responses linger.** Closing a socket with unread input sends a reset, and the client sees `ECONNRESET` instead of the 408 or 413. `reject` shuts down the write side and discards input (≤1 MiB, ≤1 s) before closing.

**The head timeout lives in the reader, not the sweeper.** The sweeper can only close a stream; a 408 has to be written by the task that owns the connection. Partial heads read with a deadline (`withTimeout` on the remaining time), which only the slow path pays for.

## Item 4: Performance (RFC-0050 D6)

`ServeLoad 64 500`, development container, alternating order, 12 runs each:

| | mean | range |
|---|---|---|
| swift-http1 `Examples/` at main (Phase 51) | 64.4k req/s | 55–72k |
| swift-http-server 0.1.0 | 62.0k req/s | 57–68k |

About 4% lower on the mean, inside the spread of either. The package does more per request than the examples did (the head-timeout check, a body limit check), so this is the expected cost.

## Item 5: Open questions and next phases

RFC-0050's unresolved questions stay open: streaming bodies (wait for a user), a client package (wait for a consumer), several listeners (call `serve` per listener with a shared `Shutdown`).

1. **Phase 54: RFC-0051, WebSocket.** The next item in ecosystem Layer 18 that builds on what now exists: a sans-IO port of `tungstenite`'s protocol core (frames, masking, close handshake, Autobahn-style tests), and an upgrade hook in swift-http-server that hands the connection over after a 101. The RFC settles whether the hook is a handler return value or a separate `serve` mode.

**Not a phase: 1.0 for the HTTP leaves.** swift-httparse (first released 2026-12-18), swift-http and swift-httpdate (2026-12-19) all fail stability criterion S4 (no API change in the last 60 days) until mid-February 2027. Revisit them at the first gate after 2027-02-17.

2. **Phase 55: build it** (new repositories from Satish if the RFC picks any).

## Releases

- swift-http-server v0.1.0: tag requested from Satish (commit e0f1d58).
- swift-http-server v0.1.1 (commit acf177e; #2 merged): tag requested.
