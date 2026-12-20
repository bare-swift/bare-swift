# Gate 57–58 Retrospective: permessage-deflate

**Date:** 2026-12-20
**Status:** Recommendation
**Author:** bare-swift project lead

This document reviews Phase 57 ([RFC-0052](../../rfcs/0052-permessage-deflate.md)) and Phase 58 (swift-deflate 0.7.0, swift-websocket 0.2.0, and compression in swift-http-server's `Examples/Echo` with Autobahn cases 1–13 in CI). It also records the next phases.

---

## Verdict at a glance

| # | Criterion | Status |
|---|---|---|
| 1 | All anchored deliverables shipped and merged, with CI green | ✓ PASS |
| 2 | RFC-0052 acceptance criteria (P1–P5) met | ✓ PASS, with one wording correction to P1 (item 2) |
| 3 | At least one substantive design decision recorded | ✓ PASS: decompression limits and batched Autobahn runs (item 3) |
| 4 | CI integrity | ✓ PASS. Every PR merged on full green, macOS included |
| 5 | Next-phase anchor recorded | ✓ PASS: see item 5 |

---

## Item 1: Deliverables

| PR | What | Release |
|---|---|---|
| bare-swift#32 | RFC-0052 | accepted |
| swift-deflate#2 | `Streaming.Encoder` with `windowBits` and `syncFlush()`; `Streaming.Decoder` with `maxOutput`, `drain()` and `reset()`; the inflater keeps a 32 KiB window across drains; swift-bytes moved to 1.0 | 0.7.0 |
| swift-websocket#2 | permessage-deflate: a port of `ratchet_deflate` 1.2.1 (negotiation, RSV1, compressed fragments, limits) | 0.2.0 |
| swift-http-server#4 | `Examples/Echo` negotiates compression; the Autobahn job runs cases 1–13 in batches | none (examples and CI only) |

## Item 2: RFC-0052 acceptance criteria

| # | Criterion | Result |
|---|---|---|
| P1 | `syncFlush` output matches zlib; every window size is respected; `drain()` keeps back-references; a bomb test | Met (14 tests, zlib vectors committed). **Wording correction:** a 1 KiB input cannot expand to 1 GiB, because DEFLATE's maximum ratio is about 1032:1. The test instead uses 64 KiB of input that would expand past 10 MiB, and checks that `maxOutput` stops it |
| P2 | All 17 `ratchet_deflate` tests ported; added tests for RSV1, limits and zlib vectors | Met. 17 ported, 13 added; swift-websocket has 98 tests |
| P3 | Autobahn fuzzingclient cases 1–13 all OK, NON-STRICT or INFORMATIONAL | Met. In CI: 517 cases, 512 OK, 2 NON-STRICT, 3 INFORMATIONAL, none failed. The same locally |
| P4 | No Foundation; DocC; TSan and ASan; full CI, macOS included | Met |
| P5 | Echo without compression benchmarks the same; record the compressed cost | Met for uncompressed (item 4). The compressed cost is recorded, and it is the main finding of this gate |

**Deviations from the crate, listed in EXCEPTIONS.md:**
- The server echoes `server_max_window_bits` when it accepts it, as RFC 7692 § 7.1.2.1 requires; `ratchet_deflate` omits it.
- The encoder honours an 8-bit window instead of raising it to 9 as zlib does.

## Item 3: Design decisions

**The size limit applies to decompressed bytes.** `maxMessageSize` is checked against the inflated size as it is produced, through `Decoder(maxOutput:)`. A message that crosses the limit fails with `messageTooLong`, the same error as an uncompressed one, so a compression bomb is stopped at the limit instead of after it is fully inflated.

**Autobahn runs in batches.** The `wstest` fuzzing client keeps every case's traffic in memory. A single run over cases 12–13 used 16 GB and was killed at case 12.3.11; with Docker's `--memory 8g` it died silently. `Examples/autobahn/run.sh` instead runs cases 1–10 in one batch and 12.1–12.5 and 13.1–13.7 one subgroup at a time, and `check.py` merges the reports. Each 12 or 13 batch takes 72–131 s; the whole job takes about 25 minutes in CI, with its timeout raised to 90.

**The swift-bytes 1.0 move.** swift-deflate 0.7 depends on swift-bytes 1.0, because swift-websocket's graph already did. swift-gzip, swift-zlib and swift-content-encoding still ask for swift-bytes `from: "0.1.0"` and swift-deflate `from: "0.6.0"`, so they cannot be used in the same package graph as swift-websocket 0.2 or swift-deflate 0.7. This is item 5's first phase.

## Item 4: Performance

An in-memory benchmark sends 1 KiB binary messages from a client `WebSocket` to a server one, with no socket:

| Build | Messages/s | Bytes on the wire per message |
|---|---|---|
| 0.1.0 | 970k | 1032 |
| 0.2.0, no compression | 946k–977k (3 runs; 0.1.0 was 970k–972k) | 1032 |
| 0.2.0, compression | 5.4k | 513 |

Uncompressed, 0.2.0 is the same as 0.1.0. Compressed, it is about 180 times slower. With and without context takeover the output is the same 513 bytes, although every message is identical and a second copy should cost a few bytes.

Measuring swift-deflate alone shows why. `Streaming.Encoder` takes 167 µs per 1 KiB `update` + `syncFlush` (about 6 MB/s); `Streaming.Decoder` takes 22 µs per message (about 47 MB/s). Each `update` builds a new `Matcher` with a fresh 32,768-entry hash table and no history. So:

1. Every message pays for zeroing the hash table, whatever its size.
2. Matches never reach into earlier messages, so on the compressing side context takeover is accepted but gives nothing. The output is still correct, and the decompressing side handles takeover from other encoders, as the zlib vectors and Autobahn 12–13 show.

Autobahn passes because it measures correctness, not speed. Compression is not unusable at 5 MB/s, but it is not acceptable for an ecosystem that claims to be server-ready.

## Item 5: Next phases

1. **Phase 59: swift-deflate 0.8, a streaming encoder that keeps its state.** The `Matcher` keeps its hash table, chains and the last `2^windowBits` bytes across `update` calls, so matches reach into earlier chunks, and nothing is reallocated per chunk. Target for 1 KiB messages: at least 10× faster, and a repeated message compressed with takeover is under 20 bytes. Large one-shot encodes must not get slower; the gate 50–51 rule applies, so measure on the same machine against 0.7.0. This is a performance and API-compatible change inside one package. It needs a short RFC (RFC-0053) because it changes what `Streaming.Encoder` promises about history.
2. **Phase 60: realign the compression stack.** Move swift-gzip, swift-zlib and swift-content-encoding (and swift-brotli if it needs it) to swift-bytes 1.0, swift-crc 1.0 and swift-deflate 0.8, each as a minor release. After this, any combination of bare-swift packages resolves in one graph. A check that the index's latest versions resolve together belongs in the umbrella's CI.

**Not a phase:** 1.0 for the HTTP leaves stays blocked by S4 until about 2027-02-17, as recorded in gate 52–53. swift-websocket 0.2 adds nothing to that list.
