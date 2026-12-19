# RFC-0049: Async signal handling, swift-signal

| Field | Value |
| --- | --- |
| Status | Accepted |
| Author | Claude (for @satishbabariya) |
| Created | 2026-12-19 |
| Resolution | Accepted 2026-12-19 (delegated) |

## Summary

Add `swift-signal`, a port of smol-rs `async-signal` 0.2.15 with the parts of `signal-hook-registry` 1.4.9 it relies on. It turns POSIX signals into an `AsyncSequence` of `Signal` values, delivered through a socket pair from `swift-net`. It is Phase 50, and it is what graceful shutdown in Phase 51 needs.

## Problem

A server must stop cleanly on `SIGTERM`: stop accepting, finish the requests in flight, then exit. The [gate 48–49 retrospective](../docs/gates/2026-12-19-gate-48-49-retrospective.md) made graceful shutdown in `Examples/Serve` the next step, and the ecosystem has no way to observe a signal from async code. `docs/ecosystem.md` Layer 9 lists signal handling as T2 and unshipped.

Signals are hard to get right in Swift for one reason: a signal handler may only call async-signal-safe functions. Swift code can allocate, retain, release, take runtime locks and check exclusivity at almost any point, and none of that is safe in a handler. So the handler itself cannot be Swift.

## Proposal

### Package

**D1: One repository, `bare-swift/swift-signal`, module `AsyncSignal`.** The module is named for the crate, which leaves `Signal` and `Signals` free as type names. It depends on `swift-net` from 0.2.0, for `UnixStream.pair()` and the reactor. An org owner must create the repository and enable GitHub Pages before the first tag.

**D2: The handler is C.** A header-only C target, `CSignal` (like swift-poll's `CPoll`), holds the handler and its table. The handler:

1. saves `errno`;
2. for each registered write descriptor for that signal number, calls `write(fd, &signo, sizeof(int))` and ignores the result;
3. calls the previous handler, if there was one (D3);
4. restores `errno`.

The table is a fixed array of `_Atomic int` slots per signal number (16 slots, -1 when empty). Registration and removal from Swift take a process-wide lock and update slots with atomic stores, so the handler reads them with no lock. No Swift code runs in signal context.

**D3: Chaining follows `signal-hook-registry`.** The first registration for a signal installs the C handler with `sigaction` (`SA_SIGINFO | SA_RESTART`) and saves the previous action. If the previous action was a function, the C handler calls it after writing. If it was `SIG_DFL` or `SIG_IGN`, it is not called, so registering a signal replaces its default behaviour, as upstream documents. Removing the last listener does not restore the previous action, also as upstream: restoring it races with a handler already running on another thread.

**D4: Forbidden signals.** `SIGKILL` and `SIGSTOP` cannot be caught, and `SIGILL`, `SIGFPE` and `SIGSEGV` must not be handled by returning (`signal-hook-registry`'s `FORBIDDEN` list). Registering one throws `SignalError.forbidden(Signal)`. The `Signal` enum still has those cases, because upstream's does.

**D5: The pipe.** Each `Signals` value owns one `UnixStream.pair()`. The read end is registered with the swift-net reactor. The write end is set non-blocking, and the C handler writes to its raw descriptor. A signal is one native-endian `Int32`. When the pipe is full, further signals are dropped, as upstream documents. The kernel already coalesces repeated pending signals, so a dropped write never loses the only notification of a kind that has not been read yet in practice; the README says so plainly anyway.

**D6: API.**

```swift
public enum Signal: Int32, Sendable, Hashable, CaseIterable { case hup, int, quit, ill, trap, abort, bus, fpe, kill, usr1, segv, usr2, pipe, alarm, term, child, cont, stop, tstp, ttin, ttou, urg, xcpu, xfsz, vtalarm, prof, winch, io, sys }

public final class Signals: AsyncSequence, Sendable {
    public init(_ signals: some Sequence<Signal>, reactor: Reactor = .shared) throws(SignalError)
    public func add(_ signals: some Sequence<Signal>) throws(SignalError)
    public func remove(_ signals: some Sequence<Signal>)
    public func next() async throws(SignalError) -> Signal     // also the AsyncIterator
    public func close()                                         // also on deinit
}

public enum SignalError: Error, Sendable { case forbidden(Signal), system(errno: Int32, operation: String), net(NetError), closed, cancelled }
```

Raw values come from the platform's `SIG*` constants, not Linux numbers, so the enum is correct on Darwin. Adding a signal twice does nothing, and removing one that was not added does nothing, as upstream. Cancellation and `close()` follow swift-net's RFC-0047 D4 rules, since `next()` is a swift-net read.

### Acceptance criteria

- S1. The crate's tests are ported: `tests/sigint.rs` and `tests/unix_signals.rs` (`endurance` with 100,000 alternating `SIGUSR1`/`SIGUSR2`, and `distanced` with a second thread raising `SIGALRM` 1,000 times at random intervals). The Windows code is out of scope and listed in EXCEPTIONS.md.
- S2. Added tests: forbidden signals throw; two `Signals` values listening for the same signal both receive it; `remove` stops delivery; a previously installed C handler still runs (D3); `close()` wakes a waiting `next()`; a cancelled `next()` leaves the sequence usable.
- S3. No Foundation. DocC builds with `--warnings-as-errors`. TSan and ASan are clean. The usual package-ci jobs are green, macOS included (RFC-0047's I/O-tier rule applies).

### Phase plan

| Phase | Work | Needs from Satish |
| --- | --- | --- |
| 50 | `swift-signal` 0.1.0 | create `bare-swift/swift-signal`, enable Pages; push tag |
| 51 | `Examples/Serve`: graceful shutdown on `SIGTERM`/`SIGINT`, idle keep-alive timeout | none |
| Gate 50–51 | retrospective; decide on a reusable serve package | none |

## Alternatives considered

1. **A Swift `@convention(c)` handler.** It compiles, but nothing stops the compiler or a later edit from adding a retain, an allocation or an exclusivity check inside it. C makes the rule structural.
2. **`signalfd` on Linux and `EVFILT_SIGNAL` on Darwin.** Both avoid handlers. But `signalfd` needs the signal blocked in every thread, which the Swift concurrency thread pool does not let a library guarantee, and the two backends behave differently. Upstream uses the self-pipe for the same reason.
3. **A dedicated `sigwait` thread.** Same problem: every other thread must block the signal.
4. **Port `signal-hook` in full.** Its iterator, flag and low-level modules are more than graceful shutdown needs. `async-signal` is the smol-rs crate that matches swift-net's `async-io` lineage.

## Drawbacks

- A C target in another package. It is header-only and small, as in swift-poll.
- Registering a signal permanently replaces its default action for the process (D3). This matches upstream and is documented.
- `swift-signal` cannot reach 1.0 before `swift-net` does (stability criterion S2).

## Unresolved questions

1. Whether `Signals` should offer `emulateDefaultHandler(_:)` like `signal_hook::low_level`. Default: no; a program that wants to die on a second `SIGINT` calls `exit`.
2. Whether 16 listener slots per signal is enough. Registering a 17th throws `SignalError.system(errno: ENOSPC, …)`. Revisit if anyone hits it.

## Migration impact

None. The package is new. `packages/index.json` gains one entry in the `io` tier, and `docs/ecosystem.md` Layer 9 links it, when 0.1.0 is tagged.

## Resolution

- **Accepted**
- Date: 2026-12-19
- Notes: Satish delegated project direction ("complete autonomy … completing project"). The gate 48–49 retrospective required this RFC before any Phase 50 code. Any decision here can be revisited at the gate 50–51 retrospective.
