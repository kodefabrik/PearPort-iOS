/// The line between two points of a route, for example along a street.
public struct Way: Equatable, Sendable {
    public let path: [Coordinate]
    /// The points on the line where someone turns into another street.
    public let turns: [Int]
    /// The speed limits. The first one begins at the start.
    public let limits: [Limit]
    /// How far each point is from the start, in meters.
    private let distances: [Double]

    /// The path needs at least one point.
    public init(path: [Coordinate], turns: [Int] = [], limits: [Limit] = []) {
        self.path = path
        self.limits = limits.first?.point == 0 ? limits : [Limit(point: 0, speed: Limit.usual)] + limits
        self.turns = turns
        distances = zip(path, path.dropFirst()).reduce(into: [0.0]) { distances, side in
            distances.append(distances.last! + side.0.distance(to: side.1))
        }
    }

    public var length: Double { distances.last! }

    /// The meters from each of these points to the next one, and to the end.
    public func lengths(from points: [Int]) -> [Double] {
        zip(points, points.dropFirst() + [path.count - 1]).map { distances[$1] - distances[$0] }
    }

    /// The same line in the other direction.
    public var reversed: Way {
        let last = path.count - 1
        return Way(
            path: path.reversed(), turns: turns.reversed().map { last - $0 },
            limits: zip(limits, limits.dropFirst().map(\.point) + [last]).reversed().map { limit, end in
                Limit(point: last - end, speed: limit.speed)
            })
    }

    public static func + (a: Way, b: Way) -> Way {
        Way(
            path: a.path + b.path, turns: a.turns + b.turns.map { $0 + a.path.count },
            limits: a.limits + b.limits.map { Limit(point: $0.point + a.path.count, speed: $0.speed) })
    }

    /// Divides the line at some meters from the start.
    public func split(at distance: Double) -> (before: Way, after: Way) {
        let next = distances.firstIndex { $0 >= distance } ?? path.count - 1
        let point = point(at: distance)
        let current = limits.last { $0.point < next } ?? limits[0]
        return (
            Way(path: path[..<next] + [point], turns: turns.filter { $0 < next },
                limits: limits.filter { $0.point < next || $0.point == 0 }),
            // The point itself comes first.
            Way(path: [point] + path[next...], turns: turns.filter { $0 >= next }.map { $0 - next + 1 },
                limits: [Limit(point: 0, speed: current.speed)]
                    + limits.filter { $0.point >= next && $0.point > 0 }.map {
                        Limit(point: $0.point - next + 1, speed: $0.speed)
                    }))
    }

    private func point(at distance: Double) -> Coordinate {
        guard let next = distances.firstIndex(where: { $0 >= distance }) else { return path.last! }
        guard next > 0 else { return path[0] }
        let fraction = (distance - distances[next - 1]) / (distances[next] - distances[next - 1])
        return path[next - 1].point(at: fraction, to: path[next])
    }

    // MARK: Changing the direction on the way

    /// Where someone who is on the line can turn to go somewhere else. They need the `lead`
    /// in meters to react. Returns nil if they are almost at the end.
    ///
    /// A car can't turn on the spot. It keeps going to the next turn, or some way along the
    /// street if that is far.
    public func turningPlace(after distance: Double, lead: Double, keepsForward: Bool) -> Double? {
        let soon = distance + lead
        let turn = turns.map { distances[$0] }.first { $0 >= soon }
        let place = if !keepsForward { soon }
            else if let turn, turn <= distance + 500 { turn }
            else { max(soon, distance + 150) }
        return place < length ? place : nil
    }

    /// Where someone could leave this way to go somewhere else, the nearest first: at its
    /// turns, at a few places between them, and at its end.
    public var exits: [Double] {
        let turns = turns.map { distances[$0] }.filter { $0 > 25 }.prefix(4)
        let others = [250, 600, 1200].filter { $0 < length }
        return (turns + others + [length]).sorted().reduce(into: []) { exits, place in
            if place - (exits.last ?? 0) > 25 { exits.append(place) }
        }
    }

    /// The direction at the end, over the last meters.
    public var lastCourse: Double { point(at: max(length - 25, 0)).course(to: path.last!) }

    /// Begins at the place where someone is, if this way leads past it. Directions can begin
    /// a few meters before that.
    public func starting(near point: Coordinate) -> Way {
        guard let place = split(at: min(length, 60)).before.nearest(to: point, after: 0), place.distance > 0.5,
            place.gap < 15, place.distance < length
        else { return self }
        return split(at: place.distance).after
    }

