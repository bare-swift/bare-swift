# Gate 59–60 Retrospective: stateful DEFLATE and dependency realignment

**Date:** 2026-12-20
**Status:** Recommendation
**Author:** bare-swift project lead

This document reviews Phase 59 ([RFC-0053](../../rfcs/0053-stateful-deflate-encoder.md): swift-deflate 0.8 and swift-websocket 0.2.1) and Phase 60 ([RFC-0054](../../rfcs/0054-dependency-realignment.md): 24 packages moved onto the 1.0 releases, plus the `ecosystem-resolve` check). It also records the next phases.

---

## Verdict at a glance

| # | Criterion | Status |
|---|---|---|
| 1 | All anchored deliverables shipped and merged, with CI green | ✓ PASS |
| 2 | RFC-0053 (Q1–Q5) and RFC-0054 (R1–R4) acceptance criteria met | ✓ PASS (items 2 and 3) |
| 3 | At least one substantive design decision recorded | ✓ PASS: opt-in cross-chunk matching; release by layer (item 4) |
| 4 | CI integrity | ✓ PASS, with one finding: two packages had a red sanitizer job on `main` (item 5) |
| 5 | Next-phase anchor recorded | ✓ PASS: see item 7 |

---

## Item 1: Deliverables

**Phase 59**

| PR | What | Release |
|---|---|---|
| bare-swift#34 | RFC-0053 | accepted |
| swift-deflate#3 | `WindowMatcher`: hash chains and the last `2^windowBits` bytes kept across `update` calls; `Streaming.Encoder(level:windowBits:matchAcrossChunks:)` and `reset()`; fixed-Huffman blocks when smaller; allocation-free package-merge in `HuffmanEncoder` | 0.8.0 |
| swift-websocket#3 | Sends with `matchAcrossChunks: !compressReset`, so context takeover now shrinks repeated messages | 0.2.1 |
| swift-http-server#5 | `Examples` requires swift-websocket 0.2.1, so the Autobahn job runs on the stateful encoder | none (examples only) |

**Phase 60**, in the layer order of RFC-0054 D3. Each package got one PR raising its `from:` floors, a dated release commit and a tag.

