# Gate 46–47 Retrospective: the HTTP/1.1 connection layer (swift-http, swift-http1)

**Date:** 2026-12-19
**Status:** Recommendation
**Author:** bare-swift project lead

This document reviews Phase 46 (swift-http) and Phase 47 (swift-http1 and its examples), both designed in [RFC-0048](../../rfcs/0048-http1-connection-layer.md). It answers the four questions RFC-0048 left for this gate.

---

## Verdict at a glance

| # | Criterion | Status |
|---|---|---|
| 1 | All anchored deliverables shipped and merged, with CI green | ✓ PASS |
| 2 | RFC-0048 acceptance criteria (H1–H2, U1–U5) met | ✓ PASS |
| 3 | At least one substantive design decision recorded | ✓ PASS: noncopyable typestate (item 3) |
| 4 | CI integrity | ✓ PASS. Both PRs merged on full green, macOS included |
| 5 | Next-phase anchor recorded | ✓ PASS: see item 6 |

**Overall:** Both phases pass. The gap the gate 43–44 retrospective found is closed: body framing, keep-alive and limits now live in a tested package instead of in each server.

---

## Item 1: Deliverables

| PR | Package | Release | Tests |
|---|---|---|---|
| bare-swift#14 | RFC-0048 | accepted | none |
| swift-http#1 | `HTTP`: `Method`, `StatusCode`, `Version`, `HeaderName`, `HeaderValue`, `HeaderMap`, `URI`, request and response heads. A port of `http` 1.6.0 | 0.1.0 | 161 |
| swift-http1#1 | `HTTP1`: `Reply<State>` (server) and `Call<State>` (client). A port of `ureq-proto` 0.7.2, plus `Examples/` (`Serve`, `Fetch`, `ServeLoad`) | 0.1.0 | 318, plus 12 in the examples |

## Item 2: RFC-0048 acceptance criteria

| # | Criterion | Result |
|---|---|---|
| H1 | `http` tests ported, including the header map fuzz test with a seeded generator | Met. `Extensions`, the panic/Miri tests and the hash-table internals are listed in EXCEPTIONS.md |
| H2 | No Foundation; DocC with warnings-as-errors; TSan and ASan; full CI incl. macOS | Met for both packages |
| U1 | All `ureq-proto` server and client tests ported, scenario tests included | Met. 298 crate tests; the few skips (an assertion-free test, generic `ArrayVec` tests, one `Request::builder` case) are in EXCEPTIONS.md |
| U2 | D6 limit tests and D7 smuggling tests | 15 limit tests and 11 smuggling tests. Every RFC 9112 §6.3 request shape is rejected. Repeated identical `Content-Length` values count as one, and in a response with both headers `Transfer-Encoding` wins, as §6.3 allows |
| U3 | `Examples/Serve` serves HTTPHello's routes, handles a chunked body, passes the load test | Met. Numbers are below |
| U4 | `Examples/Fetch` GETs from `Serve` in the same test run | Met, plus `Content-Length` and chunked `POST /echo` round trips |
| U5 | H2 for swift-http1 | Met |

