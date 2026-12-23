# RFC-0056: An HTTP/1.1 client over swift-net

| Field | Value |
| --- | --- |
| Status | Accepted |
| Author | Claude (for @satishbabariya) |
| Created | 2026-12-22 |
| Resolution | Accepted 2026-12-22 (delegated) |

## Summary

bare-swift can serve HTTP (swift-http-server) but cannot fetch it. The only client is a 90-line example in swift-http-server's `Examples/HTTPExamples/Client.swift`: one request per connection, IP addresses only, no redirects, no timeouts, an unbounded response body. This RFC adds two things. **swift-net 0.4.0** gets a host-name resolver. A new package, **swift-http-client** (module `HTTPClient`), ports the `Agent` of [`ureq`](https://crates.io/crates/ureq) 3.6.0, which is the crate whose sans-IO core, `ureq-proto` 0.7.2, swift-http1 already ports. It drives swift-http1's `Call` over swift-net's `TCPStream`, with a connection pool, redirects, per-phase timeouts, response decompression through swift-content-encoding, and a bounded response body. It speaks plain HTTP only: there is no Foundation-free TLS, and this RFC does not add one.

## Problem

- **Services call other services.** A Swift server built on bare-swift that needs to call an internal API, a metrics push gateway or a webhook has no client. swift-otlp-exporter, swift-prometheus and swift-statsd all produce payloads that something has to send.
- **swift-net has no resolver.** `TCPStream.connect(to:)` takes a `SocketAddress`. Every caller that has a host name has to call `getaddrinfo` itself, and `getaddrinfo` blocks, so calling it from an async function stalls a concurrency thread.
- **The example client is not a client.** It opens a connection per request, follows no redirects, has no timeouts, and reads any response body into memory without a limit, which S7 now forbids for anything that reads untrusted input.
- **The sans-IO pieces are done.** swift-http1's `Call` already has the typestate for request, `Expect: 100-continue`, response, body and redirect (ureq-proto 0.7.2, 318 tests). What's missing is the I/O loop around it, which is ureq's job in Rust.

## Proposal

### D1: swift-net 0.4.0 resolves host names

```swift
extension SocketAddress {
    /// Resolves `host` with getaddrinfo on a dedicated thread, so the caller's
    /// concurrency thread never blocks. IP literals return without a lookup.
    public static func resolve(
        host: String, port: Int, family: IPFamily = .any
    ) async throws(NetError) -> [SocketAddress]
}

public enum IPFamily: Sendable { case any, ipv4Only, ipv6Only }
```

- `getaddrinfo` runs on a detached pthread, and the result resumes a continuation. This is what ureq's resolver does with `std::thread::spawn`, and the same pattern swift-signal uses for its handler thread.
- Cancelling the calling task resumes the caller with `NetError.cancelled(bytesWritten: 0)` at once. The lookup thread finishes on its own and its result is dropped; `getaddrinfo` cannot be interrupted.
- New error: `NetError.hostNotFound(String)` for `EAI_NONAME` and `EAI_NODATA`, and `.resolve(code: Int32)` for any other `EAI_*` failure. Adding cases makes this a 0.x minor.
- `TCPStream.connect(host:port:family:reactor:)` resolves and then tries each address in order until one connects (no Happy Eyeballs racing in 0.4; see unresolved question 2).

The resolver belongs in swift-net rather than the client because every protocol on top of TCP or UDP needs it: a statsd sender, a future Postgres or Redis client, and the WebSocket client side.

### D2: swift-http-client, a port of ureq 3.6.0's Agent

`source_crate: ureq 3.6.0`, tier `http`. Dependencies: swift-http, swift-http1, swift-net 0.4, swift-content-encoding 0.11 and swift-bytes 1.0. URIs are swift-http's `URI`, as in swift-http1. `platforms: [.macOS(.v15)]` (it depends on swift-http).

```swift
public final class Agent: Sendable {
    public init(config: Config = Config())

    public func send(_ request: RequestHead, body: RequestBody = .empty) async throws(ClientError) -> Response
    public func get(_ uri: String) async throws(ClientError) -> Response
    public func post(_ uri: String, body: RequestBody) async throws(ClientError) -> Response
}

public struct RequestBody: Sendable {
    public static let empty: RequestBody
    public static func bytes(_ bytes: Bytes, contentType: String? = nil) -> RequestBody
    /// Streamed with chunked transfer coding when `length` is nil.
    public static func stream(length: Int?, _ next: @escaping @Sendable () async throws -> Bytes?) -> RequestBody
}

public final class Response: Sendable {
    public let head: ResponseHead              // status, version, headers (after decompression headers are adjusted)
    public let redirectHistory: [URI]           // when Config.saveRedirectHistory
    public var body: ResponseBody { get }
}

public final class ResponseBody: Sendable {
    /// Next decoded chunk, or nil at the end. The connection returns to the
    /// pool when the body has been read to the end.
    public func read() async throws(ClientError) -> Bytes?
    /// The whole body, refusing more than `limit` decoded bytes.
    public func readAll(limit: Int = ResponseBody.defaultLimit) async throws(ClientError) -> Bytes
    public static let defaultLimit = 10 * 1024 * 1024   // ureq's MAX_BODY_SIZE
}
```