| Layer | Packages and releases |
|---|---|
| 1 | basic-auth 1.0.1, statsd 1.0.1, brotli 0.7.0, cbor 0.3.0, jsonpatch 0.2.0, jsonschema-lite 0.2.0, jwt-verify 0.4.0, msgpack 0.3.0, multipart 0.2.0, oauth2-client 0.4.0, otlp-exporter 0.2.0, prometheus 0.3.0, uri 0.4.0 |
| 2 | zlib 0.7.0, gzip 0.7.0 (both on deflate 0.8), tracing-otlp 0.4.0 |
| 3 | content-encoding 0.10.0, log-otlp 0.4.0, distributed-tracing-bridge 0.3.0 |
| 4 | otlp-json 0.2.0, log-bridge 0.2.0, metrics-bridge 0.2.0 |
| umbrella | RFC-0054 and the S2 amendment (bare-swift#35); this index bump with `scripts/ecosystem-resolve.py` and `.github/workflows/ecosystem-resolve.yml` |

No package needed a source change for the 1.0 floors, as D1 expected. The 1.0 packages that changed (basic-auth, statsd) are patch releases.

## Item 2: RFC-0053 acceptance criteria

| # | Criterion | Result |
|---|---|---|
| Q1 | All tests pass; one-shot output byte-identical to 0.7.0 | Met. 114 tests. Hashes of 0.7.0's one-shot output at every level are pinned in `StatefulEncoderTests` |
| Q2 | Round trips for chunk sizes 1, 7, 1 KiB, 64 KiB × `windowBits` 8–15, both modes; every match checked; nothing reaches past `reset()` | Met, including a forced rebase of the window (`rebaseThreshold` lowered in a test) |
| Q3 | Benchmarks on the same machine against 0.7.0 | Met (item 6) |
| Q4 | swift-websocket 0.2.1 tests and Autobahn 1–13 | Met. 99 tests. Autobahn 517/517 accepted locally and in swift-http-server#5's CI (512 OK, 2 NON-STRICT, 3 INFORMATIONAL). The CI job took about 10 minutes, down from about 25 with 0.2.0, because the compression cases (12–13) no longer dominate |
| Q5 | No Foundation, DocC, TSan, ASan, full CI including macOS | Met |

## Item 3: RFC-0054 acceptance criteria

| # | Criterion | Result |
|---|---|---|
| R1 | No indexed package's `main` declares a range that excludes the current major of a bare-swift dependency | Met. A script read all 65 indexed manifests on `main` and compared each bare-swift `from:` with the dependency's indexed major: no mismatches |
| R2 | Merged PR on green CI, dated release commit and tag for every affected package | Met. 24 packages, all tagged with releases and docs published. The swift-zlib docs deploy failed once fetching its artifact; a new run on the tag passed |
| R3 | `ecosystem-resolve` passes on the final index | Met. All 65 packages, pinned `exact:` to their indexed versions, resolve in one graph |
| R4 | S2 amended | Met in bare-swift#35 |

## Item 4: Design decisions

**Cross-chunk matching is opt-in.** zlib matches across `update` calls by default, and so would a faithful port. But swift-websocket 0.2.0 asks for swift-deflate `from: "0.7.0"`, which admits 0.8, and it implements *no* context takeover by relying on each `update` being independent. A default change would have silently broken every graph that resolved 0.8 under websocket 0.2.0. `matchAcrossChunks:` keeps the old behaviour as the default, and websocket 0.2.1 opts in only when takeover was negotiated. The general rule: in a 0.x package, a behaviour change that a `from:` range admits needs to be opt-in, even in a minor release.

**Release by layer, tag by batch.** A package's CI resolves its dependencies from tags, so a layer could only merge once the layer below was tagged. Four layers took four tag batches. Each batch was one pasted script, and every batch's tags were checked against `main`, CI and the CHANGELOG before they were pushed.

## Item 5: CI integrity finding

swift-log-bridge and swift-metrics-bridge had a red `sanitizers` job on `main` since 2026-12-18, found when their layer-4 PRs failed the same way. Both used `Synchronization.Mutex`, which on Linux locks with futex calls that ThreadSanitizer does not intercept, so TSan reported a race on every run. This is the same false positive swift-net hit in Phase 44. Both now use the `pthread_mutex_t` `Lock` from swift-net and swift-http-server; TSan reproduced it every run before the change and never after. A check of the latest `main` CI run of every indexed package found no other red job.

The rule this adds: **do not use `Synchronization.Mutex` in a bare-swift package** until TSan on Linux understands it; use the pthread `Lock`. A repo with red `main` CI also should not wait for the next unrelated PR to be noticed: the umbrella could list each package's `main` status. That is left for a later phase.

## Item 6: Performance

swift-deflate, same machine, 0.7.0 against 0.8.0:

| Case | 0.7.0 | 0.8.0 |
|---|---|---|
| 1 KiB `update` + `syncFlush`, default mode | 164 µs | 29 µs |
| 1 KiB `update` + `syncFlush`, `matchAcrossChunks`, repeated message | 164 µs, 509 B | 8.5 µs, 17 B |
| One-shot 1 MiB, `.fast` | 46 ms | 16 ms |
| One-shot 1 MiB, `.default` | 140 ms | 28 ms |
| One-shot 1 MiB, `.best` | 3.6 s | 0.61 s |

The one-shot output is byte-identical. The speedup there comes from not clearing a fresh hash table, and from the allocation-free Huffman builder.

swift-websocket, in memory, 1 KiB compressed messages: with context takeover 5.7k → 80k messages per second (19 bytes on the wire per repeated message); without takeover 5.5k → 20k. Uncompressed throughput is unchanged.

## Item 7: Next phases

1. **Phase 61: the next 1.0 batch (41D).** Every dependency of these packages is now 1.0, and their last API change was in May 2026, so S4 is met: swift-json, swift-idna, swift-publicsuffix, swift-multipart, swift-brotli, swift-otlp-exporter and swift-prometheus. Each gets a `Release 1.0.0` PR with S1–S6 evidence. A package that fails an S-criterion drops out of the batch and says why. Packages that depend on them follow in a later batch, from the leaves upwards.
2. **Candidate for Phase 62: an HTTP/1.1 client over swift-net** (swift-http1's sans-IO `Call` driven over `TCPStream`, with content-encoding on responses). It needs an RFC first, written at gate 61.

**Not a phase:** 1.0 for the HTTP leaves stays blocked by S4 until about 2027-02-17 (gate 52–53). swift-deflate, swift-websocket and the packages released today for Phase 60 restart their own S4 clock only if the release changed API. None of the Phase 60 releases did.
