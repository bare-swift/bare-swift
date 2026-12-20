# Gate 54–56 Retrospective: WebSocket (swift-sha1, swift-websocket, the upgrade hook)

**Date:** 2026-12-20
**Status:** Recommendation
**Author:** bare-swift project lead

This document reviews Phase 54 ([RFC-0051](../../rfcs/0051-websocket.md)), Phase 55 (swift-sha1 0.1.0 and swift-websocket 0.1.0) and Phase 56 (swift-http-server 0.2.0: the upgrade hook, `Examples/Echo` and Autobahn in CI), and records the next phases.

---

## Verdict at a glance

| # | Criterion | Status |
|---|---|---|
| 1 | All anchored deliverables shipped and merged, with CI green | ✓ PASS |
| 2 | RFC-0051 acceptance criteria (W1–W5) met | ✓ PASS |
| 3 | At least one substantive design decision recorded | ✓ PASS: the sans-IO read API and drain for upgraded connections (item 3) |
| 4 | CI integrity | ✓ PASS. Every PR merged on full green, macOS included; one macOS failure was fixed before merge (item 1) |
| 5 | Next-phase anchor recorded | ✓ PASS: see item 5 |

---

## Item 1: Deliverables

| PR | What | Release |
|---|---|---|
| bare-swift#29 | RFC-0051 | accepted |
| swift-sha1#1 | `SHA1`: port of `sha1_smol` 1.0.1 | 0.1.0 |
| swift-websocket#1 | `WebSocket`: sans-IO port of `tungstenite` 0.30.0 (frames, masking, UTF-8, close handshake, server and client handshake on swift-http types) | 0.1.0 |
| bare-swift#30 | Index: swift-sha1, swift-websocket (65 packages) | |
| swift-http-server#3 | Upgrade hook (`Response(switchingProtocols:upgrade:)`, `Server.Upgraded`), `Examples/Echo`, Autobahn job | 0.2.0 |

swift-websocket's first macOS run failed: the package declared macOS 14, and swift-http and swift-http1 need 15. Linux could not see it. Rule: a package's platform floor is the highest of its dependencies'; copy it from the dependency, not from an older template.

## Item 2: RFC-0051 acceptance criteria

| # | Criterion | Result |
|---|---|---|
| W1 | sha1_smol's 8 tests plus FIPS 180 vectors | Met (13 tests) |
| W2 | tungstenite's `src/` unit tests ported or listed | Met. 43 of 49 ported (as 42 tests); the 6 others are in EXCEPTIONS.md. The repository's socket tests are all ported over an in-memory pair |
| W3 | Added tests for what the port changes | Met. 20 added tests: every byte boundary, resumable writes, ping inside a fragmented message, UTF-8 split across fragments, limits at and over |
| W4 | No Foundation; DocC; TSan and ASan; full CI incl. macOS | Met |
| W5 | Autobahn fuzzingclient 1–10 pass; 12–13 listed as unsupported | Met. CI: 301 cases, OK 296, NON-STRICT 2, INFORMATIONAL 3, none failed. The same result locally |

## Item 3: Design decisions

**`feed` and `read` instead of `read(input) -> (used, message)`.** RFC-0051 D2 sketched the swift-http1 shape, where the caller keeps unconsumed bytes and offers them again. WebSocket frames can be 16 MiB, so offering them again means copying or re-scanning a growing buffer. The connection keeps its own input buffer instead: `feed(_:)` adds bytes, `read()` returns the next message or nil. The output side stays `write(into:maxBytes:)`, as in swift-http1.

**How an upgraded connection learns of a drain.** The handler is usually blocked reading the socket, so a flag it polls is not enough. On `Shutdown.begin()` the server shuts down the read side of every upgraded connection. The pending read returns end of stream, the handler sees `isDraining`, sends its goodbye (Echo sends close code 1001) and returns. The socket stays writable for that last frame. `serve` still waits for the handler. A `101` decided during a drain keeps `connection: upgrade` and ends the same way at once.

**The upgrade lives in the response, not in a separate mode.** A `Response` with status 101 and an `upgrade` closure is the whole API. `upgrade` is ignored for any other status, so a handler cannot take over a connection the client did not agree to switch.

## Item 4: Performance

The request path gained one status check. Gate 50–51 rule: measure against main on the same machine. `ServeLoad 64 500`, 6 alternating runs: main 64.2k req/s, 0.2.0 63.6k req/s, which is within noise. CI's Linux runner did 83k req/s on that run and macOS 31k; these vary more than 2× between runs and are not comparable across machines.

The Autobahn performance cases (9.x, up to 16 MiB messages) all passed in time. Nothing was tuned.

## Item 5: Open questions and next phases

RFC-0051's question 2 (a ready WebSocket session type instead of the raw stream) still waits for a second user: `Examples/Echo` has the loop, which is about 40 lines.

1. **Phase 57: RFC-0052, permessage-deflate (RFC 7692).** This is the remaining gap in Autobahn (cases 12–13) and in every browser's default offer. It needs swift-deflate to flush without finishing (sync flush, the `00 00 FF FF` tail) and to keep its window between messages (context takeover). swift-deflate 0.6 has streaming but neither of those. The RFC decides whether those land in swift-deflate (the natural home) and how `WebSocketConfig` negotiates the extension.
2. **Phase 58: build it**, with Autobahn 12–13 added to CI.

**Not a phase: 1.0 for the HTTP leaves.** Unchanged since gate 52–53: swift-httparse, swift-http and swift-httpdate are blocked by stability criterion S4 until about 2027-02-17. swift-sha1 and swift-websocket join that list from today.