    /// The place on the line that is nearest to a point, not counting what was passed.
    public func nearest(to point: Coordinate, after passed: Double) -> (distance: Double, gap: Double)? {
        // Flat enough for the few kilometers that matter here.
        let scale = Coordinate(latitude: point.latitude, longitude: 0)
            .distance(to: Coordinate(latitude: point.latitude, longitude: 1))
        let height = Coordinate(latitude: 0, longitude: 0).distance(to: Coordinate(latitude: 1, longitude: 0))
        func flat(_ other: Coordinate) -> (x: Double, y: Double) {
            ((other.longitude - point.longitude) * scale, (other.latitude - point.latitude) * height)
        }
        var best: (distance: Double, gap: Double)?
        for index in path.indices.dropLast() where distances[index + 1] >= passed {
            let side = distances[index + 1] - distances[index]
            guard side > 0 else { continue }
            let (from, to) = (flat(path[index]), flat(path[index + 1]))
            let (x, y) = (to.x - from.x, to.y - from.y)
            let nearest = -(from.x * x + from.y * y) / max(x * x + y * y, .leastNormalMagnitude)
            let fraction = min(max(nearest, (passed - distances[index]) / side, 0), 1)
            let gap = ((from.x + x * fraction) * (from.x + x * fraction)
                + (from.y + y * fraction) * (from.y + y * fraction)).squareRoot()
            if gap < best?.gap ?? .infinity { best = (distances[index] + side * fraction, gap) }
        }
        return best
    }

    // MARK: Loops

    /// Two places before and after a point between two ways. A shorter way between them can
    /// show that the point is beside the road.
    public static func surroundings(of before: Way, _ after: Way, isWide: Bool) -> (start: Double, end: Double) {
        func reach(_ way: Way) -> Double { isWide ? min(way.length * 0.9, 1500) : min(way.length / 2, 250) }
        return (before.length - reach(before), reach(after))
    }

    /// Passes a point that is beside the road, instead of going there and back. Uses the
    /// direct way between its surroundings. Returns nil if the point is on the way, or so
    /// far from it that someone meant to go there.
    public static func passing(
        _ before: Way, _ after: Way, from start: Double, to end: Double, by direct: Way
    ) -> (before: Way, after: Way)? {
        let head = before.split(at: start).before
        let tail = after.split(at: end).after
        guard direct.length < before.length - start + end - 4,
            let place = direct.nearest(to: before.path.last!, after: 0), place.gap < 60,
            !direct.turnsBack(after: head), !tail.turnsBack(after: direct)
        else { return nil }
        let (first, second) = direct.split(at: place.distance)
        return (head + first, second + tail)
    }

    /// Whether a car can take this way after the other one, without turning on the spot at
    /// the start or soon after it.
    public func goesOn(after other: Way) -> Bool {
        // Also over a few meters, because it can be just past the corner where it has to turn.
        [25, 10, 4].allSatisfy { !turnsBack(after: other, within: $0) } && !path.indices.contains { index in
            let place = distances[index]
            guard place > 1, place < min(length - 1, 500) else { return false }
            let before = point(at: max(place - 10, 0)).course(to: path[index])
            return before.turn(to: path[index].course(to: point(at: min(place + 10, length)))) > 150
        }
    }

    /// Whether going on along this way means turning round on the spot first.
    public func turnsBack(after other: Way, within reach: Double = 25) -> Bool {
        guard length > 0, other.length > 0 else { return false }
        // Over a few meters, because streets are drawn with small corners.
        let before = other.point(at: max(other.length - reach, 0)).course(to: other.path.last!)
        let after = path[0].course(to: point(at: min(reach, length)))
        return before.turn(to: after) > 135
    }
}

extension Route {
    /// Joins several ways. The end is connected to the point `loop` of the way with that
    /// index, if there is one.
    public init?(along ways: [Way], loop: (way: Int, point: Int)? = nil, keepsLimits: Bool = false) {
        let all = ways.reduce(nil) { (sum: Way?, way) in sum.map { $0 + way } ?? way }
        guard let all else { return nil }
        let loopPoint = loop.map { loop in ways[..<loop.way].reduce(loop.point) { $0 + $1.path.count } }
        self.init(all.path, loop: loopPoint, limits: keepsLimits ? all.limits : nil)
    }
}
