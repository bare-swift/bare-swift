# RFC-0050: A reusable HTTP/1.1 server loop, swift-http-server

| Field | Value |
| --- | --- |
| Status | Accepted |
| Author | Claude (for @satishbabariya) |
| Created | 2026-12-19 |
| Resolution | Accepted 2026-12-19 (delegated) |

## Summary

Move the server loop from swift-http1's `Examples/` into a new package, `swift-http-server` (module `HTTPServer`), with two new limits (body size and head timeout) and the graceful shutdown and idle timeout from Phase 51. It is not a framework: one handler closure, no routing, no middleware. It is Phase 53. Like swift-uri or swift-cookie, it has no source crate, so its tests are behavioural rather than ported.

## Problem

The [gate 50–51 retrospective](../docs/gates/2026-12-19-gate-50-51-retrospective.md) (item 5.3) found that the trigger set at gate 46–47 has fired. `Examples/` now carries a `Date` header, graceful shutdown and an idle timeout, in 452 lines. Phase 51 shipped a 2× throughput regression in that code, which CI did not catch. Code that subtle should have its own package: package-ci with sanitizers and DocC, an API that is reviewed, and a version.

Example code also cannot be depended on. Anyone who wants a correct HTTP/1.1 server on swift-net today has to copy it.

Two gaps make the current loop unsafe to expose:

- **Unbounded bodies.** `readBody` appends the whole request body to memory. A client can send gigabytes.
- **Slow heads.** The idle timeout covers only the gap between requests. A client that sends one byte of a request head every few seconds holds the connection forever (slowloris).

## Proposal

**D1: One repository, `bare-swift/swift-http-server`, module `HTTPServer`.** It depends on swift-http1, swift-http, swift-net, swift-httpdate and swift-signal. Its index entry has no `source_crate`, like the other packages that are not ports. An org owner must create the repository and enable Pages before the first tag.

**D2: The examples move with it.** swift-http1's `Examples/` cannot depend on a package that itself depends on swift-http1 (SwiftPM sees the same package twice, once by path and once by URL). So `Serve`, `ServeLoad`, `Fetch`, the client helper, the routes and the example workflow move to `swift-http-server/Examples`, which depends on the package by path. swift-http1 keeps a short README section that points there. The client helper stays example code; a client package is a separate question (unresolved question 2).

**D3: Public surface.**

```swift
public struct Request: Sendable { public var head: RequestHead; public var body: [UInt8]; public var remoteAddress: SocketAddress }
public struct Response: Sendable { public var head: ResponseHead; public var body: [UInt8] }

public enum Server {
    public typealias Handler = @Sendable (Request) async -> Response
    public static func serve(_ listener: TCPListener, config: ServerConfig = .init(), options: Options = .init(),
                             handler: @escaping Handler) async
}

public struct Options: Sendable {
    public var idleTimeout: Duration?      // default 30 s: between requests
    public var headTimeout: Duration?      // default 10 s: from a request's first byte to its complete head
    public var maxBodyBytes: Int           // default 1 MiB
    public var shutdown: Shutdown?
}

public final class Shutdown: Sendable {
    public init()
    public func begin()
    public var isDraining: Bool { get }
    public func begin(on signals: Signals) -> Task<Void, Never>   // begins on the first signal
}
```

`Request` and `Response` are structs, not the examples' tuples, so fields can be added in minor releases. `ServerConfig` is swift-http1's, which keeps its header limits in one place. The handler does not throw: it returns a response, and a 500 is the handler's own choice.

**D4: Limits and their answers.**

| Limit | When it trips | Response, then |
|---|---|---|
| `ServerConfig.maxHeadBytes` / `maxHeaders` | head too large | 431, close |
| `headTimeout` | head not complete in time | 408, close |
| `maxBodyBytes` | `Content-Length` over the limit, or a chunked body that passes it | 413, close (before reading the body when `Content-Length` says so) |
| `idleTimeout` | no new request in time | close, no response |

