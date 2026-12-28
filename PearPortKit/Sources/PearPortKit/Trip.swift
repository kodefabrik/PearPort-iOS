import Foundation

/// Several routes that are travelled one after the other.
public struct Trip: Equatable, Sendable {
    public struct Part: Equatable, Sendable, Identifiable {
        public let id: UUID
        public internal(set) var route: Route
        /// The way back to the start. With a car, that isn't always the same line, because
        /// of one-way streets.
        public var wayBack: Route
        /// In meters per second.
        public var speed: Double
        /// How often it goes round a loop, or to the end of any other route. Without a
        /// number, it goes on without end.
        public var rounds: Int?
        /// The seconds it waits at the end, for example in a parking lot.
        public var stay: Double

        public init(
            id: UUID = UUID(), route: Route, wayBack: Route? = nil, speed: Double, rounds: Int? = 1,
            stay: Double = 0
        ) {
            self.id = id
            self.route = route
            self.wayBack = wayBack ?? route.reversed
            self.speed = speed
            self.rounds = rounds
            self.stay = stay
        }

        /// How often it moves along a line. The way back counts, too.
        var passes: Int? { rounds.map { route.isLoop ? $0 : 2 * $0 - 1 } }
    }

    public var parts: [Part]
    /// Waits at some of the crossings, as if the light was red.
    public var stopsAtLights: Bool
    /// More is being searched, which is worth waiting for at the end.
    public var isGrowing: Bool

    public init(parts: [Part], stopsAtLights: Bool = false, isGrowing: Bool = false) {
        self.parts = parts
        self.stopsAtLights = stopsAtLights
        self.isGrowing = isGrowing
    }

    /// Nil if the trip has no end.
    public var extent: Extent? { extent(of: parts) }

    func extent(of parts: some Sequence<Part>) -> Extent? {
        var sum = Extent()
        for part in parts {
            guard let passes = part.passes else { return nil }
            sum += extent(of: part.route, speed: part.speed)
            sum += extent(of: part, passes: passes - 1, startsBack: true) + Extent(seconds: part.stay)
        }
        return sum
    }

    /// What more passes add after the first one.
    func extent(of part: Part, passes: Int, startsBack: Bool) -> Extent {
        guard passes > 0 else { return Extent() }
        if let loopStart = part.route.loopStart {
            return extent(of: part.route, from: loopStart, speed: part.speed) * passes
        }
        let (more, fewer) = ((passes + 1) / 2, passes / 2)
        return extent(of: part.wayBack, speed: part.speed) * (startsBack ? more : fewer)
            + extent(of: part.route, speed: part.speed) * (startsBack ? fewer : more)
    }

    func extent(of route: Route, from distance: Double = 0, speed: Double) -> Extent {
        let meters = route.length - distance
        let lights = stopsAtLights ? route.crossings.count { $0 > distance } : 0
        return Extent(meters: meters, seconds: meters / speed + Double(lights) * RedLight.average)
    }
}

/// How far it is, and how long that takes.
public struct Extent: Equatable, Sendable {
    public var meters = 0.0
    public var seconds = 0.0

    public init(meters: Double = 0, seconds: Double = 0) {
        self.meters = meters
        self.seconds = seconds
    }

    static func + (a: Extent, b: Extent) -> Extent {
        Extent(meters: a.meters + b.meters, seconds: a.seconds + b.seconds)
    }

    static func += (a: inout Extent, b: Extent) { a = a + b }

    static func * (a: Extent, times: Int) -> Extent {
        Extent(meters: a.meters * Double(times), seconds: a.seconds * Double(times))
    }
}

/// A traffic light that makes someone wait.
struct RedLight: Equatable, Sendable {
    let distance: Double
    let seconds: Double

    static let chance = 0.4
    static let duration = 5.0...40
    /// What one crossing adds to a trip on average.
    static let average = chance * (duration.lowerBound + duration.upperBound) / 2

    /// Decides which lights are red this time.
    static func some(of crossings: [Double], using dice: inout Dice) -> [RedLight] {
        crossings.compactMap { distance in
            guard Double.random(in: 0..<1, using: &dice) < chance else { return nil }
            return RedLight(distance: distance, seconds: .random(in: duration, using: &dice))
        }
    }
}

/// Random numbers that are the same for the same seed (SplitMix64), so that they can be tested.
struct Dice: RandomNumberGenerator, Equatable, Sendable {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var number = state
        number = (number ^ (number >> 30)) &* 0xBF58_476D_1CE4_E5B9
        number = (number ^ (number >> 27)) &* 0x94D0_49BB_1331_11EB
        return number ^ (number >> 31)
    }
}