`Agent` is a `final class` holding the pool behind the pthread `Lock` (not `Synchronization.Mutex`, see gate 59–60). It is safe to share across tasks, like ureq's `Agent`.

### D3: Config follows ureq's defaults

| Field | Default | ureq |
|---|---|---|
| `httpStatusAsError` | `true` (4xx and 5xx throw `.status(code)`) | same |
| `maxRedirects` | 10, throwing `.tooManyRedirects` when exceeded | same (`max_redirects_will_error`) |
| `redirectAuthHeaders` | `.never` | same; uses swift-http1's `RedirectAuthHeaders` |
| `saveRedirectHistory` | `false` | same |
| `userAgent` | `bare-swift-http-client/<version>` | `ureq/<version>` |
| `accept` | `*/*` | same |
| `acceptEncoding` | `gzip, deflate, br`, decoded automatically | `gzip` with the default features |
| `timeouts` | `global`, `perCall`, `resolve`, `connect`, `sendRequest`, `sendBody`, `recvResponse`, `recvBody`, all `nil` | same eight |
| `maxResponseHeaderSize` | 64 KiB | same; passed to swift-http1 `ClientConfig.maxHeadBytes` |
| `maxIdleConnections` / `PerHost` | 10 / 3 | same |
| `maxIdleAge` | 15 s | same |
| `noDelay` | `true` | same |
| `ipFamily` | `.any` | same |
| `allowNonStandardMethods` | `false` | same |
| `httpsOnly` | n/a | dropped: see D5 |

Each timeout is applied with swift-net's `withTimeout` around its phase and throws `.timeout(TimeoutPhase)`, naming the phase, as ureq's `Error::Timeout(Timeout)` does.

### D4: Bounded by default (S7)

- Response heads are limited by `maxResponseHeaderSize`, enforced by swift-http1.
- `readAll` stops at `limit` decoded bytes and throws `.bodyTooLarge(limit:)`. Decompression goes through swift-content-encoding with the same limit as its output cap, so a 10 KB gzip bomb cannot expand past it.
- **That cap doesn't exist yet (D10).** swift-gzip 0.7 and swift-zlib 0.7 inflate with `Deflate.inflate`, which has no output limit. swift-brotli 1.0 caps at 64 MiB, but only internally. swift-content-encoding 0.11 has no limit parameter. A client that sends `Accept-Encoding` on top of these would expand any bomb it receives in full. D10 fixes that first.
- A chunked response's chunk-size lines are limited by swift-http1 (`maxChunkSizeLineBytes`).
- Redirects are capped by `maxRedirects`, and a redirect to a different scheme or port is a new connection, never a reuse.

### D5: What is not ported

| ureq feature | Decision |
|---|---|
| TLS (`https://`) | Not supported. `https` URIs throw `.httpsNotSupported`. A Foundation-free TLS stack is a project of its own; RFC-0045 D1 allows swift-crypto only in the auth tier. A later RFC can add a `Connector` protocol so a TLS package plugs in |
| Proxies (HTTP CONNECT, SOCKS) | Not in 0.1. CONNECT needs TLS to be useful |
| Cookies (`cookie_store`) | Not in 0.1. swift-cookie parses `Set-Cookie`; a jar is a follow-up |
| Middleware | Not in 0.1. A `send` wrapper covers most uses |
| JSON helpers, multipart, charset | Left to the caller: swift-json, swift-multipart |
| Sync API | The port is async; swift-net has no blocking sockets |

### D6: Errors

One enum (RFC-0001), documented non-frozen:

```swift
public enum ClientError: Error, Equatable, Sendable {
    case status(Int)                 // httpStatusAsError
    case badURI(String)
    case httpsNotSupported
    case hostNotFound(String)
    case net(NetError)
    case http(HTTP1Error)
    case timeout(TimeoutPhase)       // resolve, connect, sendRequest, ...
    case tooManyRedirects
    case bodyTooLarge(limit: Int)
    case decompression(String)
    case connectionClosed            // the server closed before a full response
    case cancelled
}
```