The idle timeout and head timeout use the Phase 51 sweeper (one task per server), not a timer per request. A request that sends `Expect: 100-continue` with an oversized `Content-Length` gets 413 instead of `100 Continue`.

**D5: Not a framework.** In scope: what a correct HTTP/1.1 origin server must do on one connection, plus the limits above and shutdown. Out of scope, and staying there: routing, middleware, cookies or sessions, static files, TLS, HTTP/2, streaming bodies in 0.1 (unresolved question 1). The examples keep their small `Routes`.

**D6: Performance is checked, not assumed.** The gate 50–51 rule applies: a change to the per-request path is measured against `main` on the same machine, and the numbers go in the PR. For the 0.1.0 PR, `ServeLoad 64 500` must be within noise of the Phase 51 examples measured back to back (the same 32,000 requests, three runs each).

### Acceptance criteria

- V1. Every test of the current examples passes against the package (17 today).
- V2. New tests for each D4 limit: an oversized head, a slow head (one byte at a time), an oversized `Content-Length` (413 sent without reading the body), an oversized chunked body, `Expect: 100-continue` over the limit, and a request that is exactly at each limit and succeeds.
- V3. Shutdown: under load (64 connections busy), `begin()` lets every in-flight request finish and `serve` returns; `begin(on:)` drains on a signal sent with `kill(getpid(), …)`.
- V4. Pipelined requests on one connection are answered in order, and a pipelined request after a 413 is not processed.
- V5. No Foundation. DocC builds with `--warnings-as-errors`. TSan and ASan are clean. The usual package-ci jobs are green, macOS included (I/O tier).
- V6. D6 numbers are in the PR.

### Phase plan

| Phase | Work | Needs from Satish |
| --- | --- | --- |
| 52 | This RFC | none |
| 53 | `swift-http-server` 0.1.0, examples moved, swift-http1 README pointer | create `bare-swift/swift-http-server`, enable Pages; push tag |
| Gate 52–53 | retrospective | none |

## Alternatives considered

1. **Keep it as example code.** No new repository, but nobody can depend on it, and the regression in Phase 51 shows that unpackaged code gets less scrutiny.
2. **Put it in swift-http1.** One fewer repository. But swift-http1 is sans-IO by design (RFC-0048 D2); adding swift-net, swift-signal and tasks to it would undo that, and its users who bring their own I/O would carry those dependencies.
3. **Port a Rust server crate** (`hyper`'s server, `tiny_http`). `hyper` is a framework (RFC-0048 alternative 1). `tiny_http` is synchronous with a thread per connection, which is not how swift-net works. The loop here is already written and measured.
4. **A streaming body API now.** Needed eventually, but it decides how handlers see backpressure, which is the hardest part of any server API. 0.1 bounds bodies instead and leaves streaming to its own RFC.

## Drawbacks

- One more repository, and the first package in the I/O tier that is not a port. Its test suite has no upstream to be checked against, so V2–V4 carry more weight.
- Buffered bodies cap request size at `maxBodyBytes`. Large uploads need the streaming follow-up.
- The examples move, so links to `swift-http1/Examples` change.

## Unresolved questions

1. Streaming request and response bodies: an `AsyncSequence` body, a pull-based reader, or swift-http1's `Reply` stages exposed directly. A separate RFC, after 0.1 has a user.
2. A client package built from the examples' `Client` (connection reuse, redirects, timeouts). Not before a consumer asks for it.
3. Whether `Server.serve` should accept several listeners (IPv4 and IPv6). Default: call it once per listener with a shared `Shutdown`.

## Migration impact

swift-http1's `Examples/` moves (D2); no library API in any existing package changes. `packages/index.json` gains one entry in the `io` tier, and `docs/ecosystem.md` Layer 18 links it, when 0.1.0 is tagged.

## Resolution

- **Accepted**
- Date: 2026-12-19
- Notes: Satish said "Go ahead" to the gate 50–51 retrospective's recommendation, and delegated project direction earlier ("complete autonomy … completing project"). Any decision here can be revisited at the gate 52–53 retrospective.
