# Gate 65–68 Retrospective: CI integrity, the hostile-input probe, and TLS

**Date:** 2026-12-31
**Status:** Recommendation
**Author:** bare-swift project lead

This document reviews Phase 65 ([RFC-0058](../../rfcs/0058-ci-integrity.md): CI integrity), Phase 66 ([RFC-0059](../../rfcs/0059-hostile-input-probe.md): a hostile-input probe over every parser), and Phases 67 and 68 ([RFC-0060](../../rfcs/0060-tls-client.md): certificate validation and a TLS 1.3 client). It also closes criterion 1 of the gate 63–64 retrospective, whose waves have now landed.

---

## Verdict at a glance

| # | Criterion | Status |
|---|---|---|
| 1 | All anchored deliverables shipped and merged, with CI green | ✓ PASS: every package below is merged and tagged (item 1) |
| 2 | RFC-0058, RFC-0059 and RFC-0060 met | ✓ PASS, with RFC-0060 D5 amended to the crates' own bounds (item 2) |
| 3 | At least one substantive design decision recorded | ✓ PASS: item 3 |
| 4 | CI integrity | ✗ FINDINGS: macOS runners, run approvals, Pages on tags (item 4) |
| 5 | Next-phase anchor recorded | ✓ PASS: item 5 |

---

## Item 1: Deliverables

| Repository | What | Release |
|---|---|---|
| swift-gzip, swift-zlib, swift-brotli, swift-content-encoding | bounded decompression (RFC-0056 D10) | 0.8.0, 0.8.0, 1.1.0, 0.12.0 |
| swift-http, swift-http1 | request-path speed (gate 63–64 item 2) | 0.1.1, 0.1.1 |
| swift-http-client (new) | HTTP/1.1 `Agent`, port of ureq 3.6.0; merged on full green including macOS | 0.1.0 |
| swift-idna, swift-uri | UTS #46 validity; idna 0.3 floor | 0.3.0, 0.5.0 |
| swift-statsd, swift-hdrhistogram | `libm` link fix (RFC-0058) | 1.0.2, 1.0.1 |
| swift-publicsuffix | quadratic rule matching found by the probe | 1.0.1 |
| swift-log-otlp, swift-distributed-tracing-bridge, swift-otlp-json, swift-log-bridge, swift-metrics-bridge | otlp-exporter 1.0 floors | 0.5.0, 0.4.0, 0.3.0, 0.3.0, 0.3.0 |
| swift-webpki (new) | port of rustls-webpki 0.103.17, 284 tests | 0.1.0 |
| swift-webpki-roots (new) | Mozilla roots from webpki-roots 1.0.12 | 0.1.0 |
| swift-tls (new) | sans-IO TLS 1.3 client, port of rustls 0.23.49, 124 tests | 0.1.0 |
| swift-http-server | Examples fetch with swift-http-client | no library release |
| umbrella | RFC-0058, RFC-0059, RFC-0060, `probes/`, index (new tier `tls`), this retrospective | — |

## Item 2: The RFCs

**RFC-0058.** Every indexed package links into an executable on its own and passes its debug tests with `ulimit -s 512`.

**RFC-0059.** The probe has 45 targets, including the three new ones for TLS and certificates; all pass. It found one real bug, quadratic rule matching in swift-publicsuffix, fixed in 1.0.1.

**RFC-0060.** D1–D4 and D6 are met; D7 records the Phase 68 result. D5 asked for a 10-certificate chain limit and a 32-level ASN.1 nesting limit that neither crate has. The amendment keeps the crates' bounds instead: 64 KiB handshake messages, at most 6 intermediates, 100 signature checks and 200,000 path-building steps, with fixed-structure DER parsing that has no recursion to bound.

## Item 3: Design decisions

- **Port the crate's bounds, not new ones.** Extra limits would change which chains verify compared with rustls, and the existing bounds already cap work. The probe tests them instead.
- **Porting tests finds bugs the port would otherwise ship.** rustls's client tests found two swift-tls bugs: no KeyUpdate at the AES-GCM 2^24-record limit, and a reset has-decrypted flag that let a plaintext alert through after the handshake.
- **Certificate parsing stays crypto-free.** `WebPKI` has no dependencies; `WebPKICrypto` holds the swift-crypto algorithms, so certificate parsing doesn't bring in Foundation on Linux.

## Item 4: CI integrity

**macOS runners** were still often cancelled before getting a runner. Non-io packages merged on green Linux checks, as the project lead allowed on 2026-12-25. swift-http-client (tier io) and swift-tls waited for green macOS runs. Without them, swift-tls's macOS test build failure, where `posix_spawn_file_actions_t` is an optional pointer on Darwin, would have gone unnoticed.

**Run approvals.** Release and docs runs started by tag pushes from some accounts wait at `action_required`. 38 such runs across 16 repositories were waiting on 2026-12-31, so those GitHub releases and docs pages lag behind their tags.

**Pages on tags.** In the three new repositories, the `github-pages` environment only accepts deployments from `main`, so the tag-triggered docs runs were refused. Docs still publish from `main`. An org admin can allow `v*` tags in each repository's environment settings.

## Item 5: Next phases

1. **Phase 69: `https` in swift-http-client** over swift-tls and swift-webpki-roots (RFC-0060 phase 3), with tests against `openssl s_server` and a load test compared with plain HTTP.
2. **Phase 70 candidate:** BetterTLS as an opt-in swift-webpki job, and CRL support.

**Not a phase:** swift-tls stays 0.x until an outside review (RFC-0060 drawbacks). swift-idna 1.0 after S4.
