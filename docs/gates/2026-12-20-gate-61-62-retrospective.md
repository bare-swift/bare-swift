# Gate 61–62 Retrospective: the 41D 1.0 batch and bounded nesting

**Date:** 2026-12-20
**Status:** Recommendation
**Author:** bare-swift project lead

This document reviews Phase 61 (the 41D 1.0 batch, under [`docs/stability.md`](../stability.md)) and Phase 62 ([RFC-0055](../../rfcs/0055-bounded-nesting.md): a nesting limit in every recursive parser). It also records the next phases.

---

## Verdict at a glance

| # | Criterion | Status |
|---|---|---|
| 1 | All anchored deliverables shipped and merged, with CI green | ✓ PASS (item 1) |
| 2 | Stability criteria applied; drop-outs recorded with a reason | ✓ PASS: 4 of 7 candidates reached 1.0 (item 2) |
| 3 | RFC-0055 D1–D6 met | ✓ PASS, after amendment 1 (item 3) |
| 4 | At least one substantive design decision recorded | ✓ PASS: S7, and a debug-stack budget (item 4) |
| 5 | CI integrity | ✓ PASS, with two findings: a link failure that tests can't see, and 1.0 releases merged before their dependents (item 5) |
| 6 | Next-phase anchor recorded | ✓ PASS: see item 7 |

---

## Item 1: Deliverables

**Phase 61**

| PR | What | Release |
|---|---|---|
| swift-multipart#3 | 1.0: API stability check on, error enum documented as non-frozen, `Tests/Vectors/EXCEPTIONS.md` | 1.0.0 |
| swift-brotli#3 | 1.0, same checklist | 1.0.0 |
| swift-otlp-exporter#3 | 1.0, same checklist | 1.0.0 |
| swift-publicsuffix#2 | 1.0, plus the upstream `test_psl.txt` vectors (78 checks). Fixed `xn--` labels (an internal RFC 3492 Punycode decoder) and hosts with a leading dot | 1.0.0 |
| swift-json#2 | `maxDepth` 128 and `JSONError.nestingTooDeep(line:)`; the reason json left the 1.0 batch | 0.2.0 |
| swift-time#3 | Links `libm` on Linux (item 5) | 0.2.1 |

**Phase 62**

| PR | What | Release |
|---|---|---|
| bare-swift#37 | RFC-0055 and stability criterion S7 | accepted |
| swift-cbor#3 | Depth limit over arrays, maps and tags; declared counts and lengths checked before allocating | 0.4.0 |
| swift-msgpack#3 | Depth limit over arrays and maps; counts checked before allocating; smaller recursive frame | 0.4.0 |
| swift-toml#3 | Depth limit over header segments, dotted keys, arrays of tables, inline arrays and inline tables | 0.3.0 |
| swift-jsonpath#2 | Depth limit over filters, `!`, parentheses, function calls and brackets inside filters | 0.2.0 |
| bare-swift#38 | RFC-0055 amendment 1 | — |
| umbrella | this retrospective and the index bump | — |

## Item 2: Phase 61, the 1.0 audit

Seven packages were candidates. Each was checked against S1–S6 before its PR was opened, and three dropped out:

| Package | Result | Why |
|---|---|---|
| swift-multipart | 1.0.0 | — |
| swift-brotli | 1.0.0 | — |
| swift-otlp-exporter | 1.0.0 | — |
| swift-publicsuffix | 1.0.0 | S1 was weak: the package had no upstream vectors. Porting `test_psl.txt` found two bugs, both fixed in the 1.0 PR |
| swift-json | 0.2.0 | A 400 KB `[[[[…]]]]` crashed the process. A DoS in the most depended-on format package is not 1.0. Fixed, and the cause of Phase 62 |
| swift-idna | stays 0.x | S1 fails: 2,717 of 6,387 `IdnaTestV2` (Unicode 16) vectors pass. The package maps and Punycode-encodes, but skips UTS #46 validity checks, so it accepts 3,662 inputs that must be rejected |
| swift-prometheus | stays 0.x | S4: 0.2.0 changed the API less than 60 days ago |

The idna vectors came from the `idna` 1.1.0 crate on static.crates.io, because unicode.org is blocked from the build environment.

## Item 3: RFC-0055

| # | Criterion | Result |
|---|---|---|
| D1 | One limit, default 128, `maxDepth:` overload | Met in all five parsers. What counts as a level changed for toml and jsonpath (amendment 1) |
| D2 | One `nestingTooDeep` case with a position; error enums documented non-frozen | Met: `line:` for json and toml, `offset:` for cbor and msgpack, `position:` for jsonpath |
| D3 | 1,000,000 levels throw; exactly 128 parse; siblings release depth; `maxDepth: 0` | Met. Every package has a `HostileInputTests` suite |
| D4 | Same-machine release benchmark against `main` | Met. No package got slower beyond noise (cbor 21.1 → 20.5 ms, msgpack 19.2 → 16.4 ms, toml 28.8 → 28.5 ms, jsonpath 146.5 → 143.1 ms, json 51–52 ms both) |
| D5 | S7 in `docs/stability.md` | Met in bare-swift#37 |
| D6 | swift-json as the reference | Met |

