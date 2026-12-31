# RFC-0060: TLS 1.3 for the HTTP client

| Field | Value |
| --- | --- |
| Status | Accepted |
| Author | Claude (for @satishbabariya) |
| Created | 2026-12-23 |
| Resolution | Accepted 2026-12-24: the project lead chose option 1 (port rustls on swift-crypto) |

## Summary

swift-http-client 0.1 speaks plain HTTP only (RFC-0056 left TLS out). This RFC proposes a TLS 1.3 client ported from rustls, on swift-crypto, in three phases: certificate validation (a port of rustls-webpki), the TLS client state machine (a port of rustls's client), and `https` in the HTTP client. It amends RFC-0045 D1 so swift-crypto may be used by the new `tls` tier as well as the auth tier.

## Problem

Almost every real HTTP request is HTTPS. Without TLS, the client is only useful inside a trusted network or behind a proxy. There are three ways to get TLS:

1. **Port rustls on swift-crypto.** Pure Swift, the same approach as the rest of the project, and swift-crypto is already sanctioned (auth tier). Most work.
2. **Bind the platform's TLS** (OpenSSL on Linux, Network.framework on macOS). Quickest, but adds a C system dependency the project has avoided, two code paths with different behaviour, and OpenSSL version drift on Linux.
3. **No TLS.** Leave HTTPS to a proxy or sidecar.

The project lead chose option 1 on 2026-12-24.

## Proposal

### D1: Scope

TLS 1.3 client only (RFC 8446). No TLS 1.2, no server, no session resumption or 0-RTT, no client certificates in the first version. Those are the parts of rustls a client needs least and that carry the most risk. A server that only speaks TLS 1.2 gets a clear `protocolVersion` error.

- Cipher suites: `TLS_AES_128_GCM_SHA256`, `TLS_AES_256_GCM_SHA384`, `TLS_CHACHA20_POLY1305_SHA256`.
- Key exchange: X25519, secp256r1.
- Signatures: ECDSA P-256 and P-384 with SHA-256/384, RSA-PSS (SHA-256/384/512), Ed25519; RSA PKCS#1 v1.5 for certificates only, as RFC 8446 § 4.2.3 allows.
- ALPN (`http/1.1`), SNI, certificate validation against bundled Mozilla roots or a caller's roots.

### D2: Packages

| Phase | Package | Ports | Tier |
|---|---|---|---|
| 67 | swift-webpki (modules `WebPKI`, `WebPKICrypto`) | rustls-webpki 0.103: DER, certificate parsing, path building, name and validity checks, signature checks through a protocol; `WebPKICrypto` has the algorithms | tls |
| 67 | swift-webpki-roots (module `WebPKIRoots`) | webpki-roots 1.0: the Mozilla root store as data | tls |
| 68 | swift-tls (module `TLS`) | rustls 0.23 client: a sans-IO handshake and record layer (`feed` bytes in, `read` plain text and bytes to send out), like swift-websocket | tls |
| 69 | swift-http-client 0.2 | `https` URLs: `Agent` wraps the TCP stream in `TLS.ClientConnection` | io |

`WebPKI` parses and builds paths without swift-crypto; the algorithms are in a second module, `WebPKICrypto`, so certificate parsing stays usable on its own. The package was first called swift-x509, renamed before any code was pushed: Apple's swift-certificates already has a module named `X509`, and two modules with one name can't be in the same build.

### D3: Crypto policy (amends RFC-0045 D1)

swift-crypto stays the only sanctioned Foundation-linking dependency. It may now be used by the `tls` tier as well as auth. Packages that use it say so in their README, as auth packages do. RSA comes from swift-crypto's `_CryptoExtras`. No other crypto code is written by hand: the project ports protocol logic, not primitives.

### D4: Tests

- swift-webpki: rustls-webpki's test suite and its certificate fixtures, ported under RFC-0002.
- swift-tls: rustls's client unit tests where they don't need its server; RFC 8448 example handshake traces as byte-level vectors; and handshakes against `openssl s_server` in CI (Linux has it) with each cipher suite, key exchange and signature scheme, plus wrong-host, expired and untrusted certificates.
- The hostile-input probe (RFC-0059) gets targets for certificate parsing and for the TLS record and handshake parsers.

### D5: Bounds (S7)

Record size 2^14 + 256 bytes, handshake messages up to 64 KiB, certificate chains up to 10 certificates and 64 KiB in all, ASN.1 nesting up to 32 levels. All are errors, not crashes, and the probe checks them.

*Amended after Phase 68:* the ports keep the crates' own bounds instead. Records carry at most 2^14 bytes of plaintext (2^14 + 256 of ciphertext) and handshake messages at most 64 KiB (rustls), so a certificate chain is bounded by the 64 KiB Certificate message, not by a count. Path building takes at most 6 intermediates, 100 signature checks and 200,000 build steps (rustls-webpki). Certificate DER is parsed against its fixed structure, with no generic recursion, so there is no nesting depth to limit. The probe has targets for both (`tls-client-flight`, `tls-client-chunked`, `webpki-certificate`).

### D6: Phase 67 result

swift-webpki 0.1.0 ports rustls-webpki 0.103.17 with 284 tests (the repository's `tests/` from the git tag, the `src/` unit tests, Chromium's signed-data vectors and the rustls-pki-types server name tables). Not in 0.1:

- Certificate revocation lists. Browsers' and rustls's default verifiers don't check them either; the 139 CRL tests can be ported with CRL support later.
- P-521 and ML-DSA, which upstream has only with its `aws-lc-rs` backend. The port follows the `ring` backend.
- BetterTLS, which upstream runs only on request (`#[ignore]`). It becomes an opt-in job.

Path building parses each intermediate once rather than per attempt, and certificates share one storage object. The worst-case budget test (200,000 path-building steps) went from 51 s to 8 s in a debug build.

### D7: Phase 68 result

swift-tls 0.1.0 ports the rustls 0.23.49 TLS 1.3 client, sans-IO, with 124 tests: RFC 8448 sections 3, 5, 6 and 7 replayed byte for byte, rustls's key schedule, deframer, joiner, handshake codec and client tests, an in-memory test server for refusal cases with 1,500 mutated handshake messages, and handshakes against `openssl s_server` (skipped where OpenSSL 3 is missing). swift-webpki-roots 0.1.0 carries the Mozilla roots from webpki-roots 1.0.12. Porting found two bugs, both fixed before release: no automatic KeyUpdate at the AES-GCM confidentiality limit (2^24 records), and the has-decrypted flag being reset on a key change, which let a plaintext alert through after the handshake. Not in 0.1: `https` in swift-http-client (Phase 69), TLS 1.2, resumption, 0-RTT and client certificates.

## Alternatives considered

Options 2 and 3 above. Also: port only the rustls handshake and use the platform's certificate verifier. That still needs both platform bindings for the part that is hardest to get right the same on both, so it saves little.

## Drawbacks

- The most work of any phase so far, and security-critical. Each phase has a gate review, and swift-tls stays 0.x until an outside review.
- swift-crypto links Foundation on Linux, so an HTTPS client links Foundation transitively, as the auth packages already do.

## Unresolved questions

- Whether to offer the platform verifier as an option later, for enterprise roots in the system store.

## Migration impact

None for existing packages. swift-http-client gains `https` in 0.2.0; plain HTTP is unchanged.
