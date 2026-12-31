# Package stability policy (1.0)

Adopted by [RFC-0046](../rfcs/0046-phase-41-anchor-stability-gap-fill-reactor.md). This document says when a bare-swift package may release 1.0.0, and what 1.0 promises afterwards.

## Criteria for 1.0.0

A package may tag 1.0.0 only when all of the following hold. Its 1.0 PR description lists each item with evidence.

| # | Criterion | Evidence |
|---|---|---|
| S1 | Test parity: the source crate's test vectors pass, and `Tests/Vectors/EXCEPTIONS.md` gives a reason for every test that isn't ported (RFC-0002). | EXCEPTIONS.md is current |
| S2 | Foundation-free: no `import Foundation` under `Sources/`. Every dependency is itself 1.0, or is swift-crypto under RFC-0045 D1, and the manifest's version range for it starts at 1.0.0 or later (amended by RFC-0054). | `grep -rn "import Foundation" Sources` is empty |
| S3 | Documented: every public symbol has DocC, and `generate-documentation --warnings-as-errors` passes. | CI `docc` job |
| S4 | Settled: no public API change in the last two minor releases, or in the last 60 days, whichever is longer. | CHANGELOG |
| S5 | Guarded: `check-api-stability: true` in the package's `ci.yml`, and green against the latest tag. | CI `api-stability` job |
| S6 | The error enum is either `@frozen`, or documented as non-frozen, telling adopters to add a `default:` case. | DocC on the error type |
| S7 | Bounded: a parser or decoder of untrusted input cannot be driven into unbounded recursion or allocation by its input. Nesting is limited, and output size is limited where the format can expand, as in decompression (added by RFC-0055). | Tests with hostile input, and a passing target in `probes/` for each untrusted-input entry point (RFC-0059) |

## What 1.0 promises

- **Semantic versioning.** A patch release fixes bugs. A minor release adds API. A major release is needed for any source-breaking change to the public API, including adding a case to a `@frozen` enum.
- **Deprecation before removal.** Deprecate API with `@available(*, deprecated, message:)` for at least one minor release before the major release that removes it.
- **Toolchain floor.** Raising the Swift toolchain floor (RFC-0044) is not counted as a breaking change. It is announced in the CHANGELOG one minor release ahead.
- **Behaviour.** Bringing a result into line with the upstream crate's test vectors counts as a bug fix, even if someone relied on the old output. Say so in the CHANGELOG.

## Process

1. Open a PR titled `Release 1.0.0` that:
   - enables `check-api-stability: true`
   - freezes or documents the error enum (S6)
   - moves the CHANGELOG `[Unreleased]` notes under `## [1.0.0] - <date>`
   - lists S1–S7 with evidence
2. Merge when CI is green, tag `v1.0.0`, and update `packages/index.json`.
3. Record the release in the phase retrospective.

## Batches

- **41A:** swift-hex, swift-base64, swift-crc, swift-varint, swift-xxhash.
- **41B and later:** chosen at each phase retrospective, working from the leaves of the dependency graph upwards.
