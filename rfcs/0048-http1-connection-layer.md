# RFC-0048: HTTP/1.1 connection layer, swift-http and swift-http1

| Field | Value |
| --- | --- |
| Status | Accepted |
| Author | Claude (for @satishbabariya) |
| Created | 2026-12-19 |
| Resolution | Accepted 2026-12-19 (delegated) |

## Summary

The gate 43–44 retrospective found a gap: `Examples/HTTPHello` handles body framing, keep-alive and limits by hand. Every server built on `swift-net` would have to rewrite that code and get it right. This RFC moves that work into two packages. It also draws the line between "protocol" and "framework".

1. **Phase 46: `swift-http` 0.1.0** ports the [`http`](https://crates.io/crates/http) crate (1.6). It provides the shared vocabulary types: `Method`, `StatusCode`, `Version`, `HeaderName`, `HeaderValue`, `HeaderMap`, `URI`, and `Request`/`Response` heads.
2. **Phase 47: `swift-http1` 0.1.0** ports [`ureq-proto`](https://crates.io/crates/ureq-proto) (0.7). This is a sans-IO HTTP/1.1 state machine for both the server side (`Reply`) and the client side (`Call`). It covers body framing (content-length, chunked, close-delimited), `Expect: 100-continue`, keep-alive and close decisions, redirects on the client, and limits on header count and head size.

Neither package performs I/O. The async loop that joins `swift-http1` to `swift-net` lives in examples, not in a published package. That keeps bare-swift on the "small primitives, not a framework" side of the line.

## Problem

`swift-httparse` parses one request or response head. `swift-net` moves bytes. Between them sits the actual HTTP/1.1 protocol, and today nothing provides it:

- **Body framing.** The receiver must decide whether a body exists and where it ends: `Content-Length`, `Transfer-Encoding: chunked`, or close-delimited. It must also handle a request that sends both (RFC 9112 §6.3), and must never treat a response to `HEAD`, or a `204` or `304`, as having a body. HTTPHello only skips `Content-Length` bodies and ignores the rest, so a chunked upload makes it read the next request from the middle of a body. That is a request-smuggling shape.
- **Connection reuse.** Keep-alive depends on the version, on `Connection` tokens, and on whether a body was fully read. HTTPHello's one-line check gets HTTP/1.0 right but does not close after an unread body.
- **Limits.** HTTPHello buffers without bound while it waits for a complete head.
- **Shared types.** Every HTTP package invents its own header list. `swift-httparse` returns `[HTTPHeader]` with `String` names. `swift-basic-auth`, `swift-bearer`, `swift-range`, `swift-conditional` and `swift-link-header` all parse header *values* but take `String`, and there is no `HeaderMap` to read them from.

The gate retrospective said these rules "belong in a reusable package, not in each server". It also asked this RFC to decide the scope against "not a framework".

## Proposal

### Layering and repositories

| Layer | Package (product) | Source crate | Depends on |
| --- | --- | --- | --- |
| Types | `swift-http` (`HTTP`) | `http` 1.6 | `swift-bytes` 1.0 |
| Protocol | `swift-http1` (`HTTP1`) | `ureq-proto` 0.7 | `swift-http`, `swift-httparse`, `swift-base64` 1.0 |
| Proof | `swift-http1/Examples/` (own `Package.swift`) | none | `swift-http1`, `swift-net` |

**D1: Two repositories.** The two crates have different upstreams, different test suites and different stability timelines. `swift-http` will likely reach 1.0 well before `swift-http1`, because every HTTP package will want its types. Both repositories must be created by an org owner.

**D2: Sans-IO, with no async code in either package.** Both packages are synchronous and pure, like the crates they port. `swift-http1` takes input bytes and writes output bytes. It never owns a socket, a task or a timer. This makes every protocol rule testable without a network, and lets the same state machine drive `swift-net` today and a TLS stream or an io_uring backend later.

**D3: "Not a framework" means the following.** In scope: anything RFC 9110 or RFC 9112 requires a correct peer to do with the bytes on one connection. Out of scope:

- routing, handlers, middleware, extractors
- connection pools and client sessions
- cookie jars, auth flows and compression in the pipeline (the existing header packages stay separate, and callers combine them)
- HTTP/2, TLS and WebSocket upgrade (101 is surfaced, not handled)
- timeouts (callers use `swift-net`'s `withTimeout`)

The serve loop that reads from a `TCPStream`, drives a `Reply` and writes the output is about 150 lines. It lives in `swift-http1/Examples/Serve`, as runnable code to copy, not as a public API. Whether a reusable `serve(listener:handler:)` package should exist is decided at the gate 46–47 retrospective (unresolved question 1).

### swift-http (Phase 46)

A faithful port of `http` 1.6. The main types:

```swift
public struct Method: Sendable, Hashable { /* standard constants + extension methods */ }
public struct StatusCode: Sendable, Hashable { public init(_ code: UInt16) throws(HTTPError) }
public enum Version: Sendable, Hashable { case http09, http10, http11, http2, http3 }
public struct HeaderName: Sendable, Hashable { /* lower-cased, validated; standard constants */ }
public struct HeaderValue: Sendable, Hashable { /* Bytes-backed; sensitive flag */ }
public struct HeaderMap: Sendable, Sequence { /* multimap, insertion-ordered per name */ }
public struct URI: Sendable, Hashable { /* scheme, authority, path-and-query; request-target forms */ }
public struct Request<Body>  { public var head: RequestHead;  public var body: Body }
public struct Response<Body> { public var head: ResponseHead; public var body: Body }
public enum HTTPError: Error, Sendable { /* not frozen */ }
```

Port notes:

- `HeaderMap` must pass the crate's `header_map.rs` tests and its fuzz-pattern test. It does not have to copy the crate's Robin Hood hash table. A dictionary of names to arrays of values, plus an insertion-order index, is acceptable if the tests pass.
- `http::Extensions` (a type map) is out of scope. It needs `Any` downcasting, which works against Sendable-clean code. Listed in EXCEPTIONS.md.
- `URI` is `http`'s strict request-target parser, not the general RFC 3986 parser in `swift-uri`. The two serve different jobs. A conversion helper between them is a later additive change.
- Existing header packages are not changed in this RFC. Overloads that take `HeaderValue` can be added later without breaking anything.

### swift-http1 (Phase 47)

A port of `ureq-proto` 0.7, server and client:

```swift
// Server: one Reply per request, typestate as noncopyable values.
public struct Reply<State>: ~Copyable { }
extension Reply where State == RecvRequest {
    public init(config: ServerConfig = .init()) throws(HTTP1Error)
    /// Parses as much of `input` as it can. Returns bytes consumed and the request head once complete.
    public mutating func tryRequest(_ input: ArraySlice<UInt8>) throws(HTTP1Error) -> (consumed: Int, request: RequestHead?)
    public consuming func proceed() -> RecvRequestResult?
}
public enum RecvRequestResult: ~Copyable {
    case send100(Reply<Send100>), recvBody(Reply<RecvBody>), provideResponse(Reply<ProvideResponse>)
}
// … Send100.accept/reject, RecvBody.read, ProvideResponse.provide, SendResponse.write,
//   SendBody.write, Cleanup.mustCloseConnection — mirroring ureq-proto's states.

// Client: Call<State> with the same pattern (Prepare → SendRequest → Await100 → SendBody
//   → RecvResponse → RecvBody → Redirect / Cleanup).
```

**D4: Typestate uses noncopyable values.** `ureq-proto` encodes the protocol stages as `Reply<State>` values that each step consumes. Swift 6.4's `~Copyable` generics with `consuming` methods give the same guarantee at compile time: a caller cannot send a response before reading the request, or reuse a stage after moving past it. If noncopyable generic enums prove unworkable in 6.4 for the `…Result` enums, the fallback is one final class per side with a runtime state check that throws `HTTP1Error.invalidState`. That fallback is an implementation decision recorded in the PR, not a new RFC.

**D5: Buffers.** Input is `ArraySlice<UInt8>`, and every read call returns how many bytes it consumed, exactly as in the crate. Output appends to an `inout [UInt8]` and takes a `maxBytes` limit, so the crate's small-buffer tests port directly. No unsafe pointers appear in the public API, which keeps RFC-0047 D3. `Span`-based overloads can be added later (unresolved question 2).

**D6: Limits are configuration, with safe defaults.** `ureq-proto` caps the header count at 128. This port adds the limits the retrospective asked for, as fields on `ServerConfig` and `ClientConfig`:

| Limit | Default | On violation |
| --- | --- | --- |
| `maxHeaders` | 128 (crate value) | `HTTP1Error.tooManyHeaders` |
| `maxHeadBytes` | 64 KiB | `HTTP1Error.headTooLarge` (server answers 431) |
| `maxChunkSizeLineBytes` | the crate's sanity check | `HTTP1Error.chunkSize` |

Body size is not capped by the state machine. The caller sees every body byte and decides. Pipelining needs no limit here, because the state machine handles one request at a time and leaves unread input with the caller.

**D7: Request smuggling rules are tested, not assumed.** On top of the ported tests, the package adds tests for each RFC 9112 §6.3 rule: both `Transfer-Encoding` and `Content-Length` present, `chunked` not last, conflicting duplicate `Content-Length` values, and obsolete line folding in requests. Each must either reject the request or follow the RFC's stated precedence.

### Acceptance criteria

**swift-http 0.1.0 (Phase 46):**

- H1. The crate's tests are ported: unit tests in `src/` and `tests/header_map.rs`, `header_map_fuzz.rs` (with a seeded generator from `swift-random`, test-only), `status_code.rs`. `Extensions` and anything else skipped is listed in `Tests/Vectors/EXCEPTIONS.md`.
- H2. No Foundation. DocC builds with `--warnings-as-errors`. TSan and ASan are clean. The usual package-ci jobs are green, macOS included.

**swift-http1 0.1.0 (Phase 47):**

- U1. All of `ureq-proto`'s server and client tests are ported, including the scenario tests. The skips are listed in EXCEPTIONS.md.
- U2. The D6 limit tests and D7 smuggling tests pass.
- U3. `Examples/Serve` serves HTTPHello's routes through `swift-http1` and `swift-net`, handles a chunked request body, and passes HTTPHello's load test. The gate retrospective records requests per second against HTTPHello's numbers from gate 43–44. There is no hard target, but a drop of more than 30% must be explained.
- U4. `Examples/Fetch` makes a client GET through `swift-http1` against `Examples/Serve` in the same test run.
- U5. H2 applies.

### Phase plan

| Phase | Work | Needs from Satish |
| --- | --- | --- |
| 46 | `swift-http` 0.1.0 | create `bare-swift/swift-http`; push tag |
| 47 | `swift-http1` 0.1.0 + examples | create `bare-swift/swift-http1`; push tag |
| Gate 46–47 | retrospective; decide on a serve package, `Span` overloads, `HeaderValue` overloads in header packages | none |

## Alternatives considered

1. **Port `hyper`.** It is the standard Rust HTTP stack, but it owns its I/O and executor traits and brings in HTTP/2, a connection pool on the client and `tower` integration. Porting it faithfully would mean porting a framework. Rejected under D3.
2. **Port `async-h1` (http-rs).** It is small and readable, but it is written against `async-std` I/O traits and `http-types`. It has also had no release since 2.3.4. The sans-IO split in `ureq-proto` is a better fit for bare-swift's layering, and that crate is maintained.
3. **Put the types and the protocol in one package.** Fewer repositories. Rejected under D1: header packages and future clients want the types without a protocol state machine.
4. **Extend `swift-httparse` with body decoding.** It is already a faithful port of `httparse`, and adding framing would break that one-crate-per-package rule (RFC-0002).
5. **Adopt Apple's `swift-http-types`.** It is Foundation-free in its core module. But bare-swift's rule is to port Rust crates with their tests and to avoid third-party dependencies other than swift-crypto (RFC-0045 D1). `swift-http`'s API should stay close enough that an adapter between the two is easy to write.

## Drawbacks

- Two more phases before a "real" server exists, and the serve loop stays example code until the gate decides otherwise.
- `HeaderMap` is the largest single type in the `http` crate, and porting its tests will be most of Phase 46.
- The noncopyable typestate API (D4) is new territory for the ecosystem. It may hit compiler limits in 6.4, in which case the D4 fallback applies.
- `swift-http` and `swift-httparse` both describe headers. Until a gate decides otherwise, users convert between `HTTPHeader` and `HeaderMap` by hand. `swift-http1` does that conversion internally.

## Unresolved questions

1. A reusable serve package (connection loop plus graceful shutdown) on top of `swift-http1` and `swift-net`. Decided at gate 46–47 from how much code the two examples share.
2. `Span` and `MutableSpan` overloads for `swift-http1` input and output. They depend on the deployment floor at which `Span` is available, which needs checking during Phase 47.
3. Whether header packages (`swift-basic-auth` and others now at 1.0) gain `HeaderValue` overloads in a minor release.
4. Port `ureq-proto` 0.7.2 or the newest 0.7.x at Phase 47 start. Default: the newest 0.7.x, with the exact version written in the package README.

## Migration impact

None. Both packages are new and no existing package changes. `packages/index.json` gains two entries, and `docs/ecosystem.md` Layer 18 (HTTP Stack) links them, when each 0.1.0 is tagged. `swift-net`'s `Examples/HTTPHello` stays as the reactor's own baseline.

## Resolution

- **Accepted**
- Date: 2026-12-19
- Notes: Satish delegated project direction ("complete autonomy … completing project") and said "Keep going". The gate 43–44 retrospective required this RFC before any Phase 46 code. Any decision here can be revisited at the gate 46–47 retrospective.
