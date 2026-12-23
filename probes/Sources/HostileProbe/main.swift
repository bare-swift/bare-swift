// SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
// Copyright (c) 2026 The bare-swift Project Authors.

// HostileProbe (RFC-0059): feeds hostile input to one target per run.
//
//   HostileProbe --list            target names
//   HostileProbe <target>          run every probe; exit 0 if nothing crashed
//   HostileProbe <target> --trace  also write each input to ./last-input.bin
//                                  first, so a crash leaves the culprit behind
//
// A crash ends the process, which the driver (scripts/hostile-probe.py)
// reports. A single input that takes longer than `slowLimit` is reported as
// slow and makes the run fail: quadratic behaviour is a denial of service too.

#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

let slowLimit: Duration = .seconds(2)
let clock = ContinuousClock()

/// SplitMix64: a fixed seed, so every run feeds the same inputs.
struct Random {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func below(_ n: Int) -> Int { n <= 1 ? 0 : Int(next() % UInt64(n)) }
}

let interesting: [UInt8] = [0x00, 0x01, 0x7F, 0x80, 0xFF, 0x22, 0x5C, 0x5B, 0x7B, 0x2D, 0x25, 0x0A, 0x0D, 0x3A, 0x3B, 0x2C, 0x3D]

func mutate(_ seed: [UInt8], _ r: inout Random) -> [UInt8] {
    var b = seed
    for _ in 0...r.below(4) {
        switch r.below(7) {
        case 0 where !b.isEmpty: b[r.below(b.count)] ^= UInt8(1 << r.below(8))
        case 1 where !b.isEmpty: b[r.below(b.count)] = interesting[r.below(interesting.count)]
        case 2: b.insert(UInt8(truncatingIfNeeded: r.next()), at: r.below(b.count + 1))
        case 3 where !b.isEmpty: b.remove(at: r.below(b.count))
        case 4 where !b.isEmpty: b = Array(b[..<r.below(b.count)])
        case 5 where !b.isEmpty:
            let start = r.below(b.count)
            let end = start + r.below(b.count - start + 1)
            b.insert(contentsOf: b[start..<end], at: r.below(b.count + 1))
        default: b.insert(interesting[r.below(interesting.count)], at: r.below(b.count + 1))
        }
    }
    return b
}

let args = CommandLine.arguments.dropFirst()
if args.first == "--list" {
    for t in targets { print(t.name) }
    exit(0)
}
guard let name = args.first, let target = targets.first(where: { $0.name == name }) else {
    print("usage: HostileProbe --list | <target> [--trace]")
    exit(2)
}
let trace = args.contains("--trace")
var slow: [String] = []
var count = 0

func feed(_ label: String, _ input: [UInt8]) {
    if trace {
        if let f = fopen("last-input.bin", "wb") {
            _ = input.withUnsafeBufferPointer { fwrite($0.baseAddress, 1, $0.count, f) }
            fclose(f)
        }
    }
    let start = clock.now
    target.run(input)
    let took = clock.now - start
    count += 1
    if took > slowLimit { slow.append("\(label) (\(input.count) bytes): \(took)") }
}

// 1. Small inputs: empty, every single byte, every seed.
feed("empty", [])
for b in 0...255 { feed("byte \(b)", [UInt8(b)]) }
for (i, seed) in target.seeds.enumerated() { feed("seed \(i)", seed) }

// 2. Mutations of the seeds, and random bytes.
var r = Random(state: 0x5EED)
for (i, seed) in target.seeds.enumerated() {
    for m in 0..<3000 { feed("seed \(i) mutation \(m)", mutate(seed, &r)) }
}
for m in 0..<2000 {
    feed("random \(m)", (0..<r.below(512)).map { _ in UInt8(truncatingIfNeeded: r.next()) })
}

// 3. Size: 1 MiB of each seed repeated, and of single structural bytes.
let mib = 1 << 20
for (i, seed) in target.seeds.enumerated() where !seed.isEmpty {
    feed("seed \(i) x 1 MiB", Array(repeatElement(seed, count: mib / seed.count + 1).joined().prefix(mib)))
}
for b in s("a0-=\"\\[{%&,;:\n ") + [0x00, 0xFF] {
    feed("byte \(b) x 1 MiB", [UInt8](repeating: b, count: mib))
}

// 4. Depth: 200,000 levels of the format's recursion, closed and unclosed.
if let nest = target.nest {
    let depth = 200_000
    var deep: [UInt8] = []
    deep.reserveCapacity(depth * (nest.open.count + nest.close.count))
    for _ in 0..<depth { deep += nest.open }
    feed("nest \(depth) unclosed", deep)
    for _ in 0..<depth { deep += nest.close }
    feed("nest \(depth) closed", deep)
}

if slow.isEmpty {
    print("\(name): ok, \(count) inputs")
    exit(0)
}
print("\(name): \(slow.count) slow inputs (over \(slowLimit)):")
for line in slow.prefix(20) { print("  \(line)") }
exit(1)
