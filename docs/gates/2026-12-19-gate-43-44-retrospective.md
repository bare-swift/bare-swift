# Gate 43–44 Retrospective: the I/O reactor (swift-poll, swift-net)

**Date:** 2026-12-19
**Status:** Recommendation
**Author:** bare-swift project lead

This document reviews Phase 43 (swift-poll) and Phase 44 (swift-net and the HTTPHello example), both designed in [RFC-0047](../../rfcs/0047-io-reactor-design.md). It answers the questions RFC-0047 left for this gate: `TaskExecutor` conformance, `Span` overloads and UDP for 0.2.

---

## Verdict at a glance

| # | Criterion | Status |
|---|---|---|
| 1 | All anchored deliverables shipped and merged, with CI green | ✓ PASS |
| 2 | RFC-0047 acceptance criteria (P1–P4, N1–N5) met | ✓ PASS |
| 3 | At least one substantive design decision recorded | ✓ PASS: the lock choice (item 3) and the executor question (item 5) |
| 4 | CI integrity | ✓ PASS. **macOS ran and gated both merges**, for the first time since Gate 37 |
| 5 | Next-phase anchor recorded | ✓ PASS: see item 6 |

**Overall:** Both phases pass. bare-swift can now open a socket. That was the largest gap left in the ecosystem.

---

## Item 1: Deliverables

| PR | Package | Release | Tests |
|---|---|---|---|
| swift-poll#1 | `Poll`: a port of `polling` 3.11.0 with epoll and kqueue backends | 0.1.0 | 24 on Linux (23 on macOS) |
| swift-net#1 | `Net`: `Reactor`, `TCPListener`, `TCPStream`, `SocketAddress` and `withTimeout`. Ports the TCP part of `async-io` 2.7.0 | 0.1.0 | 28, plus 3 in the example |
| bare-swift#11 | RFC-0047 | accepted | none |

## Item 2: RFC-0047 acceptance criteria

| # | Criterion | Result |
|---|---|---|
| P1 | `polling`'s Unix tests ported | All 19, in 8 files. Windows tests are listed in EXCEPTIONS.md |
| P2 | macOS CI green before merge | Met. The first macOS run of swift-poll found two bugs that Linux could not (below) |
| P3 | TSan and ASan green | Met for both packages |
| P4 | No Foundation or Dispatch; DocC passes with warnings-as-errors | Met |
| N1 | `async-io` TCP tests and `core::net` parser tests ported | 7 TCP tests and 9 parser tests |
| N2 | Cancel storm under TSan | 1,000 reads cancelled at random points while data arrives. Every task finishes once, and no waiter is left behind |
| N3 | 1,000-connection echo on Linux and macOS | Passes on both. The test raises the open-file limit first, because macOS defaults to 256 |
| N4 | P2–P4 for swift-net | Met. swift-net's kqueue path compiled and passed on its first macOS run |
| N5 | HTTPHello serves `GET /` with keep-alive and passes an in-repo load test | Met. Numbers are below |

**What macOS caught (P2 working as intended):**
1. `[kevent](repeating:count:)` does not compile on Darwin. `kevent` names both a struct and a function, and the array-literal form resolves to an array of the function. The fix is to annotate the type instead.
2. `pthread_kill` returns `ENOTSUP` on the workqueue threads that run Swift concurrency on Darwin. A test that signalled the test's own thread crashed. The fix is to signal a dedicated pthread.

Had swift-poll merged on Linux-green, as Phases 38–42 did, both would have reached `main`.

**Load test** (`swift run -c release HTTPLoad 64 500`: 32,000 keep-alive requests over 64 connections, client and server in the same process):

| Runner | Throughput | p50 | p99 |
|---|---|---|---|
| GitHub ubuntu-24.04 | 58,300 req/s | 1.07 ms | 1.54 ms |
| GitHub macos-26 | 62,700 req/s | 0.98 ms | 2.00 ms |
| Development container (Linux) | 67,300 req/s | 0.88 ms | 1.26 ms |

RFC-0047 set no pass/fail target for 0.1. These numbers are the baseline for 0.2.

## Item 3: Design decision: a pthread mutex, not `Synchronization.Mutex`

swift-net's first TSan run reported data races on reactor state that was only ever touched inside `Mutex.withLock`. On Linux, `Synchronization.Mutex` locks with raw futex system calls. ThreadSanitizer does not intercept those, so it cannot see the happens-before edge, and every access looks racy.

The reports were false positives, but they would have made the sanitizer job useless for the code that most needs it. swift-net now uses a small `Lock<Value>` built on `pthread_mutex_t`, which TSan understands. With it, TSan is clean.

**Rule for the ecosystem:** code that is shared across threads and tested under TSan should use a pthread-based lock on Linux, or `Atomic` (which TSan understands). swift-poll uses `Mutex` only in its kqueue backend, which TSan does not run on, and `Atomic` elsewhere.

## Item 4: Other findings

- **Typed throws and closures.** Swift 6.4 does not infer `throws(NetError)` for a closure literal. A call such as `withTimeout(.seconds(5)) { try await stream.read() }` fails to type-check, so callers must write `() throws(NetError) in`. The docs say so. A later toolchain may lift this.
- **Deinit closes.** `TCPStream` closes its socket in `deinit`, as Rust's `Drop` does. Three tests first failed because they dropped one end of a pair with `_`, and the peer then saw EOF. This is intended behaviour, but it surprises people. The README says so.
- **Close safety.** `SocketHandle` counts system calls in flight and closes the descriptor only after it is deregistered and idle. Without this, a `read` racing with `close` could use a descriptor number that the kernel had already reused. Rust avoids the problem through ownership; a `Sendable` class has to do it at runtime.

## Item 5: RFC-0047 unresolved questions

1. **`TaskExecutor` conformance:** deferred again. With one thread hop per wakeup, the stack already serves about 60k req/s with p99 under 2 ms on CI runners. Nothing in this phase is bottlenecked on the hop. Revisit when a real server workload shows otherwise.
2. **`Span` overloads:** deferred. `read(into:)` already reuses a buffer, and no benchmark here points at copies. This remains a 0.2 candidate.
3. **Multiple reactor threads:** deferred, for the same reason as question 1.
4. **Musl:** untested. There is still no Musl CI job.

**For swift-net 0.2:** UDP and Unix domain sockets, which are additive types on the same reactor, in that order. Bring each in with its `async-io` tests from EXCEPTIONS.md.

## Item 6: Next phases

1. **Phase 45 (41C): third 1.0 batch.** Packages whose dependencies became 1.0 in Phase 41 are now eligible under S2. One example is swift-basic-auth, which depends on swift-base64. Pick the batch by checking S1–S6 for each package, as 41B did.
2. **Phase 46: HTTP/1.1 connection layer.** HTTPHello shows the gap. Body framing (content-length and chunked, through `HTTPParser.parseChunkSize`), pipelining limits and header-size limits belong in a reusable package, not in each server. This needs an anchoring RFC (RFC-0048) that decides scope against "not a framework".

## Releases waiting on tags

None. swift-poll v0.1.0 is tagged. swift-net v0.1.0 needs its tag on the `Release 0.1.0` commit on `main`.
