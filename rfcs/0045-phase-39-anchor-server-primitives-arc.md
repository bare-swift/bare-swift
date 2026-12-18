# RFC-0045 — Phase 38 re-scope + Phase 39 anchor: server primitives arc

| Field | Value |
| --- | --- |
| Status | Draft |
| Author | satishbabariya |
| Created | 2026-12-18 |
| Resolution | _(filled at merge)_ |

> Number 0045 is reserved: RFC-0044 (Swift 6.4 toolchain floor) is in flight in a separate PR.

## Summary

Re-scope **Phase 38** from swift-oauth2-client v0.4 (RFC-0043) to a short **cleanup sweep**, then anchor **Phase 39 onward** on a **server primitives arc**: the T1/T2 building blocks from [`docs/ecosystem.md`](../docs/ecosystem.md) that a Foundation-free HTTP server needs and bare-swift does not yet have. Ship them in multi-package tranches, and lighten the gate process for small changes.

## Problem

A December 2026 review of the org found:

1. **The goal is leaking.** `swift-jwt-verify` imported Foundation in its own sources, and both it and `swift-oauth2-client` depend on swift-crypto, which links Foundation. `swift-greet` (demo) imports Foundation.
2. **Main has been red in one repo for seven months.** `swift-toml`'s `ci / docc` job has failed on main since 2026-05-11 (a cross-package DocC symbol link under `--warnings-as-errors`).
3. **The CLI has never been released**, although all 49 packages were built with it.
4. **Phases 30–37 spent eight phases on five compression packages.** Several were 10–20 minute dependency bumps, each with its own RFC and gate retrospective. Meanwhile, ecosystem.md lists cheap, high-value T1 crates that are still missing.
5. **Nothing a server needs at the protocol layer exists yet.** There is no HTTP/1.x message parser and no `application/x-www-form-urlencoded` codec, even though the HTTP header packages (`swift-range`, `swift-conditional`, `swift-cookie`, `swift-bearer` and others) assume a parsed request.
6. **RFC-0043 would deepen issue 1.** JWKS verification goes through swift-crypto.

## Proposal

### Phase 38: cleanup sweep (replaces RFC-0043's scope)

| Tranche | Repo | Change | PR |
|---|---|---|---|
| 38A | swift-toml | Fix the cross-package DocC link so main goes green | swift-toml#2 |
| 38B | swift-jwt-verify | Drop the direct Foundation import and pass `[UInt8]` to swift-crypto. CHANGELOG records the remaining transitive dependency. | swift-jwt-verify#2 |
| 38C | bare-swift-cli | Add CHANGELOG and release workflow, then tag v0.1.0 after the Swift 6.4 PR | bare-swift-cli#2 |
| 38D | bare-swift | Add the `http` and `compression` tiers to the `packages/index.json` schema comment | this PR |

Phase 38 closes with **one** combined retrospective.

RFC-0043 (oauth2-client v0.4) moves back to the queue, and is reconsidered once there is a Foundation-free crypto story (see Unresolved questions).

### Phase 39+: server primitives arc

Each package follows RFC-0001 (Sendable, typed throws, one error enum, no Foundation) and RFC-0002 (source crate test vectors).

| Tranche | New package | Source crate | Why | Size |
|---|---|---|---|---|
| **39A** | `swift-httparse` | `httparse` | Zero-copy HTTP/1.x request and response head parser. It's the base layer of any server or client, and the existing header packages plug into it. | M |
| **39B** | `swift-form-urlencoded` | `form_urlencoded` | Parses and serializes form bodies and query strings, reusing `swift-uri`'s percent-encoding tables. | S |
| **40A** | `swift-semver` | `semver` | Parses versions and requirements. The CLI and the package index need it. | S |
| **40B** | `swift-ulid` | `ulid` | Sortable IDs to sit next to `swift-uuid`. Depends on 40D for entropy. | S |
| **40C** | `swift-base32` | `data-encoding` (base32 vectors) | Completes the encoding tier, and is needed for TOTP secrets. | S |
| **40D** | `swift-random` | `rand_core`, `rand_xoshiro`, `getrandom` | Seedable PRNGs and OS entropy through the `getrandom`/`arc4random_buf` syscall wrappers (Glibc and Darwin only, no Foundation). | S–M |
| **41A** | `swift-lru` | `lru` | Bounded O(1) cache, for JWKS caching, DNS and the like. | S |

Phase 39 is the HTTP pair. Phase 40 batches four small T1 packages in a single phase with a single retrospective. `swift-lru` can ride along in Phase 40 if the schedule allows.

### Process change

- **One retrospective per phase, not per tranche.** Tranches that are pure dependency bumps or doc fixes don't need their own RFC: under `rfcs/README.md` they're bug fixes or additive non-breaking changes.
- **Gate retrospectives target ~1 page.** Pattern-counting (for example "Nth consecutive clean RFC") moves out of the retrospectives.

## Alternatives considered

- **Keep RFC-0043 as Phase 38.** It adds real value for OAuth adopters, but it builds more on swift-crypto while the Foundation-free promise is broken. Deferred rather than rejected.
- **A 1.0 push first.** Freeze APIs and tag 1.0 for the most mature packages. That's valuable, but freezing before the HTTP layer exists risks freezing header-package APIs that `swift-httparse` would want to reshape.
- **Go straight to an async I/O reactor.** ecosystem.md calls it the thing that unblocks every protocol, but it's a multi-month effort that needs syscall bridging decisions. It's better to anchor it after the parsing layer exists.
- **More codec work** (brotli/deflate window carry, unifying one-shot and streaming). There's no adopter demand, as the Gate 37 survey found.

## Drawbacks

- Seven new packages raise the maintenance surface from 49 to 56.
- `swift-random` touches libc directly. It needs per-platform `#if canImport(Glibc)` / `Darwin` / `Musl` branches and CI on each.
- Deferring RFC-0043 again pushes back auth-tier adopters.

## Unresolved questions

1. **Foundation-free crypto.** Options: (a) accept swift-crypto as the one sanctioned Foundation-linking dependency and document it, (b) port pure-Swift SHA-2 and HMAC (the "crypto-adjacent" wave, rejected 29 times), or (c) bridge BoringSSL through a C target with no Foundation. Needs its own RFC before RFC-0043 resumes.
2. **`swift-httparse` API shape.** It could be `Span<UInt8>`-based (allowed by the 6.4 floor) or `UnsafeRawBufferPointer`-based. Header storage could be a fixed-capacity array, as in httparse, or growable.
3. **Naming.** Either `swift-httparse` (after the crate) or `swift-http1`.
4. **swift-greet.** Remove its Foundation import, or keep it as an explicitly non-conforming demo?

## Migration impact

None for existing packages: Phase 38 is non-breaking and Phase 39+ adds only new packages. `swift-uri` may gain an internal API for 39B's percent-encoding reuse, which would be additive.

## Resolution

_(Filled by the project lead at merge time.)_

- **Accepted** / **Rejected** / **Withdrawn**
- Date:
- Notes:
