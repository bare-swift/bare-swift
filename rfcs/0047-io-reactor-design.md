# RFC-0047 — I/O reactor design: swift-poll, swift-net and an HTTP example

| Field | Value |
| --- | --- |
| Status | Accepted |
| Author | Claude (for @satishbabariya) |
| Created | 2026-12-19 |
| Resolution | Accepted 2026-12-19 (delegated) |

## Summary

RFC-0046 scheduled the I/O reactor (ecosystem.md Layer 11) for Phase 43+ and required a design RFC before any code. This is that RFC. It answers the four questions RFC-0046 decision D2 left open and its unresolved question 3, and it sets acceptance criteria for each layer:

1. **Phase 43: `swift-poll` 0.1.0**, a port of the [`polling`](https://crates.io/crates/polling) crate (3.11): one `Poller` type over epoll on Linux and kqueue on Darwin.
2. **Phase 44: `swift-net` 0.1.0**, non-blocking TCP exposed through `async` functions. It ports the TCP part of [`async-io`](https://crates.io/crates/async-io), the crate that `smol` builds on top of `polling`. Its acceptance test is an HTTP/1.1 example server built from `swift-net`, `swift-httparse` and the existing header packages.

The short version of the design: a dedicated reactor thread waits on the `Poller` and resumes continuations. Tasks keep running on whatever executor they already use. Buffers are owned values (`Bytes` from `swift-bytes` 1.0), and no pointer is held across a suspension point. Cancelling a task that is waiting for readiness resumes it exactly once with an error and leaves the socket open.

## Problem

`swift-httparse` can parse a request head, but nothing in bare-swift can open a socket. A server today must bring SwiftNIO (which is not Foundation-free on all platforms and is far larger than one layer), or call Glibc directly from application code.

The reactor is the riskiest layer in the ecosystem:

- It is the first bare-swift code whose correctness depends on the OS. The kqueue path only runs on macOS, and macOS CI currently queues for hours (gate 41–42 retrospective).
- It is the first code that bridges kernel events into Swift concurrency. Getting cancellation or resume-exactly-once wrong produces crashes ("continuation resumed twice") or hangs, often only under load.
- Its API shape is hard to change after adopters build on it.

RFC-0046 therefore required these decisions on paper first.

## Proposal

### Layering and repositories

| Layer | Package | Source crate | Depends on |
| --- | --- | --- | --- |
| Readiness | `swift-poll` (product `Poll`) | `polling` 3.11 | stdlib, `Synchronization` |
| Async TCP | `swift-net` (product `Net`) | `async-io` 2.x (`Async<TcpListener>`, `Async<TcpStream>`, `Reactor`) | `swift-poll`, `swift-bytes` 1.0 |
| Proof | `swift-net/Examples/HTTPHello` (own `Package.swift`) | none | `swift-net`, `swift-httparse`, header packages |

**Decision D1 (RFC-0046 unresolved question 3): `swift-net` gets its own repository.** `swift-poll` is a faithful port of one crate with that crate's tests (RFC-0002). `swift-net` ports a different crate with different tests, a different dependency set (`swift-bytes`) and a different release cadence. Two products in one repository would make one package's 1.0 wait for the other. Both repositories must be created by an org owner before their phase starts.

The HTTP example lives under `swift-net/Examples/` as a separate SwiftPM package that depends on its parent by path. This keeps `swift-httparse` out of `swift-net`'s own dependency graph, and it is not published to the package index.

### swift-poll: API

A direct translation of `polling`:

```swift
public struct Event: Sendable, Hashable {
    public var key: Int
    public var readable: Bool
    public var writable: Bool
    public static func readable(_ key: Int) -> Event
    public static func writable(_ key: Int) -> Event
    public static func all(_ key: Int) -> Event
    public static func none(_ key: Int) -> Event
}

public enum PollMode: Sendable { case oneshot, level, edge, edgeOneshot }

public final class Poller: Sendable {
    public init() throws(PollError)
    public func add(_ fd: Int32, _ interest: Event, mode: PollMode = .oneshot) throws(PollError)
    public func modify(_ fd: Int32, _ interest: Event, mode: PollMode = .oneshot) throws(PollError)
    public func delete(_ fd: Int32) throws(PollError)
    /// Blocks the calling thread. Returns the number of events appended.
    public func wait(_ events: inout Events, timeout: Duration?) throws(PollError) -> Int
    /// Wakes a thread blocked in `wait` from any thread.
    public func notify() throws(PollError)
}

public struct Events: Sendable, Sequence { /* fixed-capacity buffer, reused across waits */ }

public enum PollError: Error, Sendable {   // not frozen
    case system(errno: Int32, operation: StaticString)
    case alreadyRegistered(fd: Int32)
    case notRegistered(fd: Int32)
    case unsupportedMode(PollMode)
}
```

Implementation notes:

- Backends: `epoll_create1` + `eventfd` (notify) on Linux, `kqueue` + `EVFILT_USER` (notify) on Darwin, via `Glibc`/`Musl`/`Darwin`. No Foundation, no Dispatch.
- `add` and `delete` are `unsafe`-flavoured in Rust because the caller must keep the fd alive. In Swift the same rule is a documented precondition: deleting an fd after closing it is a bug. `swift-net` owns this rule so applications never see it.
- `Poller` is `Sendable`: `add`/`modify`/`delete`/`notify` may be called from any thread while another thread is in `wait`, as in `polling`. The registration set used for `alreadyRegistered` checks is guarded by `Mutex` from `Synchronization`.
- `wait` is blocking by design. `swift-poll` knows nothing about Swift concurrency.

### swift-net: how readiness resumes continuations (D2 question 1)

**Decision D2: a dedicated reactor thread, not a custom `TaskExecutor`, for 0.1.**

```
 task: stream.read()                      reactor thread (pthread)
 ───────────────────                      ────────────────────────
 try recv() → EAGAIN
 register waiter (key, readable)  ──►     Poller.wait(...)
 suspend on continuation                  event(key, readable)
                                          take waiter under Mutex
 resumed on its own executor      ◄──     continuation.resume()
 retry recv() → data
```

- `Reactor` owns one `Poller` and one thread started with `pthread_create`. The thread loops on `wait`, takes the waiters for each event out of a table guarded by `Mutex`, and resumes them. It never runs user code.
- A task always tries the syscall first and only waits on `EAGAIN`/`EWOULDBLOCK`, as `async-io`'s `Async::read_with` does. A busy socket never touches the reactor.
- `Reactor.shared` starts lazily on first use (as `async-io`'s global reactor does). Tests and advanced users can create their own `Reactor` and pass it in.
- Registration uses `.oneshot`, so each readiness event is delivered once and re-armed by the next waiter. This removes a class of races where a stale event wakes a waiter that registered later.

Why not a `TaskExecutor` (SE-0417) that runs tasks on the reactor thread, like SwiftNIO's `EventLoop`? It saves one thread hop per wakeup, but it makes the reactor a scheduler: it then needs fairness, a job queue, and protection from user code that blocks the loop. That is the most complicated part of NIO. The thread-plus-continuation design is what `async-io` ships and is enough to prove the stack. Phase 44's benchmark records the hop cost, and adding `TaskExecutor` conformance later is additive (see Unresolved questions).

### swift-net: API sketch

```swift
public struct SocketAddress: Sendable, Hashable, CustomStringConvertible {
    public init(_ string: String) throws(NetError)            // "127.0.0.1:8080", "[::1]:443"
    public init(ipv4: (UInt8, UInt8, UInt8, UInt8), port: UInt16)
    public var port: UInt16 { get }
}

public final class TCPListener: Sendable {
    public static func bind(_ address: SocketAddress, backlog: Int32 = 128,
                            reactor: Reactor = .shared) throws(NetError) -> TCPListener
    public var localAddress: SocketAddress { get }
    public func accept() async throws(NetError) -> (TCPStream, SocketAddress)
    public func close()
}

public final class TCPStream: Sendable {
    public static func connect(to address: SocketAddress,
                               reactor: Reactor = .shared) async throws(NetError) -> TCPStream
    /// Reads at most `maxLength` bytes. An empty result means the peer closed its write side.
    public func read(maxLength: Int = 16_384) async throws(NetError) -> Bytes
    /// Appends what was read to `buffer` and returns the count; 0 means end of stream.
    public func read(into buffer: inout Bytes, maxLength: Int = 16_384) async throws(NetError) -> Int
    /// Writes all of `bytes`, suspending as often as the socket requires.
    public func write(_ bytes: Bytes) async throws(NetError)
    public func write(_ bytes: [UInt8]) async throws(NetError)
    public func shutdown(_ how: Shutdown) throws(NetError)
    public func close()
    public var peerAddress: SocketAddress { get }
    public var noDelay: Bool { get set }   // TCP_NODELAY
}

public enum NetError: Error, Sendable {   // not frozen
    case system(errno: Int32, operation: StaticString)
    case invalidAddress(String)
    case cancelled(bytesWritten: Int)
    case closed
    case concurrentAccess
    case poll(PollError)
}
```

`SocketAddress` parsing ports Rust's `core::net` parser and its tests. DNS resolution is out of scope (see below), so 0.1 accepts IP literals only.

### Buffer ownership (D2 question 2)

**Decision D3: owned `Bytes` in the public API; pointers only inside a synchronous syscall.**

- Reads return or append to `Bytes` (`swift-bytes`, 1.0 since Phase 41B). Writes take `Bytes` or `[UInt8]`.
- The only unsafe pointer use is `withUnsafeMutableBufferPointer { recv(...) }` and its write twin, called after readiness and never across an `await`. This invariant is what makes `TCPStream` `Sendable` without `@unchecked` around user memory, and the code review checklist for Phase 44 checks it.
- `Span`/`RawSpan` overloads are deferred. They are non-escapable, and an `async` API that holds one across a suspension needs lifetime rules this project has not yet tested on 6.4. Adding them later is additive.

### Cancellation and concurrency rules (D2 question 3)

**Decision D4:**

1. A task cancelled while suspended on readiness is resumed **exactly once**, with `NetError.cancelled`. The waiter entry is a small state machine (`waiting → resumed`) under the reactor's `Mutex`; whichever of the cancellation handler and the reactor thread takes it first resumes, and the other does nothing. This is the property the TSan job and the cancel-storm test (below) exist to prove.
2. Cancellation does **not** close the socket. A cancelled `read` has consumed nothing. A cancelled `write` reports how much was written in `cancelled(bytesWritten:)`, and the stream's position is then the caller's problem (normally: close it).
3. A task that is already cancelled before it suspends throws immediately, without registering.
4. `close()` is idempotent. It deregisters the fd **before** closing it (the `swift-poll` precondition), then resumes any pending waiters with `.closed`. `deinit` closes too.
5. At most one pending reader and one pending writer per stream (one read task and one write task may run concurrently). A second concurrent reader gets `.concurrentAccess` rather than undefined interleaving.
6. Timeouts are not a reactor feature in 0.1. Callers use structured concurrency (a child task with `Task.sleep` on `ContinuousClock` that cancels the operation). `swift-net` ships a small `withTimeout(_:operation:)` helper built that way.
7. `SIGPIPE` is suppressed per socket: `MSG_NOSIGNAL` on Linux, `SO_NOSIGPIPE` on Darwin. The process signal mask is never touched.

### Out of scope for 0.1 (D2 question 4)

| Item | Why out | Earliest |
| --- | --- | --- |
| io_uring | Completion-based; a different API shape from readiness. Needs its own RFC. | after swift-net 1.0 |
| Windows (IOCP / `wepoll`) | No Windows CI in package-ci today. `polling`'s Windows backend is not ported; EXCEPTIONS.md lists its tests. | separate RFC |
| TLS | Needs a TLS stack; out of the Foundation-free scope (D1 of RFC-0045 only covers swift-crypto). | separate RFC |
| UDP, Unix domain sockets | Additive types on the same reactor. | swift-net 0.2 |
| DNS resolution | `getaddrinfo` blocks; a correct async resolver is its own project. | separate RFC |
| File I/O, timers in the reactor, `TaskExecutor` conformance | See D2 and D4.6. | 0.2+ |

### Acceptance criteria

**swift-poll 0.1.0 (Phase 43):**

- P1. `polling`'s Unix tests are ported: `io`, `notify`, `timeout`, `precision`, `concurrent_modification`, `multiple_pollers`, `many_connections`, `other_modes` (level and edge). Windows-only tests are listed in `Tests/Vectors/EXCEPTIONS.md`.
- P2. **macOS CI green is a merge requirement.** The kqueue backend only runs there, so the Linux-green merge exception used in Phases 38–42 does not apply to `swift-poll` or `swift-net`. If macOS CI is still queueing for hours, the PR waits.
- P3. The TSan and ASan jobs are green.
- P4. No Foundation, no Dispatch; DocC passes with `--warnings-as-errors`.

**swift-net 0.1.0 (Phase 44):**

- N1. `async-io`'s TCP tests are ported (connect, accept, read, write, peek where supported, shutdown); its UDP and Unix-socket tests are listed in EXCEPTIONS.md. Rust's `core::net` address-parsing tests are ported for `SocketAddress`.
- N2. A cancel-storm test: 1,000 tasks each start a `read` on idle connections and are cancelled at random points while data arrives; every task finishes exactly once and no continuation is leaked or resumed twice. It runs under TSan.
- N3. A 1,000-connection echo test passes on Linux and macOS.
- N4. P2–P4 apply.
- N5. `Examples/HTTPHello` serves `GET /` with a fixed body using `swift-httparse` for the request head, handles keep-alive, and passes an in-repo load test (a Swift client in the same example package, so CI needs no `wrk`). The gate retrospective records requests per second and p99 latency on the CI runners, with no pass/fail target for 0.1.

### Phase plan

| Phase | Work | Needs from Satish |
| --- | --- | --- |
| 43 | `swift-poll` 0.1.0 | create `bare-swift/swift-poll`; macOS CI capacity |
| 44 | `swift-net` 0.1.0 + `Examples/HTTPHello` | create `bare-swift/swift-net`; push tags |
| Gate 43–44 | retrospective; decide TaskExecutor, Span overloads and UDP for 0.2 | — |

## Alternatives considered

1. **Run tasks on the reactor thread via a custom `TaskExecutor` from day one.** Fewer thread hops and the SwiftNIO-proven model. Rejected for 0.1 because it turns the reactor into a scheduler (job queue, fairness, blocking-loop protection) before the readiness layer is even proven. It remains the leading 0.2 option if the Phase 44 benchmark shows the hop matters.
2. **One package with two products (`Poll` and `Net`).** Simpler to create and release. Rejected under D1: different source crates, test vectors and stability timelines.
3. **Port `mio` (already rejected in RFC-0046) or `tokio`'s I/O driver.** `tokio`'s driver is tied to its scheduler and slab-based token registry. `async-io` is the closest match to "a reactor that wakes async tasks", and it is small enough to port faithfully.
4. **Expose `UnsafeMutableRawBufferPointer`-based reads.** Zero-copy, but it puts pointer lifetimes in user code across `await`. Rejected under D3; `Span` overloads are the safe zero-copy path later.
5. **Depend on SwiftNIO.** Battle-tested, but it brings Dispatch, a large API surface and its own buffer type, which defeats the ecosystem's purpose.

## Drawbacks

- One extra thread hop per wakeup compared with an executor-integrated loop.
- A single reactor thread serialises readiness dispatch. It never runs user code, so this is unlikely to be the bottleneck at 0.1 scale, but it is unmeasured.
- Requiring macOS CI green will slow both phases while the org's macOS concurrency limit stands.
- `Bytes`-based I/O costs one allocation per read in the simplest API; `read(into:)` exists so hot loops can reuse a buffer.

## Unresolved questions

1. `TaskExecutor` conformance for `Reactor` in 0.2: decided at the gate 43–44 retrospective from benchmark data.
2. Whether `Span`/`RawSpan` can be used across `await` in 6.4 the way D3 needs. To be tested in a spike during Phase 44, not shipped in 0.1.
3. Multiple reactor threads (one `Poller` per core) versus one. Deferred until a benchmark shows one thread is the limit.
4. Musl (static Linux SDK) support: the syscalls exist there, but package-ci has no Musl job. 0.1 targets Glibc and Darwin; Musl is best-effort.

## Migration impact

None. Both packages are new, and no existing package changes. `packages/index.json` gains two entries when each 0.1.0 is tagged, and `docs/ecosystem.md` Layer 11 links them.

## Resolution

- **Accepted**
- Date: 2026-12-19
- Notes: Satish delegated project direction ("complete autonomy … completing project") and said "Keep going" after Phase 41B. RFC-0046 required this design before reactor code. Any decision here can be revisited at the gate 43–44 retrospective.
