import Foundation

/// Nobody keeps to a speed exactly. It drifts up and down: by a few km/h in town, and only
/// a little at high speeds, where people cruise.
struct Drift: Equatable, Sendable {
    /// Between the slowest at -1 and the fastest at 1.
    private var value = 0.0
    private var goal = 0.0
    /// The seconds until it drifts somewhere else.
    private var rest = 0.0
    private var chance: Chance

    /// The same seed always drifts the same way.
    init(seed: UInt64) { chance = Chance(state: seed) }

    func speed(around speed: Double) -> Double { speed + value * Self.range(around: speed) }

    mutating func advance(by seconds: Double, at speed: Double) {
        let isCruising = speed > 80 / 3.6
        rest -= seconds
        if rest <= 0 {
            goal = .random(in: -1...1, using: &chance)
            rest = .random(in: 4...12, using: &chance) * (isCruising ? 2.5 : 1)
        }
        value += (goal - value) * (1 - exp(-seconds / (isCruising ? 5 : 2)))
    }

    /// The most it differs, in meters per second: 2.6 km/h at 40, and 1 km/h from 90 on.
    static func range(around speed: Double) -> Double {
        let kilometers = speed * 3.6
        let range = kilometers < 50 ? kilometers * 0.065 : max(3.25 - (kilometers - 50) * 0.05625, 1)
        return range / 3.6
    }
}

/// Random numbers that a copy repeats, so that a step can be tried before it is taken.
private struct Chance: RandomNumberGenerator, Equatable, Sendable {
    var state: UInt64

    /// SplitMix64, which is in the public domain.
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var bits = state
        bits = (bits ^ (bits >> 30)) &* 0xBF58_476D_1CE4_E5B9
        bits = (bits ^ (bits >> 27)) &* 0x94D0_49BB_1331_11EB
        return bits ^ (bits >> 31)
    }
}