**Load test** (`swift run -c release ServeLoad 64 500`, the same 32,000 keep-alive requests over 64 connections as HTTPHello's `HTTPLoad`):

| Where | Serve (swift-http1) | HTTPHello (gate 43–44) |
|---|---|---|
| Development container, three runs each, back to back | 58.7k / 64.2k / 69.1k req/s | 67.0k / 66.2k / 64.5k req/s |
| GitHub ubuntu-24.04, one run | 79.1k req/s, p99 1.30 ms | 58.3k at gate 43–44; 136.9k on swift-net's latest `main` run |
| GitHub macos-26, one run | 42.9k req/s, p99 2.92 ms | 62.7k at gate 43–44; 19.7k on swift-net's latest `main` run |

On the same machine, the two servers are within run-to-run noise of each other. The state machine costs nothing measurable at this load. Single CI runs vary by more than 2× for the *same* HTTPHello code (19.7k to 62.7k on macOS), so the macOS figure's 32% drop against the gate 43–44 number is runner noise, not a regression. RFC-0048 asks for an explanation of any drop over 30%; this is it. **For later gates:** compare servers on the same runner in the same job, or treat CI throughput as a smoke test only.

## Item 3: Design decision: noncopyable typestate works in Swift 6.4

RFC-0048 D4 chose `~Copyable` generic structs for the stages, with a class-and-runtime-check fallback. The fallback was not needed. What works:

- `public struct Reply<State>: ~Copyable` with constrained extensions (`extension Reply where State == ReplyState.RecvBody`) and `consuming func proceed()`.
- Noncopyable result enums (`RecvRequestResult`, `SendRequestResult`, …), matched with `switch consume result` or `guard case .x(let r)? = reply.proceed()`.

The limits found, and their workarounds:

1. `#expect` and `#require` cannot take a noncopyable value, nor a property read through one. Tests copy the property into a local first.
2. A noncopyable value cannot be consumed inside an escaping closure, so error-path tests use `do`/`catch` instead of a helper closure.
3. A `case` label with several patterns (`case .redirect, .cleanup:`) cannot match a noncopyable value yet. Use one label per case.
4. DocC cannot resolve ``` ``canProceed`` ``` inside a constrained extension of a generic type, because every stage has a member of that name. Use code voice for those links.

**Rule for the ecosystem:** typestate APIs are fine at the 6.4 floor. Write the tests against locals, not against the noncopyable values themselves.

## Item 4: Other findings

- **Hardening beyond the crate.** Chunk sizes are parsed strictly (the crate's `from_str_radix` would accept a leading `+`). A chunk size line without CRLF is rejected once it passes `maxChunkSizeLineBytes`, instead of buffering forever. `maxHeadBytes` rejects an oversized head before it completes. All three are listed in EXCEPTIONS.md as hardening.
- **The bug HTTPHello had is tested.** `SmugglingTests.chunkedBodyDoesNotLeakIntoNextRequest` and `ServeTests.chunkedRequestBodyThenNextRequest` send a chunked body that looks like a request line; both read it as body.
- **No change to swift-httparse was needed.** Partial redirect responses are parsed by cutting at the last line feed, as the crate does with `httparse`.
- **Pages must be enabled per repo.** swift-http's v0.1.0 release published, but its docs job failed with a 404 from `deploy-pages` because GitHub Pages was not enabled in the new repository. New repositories need Pages set to "GitHub Actions" before their first tag.

## Item 5: RFC-0048 unresolved questions

1. **A reusable serve package: not yet.** The two examples share one 39-line `Connection` type (a stream plus unconsumed bytes). The server loop is about 130 lines, the client about 100. That is still example-sized, and graceful shutdown, a `Date` header and timeouts are not in it yet. Revisit when one of those is added, or when a second consumer appears.
2. **`Span` overloads: deferred to 0.2.** The packages' floor is macOS 15, and `Span` there needs availability checks on Apple platforms. No profile points at copies: Serve matches HTTPHello, which already reads into a reused buffer.
3. **`HeaderValue` overloads in the header packages: no, for now.** swift-basic-auth, swift-bearer and swift-link-header are 1.0. Stability criterion S2 says every dependency of a 1.0 package is itself 1.0, and swift-http is 0.1. The overloads wait for swift-http 1.0. Until then, callers convert with `HeaderValue(_:)` and `string()`.
4. **Which `ureq-proto`:** 0.7.2, the newest 0.7.x at Phase 47 start. The README and NOTICE say so.

## Item 6: Next phases

1. **Phase 48: `swift-httpdate`**, a port of `httpdate` (ecosystem.md Layer 18, T1). Servers must send `Date` (RFC 9110 §6.6.1), and conditional requests and cookies parse it. It is small and self-contained, and it unblocks a `Date` header in `Examples/Serve`. Needs a repository from Satish.
2. **Phase 49: swift-net 0.2**, UDP first and then Unix domain sockets, as the gate 43–44 retrospective planned. Each brings its `async-io` tests back from EXCEPTIONS.md.

## Releases waiting on tags

- swift-http1 v0.1.0, on the `Release 0.1.0` commit on `main` (2cc4ad7).
- swift-http v0.1.0 is tagged and released. Its docs will publish once Pages is enabled and the docs job is re-run.