### D7: Tests and vectors (RFC-0002)

- ureq's `#[test]`s that run against its in-memory test transport are ported against a scripted `TCPListener` in the test target: each test serves fixed bytes and checks what the client sent. ureq's tests that need TLS, proxies, cookies or middleware go in `Tests/Vectors/EXCEPTIONS.md`.
- Pool tests: reuse after a fully read body, no reuse after a partially read one or after `Connection: close`, per-host and total caps, idle-age expiry.
- Hostile servers (S7): an endless header, an endless chunked body, a gzip bomb, a redirect loop, a server that never answers (each timeout phase), a connection closed mid-body.
- A resolver test against `localhost`, and IP-literal tests that never call `getaddrinfo`.
- Linux debug tests pass with `ulimit -s 512` (gate 61–62 stack budget).

### D8: Performance

Measured on one machine against swift-http-server's `Serve` example, keep-alive:

- requests per second for a 1 KiB GET with the pool (target: at least 70% of the server's own in-process load test, about 60k req/s on Linux) and without it;
- p50 and p99 latency;
- compared against the old one-shot example client, which this replaces.

### D10: Bounded decompression (S7)

Before the client can decode responses, every decoder it uses has to take an output limit:

| Package | Release | Adds |
|---|---|---|
| swift-gzip | 0.8.0 | `Gzip.decode(_:maxOutput:)` and `Streaming.Decoder(maxOutput:)`; inflates with `Deflate.Streaming.Decoder(maxOutput:)` (swift-deflate 0.7+), which already enforces one |
| swift-zlib | 0.8.0 | the same for zlib |
| swift-brotli | 1.1.0 | `Brotli.decode(_:maxOutput:)` and `Streaming.Decoder(maxOutput:)`, making the internal `outputCap` public. Additive, so a 1.x minor |
| swift-content-encoding | 0.12.0 | `ContentEncoding.decode(_:contentEncoding:maxOutput:)` and `Streaming.Decoder(contentEncoding:maxOutput:)`, passing the limit to every stage |

Exceeding the limit throws the package's existing "output too large" error where one exists, or a new `outputLimitExceeded(limit:)` case. The defaults stay as they are (unbounded for gzip and zlib, 64 MiB for brotli), so no caller changes behaviour without asking. Each gets a hostile-input test: a 10 KB input that expands past a 1 MiB limit throws instead of allocating.

### D9: Sequencing

1. **Phase 63a:** swift-net 0.4.0 (D1). Done: swift-net#4.
2. **Phase 63b:** bounded decompression (D10): gzip, zlib and brotli first, then content-encoding.
3. **Phase 63c:** swift-http-client 0.1.0. Needs a new repository with GitHub Pages from Satish.
4. swift-http-server's `Examples/Fetch` switches to `HTTPClient`, and `HTTPExamples/Client.swift` is deleted. Examples only, no library release.

## Alternatives considered

- **Keep extending the example client.** It would grow into a client anyway, without a package, a version, DocC or the 1.0 path.
- **Put the client inside swift-http1.** swift-http1 is sans-IO on purpose (RFC-0048), like ureq-proto. Adding sockets to it would make every user of the parser depend on swift-net.
- **Port `hyper`'s client.** hyper is a larger, connection-oriented design built around tokio, HTTP/2 and service traits. ureq is the crate our sans-IO layer was ported from, so the state machine and the tests already match.
- **Resolve with a pure-Swift DNS client** instead of `getaddrinfo`. That ignores `/etc/hosts`, `nsswitch` and the platform's resolver configuration, which users expect to work. A DNS client could be its own package later.

## Drawbacks

- **Plain HTTP only.** Most public endpoints need TLS. The client is useful for internal services, sidecars, localhost and test servers, and not yet for the public internet. This is stated in the README's first paragraph.
- **One thread per lookup.** Fine for a client's rate of new connections, which the pool keeps low, but not for a crawler. `getaddrinfo_a` (glibc only) is a possible later optimisation.
- **A heavy graph.** swift-content-encoding brings brotli, gzip, zlib and deflate. Making decompression optional would need a package trait; SwiftPM traits are available in 6.4 but no bare-swift package uses them yet.

## Unresolved questions

1. Should `Response` be `~Copyable`, so that a response whose body was not read can't silently hold a connection? swift-http1 uses noncopyable types well, but async APIs over them are awkward in 6.4. 0.1 uses a class and returns the connection to the pool in `deinit` only if the body was fully read; otherwise the connection is closed.
2. Happy Eyeballs (RFC 8305) for dual-stack hosts. 0.4 tries addresses in order, with the connect timeout applying to each.
3. A `Connector` protocol for TLS (D5), deferred until there is a TLS package to plug in.

## Migration impact

- swift-net 0.4.0 adds two error cases (minor). Its dependents (swift-http-server, swift-signal) pick it up through their `from:` ranges. `NetError` is already documented as non-frozen, and neither dependent switches over it exhaustively; this is checked again before release.
- swift-gzip 0.8.0, swift-zlib 0.8.0, swift-brotli 1.1.0 and swift-content-encoding 0.12.0 add overloads only (D10). swift-content-encoding's dependents pick up 0.12 through `from:`; gzip and zlib's through theirs.
- New package swift-http-client. Index: one new package, tier `http`.
- swift-http-server `Examples` only.

## Resolution

- **Accepted**
- Date: 2026-12-22
- Notes: The Phase 63 anchor from gate 61–62. Satish delegated direction ("complete autonomy … completing project").

## Amendment 1: what the build found (2026-12-23)

Phase 63b and 63c were built while tags could not be pushed, against local checkouts of the unreleased dependencies (SwiftPM mirrors to local repositories with local tags). What changed from the text above:

- **`Response` is `ClientResponse`.** `HTTP.Response<Body>` already exists, and every caller imports `HTTP` for `RequestHead`, so the name was ambiguous at each use. `ResponseBody` keeps its name. Unresolved question 1 is answered as the text expected: a class, with a dropped unread body closing its connection.
- **`redirectHistory` is `[URI]?`**, `nil` unless `saveRedirectHistory`, as ureq's `Option`. It holds the first URI and every one followed.
- **`ClientError` has a 13th case, `requestBody(String)`**, for a `.stream` closure that throws or produces a different number of bytes than its `length`. D6 had no case for it.
- **`RequestBody` gains `.text(_:contentType:)`**, and `.stream` takes an optional `contentType`. `Agent` gains `head`, `delete`, `put`, `patch` and `closeIdleConnections()`.
- **Decoding is per body, not per read.** swift-content-encoding's streaming decoder returns its output at `finish()`, so a compressed body comes from `read()` in one piece at the end. The limit still applies while decoding (D10), so this costs latency, not safety. A streaming decoder that yields output as it goes is a content-encoding follow-up.
- **The client decodes only what it asked for.** When the request carries its own `Accept-Encoding`, the body is returned as sent; when the client added the default one, it decodes and removes `Content-Encoding` and `Content-Length`.
- **Tier `io`, not `http`**, like swift-http-server: it does socket I/O, so the macOS-green-before-merge rule applies.
- **swift-content-encoding 0.12.0 also adds an error case**, `outputLimitExceeded(limit:)`, so it is not overloads only. It is a 0.x minor, and the package's own exhaustive-switch test was updated.
- **D8, measured** (Linux, 4 cores, client and server in one process, 64 tasks × 500 requests of a 1 KiB GET, `Examples/ClientLoad`): a raw keep-alive socket client that does not parse responses reaches 49–55k req/s; `Agent` with its pool sized to the task count reaches 29–35k req/s (p50 1.8–2.2 ms, p99 2.5–3.0 ms), about 60–65% of the raw client; with pooling off (the old one-shot shape) 15k req/s. That is under the 70% target. Profiling was not available in the container (no `perf`; valgrind crashes on the binary). Removing the task group when no timeout is set, parsing default headers once, an atomic in place of a lock per body, and a pool keyed by host each moved the number within the run-to-run noise, which points at per-request parsing and allocation shared with the server (swift-http1 and swift-http), not the agent. The gap goes to the gate retrospective as an open item. **Follow-up, same phase:** callgrind does run on a single-threaded micro-benchmark (`Examples/ClientMicro`), and it showed the time in swift-http and swift-http1: `HeaderMap` iteration and appends went through generic metadata at runtime because they were not `@inlinable` across modules, `has(_:)` scanned every header, `URI.Authority.host` split strings, and the URI user info was found by `Character` search. swift-http 0.1.1 and swift-http1 0.1.1 fix these with no API change. One request's CPU cost drops from 13.5 µs to 5.7 µs (request head 7.5 to 2.7 µs, response head 3.2 to 1.8 µs). In the load test, on a run where the raw client reached 60–64k req/s, `Agent` reached 40–44k req/s, 66–69% of raw. That is close to the target but still under it; what remains is spread thinly over allocation, reference counting and hashing, with no single hot spot.
