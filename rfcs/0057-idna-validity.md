# RFC-0057: UTS #46 validity in swift-idna

| Field | Value |
| --- | --- |
| Status | Accepted |
| Author | Claude (for @satishbabariya) |
| Created | 2026-12-23 |
| Resolution | Accepted 2026-12-23 (delegated) |

## Summary

swift-idna 0.2 maps and Punycode-encodes host names but skips the validity checks of UTS #46, so it passes only 2,717 of the 6,387 `IdnaTestV2` vectors for Unicode 16 and accepts names that every browser and resolver rejects. This RFC adds the missing checks (bidi, joiners, leading combining marks, Punycode label validity, `UseSTD3ASCIIRules`, `VerifyDnsLength`), adds options that match the `idna` 1.1.0 crate's two entry points, and releases it as swift-idna 0.3.0. Version 1.0 follows once the API has been stable for the S4 window.

## Problem

The Phase 61 audit (gate 61–62 retrospective) dropped swift-idna from the 1.0 batch on S1: the source crate's test vectors don't pass. The failures fall into a few groups:

| Missing check | UTS #46 step | Example accepted by 0.2 |
|---|---|---|
| Bidi rule (RFC 5893) | V8, `CheckBidi` | `a.\u{05D0}1` style mixes, an RTL label ending in a European digit after Arabic digits |
| ContextJ (RFC 5892 A.1, A.2) | V7, `CheckJoiners` | U+200D or U+200C between two Latin letters |
| Leading combining mark | V5 | a label that starts with U+0301 |
| ACE label validity | 4.1, V1, V4, V6 | `xn--` labels that decode to ASCII, to non-NFC text, to text with a dot or with mapped code points, or that contain non-ASCII |
| `UseSTD3ASCIIRules` | 4.1 step 1 | `a_b.example`, `⑴.example` (maps to `(1)`) when strict rules are asked for |
| `VerifyDnsLength` | 4.2 | empty labels, labels over 63 bytes, names over 253 bytes, in `toASCII` |

There is also a wrong check: `toUnicode` throws `labelTooLong` for labels over 63 scalars, which UTS #46 does not ask for.

swift-uri uses `IDNA.toASCII` for special-scheme hosts (WHATWG URL), and the HTTP client resolves host names, so accepting invalid names is a correctness and spoofing problem (bidi and joiner rules exist to stop look-alike names), not only a test gap.

## Proposal

### D1: Port the crate's processing, fail fast

Port `idna` 1.1.0's `uts46.rs` processing (UTS #46 revision 33, Unicode 16.0, nontransitional). The crate marks errors with U+FFFD and keeps going so it can render a best-effort string; swift-idna throws on the first error instead, which is what its typed-throws API already does. The checks and their order follow the crate:

1. Map each scalar through the mapping table (`ignored` dropped, `disallowed` an error, `deviation` kept), then NFC.
2. With `useSTD3ASCIIRules`, any ASCII scalar in the mapped text other than `a-z`, `0-9`, `-` and `.` is an error.
3. Split at `.`. For a label that starts with `xn--`: non-ASCII, a trailing `-` (empty or ASCII-only result), more than 2,000 bytes after the prefix, or a Punycode failure is an error. The decoded label must be unchanged by mapping and NFC, must not contain `.`, and with STD3 must not contain other non-LDH ASCII.
4. Each label: `checkHyphens` (no leading or trailing `-`, no `--` at positions 3–4); no leading `General_Category=Mark`; ContextJ for U+200C and U+200D (virama before, or for U+200C the joining-type context `(L|D) T* ZWNJ T* (R|D)`); a non-ASCII label longer than 1,000 scalars is an error (the crate's quadratic-time guard).
5. If any scalar in the name has bidi class R, AL or AN, every non-empty label must pass the RFC 5893 rules.
6. `toASCII` encodes non-ASCII labels as `xn--…`, keeps a valid `xn--` input label lower-cased, and with `verifyDnsLength` rejects a trailing dot, empty labels, labels over 63 bytes and names over 253 bytes.

Bidi and joiner checks are always on, as in the crate.

### D2: Options

```swift
public struct IDNA.Options: Sendable, Hashable {
    public var useSTD3ASCIIRules: Bool
    public var checkHyphens: Bool
    public var verifyDnsLength: Bool   // toASCII only
    public init(useSTD3ASCIIRules: Bool = false, checkHyphens: Bool = false, verifyDnsLength: Bool = false)
    public static let lenient: Options   // all false: the crate's domain_to_ascii, WHATWG URL "domain to ASCII"
    public static let strict: Options    // all true: the crate's domain_to_ascii_strict, the IdnaTestV2 configuration
}

public static func toASCII(_ host: String, options: Options = .lenient) throws(IDNAError) -> String
public static func toUnicode(_ host: String, options: Options = .lenient) throws(IDNAError) -> String
```

The default is `.lenient`, the crate's `domain_to_ascii`. That is a behaviour change from 0.2, which checked hyphens by default; callers who want 0.2's hyphen rule pass `Options(checkHyphens: true)`. `compareEqual` uses `.lenient`.

### D3: Errors

`IDNAError` gains `bidiRule`, `invalidJoiner`, `leadingCombiningMark`, `invalidACELabel` (an `xn--` label that fails step 3 other than by Punycode decoding), `emptyLabel` and `domainTooLong`. STD3 violations throw the existing `disallowedCharacter(_:)`. `mappingNotFound` stays (never thrown with the bundled table).

### D4: Data

Four range tables are generated from Unicode 16.0 UCD files by the existing `scripts/regenerate-idna-tables.swift`: bidi class (only the classes the rules distinguish), joining type, `General_Category=Mark`, and canonical combining class 9 (virama). The script gains a local-directory mode because unicode.org is not reachable from the build environment; the same files come from `unicode-org/unicodetools` on GitHub and are byte-identical (the crate's `IdnaTestV2.txt` matches that copy).

### D5: Vectors

Port the crate's `tests/uts46.rs` harness over `IdnaTestV2.txt`: `toUnicode` with `.strict` minus DNS length (ignoring `X4_2` as the crate does) and `toASCII` with `.strict`. Transitional (`toAsciiT`) columns are skipped, as in the crate. All 6,387 lines must pass. Port `punycode_tests.json` and `bad_punycode_tests.json` too if they are not already covered.

### D6: Release and 1.0

This is swift-idna 0.3.0: new error cases and a changed default are API changes. S4 then holds 1.0 until 60 days after 0.3.0 is tagged. swift-uri moves to `from: "0.3.0"` in the same phase (it calls `toASCII` with the default, which becomes the WHATWG-correct lenient mode) and gets a minor release.

## Alternatives considered

- **Keep 0.2's defaults (hyphens checked, no STD3).** No mainstream entry point uses that mix. The crate's two presets map onto the two real uses, URL parsing and strict DNS names, and a port should follow the crate.
- **Collect all errors like the crate.** The crate needs that to render URLs with U+FFFD for display. swift-idna has no display API, and one typed error is the bare-swift convention (RFC-0001).
- **Read properties from the Swift standard library (`Unicode.Scalar.Properties`).** It has general category and canonical combining class, but not joining type, and its Unicode version follows the toolchain, so the vectors would pass or fail depending on the compiler. Bundled tables pin Unicode 16.0.

## Drawbacks

- About 30–60 KB more generated source.
- Input that 0.2 accepted is now rejected (that is the point), and input with leading or trailing hyphens that 0.2 rejected is accepted by default.

## Unresolved questions

None blocking. A `toASCII` that also returns which labels changed (for display policy) can come later if a consumer needs it.

## Migration impact

- swift-idna 0.3.0: switches over `IDNAError` need the new cases; callers relying on the hyphen check pass options.
- swift-uri: floor to 0.3.0, minor release; its WPT host tests should pass at least as many cases.
