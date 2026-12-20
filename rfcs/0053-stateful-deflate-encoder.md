# RFC-0053: A streaming DEFLATE encoder that keeps its state (swift-deflate 0.8)

| Field | Value |
| --- | --- |
| Status | Accepted |
| Author | Claude (for @satishbabariya) |
| Created | 2026-12-20 |
| Resolution | Accepted 2026-12-20 (delegated) |

## Summary

`Deflate.Streaming.Encoder` builds a new match finder for every `update(_:)` call. Each chunk pays to clear a 32,768-entry hash table, and no match can reach into an earlier chunk. swift-deflate 0.8 allocates the match finder once, for the life of the encoder. It adds an opt-in `matchAcrossChunks` mode, in which matches reach into earlier chunks (context takeover), and `reset()`, which forgets the history without ending the stream. It also makes Huffman code construction allocation-free. The API stays source-compatible, and by default each chunk is still compressed on its own. One-shot `Deflate.encode` produces byte-identical output, and it must not get slower.

## Problem

The gate 57–58 retrospective measured permessage-deflate in swift-websocket 0.2.0:

- 1 KiB messages: 5.4k messages/s compressed, against 970k uncompressed. The encoder takes 167 µs per message; the decoder takes 22 µs.
- A message repeated with context takeover still compresses to 513 bytes, because matches never cross `update` calls. RFC-0052 D5 left cross-message matching out of scope. The measurement shows that this was a mistake: compression ratio on small messages, which is the point of takeover, depends on it.

A profile of 300 messages (callgrind) splits the encoder's time three ways:

- 29% clearing the hash table (`memset`).
- 31% building Huffman code lengths. Package-merge allocates a symbol array per package.
- The rest is match finding. While a match is emitted, the positions it covers are inserted by calling the full search and throwing away the result.

## Proposal

**D1: The streaming encoder owns a sliding window; matching across chunks is opt-in.**

- A new `init(level:windowBits:matchAcrossChunks:)` turns cross-chunk matching on. It is off by default. swift-websocket 0.2.0 relies on each chunk standing alone when the peer asks for no context takeover, and its `from: "0.7.0"` lets it resolve 0.8.
- The hash head and chain tables are allocated once, in the encoder, in both modes. With the option on, the encoder also keeps the last `2^windowBits` bytes of input.
- Positions are absolute, so a new chunk never clears a table. Entries older than the window stop the chain search, just as they do now at the start of the input.
- With the option on, matches may reach into earlier chunks, never beyond the window, and never past the end of the current chunk. With it off, a chunk starts a new floor.
- Table entries are 32-bit, so an encoder with a 15-bit window holds about 256 KiB. That is in line with zlib's default deflate state. Before positions could overflow, the tables are rebased.
- The one-shot `Deflater` keeps its own match finder, so its output is unchanged.

**D2: `Streaming.Encoder.reset()`.** It forgets the history: later matches cannot reach before this point. The bit stream stays open, and nothing is written. It moves a floor; it does not clear tables. permessage-deflate can use it instead of turning the option off, for example to drop the history after a sensitive message.

**D3: Huffman lengths without allocation per package.** Package-merge keeps, for each level, the merged list as (weight, leaf symbol or package) pairs. The lengths are then counted top-down: the chosen prefix of a level uses up the first 2p items of the level below, where p is the number of packages it contains. The algorithm, the tie-break and so the lengths are unchanged, which keeps output byte-identical. Both encoders use it.

**D4: Insert without searching.** Positions covered by an emitted match are inserted into the hash chains with an `insert(at:)` that does not search. The tokens are unchanged, so output is byte-identical. Both encoders use it.

**D6: Fixed codes when they are smaller.** For each streaming block the encoder works out the size of the dynamic block, tables included, and of a fixed-Huffman block, and emits the smaller one. A one-message repeat is a handful of tokens, and its dynamic tables would cost more than the tokens. The one-shot encoder already picks the smallest candidate and is unchanged.

**D5: swift-websocket 0.2.1.** Its compressor sets `matchAcrossChunks` unless `compressReset` is set (the peer asked for no context takeover), and depends on swift-deflate `from: "0.8.0"`. Nothing else changes.

## Acceptance criteria

- Q1. Every swift-deflate test still passes. One-shot `Deflate.encode` output is byte-identical to 0.7.0 at every level on the test corpus. A test pins this with committed hashes.
- Q2. Streaming output decodes with `Deflate.inflate` in both modes, for chunk sizes 1, 7, 1 KiB and 64 KiB and every `windowBits` from 8 to 15. A test checks every match the cross-chunk matcher produces against the input: no distance exceeds the window, and every match copies the right bytes. After `reset()`, no distance reaches before the reset point.
- Q3. Benchmark on the same machine against 0.7.0 (gate 50–51 rule):
  - 1 KiB messages with `update` + `syncFlush` and `matchAcrossChunks` are at least 10× faster, and the default mode is faster too.
  - With takeover at `.default`, a repeated 1 KiB message is under 20 bytes on the wire.
  - At `.fast`, which follows only 8 chain links and may settle for shorter matches on text with many short repeats, the repeated message is under a quarter of its first size.
  - One-shot encodes of 1 MiB are not slower.
- Q4. swift-websocket 0.2.1 passes its 98 tests and Autobahn 1–13 in swift-http-server's CI.
- Q5. No Foundation; DocC with `--warnings-as-errors`; TSan and ASan clean; full CI including macOS for swift-websocket.

## Alternatives considered

- **Bridge zlib.** This was rejected in RFC-0052 for the same reasons.
- **Keep per-chunk matching and only fix the costs (D3, D4, a smaller table).** That would make the encoder faster but leave context takeover useless on the compressing side. That is the case where permessage-deflate earns most of its ratio on small JSON messages.
- **A new type (`Deflate.Streaming.WindowedEncoder`).** It would keep `Encoder` unchanged, but an init parameter does the same with less API.
- **Cross-chunk matching by default.** It is what zlib does, but swift-websocket 0.2.0 sends without context takeover by calling `update` once per message and relying on chunk independence. Turning it on by default would break that release as soon as a build resolved swift-deflate 0.8.

## Drawbacks

- The streaming encoder may now emit a fixed-Huffman block where 0.7 emitted a dynamic one, when the fixed block is smaller (short chunks). The bytes change; the output is still valid DEFLATE.
- Each encoder holds about 256 KiB of tables for its lifetime, where it used to allocate them per chunk. For a server with many compressed WebSocket connections, that is the cost of context takeover, as in zlib.

## Unresolved questions

1. Lazy matching for `.default` in the streaming encoder, as the one-shot path has. Default: not in 0.8, since `.fast` is permessage-deflate's default level.

## Migration impact

- swift-deflate 0.8.0 is a minor release that adds `init(level:windowBits:matchAcrossChunks:)`, `matchAcrossChunks` and `reset()`.
- swift-websocket 0.2.1 is a patch release.
- swift-gzip, swift-zlib and swift-content-encoding move to swift-deflate 0.8 in Phase 60, along with swift-bytes 1.0.

## Resolution

- **Accepted**
- Date: 2026-12-20
- Notes: Recommended by the gate 57–58 retrospective. Satish delegated direction ("complete autonomy … completing project"). No new repositories.
