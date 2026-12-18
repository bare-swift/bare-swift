# RFC-0046 — Phase 41+ anchor: 1.0 stability policy, T1 gap-fill, and the I/O reactor

| Field | Value |
| --- | --- |
| Status | Accepted |
| Author | Claude (for @satishbabariya) |
| Created | 2026-12-18 |
| Resolution | Accepted 2026-12-18 (delegated) |

## Summary

RFC-0045 gave the project the server primitives it lacked: `swift-httparse`, `swift-form-urlencoded`, `swift-semver`, `swift-base32`, `swift-random` and `swift-lru`. This RFC sets the next three phases:

1. **Phase 41:** a written 1.0 stability policy, and the first batch of 1.0 releases for the smallest, most-used packages.
2. **Phase 42:** the remaining cheap T1 gaps. That means `swift-csv`, plus ISO 8601 and human-readable durations added to `swift-time` rather than shipped as new packages.
3. **Phase 43+:** the async I/O reactor (ecosystem.md Layer 11). Without it, nothing in the ecosystem can open a socket. This RFC commits only to scope and sequencing. The design comes in its own RFC-0047 before any code.

## Problem

1. **Nothing is 1.0.** All 55 packages are 0.x. Their adopters get no compatibility promise, and the `api-stability` job in `package-ci.yml` is wired up but switched off everywhere. Many codec packages (hex, base64, crc, varint, xxhash) haven't changed their API in months. Nothing stops them from becoming stable except that we never wrote down what "stable" means.
2. **Small gaps keep costing big detours.** CSV is a top-10 data format and has no package. ISO 8601 beyond RFC 3339 is also missing: week dates, ordinal dates and durations such as `P1DT2H`. Both are T1, so a cheap phase closes them.
3. **The ecosystem cannot do I/O.** `swift-httparse` can parse a request head, but there is no portable way to accept a connection, so no server can be built from bare-swift alone. Layer 11 is the biggest remaining hole, and also the riskiest, which is why it needs a design RFC of its own.

## Proposal

### Phase 41: 1.0 stability policy

Add `docs/stability.md`. A package may release 1.0.0 when all of these hold:

| # | Criterion | How it's checked |
|---|---|---|
| S1 | The source crate's test vectors pass, and EXCEPTIONS.md has a reason for every gap (RFC-0002) | review |
| S2 | No `import Foundation` in `Sources/`, and every dependency is itself 1.0 or is swift-crypto under D1 (RFC-0045) | grep in CI |
| S3 | Every public symbol has DocC, and `--warnings-as-errors` passes | existing docc job |
| S4 | The public API hasn't changed in the last two minor releases, or 60 days, whichever is longer | changelog review |
| S5 | `check-api-stability: true` is enabled in the package's `ci.yml` and green | CI |
| S6 | The error enum is `@frozen`, or documented as non-frozen with a `default:` requirement | review |

After 1.0, a breaking change needs a deprecation period of at least one minor release, and then a major version.

**First batch (41A):** `swift-hex`, `swift-base64`, `swift-crc`, `swift-varint` and `swift-xxhash`. These are single-purpose codecs with no dependencies and stable APIs. Each gets a short PR that enables S5, freezes or documents the error enum, and releases 1.0.0. A second batch (41B) is chosen at the Phase 41 retrospective.

### Phase 42: T1 gap-fill

| Tranche | Change | Source crate | Size |
|---|---|---|---|
| **42A** | New `swift-csv`: an RFC 4180 reader and writer with streaming record iteration, configurable delimiter and quote, and flexible or strict field counts | `csv-core` (state machine) plus `csv` (record API) | S–M |
| **42B** | `swift-time` 0.x minor: add ISO 8601 calendar, week and ordinal dates and ISO 8601 durations | `time` crate's `iso8601` format plus its tests | S |
| **42C** | `swift-time` minor: `humantime`-style duration parse and format (`"1h 30m"`) | `humantime` | S |

**Decision D1:** ISO 8601 and humantime go into `swift-time`. They operate on the same `Calendar`, `Instant` and `Duration` types, and a separate package would duplicate those types or force a cross-package dependency for something this small. The same principle took ULID out of RFC-0045: extend the package that owns the types.

### Phase 43+: I/O reactor (scope only)

The reactor is a T3 item, built in layers. Each layer is its own package with its own tests:

1. **`swift-poll`**, a port of the `polling` crate. It provides readiness notification over epoll (Linux) and kqueue (Darwin), using syscalls through Glibc and Darwin with no Foundation and no Dispatch. `polling` has a smaller and more portable API than `mio` (oneshot interest, one `Poller` type), which suits a first cut.
2. **`swift-net`**: non-blocking TCP listener and stream types built on `swift-poll`, exposed through Swift concurrency (`async` accept, read and write), plus a minimal executor bridge.
3. **An HTTP/1.1 server example** wiring `swift-net`, `swift-httparse` and the existing header packages together. It proves the stack and is not a framework.

**Decision D2:** RFC-0047 must answer these before implementation starts:

- How readiness events resume continuations: a dedicated poll thread, or integration with a custom `TaskExecutor`.
- Buffer ownership (`swift-bytes` versus `Span`).
- The cancellation semantics.
- What is out of scope for v0.1: io_uring, Windows IOCP, TLS and UDP.

No reactor code merges before RFC-0047 is accepted.

## Alternatives considered

1. **Reactor first, skip 1.0 and gap-fill.** This gets to the headline feature sooner. But the reactor is weeks of work with real design risk, and both other items are cheap and deliver value now. Running them first also leaves time to design RFC-0047 properly.
2. **Port `mio` instead of `polling`.** `mio` is what tokio uses. It's larger and its token/registry model is built around tokio's needs. `polling` is enough for a Swift-concurrency reactor, and `swift-poll` can grow later.
3. **A separate `swift-iso8601` package.** Rejected under D1.
4. **Declare 1.0 for everything at once.** Packages with dependencies (the OTLP stack, the JWT stack) would lock in APIs that are still moving. Batching from the leaves up avoids that.

## Drawbacks

- 1.0 adds a deprecation cost to every future API change in those five packages.
- The S4 waiting period delays 1.0 for packages that changed recently.
- The reactor sequencing means no socket I/O until at least Phase 44.

## Unresolved questions

1. Should `@frozen` error enums be required (S6) or only recommended? Freezing blocks adding error cases without a major version.
2. `swift-csv` API shape: should records be `[String]`, or byte-slice fields with lazy decoding (as `csv-core` does)? This is decided in the 42A PR, with a benchmark.
3. Whether `swift-net` gets its own repo or lives in `swift-poll` as a second product.

## Migration impact

- Phase 41: none for adopters. The five packages reach 1.0.0 with the same API.
- Phase 42: additive minor releases of `swift-time`, plus the new `swift-csv`.
- Phase 43+: new packages only.

## Resolution

- **Accepted**
- Date: 2026-12-18
- Notes: Satish delegated project direction ("complete autonomy … completing project"). Satish asked "Next?" after Phases 38–40 landed, and this RFC records the answer. Any part can be revisited at a phase retrospective.
