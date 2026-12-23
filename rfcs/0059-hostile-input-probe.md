# RFC-0059: A hostile-input probe over every parser

| Field | Value |
| --- | --- |
| Status | Accepted |
| Author | Claude (for @satishbabariya) |
| Created | 2026-12-23 |
| Resolution | Accepted 2026-12-23 (delegated) |

## Summary

Stability criterion S7 (RFC-0055) says a 1.0 parser must survive hostile input: no crash, and bounded time and memory. Today S7 is checked by reading code. This RFC adds a probe that feeds the same families of hostile input to every indexed entry point that takes untrusted input, runs weekly and on index changes, and fails on a crash, a timeout, or any single input that takes over two seconds. Its first run found a quadratic lookup in swift-publicsuffix 1.0.0, fixed here as 1.0.1.

## Problem

Gate 61–62 (item 6) recorded that the 1.0 packages were reviewed against S7 but not fuzzed or probed. The nesting crashes RFC-0055 fixed were found by hand-written probes for five formats. Nothing re-runs those probes, and nothing covers the other parsers: the HTTP header parsers, the URL and IDNA stack, the decompressors, the date and version parsers.

## Proposal

### D1: Targets

`probes/Sources/HostileProbe/Targets.swift` lists one target per public entry point that takes untrusted bytes or text, with one or more valid seed inputs and, for recursive formats, the token that opens (and closes) one level. The first version has 42 targets in 40 packages: base64, base32, hex, varint, CBOR, MessagePack, JSON, TOML (arrays and inline tables), CSV, JSONPath, JSON Pointer, JSON Patch, JSON Schema, `Cookie` and `Set-Cookie`, MIME types, multipart bodies, `Link`, `Range` and `Content-Range`, ETag lists, Basic and Bearer auth, HTTP dates, HTTP heads and chunk sizes (httparse), URIs, IDNA, the public suffix list, dotenv, SemVer, form bodies, JWT claims, RFC 3339, RFC 1123, ISO 8601 dates and durations, human durations, UUID and ULID, deflate, zlib, gzip, brotli, content-encoding, and WebSocket frames.

Packages that only encode, or whose input is trusted configuration, are not targets.

### D2: Inputs

For each target, in one process:

1. the empty input, each of the 256 single bytes, and each seed;
2. 3,000 mutations of each seed (bit flips, interesting bytes, inserts, deletes, truncation, duplicated runs) and 2,000 random inputs up to 512 bytes, from a fixed-seed generator so runs repeat;
3. 1 MiB of each seed repeated, and 1 MiB of each of 17 structural bytes (`a`, `0`, `-`, `=`, `"`, `\`, `[`, `{`, `%`, `&`, `,`, `;`, `:`, newline, space, NUL, 0xFF);
4. for recursive formats, 200,000 levels, unclosed and closed.

Decompressors are called with `maxOutput` 16 MiB, as a server would.

### D3: Verdicts

`scripts/hostile-probe.py` generates a package that pins each imported package to its indexed version (as `ecosystem-resolve` does), builds the probe in release, and runs each target in its own process under a 4 GiB address-space limit and a 10-minute timeout. A target fails on a crash (the input is kept, by re-running with `--trace`), on the timeout, or if any single input takes longer than 2 seconds: super-linear time on a 1 MiB input is a denial of service just like a crash.

### D4: CI

A `hostile-probe` workflow in the umbrella runs the script weekly and on pull requests that touch `packages/index.json`, `probes/` or the script, on `ubuntu-24.04`. S7 in `docs/stability.md` points to it: a 1.0 candidate with an untrusted-input entry point needs a target here, passing.

### D5: First findings

| Package | Finding | Fix |
|---|---|---|
| swift-publicsuffix 1.0.0 | Matching tried every suffix of the host, quadratic in the number of labels: a 1 MiB host of one-letter labels took minutes. `xn--` labels were decoded at any length, and decoding is quadratic in length | 1.0.1: only as many trailing labels as the longest rule has are looked at; labels over 63 bytes are not decoded. No result changes |

## Alternatives considered

- **libFuzzer (`-sanitize=fuzzer`).** Coverage-guided fuzzing finds more, but needs a harness per package, long runs and a corpus to keep. The probe is cheap, deterministic and runs in CI in minutes; libFuzzer can come later for the formats where the probe keeps finding things.
- **A probe step in each package's CI.** Each package would carry its own copy of the input families. One probe over the index keeps them in one place and tests the versions people actually get.

## Drawbacks

- About 10–20 minutes of CI a week.
- Targets have to follow API changes in 0.x packages; the probe fails to build when one changes, which is noticed on the index PR.

## Unresolved questions

None.

## Migration impact

swift-publicsuffix 1.0.1 is a patch release. No other package changes.
