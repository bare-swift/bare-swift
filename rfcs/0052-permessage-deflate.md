# RFC-0052: permessage-deflate (swift-deflate 0.7, swift-websocket 0.2)

| Field | Value |
| --- | --- |
| Status | Accepted |
| Author | Claude (for @satishbabariya) |
| Created | 2026-12-20 |
| Resolution | Accepted 2026-12-20 (delegated) |

## Summary

Add the WebSocket compression extension, permessage-deflate (RFC 7692), in two steps. First, swift-deflate 0.7 gains the three things the extension needs from DEFLATE: a sync flush, a limited window for the encoder, and a decoder that hands out output per message while keeping its window. Then swift-websocket 0.2 ports `ratchet_deflate` 1.2.1, the permessage-deflate crate of the `ratchet` WebSocket stack: negotiation in the handshake, and compression of frames marked with RSV1. `Examples/Echo` turns it on, and the Autobahn job in swift-http-server adds cases 12 and 13.

## Problem

Gate 54–56 left one gap in Autobahn: cases 12–13, which test permessage-deflate. Every browser offers the extension on every connection (`Sec-WebSocket-Extensions: permessage-deflate; client_max_window_bits`). Without it, servers send text uncompressed, often 5–10 times more bytes for JSON.

tungstenite 0.30.0, our source for swift-websocket, does not implement the extension. `ratchet_deflate` does, as a separate crate on top of `flate2`, with 17 tests. It is Apache-2.0 licensed and has been stable since 2024.

swift-deflate 0.6 cannot carry it yet:

1. Each message must end with a **sync flush**: the compressed bytes so far, then an empty stored block that is not final, so the output ends in `00 00 FF FF` (RFC 7692 §7.2.1). The encoder has `drain()` and `finish()`, but neither byte-aligns without ending the stream.
2. The peer may limit the **window** the encoder uses (`server_max_window_bits` = 8–15). The encoder's match finder always uses 32 KiB.
3. The **decoder** gives output only at `finish()`, which also ends the stream. For permessage-deflate it must return each message's bytes, keep the last 32 KiB as the window for the next message (context takeover), and stop when a message passes the size limit, before it fills memory (a "deflate bomb").

## Proposal

**D1: swift-deflate 0.7.0 (a minor release; the existing API is unchanged).**

```swift
extension Deflate.Streaming.Encoder {
    /// An encoder whose matches reach back at most 2^windowBits bytes (9...15; 8 is raised to 9, as zlib does).
    public init(level: Deflate.Encoder.Level = .default, windowBits: Int)
    /// Everything compressed so far, byte-aligned, ending with an empty non-final stored block (00 00 FF FF).
    /// The stream stays open.
    public mutating func syncFlush() -> Bytes
}
extension Deflate.Streaming.Decoder {
    /// A decoder that throws `.outputTooLarge` once more than `maxOutput` bytes are waiting to be drained.
    public init(maxOutput: Int)
    /// Decodes what has been fed so far, returns the output not yet returned, and keeps the last 32 KiB as the window.
    /// Throws a decode error at once, unlike `update(_:)`.
    public mutating func drain() throws(DeflateError) -> Bytes
    /// Starts a new stream with an empty window, keeping the configuration.
    public mutating func reset()
}
```

The encoder does not match across `update(_:)` calls, as in 0.6. That means it never uses context takeover. RFC 7692 allows this: takeover is something an endpoint may do, never something it must do. So swift-websocket can accept `server_no_context_takeover` and ignore its absence. Matching across calls is a ratio improvement for later. It does not change the wire format.

**D2: swift-websocket 0.2.0 ports `ratchet_deflate` 1.2.1.**

- `DeflateConfig`: `serverMaxWindowBits`, `clientMaxWindowBits` (default 15), `requestServerNoContextTakeover`, `requestClientNoContextTakeover`, `acceptNoContextTakeover` (defaults as upstream), and a compression level.
- `WebSocketConfig.compression: DeflateConfig?`. The default is `nil`, so 0.1 behaviour is unchanged unless the user asks.
- Negotiation:
  - `ServerHandshake.response(for:compression:)` parses the client's `Sec-WebSocket-Extensions` offers, picks the first one it can satisfy, and adds the answer to the 101.
  - `ClientHandshake` sends an offer and checks the server's answer.
  - Both return a `PerMessageDeflate` value. `WebSocket(role:config:deflate:)` takes it.
  - The parsing and validation rules, with their errors, are ported from `handshake.rs`. That covers duplicate parameters, bad window bits, and an unknown parameter that makes the offer unusable.
