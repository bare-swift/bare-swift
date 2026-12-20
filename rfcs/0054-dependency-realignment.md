# RFC-0054: Realign dependencies on the 1.0 packages, and check that the index resolves

| Field | Value |
| --- | --- |
| Status | Accepted |
| Author | Claude (for @satishbabariya) |
| Created | 2026-12-20 |
| Resolution | Accepted 2026-12-20 (delegated) |

## Summary

Seven packages are 1.0: swift-bytes, swift-base64, swift-hex, swift-varint, swift-mime, swift-jsonpointer and swift-crc. Twenty-two packages still declare those dependencies as `from: "0.1.0"`. In SwiftPM that range stops below 1.0.0, so those packages cannot share a package graph with anything that needs the 1.0 releases. That already includes swift-deflate 0.7+ and swift-websocket 0.2.

Phase 60 moves every such declaration to `from: "1.0.0"` and releases each affected package, working from the leaves upward. Two things stop this from happening again:

- The umbrella gets a CI job that resolves the latest version of every indexed package in one graph.
- Stability criterion S2 is amended so that a dependency's declared range must admit its 1.0 release.

## Problem

The gate 57–58 retrospective found the split in the compression stack: swift-gzip, swift-zlib and swift-content-encoding cannot be used next to swift-websocket 0.2. A survey of every indexed package's `Package.swift` on `main` shows the split is ecosystem-wide.

| Package | Declarations below a 1.0 dependency |
|---|---|
| swift-basic-auth (1.0) | base64 |
| swift-statsd (1.0) | bytes |
| swift-brotli, swift-cbor, swift-msgpack, swift-oauth2-client, swift-prometheus, swift-uri | bytes |
| swift-gzip | bytes, crc (and deflate 0.6) |
| swift-zlib | bytes (and deflate 0.6) |
| swift-content-encoding | bytes (and deflate, gzip, zlib, brotli) |
| swift-multipart | bytes, mime |
| swift-jsonpatch, swift-jsonschema-lite | jsonpointer |
| swift-jwt-verify, swift-otlp-json | base64 |
| swift-otlp-exporter, swift-log-otlp | bytes, varint |
| swift-tracing-otlp | bytes, varint, hex |
| swift-distributed-tracing-bridge, swift-log-bridge, swift-metrics-bridge | bytes |

Two of these are themselves 1.0. Their 1.0 PRs met S2 ("every dependency is itself 1.0") in fact but not in their manifests: `from: "0.1.0"` resolves the 0.x line only.

Nothing caught this, because every package's CI resolves only its own graph.

## Proposal

**D1: Bump the declarations.** Every `from: "0.x"` that points at a 1.0 package becomes `from: "1.0.0"`. The public API of the 1.0 releases matches their last 0.x, so no source changes are expected. If a package needs a source change, its PR says so.

**D2: Release each affected package.**
- 0.x packages: a minor release.
- swift-basic-auth and swift-statsd: a 1.0.x patch. Their public API is unchanged, and they now resolve the 1.0 dependency that S2 already required.

Each CHANGELOG says what moved. Dependents raise their lower bounds to the new releases of their bare-swift dependencies, so the resolver cannot fall back to an old release that still pins 0.x.

**D3: Order by layer.** A package's CI resolves its dependencies from tags, so a layer can merge only once the layer below is tagged.
- **Layer 1, leaves over 1.0 packages only:** basic-auth, statsd, brotli, cbor, msgpack, oauth2-client, prometheus, uri, multipart, jsonpatch, jsonschema-lite, jwt-verify, otlp-exporter, zlib, gzip. zlib and gzip also move to swift-deflate 0.8.
- **Layer 2:** tracing-otlp (otlp-exporter), content-encoding (gzip, zlib, brotli).
- **Layer 3:** log-otlp, distributed-tracing-bridge (tracing-otlp).
- **Layer 4:** otlp-json, log-bridge, metrics-bridge.

Satish pushes the tags for each layer with one script, as in earlier batches.

**D4: `ecosystem-resolve` workflow in the umbrella** (lands with the final index bump of the phase, once it can pass).
- A script writes a throwaway package that depends on every entry in `packages/index.json` at `exact:` its indexed version, and runs `swift package resolve`.
- It runs on pull requests that change `packages/index.json`, weekly, and on demand.
- A failure names the conflicting packages, from SwiftPM's error.
- swift-csv and others that are not in the index are out of scope.

**D5: Amend S2** in `docs/stability.md`. It currently reads "Every dependency is itself 1.0, or is swift-crypto under RFC-0045 D1." It becomes: "Every dependency is itself 1.0, or is swift-crypto under RFC-0045 D1, and the manifest's version range for it starts at 1.0.0 or later."

## Acceptance criteria

- R1. No indexed package on `main` declares a range that excludes the current major of a bare-swift dependency. A grep in the gate retrospective shows this.
- R2. Every affected package has a merged PR on green CI, a dated release commit and a tag.
- R3. `ecosystem-resolve` passes on the final index.
- R4. `docs/stability.md` S2 is amended.

## Alternatives considered

- **Ask users to pin compatible versions themselves.** This works for one graph, but the ecosystem's point is that its packages compose.
- **Re-tag swift-bytes and the others as 0.x again.** That would undo the 1.0 promises made in Phase 41.
- **Only fix the compression stack.** That leaves the observability and JSON stacks split in the same way.

## Drawbacks

About 22 releases and a few tag batches. The mechanical work is small. The cost is CI time and Satish's tag pushes.

## Migration impact

- Users of the affected packages move to swift-bytes 1.0 and the other 1.0 releases. Their APIs match the last 0.x.
- Anyone pinning an affected package with `exact:` must bump it.

## Resolution

- **Accepted**
- Date: 2026-12-20
- Notes: Expands Phase 60 of the gate 57–58 retrospective from the compression stack to every package. Satish delegated direction ("complete autonomy … completing project"). No new repositories.
