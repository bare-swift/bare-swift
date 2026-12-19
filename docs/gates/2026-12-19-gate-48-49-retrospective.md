# Gate 48–49 Retrospective: HTTP dates and swift-net 0.2 (swift-httpdate, UDP, Unix sockets)

**Date:** 2026-12-19
**Status:** Recommendation
**Author:** bare-swift project lead

This document reviews Phase 48 (swift-httpdate, and the `Date` header in swift-http1's `Examples/Serve`) and Phase 49 (swift-net 0.2: UDP and Unix domain sockets). Both were planned by the [gate 46–47 retrospective](2026-12-19-gate-46-47-retrospective.md), item 6.

---

## Verdict at a glance

| # | Criterion | Status |
|---|---|---|
| 1 | All anchored deliverables shipped and merged, with CI green | ✓ PASS |
| 2 | Test parity with the source crates (RFC-0002) | ✓ PASS |
| 3 | At least one substantive design decision recorded | ✓ PASS: Unix address decoding (item 3) |
| 4 | CI integrity | ✓ PASS. Every PR merged on full green, macOS included |
| 5 | Next-phase anchor recorded | ✓ PASS: see item 5 |

**Overall:** Both phases pass. swift-net now covers every socket type `async-io` offers, and all of its `tests/async.rs` tests are ported.

---

## Item 1: Deliverables

| PR | Package | Release | Tests |
|---|---|---|---|
| swift-httpdate#1 | `HTTPDate`: parse all three RFC 9110 date formats, format IMF-fixdate. A port of `httpdate` 1.0.4 | 0.1.0 | 18 |
| swift-http1#2 | `Examples/Serve` sends `Date`, formatted once a second per connection | examples only | 13 in the examples |
| swift-net#2 | `UDPSocket`, `UnixListener`, `UnixStream`, `UnixDatagram`, `UnixSocketAddress`. The rest of `async-io` 2.7.0's networking | 0.2.0 | 47 (19 new) |
| bare-swift#16, #17 | Index: swift-httpdate added (61 packages), swift-net bumped to 0.2.0 | | |

## Item 2: Test parity

- **httpdate:** every test in the crate is ported. Two fixtures were wrong in the first draft and were fixed against the crate, not around it: the weekday of 2069-12-31, and a trailing-space input that the crate trims and accepts.
- **async-io:** the eight UDP and Unix socket tests that 0.1 listed as "not ported" are now ported (`abstract_socket` runs on Linux only, as upstream). EXCEPTIONS.md records the small differences: `udp_connect` really exercises a Unix stream listener upstream, and the port keeps that; socket paths come from `mkdtemp` instead of the `tempfile` crate; the abstract name carries the process id. Only `timer.rs`, `block_on.rs` and the DNS test `issue_182.rs` remain unported, for the reasons RFC-0047 gives.
- **Added tests (11):** IPv6 UDP, datagram boundaries and truncation, `peerAddress` after `connect`, `close` waking a receiver, a cancelled receive leaving the socket usable, connected and paired Unix datagrams, `shutdown(.write)`, invalid addresses, and binding a path that exists.

## Item 3: Design decision: how a Unix socket address is decoded

`getsockname` and `getpeername` disagree across platforms about sockets with no name:

- **Linux** returns a length that ends at `sun_path`, or one byte into it. A `sun_path` that starts with NUL and has more bytes after it is an abstract name.
- **Darwin** has no abstract names. For an unnamed socket (one end of `socketpair`, or the sender of an unbound datagram) it returns a zero-filled `sun_path` with a full length.

The first version decoded a leading NUL as an abstract name on every platform, so macOS reported `@` plus zeros where Linux reported `(unnamed)`. Linux CI passed; macOS CI caught it (`unixStreamPairIsUnnamed`, `unixDatagramConnectAndPeer`). The fix: a leading NUL is abstract only on Linux, and unnamed elsewhere.

**Rule for the ecosystem:** platform-specific decoding gets a test that runs on both platforms, and RFC-0047's "macOS green required" rule for the I/O tier stays. This is the third I/O-tier bug that only macOS CI found. swift-poll's first macOS run found the other two (gate 43–44).

## Item 4: Other findings

- **IPv6 is not always there.** The development container has no IPv6, so `socket(AF_INET6, …)` fails with `EAFNOSUPPORT`. The IPv6 UDP test is gated with `.enabled(if: ipv6LoopbackAvailable)`, which probes by binding `[::1]:0`. GitHub's runners do have IPv6, so CI still runs it.
- **A compiler crash.** Swift 6.4.4 crashes in IRGen on `Task { () throws(NetError) in try await socket.receive() }` inside a test. An untyped `Task { try await … }` compiles. This only affects tests; the library does not create tasks with typed-throws closures.
- **The `Date` header costs nothing measurable.** `Examples/Serve` caches the formatted date for one second per connection. Locally it served 63k–69k req/s before and after, within run-to-run noise. `ServeLoad` now checks every response byte except the 29-byte date.
- **Shared socket code.** UDP and Unix sockets reuse the read, write and shutdown helpers that `TCPStream` now also uses (`SocketIO.swift`). TCP lost 58 lines and kept its behaviour; its tests are unchanged.

## Item 5: Next phases

The gate 46–47 retrospective said to revisit a reusable serve package once graceful shutdown, a `Date` header or timeouts is added. The `Date` header is in. Graceful shutdown needs signals, which the ecosystem does not have yet (ecosystem.md Layer 9, T2).

1. **Phase 50: `swift-signal`**, a port of `async-signal` (smol-rs), with a short design RFC first (RFC-0049). It installs handlers that only write to a self-pipe, and exposes the signals as an `AsyncSequence`. Phase 49's `UnixStream.pair()` is the pipe, so it builds directly on swift-net. The RFC settles which crate version, how handlers are chained with existing ones, and what is async-signal-safe in Swift. Needs a repository from Satish.
2. **Phase 51: graceful shutdown and idle timeouts in `Examples/Serve`.** SIGTERM stops `accept`, lets open requests finish, then exits. Idle keep-alive connections close after a timeout (`withTimeout`). After that, decide on a reusable serve package with real code to look at.

The next 1.0 batch is not scheduled here. The packages held back at gate 41–42 (swift-json and its dependents, the compression and observability stacks, idna, publicsuffix, multipart) each need an S1–S6 check first, which a later gate will do.

## Releases waiting on tags

- swift-net v0.2.0, on the `Release 0.2.0` commit on `main` (ffb1a8b).
- swift-httpdate v0.1.0 is tagged and released.
