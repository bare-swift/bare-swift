# RFC-0055: Bounded nesting in every recursive parser

| Field | Value |
| --- | --- |
| Status | Accepted |
| Author | Claude (for @satishbabariya) |
| Created | 2026-12-20 |
| Resolution | Accepted 2026-12-20 (delegated) |

## Summary

Five bare-swift parsers recurse once per level of nesting with no limit: swift-json, swift-cbor, swift-msgpack, swift-toml and swift-jsonpath. Each one crashes the process with a stack overflow on input nested about 200,000 levels deep. This RFC gives all of them the same `maxDepth` limit and error, adds a stability criterion that keeps new parsers from repeating the mistake, and records the swift-json fix that already shipped.

## Problem

These packages exist so that Swift servers can parse what clients send. A parser that recurses per level of nesting without a limit turns one small request into a crash, which is a denial of service:

| Package | Input that crashes it (200,000 levels) | Size |
|---|---|---|
| swift-json 0.1.0 | `[[[[…]]]]` | 400 KB |
| swift-cbor 0.3.0 | `0x81` repeated (array of one element) | 200 KB |
| swift-msgpack 0.3.0 | `0x91` repeated (fixarray of one element) | 200 KB |
| swift-toml 0.2.0 | `a = [[[[…]]]]`, or nested inline tables `{b = {b = …}}` | 400 KB–1 MB |
| swift-jsonpath 0.1.0 | `$[?((((…@.a…))))]`, or `$[?!!!!…@.a]` | 200–400 KB |

All of these were reproduced on Linux with Swift 6.4.4 in a release build: every input ended in SIGSEGV. They were found while auditing swift-json for the Phase 61 1.0 batch. None of the five has a test that would catch this, and the stability policy (`docs/stability.md`) does not ask for one.

The Rust crates these formats are usually compared with all bound recursion: `serde_json` stops at 128 levels, `ciborium` at 256, `rmpv` at 1,024 and `toml_edit` at 80.

## Proposal

**D1: One limit, the same in every parser.** Each parse or decode entry point keeps its signature and applies a default limit. An overload takes `maxDepth:`:

```swift
public static let defaultMaxDepth = 128
public static func decode(_ bytes: Bytes) throws(CBORError) -> CBORValue            // uses defaultMaxDepth
public static func decode(_ bytes: Bytes, maxDepth: Int) throws(CBORError) -> CBORValue
```

The default is 128 everywhere: `serde_json`'s value, and well within a 512 KiB stack (the default for secondary threads on macOS). A nesting level means one container entered:

- swift-json: an array or an object.
- swift-cbor: an array, a map or a tag.
- swift-msgpack: an array, a map or an ext wrapper, if the decoder recurses into it.
- swift-toml: an array or an inline table inside a value. Table headers (`[a.b.c]`) and dotted keys do not recurse, so they don't count.
- swift-jsonpath: a parenthesised sub-expression, a `!` operand, or a filter query nested inside a filter.

**D2: One error case.** Each error enum gets `case nestingTooDeep`, with a position where the enum already carries one: `line:` for JSON and TOML, `offset:` for byte formats, and `position:` for JSONPath. Adding a case is source-breaking for an exhaustive `switch`, so each package releases a new 0.x minor. All of the error enums are documented as non-frozen.

**D3: Tests.** Each package adds a test that 1,000,000 levels throw `nestingTooDeep` and do not crash. It also tests that exactly `defaultMaxDepth` levels parse, that siblings release depth (a wide document at a small `maxDepth`), and that `maxDepth: 0` accepts scalars only.

**D4: Measure.** The depth counter sits on the parse path. Each PR records a same-machine release benchmark against main, following the gate 50–51 rule.

**D5: New stability criterion S7.** `docs/stability.md` adds:

> S7 | Bounded: a parser or decoder of untrusted input cannot be driven into unbounded recursion or allocation by its input. Nesting is limited (RFC-0055), and output size is limited where the format can expand (as in decompression). | Tests with hostile input

S7 applies to new 1.0 candidates. The 1.0 packages were reviewed against it during Phase 61: none of them recurses on input nesting, and swift-brotli caps decompressed output (`Brotli.defaultOutputCap`, 64 MiB). swift-deflate, still 0.x, offers `Streaming.Decoder(maxOutput:)`; S7 will apply to it at its own 1.0.

**D6: swift-json already shipped.** swift-json 0.2.0 (swift-json#2, Phase 61) implements D1–D4 with `JSONError.nestingTooDeep(line:)`. This RFC adopts it as the reference.

## Alternatives considered

- **Rewrite the parsers to be iterative, with an explicit stack.** This removes the stack limit but not the problem: a 1 GB document nested a million deep still allocates without bound, and the result type is itself recursive, so walking or freeing it can still overflow. A depth limit is needed anyway, and once there is one, recursion within it is safe and simpler.
- **Run parsing on a thread with a large stack.** This moves the limit instead of making it explicit, and the bare-swift parsers are synchronous library calls that don't own threads.
- **Make the default limit very large (10,000).** At that depth, the recursive `deinit` of a deep `JSONValue` or `CBORValue` can itself overflow a secondary thread's stack. 128 matches `serde_json` and covers every real document seen in the test suites.

## Drawbacks

- Documents nested deeper than 128 levels need `maxDepth:`. That is rare in practice, and `serde_json` users live with the same default.
- Four more 0.x minor releases, and their dependents (swift-otlp-json uses swift-json; swift-jsonpatch, swift-jsonpath, swift-jsonschema-lite and swift-jwt-claims use swift-json) pick them up through their `from:` ranges with no change. No package in the index switches over these error enums.

## Unresolved questions

1. Should the encoders (`serialize` and `encode`) also refuse deep values built in code? They recurse too, but their input is not untrusted. Left out; a value deep enough to overflow is a programming error.
2. `swift-jsonschema-lite` recurses over the schema and the instance. Both come from swift-json, so they are now bounded, but a schema with recursive `$ref` could loop. A follow-up checks this.

## Migration impact

- swift-cbor 0.4.0, swift-msgpack 0.4.0, swift-toml 0.3.0 and swift-jsonpath 0.2.0 each add one error case and an overload. Code that switches exhaustively over the error enum adds the case or a `default:`.
- No 1.0 package changes.

## Resolution

- **Accepted**
- Date: 2026-12-20
- Notes: Found by the Phase 61 audit. Phase 62 builds it. Satish delegated direction ("complete autonomy … completing project").
