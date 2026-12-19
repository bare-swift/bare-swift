# Gate 41–42 Retrospective: Phases 41A and 42 → Phase 41B and Phase 43

**Date:** 2026-12-18
**Status:** Recommendation
**Author:** bare-swift project lead

This document reviews Phase 41A (the first 1.0 batch) and Phase 42 (T1 gap-fill), both anchored by [RFC-0046](../../rfcs/0046-phase-41-anchor-stability-gap-fill-reactor.md). It chooses the second 1.0 batch (41B), as the RFC asks, and answers RFC-0046's open question 2 (the shape of the swift-csv API).

---

## Verdict at a glance

| # | Criterion | Status |
|---|---|---|
| 1 | All anchored deliverables shipped and merged, with CI green | ✓ PASS, with the same caveat as Gate 38–40: macOS did not run |
| 2 | RFC-0046 commitments for 41A and 42 fulfilled | ✓ PASS |
| 3 | At least one substantive design decision recorded | ✓ PASS: the csv record shape, with a benchmark (item 3) |
| 4 | CI integrity | ⚠ PARTIAL: Linux only, because macos-26 jobs still never start |
| 5 | Next-phase anchor recorded | ✓ PASS: 41B below; Phase 43 stays anchored by RFC-0046 and needs RFC-0047 first |

**Overall:** The phases pass. The macOS runner problem from Gate 38–40 is still the one open risk.

---

## Item 1: Deliverables

### Phase 41A: first 1.0 batch

| PR | S5 (api-stability) | S6 (error enum) | Release |
|---|---|---|---|
| swift-hex#2 | enabled, green | `HexError` is `@frozen` | 1.0.0 |
| swift-base64#2 | enabled, green | `Base64Error` is documented as non-frozen | 1.0.0 |
| swift-crc#2 | enabled, green | no error enum | 1.0.0 |
| swift-varint#2 | enabled, green | `VarintError` is `@frozen` | 1.0.0 |
| swift-xxhash#2 | enabled, green | no error enum | 1.0.0 |

The public API of all five is unchanged from 0.1.0: `diagnose-api-breaking-changes v0.1.0` reports no breaking changes. Each PR waited for its repo's Swift 6.4 PR, so the 1.0.0 releases ship on the RFC-0044 toolchain floor.

### Phase 42: T1 gap-fill

| Tranche | PR | Release |
|---|---|---|
| 42A | swift-csv#1: a new package porting `csv-core` 0.1.12 and `csv` 1.3.1 | 0.1.0 |
| 42B + 42C | swift-time#2: ISO 8601 dates and times (`time` 0.3.41), ISO 8601 durations (`iso8601` 0.6.2), and `humantime` 2.2.0 | 0.2.0 |

The 42B source crate was reshaped. The `time` crate's ISO 8601 format has no duration type, so ISO 8601 durations come from the `iso8601` crate. swift-time 0.2.0 adds five `TimeError` cases. That is source-breaking for exhaustive switches, and the CHANGELOG says so. `TimeError` is now documented as non-frozen. This is the S6 pattern ahead of a future 1.0.

The index adds swift-csv, which makes 56 packages. It also bumps the six released versions.

## Item 2: RFC-0046 commitments

- 41A: the five packages reached 1.0.0 with the same API, as the migration-impact section promised.
- 42A: swift-csv provides a reader and writer with streaming record iteration, a configurable delimiter, quote, escape, comment and terminator, and flexible or strict field counts.
- 42B and 42C were added to swift-time, not shipped as new packages.

## Item 3: swift-csv API shape (RFC-0046 open question 2)

**Decision:** provide both kinds of record, with no lazy decoding.

- `ByteRecord` matches `csv::ByteRecord`. It stores all fields in one contiguous buffer plus a list of end offsets, so a record costs two allocations however many fields it has. It accepts any bytes.
- `StringRecord` is `[String]`. It is validated once, for the whole record, and its UTF-8 errors carry the field index and `validUpTo`, as in the crate.
- `CSVParser` is the `csv-core` DFA. It is exposed for chunked input.

Benchmark, measured on the Linux container with a release build and 50 MB of 7-field rows that include quoted fields and doubled quotes:

| API | Throughput |
|---|---|
| `CSVParser.readRecord` (core, buffers reused) | ~440 MB/s |
| `CSVReader.readByteRecord` | ~215 MB/s |
| `CSVReader.readRecord` (strings) | ~150 MB/s |

Byte records cost about 2× the core, because each record allocates a new buffer. String records cost another ~1.4×. Lazy decoding would not close that gap. A record-reuse API, like the crate's `read_byte_record(&mut record)`, would. That can be added in a minor release if someone asks for it.

## Item 4: CI integrity

No `macos-26` job has started in any bare-swift repo today. All eight PRs in this gate were merged on Linux green: two Ubuntu build-and-test jobs, TSan, ASan, DocC and api-stability. Before Phase 43 (the reactor), macOS CI has to work, because kqueue code can't be tested on Linux. An org admin needs to check the Actions runner settings.

## Item 5: Next phases

### Phase 41B: second 1.0 batch

These packages are chosen because they have no runtime dependencies (S2 holds trivially), their `Sources/` haven't changed since May 2026 (S4 holds), and each is single-purpose:

- `swift-bytes`, `swift-mime`, `swift-range`, `swift-bearer`, `swift-jsonpointer` and `swift-dotenv`

Each gets the 41A treatment: enable S5, freeze or document the error enum (S6), and release 1.0.0. Packages that depend on now-1.0 packages, such as `swift-basic-auth` on `swift-base64`, are left for 41C, after their dependencies' 1.0 tags are published.

### Phase 43: the I/O reactor

This is unchanged from RFC-0046. RFC-0047 (the reactor design) comes before any code. Given item 4, its acceptance criteria include macOS CI running.

## Releases waiting on tags

Tag pushes are refused from the automation environment, so these tags are pushed by a maintainer: `swift-hex`, `swift-base64`, `swift-crc`, `swift-varint` and `swift-xxhash` at v1.0.0, `swift-time` at v0.2.0, `swift-csv` at v0.1.0, and `bare-swift-cli` at v0.1.0.
