# RFC-0058: CI checks that tests can't make

| Field | Value |
| --- | --- |
| Status | Accepted |
| Author | Claude (for @satishbabariya) |
| Created | 2026-12-23 |
| Resolution | Accepted 2026-12-23 (delegated) |

## Summary

Two kinds of bug have reached releases with all tests green: a library that can't be linked into a program on Linux, and recursion that fits the 8 MiB Linux test stack but not the 512 KiB stack of a macOS secondary thread. This RFC adds a Linux `integrity` job to `package-ci` that links each package into an executable and runs its debug tests on a 512 KiB stack, and makes `ecosystem-resolve` link every indexed package at its indexed version. Building the check found two more broken 1.0 releases, fixed here.

## Problem

The gate 61–62 retrospective (item 5) recorded both gaps and left them for a later phase:

- **Link failures.** swift-time 0.2.0 calls `round`, `rint` and `fmod` (through `Double.rounded()` and `truncatingRemainder`). On Linux, without Foundation, nothing links `libm`, so any executable using `Time` fails to link. The tests passed because the test runner links `libm` itself. It was found by accident.
- **Stack budget.** RFC-0055 bounds nesting at 128 levels, and the gate 61–62 rule is that 128 levels must pass debug tests on a 512 KiB stack, the size of a macOS secondary thread's stack. CI checks that only on macOS, whose runners are the org's bottleneck (often not assigned for hours, and in December 2026 not at all).

Running the link check over the index on 2026-12-23 found two more packages with the swift-time bug, both already at 1.0:

| Package | Release | Missing |
|---|---|---|
| swift-statsd | 1.0.1 | `round`, `rint`, `floor`, `ceil`, `trunc` |
| swift-hdrhistogram | 1.0.0 | the same, plus `sqrt` |

A first attempt that linked the whole index into one executable passed: swift-crypto pulls in Foundation, which links `libm` for everyone. The check has to link each package on its own.

## Proposal

### D1: `ecosystem-resolve --link`

After resolving, `scripts/ecosystem-resolve.py --link` writes one executable target per indexed package, depending on all of that package's library products and importing its module, and builds them. The weekly and per-PR `ecosystem-resolve` workflow runs with `--link`, so the index's own versions are checked together. Its timeout goes from 30 to 60 minutes.

### D2: link check per package

`scripts/link-check.py <package-dir>` writes a throwaway executable that depends on the package by path, imports every module of every library product, builds it and runs it. This catches the bug before release rather than after.

### D3: the `integrity` job

`package-ci` gains a job on `ubuntu-24.04`, with no macOS leg, so it reports without a macOS runner:

1. check out the package and `bare-swift/bare-swift` (for `link-check.py`);
2. `python3 .bare-swift/scripts/link-check.py .`;
3. `ulimit -s 512 && swift test` (debug). glibc sizes new threads' stacks from `RLIMIT_STACK`, so the limit reaches the test and concurrency threads, as on macOS.

Step 3 can be turned off with the `small-stack: false` input, only with a reason in the package's `Tests/Vectors/EXCEPTIONS.md`.

### D4: fixes

swift-statsd 1.0.2 and swift-hdrhistogram 1.0.1 link `libm` on Linux (`.linkedLibrary("m", .when(platforms: [.linux, .android]))`), as swift-time 0.2.1 does. Patch releases: no API change.

### D5: rollout order

`package-ci` is used at `@main`, so the new job applies to every package's next CI run as soon as it merges. Before merging it, every indexed package must pass both checks at its current `main`: the link check (D1 over the index), and the small-stack tests (a local sweep over every indexed package, recorded in the gate retrospective). A package that fails gets its fix first, or an opt-out with a reason.

## Alternatives considered

- **Link `libm` from `package-ci` with a linker flag.** It would hide the bug in CI and leave it for users.
- **A hostile-input probe over every parser** (gate 61–62 item 6), so S7 is tested rather than reviewed. Worth doing, but it is a test harness per format, not a CI step; it stays a candidate for a later phase.
- **Run the small-stack tests in the existing `build-and-test` matrix.** That would add a step to the macOS leg too, which already has the small stack by nature, and double the Linux time. A separate job keeps the matrix as it is.

## Drawbacks

- Every package CI run gets one more Linux job, about two minutes.
- `ecosystem-resolve` builds the whole index, about 10–15 minutes instead of 1.

## Unresolved questions

None.

## Migration impact

- swift-statsd 1.0.2, swift-hdrhistogram 1.0.1: patch releases; dependents' `from: "1.0.0"` floors already accept them.
- Packages with `ci.yml` calling `package-ci.yml@main`: nothing to change unless they need `small-stack: false`.
