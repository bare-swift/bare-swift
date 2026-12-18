# Gate 38–40 Retrospective: Phases 38–40 → Phase 41

**Date:** 2026-12-18
**Status:** Recommendation
**Author:** bare-swift project lead

This document reviews Phases 38–40 together. [RFC-0045](../../rfcs/0045-phase-38-anchor-cleanup-server-primitives.md) and its amendment 1 anchored all three phases, and they shipped in one session. It also records the start of Phases 41 and 42 under [RFC-0046](../../rfcs/0046-phase-41-anchor-stability-gap-fill-reactor.md).

---

## Verdict at a glance

| # | Criterion | Status |
|---|---|---|
| 1 | All anchored deliverables shipped and merged, with CI green | ✓ PASS, with a caveat: macOS did not run (see item 4) |
| 2 | RFC-0045 commitments fulfilled | ✓ PASS, with one reshape: swift-ulid was dropped by amendment 1 |
| 3 | At least one substantive RFC accepted | ✓ PASS: RFC-0046, and the stability policy in `docs/stability.md` |
| 4 | CI integrity | ⚠ PARTIAL: Linux only; macOS runners never started |
| 5 | Next-phase anchor recorded as an RFC | ✓ PASS: RFC-0046 |

**Overall:** The phases pass. Item 4 is the one open risk, and it is tracked below.

---

## Item 1: Deliverables

### Phase 38: cleanup sweep

| PR | Change | Release |
|---|---|---|
| swift-toml#2 | DocC fix: a cross-package symbol link broke `--warnings-as-errors` | none (docs only) |
| swift-jwt-verify#2 | Drops `import Foundation`; README carries the D1 swift-crypto note | 0.3.1 |
| swift-greet#2 | Drops `import Foundation` | 0.1.1 |
| bare-swift-cli#2 | Prepares the first CLI release | 0.1.0, waiting on the CLI's Swift 6.4 PR |
| swift-uuid#2 | Drops `import Foundation`; `ULID` becomes `Comparable` and gets `MonotonicGenerator`, with ulid-rs 1.1.4 vectors | 0.2.0 |
| swift-oauth2-client#2 | Drops `import Foundation` from PKCE; D1 README note | 0.3.1 |

After Phase 38, no package's `Sources/` imports Foundation. swift-crypto is the one exception: it links Foundation transitively, under RFC-0045 decision D1, for the auth tier only.

### Phase 39: HTTP primitives

| Package | Port of | Tests |
|---|---|---|
| swift-httparse 0.1.0 | `httparse` | 85 |
| swift-form-urlencoded 0.1.0 | `form_urlencoded` | 11 |

### Phase 40: utility gap-fill

| Package | Port of | Tests |
|---|---|---|
| swift-semver 0.1.0 | `semver` | 34 |
| swift-base32 0.1.0 | `data-encoding` (base32 variants) | 12 |
| swift-random 0.1.0 | `rand_xoshiro` / `rand_core` | 21 |
| swift-lru 0.1.0 | `lru` | 37 |

With six new packages, the ecosystem now has **55 packages**.

**Tags:** this environment refuses tag pushes, so the release tags were pushed by hand with `phase-38-40-tags.sh`. The release commits with dated CHANGELOGs are on each `main`.

---

## Item 2: RFC-0045 commitments

There was one scope reshape: amendment 1 (bare-swift#3) dropped swift-ulid, because swift-uuid already had a `ULID` type. Its work moved into swift-uuid#2 as tranche 38F, and tranche 38G added the oauth2-client Foundation cleanup. Every other commitment shipped as written.

---

## Item 3: Policy

- **RFC-0046** was accepted. It sets Phase 41 (the 1.0 stability policy), Phase 42 (CSV, ISO 8601 and humantime) and Phase 43+ (the I/O reactor, which needs RFC-0047 before any code).
- **`docs/stability.md`** was adopted. It defines the S1–S6 criteria for 1.0.0 and what 1.0 promises.
- **CI change (bare-swift#5):** sanitizers, DocC and API stability moved from macOS to `ubuntu-24.04`, and LeakSanitizer is off on Linux because it reported false positives from `_StringStorage`. Only build-and-test still runs on macOS.

---

## Item 4: CI integrity ⚠

No `macos-26` job started anywhere in the org on 2026-12-18. GitHub documents the label as generally available, so the likely cause is an org Actions setting. Satish approved merging the 12 Phase 38–40 PRs on Linux-green: two Ubuntu versions, plus TSan, ASan and DocC.

**Risk:** a macOS-only build break could land unseen. The code has no platform-specific paths beyond `Darwin`/`Glibc`/`Musl` imports for `clock_gettime`.

**Follow-up:** once runners work, re-run CI on `main` for the merged packages, and fix anything that is red before the next release.

**Real bug found on Linux:** ThreadSanitizer crashed in `ULID.MonotonicGenerator.next()`. The crash happened when calling `generate(unixTimeMillis:using:)` with a local `SystemRandomNumberGenerator` from a Swift Testing worker thread (Swift 6.4.4). It was fixed by drawing from `ULID.generate()`. This is a candidate toolchain bug report.

---

## Phases 41 and 42: started

- **41A** has "Release 1.0.0" PRs open for swift-hex, swift-base64, swift-crc, swift-varint and swift-xxhash. Each one turns on `check-api-stability`, settles the error enum (S6), dates the CHANGELOG and lists S1–S6 with evidence. They merge after each repo's Swift 6.4 floor PR, so that 1.0.0 ships on the 6.4 floor.
- **42B and 42C** are in swift-time#2 (0.2.0), which adds:
  - `ISO8601`, ported from the `time` crate
  - `ISO8601Duration`, ported from the `iso8601` crate, because the `time` crate has no durations. This is a source-crate reshape, noted here for RFC-0046.
  - `HumanDuration`, ported from `humantime`

  It has 78 tests, with every deviation listed in `EXCEPTIONS.md`.
- **42A (swift-csv)** waits for its repo to be created.

## Recommendation

Proceed with Phase 41A and Phase 42 as above. Choose batch 41B at the next gate, working from the leaves of the dependency graph upwards, with the Phase 39–40 packages as candidates once they meet S4 (60 days without an API change).
