# RFC-0051: WebSocket (swift-sha1, swift-websocket, and an upgrade hook)

| Field | Value |
| --- | --- |
| Status | Accepted |
| Author | Claude (for @satishbabariya) |
| Created | 2026-12-19 |
| Resolution | Accepted 2026-12-19 (delegated) |

## Summary

Add WebSocket (RFC 6455) to the HTTP stack in two phases. Phase 55 ports `tungstenite` 0.30.0's protocol core as a sans-IO package, `swift-websocket` (module `WebSocket`), plus the SHA-1 it needs for the handshake as `swift-sha1` (port of `sha1_smol` 1.0.1). Phase 56 adds an upgrade hook to swift-http-server so a handler can take over a connection after `101 Switching Protocols`, with an echo example and the Autobahn test suite in CI.

## Problem

WebSocket is the next item in ecosystem Layer 18 that builds only on what exists now: swift-http has the types for the handshake, swift-http1 parses it, swift-net carries the bytes and swift-http-server accepts the connections. Without it, the server stack cannot serve anything interactive, and every user would hand-roll framing and masking, which is where WebSocket bugs live (fragmentation, control frames inside fragmented messages, close codes, UTF-8 validated across frame boundaries).

The handshake needs SHA-1 (`Sec-WebSocket-Accept` is base64 of SHA-1 of the key plus a GUID). The ecosystem has no SHA-1, and swift-crypto is allowed only in the auth tier (RFC-0045 D1).

## Proposal

**D1: Two new repositories.**

| Repository | Module | Source crate | Tier |
|---|---|---|---|
| `bare-swift/swift-sha1` | `SHA1` | `sha1_smol` 1.0.1 | `hashing` |
| `bare-swift/swift-websocket` | `WebSocket` | `tungstenite` 0.30.0 | `io` |