- Frames:
  - RSV1 on the first frame of a data message means it is compressed.
  - RSV1 on a control frame or a continuation frame is a protocol error (RFC 7692 §6.1).
  - Without a negotiated extension, RSV1 stays an error, as in 0.1.
  - Compressed messages are decompressed whole, with `maxMessageSize` applied to the *decompressed* size.
  - Outgoing data messages are compressed when the extension is on, and sent with RSV1.
- Errors: `WebSocketError` gains `.compression(String)` and `.extensionNegotiation(String)`. Case names follow upstream's `DeflateExtensionError`.

**D3: swift-http-server and Examples.** No change to the library: the upgrade hook already passes the request head. `Examples/Echo` negotiates compression when offered. The Autobahn config stops excluding 12.* and 13.*.

**D4: Order.** swift-deflate 0.7 first, merged and tagged, then swift-websocket 0.2 on it, then swift-http-server's Examples and CI. Each is one PR.

### Acceptance criteria

- P1. swift-deflate: `syncFlush()` output decodes with `Deflate.inflate` once a final empty block is added, and is byte-identical to vectors produced by zlib (`Z_SYNC_FLUSH`) for stored blocks. Every `windowBits` from 9 to 15 produces only distances inside the window: a test decodes with a checking inflater. `drain()` across messages keeps back-references working, which context takeover needs. A bomb test checks that `maxOutput` stops a 1 KiB input that expands to 1 GiB.
- P2. swift-websocket: all 17 `ratchet_deflate` tests are ported or listed in EXCEPTIONS.md. Added tests cover RSV1 on control and continuation frames, the limit on decompressed size, and a message compressed by zlib with and without takeover (vectors generated once and committed).
- P3. Autobahn fuzzingclient: cases 1–13 all OK, NON-STRICT or INFORMATIONAL.
- P4. No Foundation; DocC with `--warnings-as-errors`; TSan and ASan clean; package-ci green, macOS included for the io-tier packages.
- P5. Echo without compression still benchmarks the same as 0.2.0 (gate 50–51 rule). The compressed cost is recorded in the gate retrospective.

**D5: Out of scope.** Other extensions (`x-webkit-deflate-frame` and the like), an extension API for third parties (`ratchet_ext`), and cross-message matching in the encoder.

## Alternatives considered

- **Write the extension from RFC 7692 without a source crate.** RFC-0002 parity is how the project keeps ports honest, and `ratchet_deflate`'s handshake tests encode the negotiation edge cases. It is small: about 1,000 lines without tests.
- **`soketto`'s deflate extension.** It is similar, but tied to `soketto`'s own extension trait and `futures` I/O, with fewer negotiation tests.
- **Bridge zlib.** zlib is on every Linux box and in macOS, and it would give sync flush and window bits for free. But it would be the ecosystem's first C library bridge outside the crypto exception (RFC-0045 D1), and swift-deflate exists to avoid it.
- **Put the DEFLATE changes inside swift-websocket.** That would duplicate swift-deflate. swift-content-encoding would also want `syncFlush()` for streaming HTTP responses.

## Drawbacks

- One more dependency for swift-websocket (swift-deflate, which depends on swift-bytes). Users who never turn compression on still link it.
- Compression costs CPU on a path that the gate 50–51 rule watches. It is off by default.
- Compressed WebSocket traffic is open to CRIME/BREACH-style attacks when secrets and attacker-controlled text share a message. The DocC article says so, as RFC 7692 §9 does.

## Unresolved questions

1. Whether swift-content-encoding should adopt `syncFlush()` for `deflate`/`gzip` streaming responses. Default: no change now; note it for its next minor.

## Migration impact

swift-deflate 0.7 and swift-websocket 0.2 are minor releases that only add API. swift-http-server is unchanged. `packages/index.json` gets two version bumps.

## Resolution

- **Accepted**
- Date: 2026-12-20
- Notes: Recommended by the gate 54–56 retrospective. Satish delegated direction ("complete autonomy … completing project"). No new repositories.