Unresolved question 2 is closed: swift-jsonschema-lite does not resolve `$ref` at all, so a recursive `$ref` can't loop. Its recursion follows the schema and instance, which swift-json now bounds.

**Amendment 1** recorded three things the build found:

- **toml headers and dotted keys do recurse,** just not in the parser. Converting the parsed tree to `TOMLValue` does, so a 200,000-segment `[a.a.…]` crashed. They count now.
- **Declared sizes were the other half of the problem.** Five bytes (`9A 7F FF FF FF` in CBOR, `DD FF FF FF FF` in MessagePack) made the decoder reserve 2^31 or 2^32 elements and abort. Both now check a declared count against the bytes that remain.
- **128 levels didn't fit a debug build.** swift-msgpack's first macOS CI run died with SIGBUS at exactly 128 levels: the debug frame for the full format switch is several KiB, and macOS gives secondary threads 512 KiB. The recursive path now handles only containers. swift-jsonpath had the same problem for filters nested in filters (about eight frames each), and now counts the bracket too.

## Item 4: Design decisions

**S7, Bounded.** A 1.0 parser or decoder of untrusted input must not be driven into unbounded recursion or allocation by its input, and must have hostile-input tests showing it. This is the criterion Phase 61 was missing: S1–S6 all passed for swift-json, and it still crashed on 400 KB of brackets.

**A stack budget, not just a depth.** A depth limit only helps if the limit fits the stack it runs on. The budget is 128 levels in a **debug** build on a **512 KiB** stack, because that is where macOS runs Swift concurrency tasks and where developers run tests. On Linux, `ulimit -s 512` before `swift test` reproduces it, and all five parsers pass there. The leaner design rule that came out of msgpack: keep the recursive function small, and move everything that doesn't recurse into a separate `@inline(never)` function.

**Releases are minors, not patches.** Adding an error case is source-breaking for an exhaustive `switch`, so each fix is a 0.x minor. No package in the index switches over these enums, and dependents of swift-json pick up 0.2.0 through their `from:` ranges with no change.

## Item 5: CI integrity finding

swift-time 0.2.0 could not be linked into an executable on Linux: `ISO8601` parsing calls `fmod`, `round` and `rint`, and nothing linked `libm`. Its tests passed because the test runner links `libm` itself. This was found only because a probe executable for the nesting audit depended on swift-msgpack, which depends on swift-time. swift-time 0.2.1 links `libm` on Linux.

Tests can't catch this, so the gap is in CI: no job links a package into an executable. Two follow-ups, left for a later phase:

- `ecosystem-resolve` could also *build* a small executable that imports every indexed module, on Linux. That catches link failures across the whole index at once.
- `package-ci` could run the Linux debug tests with `ulimit -s 512`, so the stack budget in item 4 is checked on every PR rather than only where macOS happens to run it.

**A second finding: the 1.0 releases split the graph.** This PR's first `ecosystem-resolve` run failed. Seven packages still asked for `from: "0.x"` of a package that Phase 61 took to 1.0: content-encoding (brotli), and tracing-otlp, log-otlp, distributed-tracing-bridge, otlp-json, log-bridge and metrics-bridge (otlp-exporter). In SwiftPM, `from: "0.2.0"` stops below 1.0.0, so none of them could share a build with the new releases. This is exactly the split RFC-0054 repaired in Phase 60, and S2 already requires the fix. Phase 61 merged the 1.0 releases without bumping their dependents. They are being released in three layers, in dependency order, and this index includes their new versions.

The rule this adds: **a 1.0 release is not done until every indexed dependent's floor accepts it.** Before merging a 1.0 PR, list its dependents (`ecosystem-resolve` with the candidate versions finds them) and prepare their floor bumps in the same phase.

## Item 6: What was checked, and what wasn't

The release-build crash probes (200,000 levels, and oversized length headers for the byte formats) were run against the five recursive parsers, and all five crashed before their fixes. The 1.0 packages were reviewed against S7 by reading their parsers during Phase 61 (RFC-0055 D5): none recurses on input nesting, and swift-brotli caps its output. They were not fuzzed or probed with oversized headers. A shared hostile-input probe that runs over every indexed parser would make S7 checkable rather than reviewed; it fits with the CI follow-ups in item 5.

## Item 7: Next phases

1. **Phase 63: an HTTP/1.1 client over swift-net.** swift-http1's sans-IO `Call` driven over `TCPStream`, with content-encoding on responses, connection reuse and timeouts. It needs an RFC first (RFC-0056). This was the Phase 62 candidate in gate 59–60, deferred for RFC-0055.
2. **Phase 64: swift-idna validity.** Implement the UTS #46 validity criteria (bidi, joiners, contextual rules, `CheckHyphens`, `STD3`) so that all of `IdnaTestV2` passes, and then put swift-idna to 1.0. swift-publicsuffix and swift-uri would benefit.
3. **CI follow-ups from item 5** (link check in `ecosystem-resolve`, 512 KiB debug stack in `package-ci`), as one umbrella PR alongside either phase.

**Not a phase:** swift-prometheus reaches S4 about 60 days after its 0.2.0 API change. swift-json, cbor, msgpack, toml and jsonpath restart their S4 clocks today, because each added a public overload.