`sha1_smol` is dependency-free and has 8 tests (including the standard vectors and a million-`a` test). Its docs and README say SHA-1 is for legacy protocols, not security; ours say the same. swift-websocket depends on swift-sha1, swift-base64, swift-http, swift-httparse (through swift-http1's parser) and swift-bytes.

**D2: Sans-IO, like swift-http1.** tungstenite's `WebSocketContext` already separates protocol state from the stream; its methods take `&mut Stream: Read + Write`. The port replaces the stream with the swift-http1 convention:

```swift
public struct WebSocket: Sendable {
    public init(role: Role, config: WebSocketConfig = .init())
    /// Consumes bytes read from the peer. Returns how many were used and, when one is complete, a message.
    /// Pings are answered and closes acknowledged by queueing frames; call `write(into:)` afterwards.
    public mutating func read(_ input: ArraySlice<UInt8>) throws(WebSocketError) -> (used: Int, message: Message?)
    public mutating func send(_ message: Message) throws(WebSocketError)
    public mutating func close(_ frame: CloseFrame?) throws(WebSocketError)
    /// Appends queued frames to `output`, at most `maxBytes`.
    public mutating func write(into output: inout [UInt8], maxBytes: Int = .max) -> Int
    public var state: State { get }   // active, closedByUs, closedByPeer, closeAcknowledged, terminated
}
```

`Message` is `text(String)`, `binary([UInt8])`, `ping`, `pong`, `close(CloseFrame?)`; `frame` (raw frames) is internal. `Frame`, `FrameHeader`, `OpCode`, `CloseCode` and `apply_mask` are public as upstream makes them, for users who need frames.

**D3: Handshake on swift-http types.** tungstenite's `handshake::server` and `handshake::client` build `http::Request`/`Response`; the port uses swift-http's `RequestHead`/`ResponseHead`:

- `ServerHandshake.response(for request: RequestHead) throws(WebSocketError) -> ResponseHead` validates method, version, `Connection: upgrade`, `Upgrade: websocket`, `Sec-WebSocket-Version: 13` and the key, and returns the 101 with `Sec-WebSocket-Accept`.
- `ClientHandshake.request(uri:, key:)` and `verify(response:key:)`. `generateKey()` uses `SystemRandomNumberGenerator`.

The handshake machine that reads from a stream (`handshake/machine.rs`) is not ported: swift-http1 or the server reads the head.

**D4: Config and limits.** `WebSocketConfig` keeps upstream's protocol limits and defaults: `maxMessageSize` 64 MiB, `maxFrameSize` 16 MiB, `acceptUnmaskedFrames` false. `read_buffer_size`, `write_buffer_size` and `max_write_buffer_size` are I/O buffer sizes and are dropped; `write(into:maxBytes:)` replaces them.

**D5: Phase 56, the upgrade hook.** swift-http-server 0.2 adds one case to the handler's answer: a `Server.Response` can carry an `upgrade` closure that receives the connection (`Server.Upgraded`: the `TCPStream` and any bytes already read past the head) after the response is written. The connection leaves keep-alive and the idle sweeper; `Shutdown` stays visible to the closure through `Shutdown.isDraining` so it can send a close frame. `serve` still returns only when every connection, upgraded ones included, has finished. `Examples/Echo` serves a WebSocket echo, and CI runs the Autobahn `fuzzingclient` against it on Linux (Docker), uploading the report.

### Acceptance criteria

- W1. swift-sha1: all 8 `sha1_smol` tests pass, plus the FIPS 180 vectors; EXCEPTIONS.md says why the `simd` module and `serde` feature are not ported.
- W2. swift-websocket: every unit test in tungstenite 0.30.0's `src/` (≈49) is ported or listed in EXCEPTIONS.md; tests from the upstream repository's `tests/` that need sockets are listed with the swift-http-server test that covers them instead.
- W3. Added tests for what the port changes: partial input (a frame split at every byte boundary), `write(into:maxBytes:)` resuming mid-frame, a ping answered during a fragmented message, invalid UTF-8 split across fragments, and the limits in D4 at and over the limit.
- W4. No Foundation; DocC with `--warnings-as-errors`; TSan and ASan clean; package-ci green, macOS included (io tier).
- W5 (Phase 56). Autobahn `fuzzingclient` cases 1–10 and 12–13 pass or are "non-strict"/"informational" (cases 12–13 need permessage-deflate, D6, so they are listed as unsupported).

**D6: Out of scope for 0.1.** permessage-deflate (RFC 7692), TLS (`wss:`), a client connector that opens sockets, and HTTP/2 WebSockets (RFC 8441).

## Alternatives considered

- **`fastwebsockets`.** Faster, but tied to `hyper` and `tokio` I/O, and its frame code is unsafe-heavy and SIMD-specific. The parts worth porting are the same as tungstenite's, with fewer tests.
- **Write it from RFC 6455, no source crate.** Possible, but RFC-0002 parity is how this project keeps ports honest; tungstenite's tests encode years of bug reports (fragmentation, close handling).
- **SHA-1 inside swift-websocket.** Smaller, but SHA-1 is in the ecosystem catalogue as its own T1 item and other legacy protocols (Git object ids, some HOTP setups) want it. A separate leaf costs one repository.
- **swift-crypto for SHA-1.** Not allowed outside the auth tier (RFC-0045 D1), and it would link Foundation into the io tier.

## Drawbacks

- Two more repositories, and Phase 56 grows swift-http-server's API in its second release.
- Sans-IO adds a layer of byte shuffling over tungstenite's direct reads; the D5 example is where any cost will show, and the gate 50–51 rule (measure against main) applies to it.
- Autobahn in CI needs Docker on the runner; macOS runs skip it.

## Unresolved questions

1. Whether `Message.text` should hold `String` (validated, copied) or a UTF-8 view over the payload bytes. Default: `String`, as upstream's `Utf8Bytes` derefs to `str`.
2. Whether Phase 56's upgrade closure should get a ready `WebSocket` session type (async `next()`/`send`) instead of the raw stream. Default: raw stream plus a small helper in `Examples/`; a session type waits for a second user.

## Migration impact

None for existing packages until Phase 56, which adds API to swift-http-server (a minor release). `packages/index.json` gains two entries.

## Resolution

- **Accepted**
- Date: 2026-12-19
- Notes: Recommended by the gate 52–53 retrospective; Satish delegated direction ("complete autonomy … completing project"). Needs two repositories from Satish (`swift-sha1`, `swift-websocket`) with Pages enabled.
