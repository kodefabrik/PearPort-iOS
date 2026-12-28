/// How fast a car goes along a route: at the speed limit, but slower in a curve, and it
/// brakes before that.
struct Pace: Equatable, Sendable {
    /// In meters per second, for every second.
    static let acceleration = 1.8
    static let braking = 2.2
    /// How hard someone is pushed to the side in a curve. This is still comfortable.
    private static let cornering = 3.0
    private static let turningRound = 1.0

    private let spacing: Double
    /// The speed after every few meters.
    private let speeds: [Double]
    /// The seconds from there to the end.
    private let times: [Double]

    /// `limits` begin at some meters from the start, in their order.
    init(_ route: Route, limits: [(distance: Double, speed: Double)]) {
        // Every 5 meters is enough. A very long route gets by with fewer.
        let count = min(max(Int(route.length / 5), 1), 20_000)
        let spacing = route.length / Double(count)
        var zone = 0
        var speeds = (0...count).map { index in
            while zone + 1 < limits.count, limits[zone + 1].distance <= Double(index) * spacing { zone += 1 }
            return limits.isEmpty ? Limit.usual : limits[zone].speed
        }

        for (point, distance) in zip(route.points, route.distances).dropFirst() {
            // A corner of a street, and a long curve.
            for (reach, angle) in [(15.0, 20.0), (50, 10)] {
                guard let turn = route.turn(at: point, distance, within: reach), turn > angle else { continue }
                let slow = Self.speed(turning: turn, within: reach)
                let first = Int(((distance - reach / 2) / spacing).rounded(.up))
                let last = Int(((distance + reach / 2) / spacing).rounded(.down))
                let nearest = Int((distance / spacing).rounded())
                for index in min(first, nearest)...max(last, nearest) where speeds.indices.contains(index) {
                    speeds[index] = min(speeds[index], slow)
                }
            }
        }

        // Turning round on the spot takes a few seconds, at walking pace.
        for (point, distance) in zip(route.points, route.distances).dropFirst() {
            guard let turn = route.turn(at: point, distance, within: 5), turn > 150 else { continue }
            let place = distance / spacing
            for index in Int(place)...Int(place.rounded(.up)) where speeds.indices.contains(index) {
                speeds[index] = min(speeds[index], Self.turningRound)
            }
        }

        // The end of a loop leads to its start.
        if let loopStart = route.loopStart {
            speeds[count] = min(speeds[count], speeds[Int((loopStart / spacing).rounded())])
        }
        for index in speeds.indices.dropLast().reversed() {
            let next = speeds[index + 1]
            speeds[index] = min(speeds[index], (next * next + 2 * Self.braking * spacing).squareRoot())
        }

        // Speeding up takes time, too.
        var real = speeds
        for index in real.indices.dropFirst() {
            let last = real[index - 1]
            real[index] = min(real[index], (last * last + 2 * Self.acceleration * spacing).squareRoot())
        }
        var times = Array(repeating: 0.0, count: count + 1)
        for index in times.indices.dropLast().reversed() {
            times[index] = times[index + 1] + 2 * spacing / (real[index] + real[index + 1])
        }
        self.spacing = spacing
        self.speeds = speeds
        self.times = times
    }

    /// The speed for a turn by some degrees that takes this many meters.
    static func speed(turning degrees: Double, within reach: Double) -> Double {
        max((cornering * reach / (degrees * .pi / 180)).squareRoot(), 2.5)
    }

    func speed(at distance: Double) -> Double { value(of: speeds, at: distance) }

    func seconds(from distance: Double) -> Double { value(of: times, at: distance) }

    private func value(of values: [Double], at distance: Double) -> Double {
        let place = min(max(distance / spacing, 0), Double(values.count - 1))
        let index = min(Int(place), values.count - 2)
        return values[index] + (values[index + 1] - values[index]) * (place - Double(index))
    }
}

/// The speed limit from one point of a way on.
public struct Limit: Equatable, Sendable {
    public let point: Int
    /// In meters per second.
    public let speed: Double

    /// Where nothing is known: 50 km/h, as in most towns.
    public static let usual = 50 / 3.6

    public init(point: Int, speed: Double) {
        self.point = point
        self.speed = speed
    }

    /// Estimates the limits between the turns of a way, in meters per second. Apple only
    /// tells how long all of it takes, and nobody turns off a fast road every 200 meters.
    public static func estimates(for stretches: [Double], seconds: Double, hasHighways: Bool) -> [Double] {
        let guesses: [Double] = stretches.map { (meters: Double) -> Double in
            switch meters {
            case ..<400: 40.0
            case ..<1500: 50
            case ..<4000: 70
            default: hasHighways ? 120 : 90
            }
        }
        // The travel time contains slowing down and waiting, which isn't about the limit.
        let moving = max(seconds - 8 * Double(stretches.count), seconds * 0.6)
        let guessed = zip(stretches, guesses).reduce(0.0) { sum, stretch in sum + stretch.0 / (stretch.1 / 3.6) }
        let factor = moving > 0 && guessed > 0 ? min(max(guessed / moving, 0.6), 1.25) : 1
        return guesses.map { guess in
            let limit = (guess * factor / 10).rounded() * 10
            return min(max(limit, 30), hasHighways ? 130 : 100) / 3.6
        }
    }
}

extension Route {
    /// The degrees by which someone turns from some meters before a point to some after.
    fileprivate func turn(at point: Coordinate, _ distance: Double, within reach: Double) -> Double? {
        let before = position(at: max(distance - reach, 0)).coordinate
        var next = distance + reach
        if next > length {
            // After the end of a loop comes its start. Any other route just ends.
            guard let loopStart else { return nil }
            next = loopStart + min(next - length, length - loopStart)
        }
        let after = position(at: next).coordinate
        guard before.distance(to: point) > 1, point.distance(to: after) > 1 else { return nil }
        return before.course(to: point).turn(to: point.course(to: after))
    }
}

extension Double {
    /// The angle between two directions, up to 180 degrees.
    func turn(to other: Double) -> Double {
        let angle = abs(self - other)
        return min(angle, 360 - angle)
    }
}
