# Gate 63–64 Retrospective: the HTTP client and IDNA validity

**Date:** 2026-12-23
**Status:** Recommendation
**Author:** bare-swift project lead

This document reviews Phase 63 ([RFC-0056](../../rfcs/0056-http-client.md): an HTTP/1.1 client over swift-net, with bounded decompression) and Phase 64 ([RFC-0057](../../rfcs/0057-idna-validity.md): UTS #46 validity in swift-idna). It also records the next phases.

Both phases were built while tags couldn't be pushed (the project lead was away from a computer), so most of their pull requests are prepared but not yet opened or merged. This retrospective records what was built and tested locally; criterion 1 is checked again when the waves land.

---

## Verdict at a glance

| # | Criterion | Status |
|---|---|---|
| 1 | All anchored deliverables shipped and merged, with CI green | ⏳ PENDING: built and tested locally; swift-net 0.4.0 and swift-zlib 0.8.0 merged, the rest waits on tags (item 1) |
| 2 | RFC-0056 D1–D10 met | ◐ PARTIAL: D8 throughput is 66–69% of the 70% target (item 2) |
| 3 | RFC-0057 met | ✓ PASS: all 6,389 `IdnaTestV2` lines (item 3) |
| 4 | At least one substantive design decision recorded | ✓ PASS: cross-module generics need `@inlinable` on hot paths; `.lenient` as the IDNA default (item 4) |
| 5 | CI integrity | ✗ FINDINGS: two more 1.0 packages couldn't be linked on Linux, and macOS runners stopped being assigned (item 5) |
| 6 | Next-phase anchor recorded | ✓ PASS: see item 6 |

---

## Item 1: Deliverables

| Repository | What | Release | State |
|---|---|---|---|
| swift-net#4 | `resolve(host:port:family:)`, `connect(host:)` | 0.4.0 | merged |
| swift-zlib#3, swift-gzip#3, swift-brotli#4 | `maxOutput` on the decoders (RFC-0056 D10) | 0.8.0, 0.8.0, 1.1.0 | zlib merged; gzip and brotli green on Linux, waiting for a macOS runner |
| swift-content-encoding | `decode(_:contentEncoding:maxOutput:)`, `Streaming.Decoder(contentEncoding:maxOutput:)` | 0.12.0 | local |
| swift-http-client (new) | `Agent`, a port of ureq 3.6.0: pool, redirects, per-phase timeouts, bounded decompression; 61 tests, TSan clean | 0.1.0 | local; repository not created yet |
| swift-http, swift-http1 | request-path speed, no API change (item 2) | 0.1.1, 0.1.1 | local |
| swift-http-server | Examples fetch with swift-http-client | — | local |
| swift-log-otlp, swift-distributed-tracing-bridge, swift-otlp-json, swift-log-bridge, swift-metrics-bridge | otlp-exporter 1.0 floors (gate 61–62 item 5) | 0.5.0, 0.4.0, 0.3.0, 0.3.0, 0.3.0 | local |
| swift-idna | UTS #46 validity, `IDNA.Options`, NFC fixes | 0.3.0 | local |
| swift-uri | swift-idna 0.3 floor | 0.5.0 | local |
| umbrella | RFC-0056 amendment 1, RFC-0057, RFC-0058, index, this retrospective | — | local, on bare-swift#39's branch |

The whole index at these versions resolves as one graph, and every package links into an executable (item 5), using local stand-ins for the missing tags.

## Item 2: RFC-0056

D1–D7, D9 and D10 are met as amended (amendment 1: `ClientResponse` instead of `Response`, which clashes with `HTTP.Response`; `ClientError.requestBody`; decompression per body; tier `io`).

D8 asked for at least 70% of a raw keep-alive socket client. The first build reached 60–65%. Profiling a single-threaded micro-benchmark (`Examples/ClientMicro`) with callgrind showed the cost in swift-http and swift-http1, not in the agent: `HeaderMap` went through generic metadata at runtime on every lookup, iteration and append, `has(_:)` scanned every header, `URI.Authority.host` split strings, and the URI user info was found by `Character` search. swift-http 0.1.1 and swift-http1 0.1.1 fix these with no API change. One request's CPU cost fell from 13.5 µs to 5.7 µs, and the load test reached 66–69% of the raw client. What remains is spread over allocation, reference counting and hashing, with no single hot spot. D8 is recorded as missed by a small margin; it is not a blocker for 0.1.0.

## Item 3: RFC-0057

swift-idna 0.3.0 passes all 6,389 lines of `IdnaTestV2.txt` (Unicode 16.0) under the `idna` crate's own test configuration, up from 2,717, plus the crate's Punycode vectors and its `unit.rs` and `unitbis.rs` tests. Two bugs outside the RFC's scope turned up and were fixed: NFC left Hangul and some Indic sequences decomposed (no algorithmic Hangul composition, no starter + starter composition, and the fast path ignored `NFC_QC=Maybe`), and Punycode encoding wrapped silently on overflow instead of failing. 1.0 waits for S4: 60 days after the 0.3.0 tag.

## Item 4: Design decisions

- **Hot paths across modules need `@inlinable`.** A generic type used from another module, without `@inlinable`, is not specialized: each call fetches generic metadata at runtime. `HeaderMap<Value>` paid about 100 such calls per request. Inlining the lookup, iteration and append paths halved the request cost. Measure with callgrind on a single-threaded benchmark; valgrind crashes on the multi-threaded load test and there is no `perf` in the build environment.
- **The IDNA default follows the crate's main entry point.** `toASCII` defaults to `.lenient` (the crate's `domain_to_ascii`, the URL Standard's "domain to ASCII"), and `.strict` matches `domain_to_ascii_strict`. 0.2 checked hyphens by default, a mix no mainstream entry point uses.

## Item 5: CI integrity

**Link failures, again.** The link check that gate 61–62 asked for (RFC-0058) found two more packages that compile and test but can't be linked into a Linux executable: swift-statsd 1.0.1 and swift-hdrhistogram 1.0.0, both missing `libm`, exactly like swift-time 0.2.0. Both are fixed (1.0.2 and 1.0.1). Linking the whole index into one program hid the bug, because swift-crypto brings Foundation, which links `libm` for everyone; the check links each package on its own.

**Small stack.** Every indexed package's debug tests were run on Linux with `ulimit -s 512`, at the index versions above: all 66 pass. So the `integrity` job can start with no opt-outs.

**macOS runners.** From 2026-12-22 the macOS jobs of swift-gzip#3 and swift-brotli#4 were cancelled without ever being assigned a runner, twice. io-tier packages need macOS green to merge, so this blocks them. It needs an org admin to check Actions billing or concurrency.

## Item 6: Next phases

1. **Phase 65: CI integrity (RFC-0058).** The `integrity` job in `package-ci` (link check and 512 KiB debug tests on Linux) and `ecosystem-resolve --link`, plus the swift-statsd and swift-hdrhistogram fixes. Merge only after every package passes both (RFC-0058 D5).
2. **Phase 66 candidate: a hostile-input probe** over every indexed parser (gate 61–62 item 6), so S7 is tested rather than reviewed.
3. **Phase 67 candidate: TLS for the HTTP client.** RFC-0056 left TLS out; it needs a decision on swift-crypto (auth-tier only, RFC-0045 D1) or a platform TLS binding.

**Not a phase:** swift-idna 1.0 after S4; swift-prometheus reaches S4 about 60 days after its 0.2.0 API change.
