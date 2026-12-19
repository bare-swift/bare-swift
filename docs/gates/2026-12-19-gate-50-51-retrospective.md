# Gate 50–51 Retrospective: signals and graceful shutdown (swift-signal, Examples/Serve)

**Date:** 2026-12-19
**Status:** Recommendation
**Author:** bare-swift project lead

This document reviews Phase 50 (swift-signal) and Phase 51 (graceful shutdown and an idle timeout in swift-http1's `Examples/Serve`), both planned in [RFC-0049](../../rfcs/0049-async-signals.md). It answers the RFC's two open questions and the serve-package question that the gate 46–47 retrospective deferred to this gate.

---

## Verdict at a glance

| # | Criterion | Status |
|---|---|---|
| 1 | All anchored deliverables shipped and merged, with CI green | ✓ PASS |
| 2 | RFC-0049 acceptance criteria (S1–S3) met | ✓ PASS |
| 3 | At least one substantive design decision recorded | ✓ PASS: where signals can be delivered (item 3) |
| 4 | CI integrity | ✓ PASS. Every PR merged on full green, macOS included |
| 5 | Next-phase anchor recorded | ✓ PASS: see item 6 |

**Overall:** Both phases pass. One regression shipped in Phase 51 and was caught by measuring before this gate (item 4).

---

## Item 1: Deliverables

| PR | Package | Release | Tests |
|---|---|---|---|
| bare-swift#19 | RFC-0049 | accepted | none |
| swift-net#3 | `init(adopting:reactor:)` on every socket type, the counterpart of `Async::new` | 0.3.0 | 49 (2 new) |
| swift-signal#1 | `AsyncSignal`: `Signals`, `Signal`, `SignalError`, and the C handler target `CSignal`. A port of `async-signal` 0.2.15 with the `signal-hook-registry` 1.4.9 rules it relies on | 0.1.0 | 12 |
| swift-http1#3 | `Examples/Serve`: drains on SIGTERM or Control-C; `Server.Options` with `idleTimeout` and `Shutdown` | examples only | 17 in the examples (4 new), plus a CI step that sends a real SIGTERM |
| swift-http1#4 | The idle timeout by one sweeper per server instead of a timer per request | examples only | |
| bare-swift#20, #21 | Index: swift-net 0.3.0, swift-signal 0.1.0 (62 packages) | | |

swift-net#3 was not in the RFC's plan. The C handler must write to a raw descriptor while the read end is a swift-net stream, and swift-net had no way to take over a descriptor it did not create. Adding `init(adopting:)` to all six socket types was smaller and more generally useful (inherited sockets, socket activation) than a signal-specific hook.

## Item 2: RFC-0049 acceptance criteria

| # | Criterion | Result |
|---|---|---|
| S1 | `sigint.rs` and `unix_signals.rs` ported | Met. All three tests; `endurance` sends 100,000 signals. Differences are in EXCEPTIONS.md (item 3) |
| S2 | Added tests | Met: forbidden signals, two listeners, `remove`, adding twice, a previous handler still runs, `close` wakes a waiter, cancellation, iteration ends on close, raw values |
| S3 | No Foundation; DocC with warnings-as-errors; TSan and ASan; full CI incl. macOS | Met. macOS found one compile error in a test helper (`pthread_create`'s argument is optional on Linux and not on Darwin) |

## Item 3: Design decision: where a signal can be delivered

The RFC assumed the crate's tests could call `raise`, as upstream does. They cannot. `raise` sends the signal to the calling thread, and Swift concurrency's worker threads (Dispatch on Linux) block every signal. A signal raised from a test task stays pending on that thread forever, and the test hangs.

What works:

- `kill(getpid(), sig)` sends to the process, and the kernel delivers it to any thread that does not block it, such as the main thread. Delivery is asynchronous, and a standard signal already pending is merged with the new one, so tests send one signal and wait for it before sending the next.
- `raise` on a dedicated pthread whose mask was explicitly unblocked. That pthread inherits the blocked mask from the worker thread that created it, so it must call `pthread_sigmask(SIG_UNBLOCK, …)` first. `distanced` uses this to keep upstream's semantics, where `raise` runs the handler before it returns.

**Rule for the ecosystem:** from async code, send signals to the process, not the thread. swift-signal's README and DocC say so. This is also why a signal handler written in Swift would be fragile even apart from async-signal safety: you do not control which thread runs it.

The handler table needed one fix while it was being written. The first draft passed the slot for the previous action straight to `sigaction(signo, &new, &old)`. A signal arriving right after the kernel installed the new handler could read a half-copied `old`. The handler now reads the previous action with a separate call before installing itself.

## Item 4: The regression in Phase 51, and the number that caught it

Phase 51 implemented the idle timeout by wrapping each wait for the next request in swift-net's `withTimeout`, which starts a task group and a sleeping task. That costs two task creations per request. CI ran the load test and passed, because there is no threshold. Measuring locally before this retrospective showed the drop:

| `ServeLoad 64 500`, development container, back to back | req/s |
|---|---|
| main before Phase 51 | 55.5k / 59.8k / 54.7k |
| Phase 51 as merged (swift-http1#3) | 30.0k / 31.2k / 29.8k |
| swift-http1#4: idle connections register with a tracker, one sweeper per server closes those idle too long | 48.0k / 53.7k / 57.6k |

The sweeper costs two lock operations per request. Idle connections close between `idleTimeout` and `idleTimeout` plus a quarter of it (at most one second more).

**Rule for later phases:** a change to a server's per-request path is measured against `main` on the same machine before merge, and the numbers go in the PR. CI throughput varies too much run to run to catch a 2× drop (gate 46–47 found 19.7k to 62.7k for identical code).

## Item 5: Open questions

1. **`emulateDefaultHandler(_:)` (RFC-0049 question 1): no.** `Serve` exits on its own once drained, which is all it needs.
2. **16 listener slots per signal (question 2): enough.** Nothing in the ecosystem uses more than one `Signals` value per signal.
3. **A reusable serve package (gate 46–47 question 1): yes, with an RFC first.** The trigger the gate 46–47 retrospective set has fired: `Examples/` now has a `Date` header, graceful shutdown and an idle timeout. The shared server code is 452 lines over five files, and item 4 shows that getting the per-request path right is subtle enough to deserve a package with its own tests, sanitizer runs and API review. Scope must stay inside RFC-0048 D3: a connection loop, limits, `Date`, shutdown and timeouts. No routing, middleware or handler abstraction beyond one closure.

## Item 6: Next phases

1. **Phase 52: RFC-0050, the serve package.** Settles the package name and repository, the public surface (`Server.serve`, `Options`, `Shutdown`, the handler type), whether the client half (`Client.fetch`) moves too, and how streaming request and response bodies fit without a framework. Needs no repository until it is accepted.
2. **Phase 53: build it**, moving the code out of `Examples/`, which then becomes a thin consumer. Needs a repository from Satish if RFC-0050 picks a new one.

## Releases

- swift-net v0.3.0 and swift-signal v0.1.0 are tagged and released.
- swift-http1 changed only in `Examples/`, so no release is needed.
