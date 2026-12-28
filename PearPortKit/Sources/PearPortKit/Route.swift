/// A line to move along.
public struct Route: Equatable, Sendable {
    public struct Position: Equatable, Sendable {
        public let coordinate: Coordinate
        /// The direction of travel in degrees: 0 is north, 90 is east.
        public let course: Double
    }

    /// Without points that repeat the one before.
    public let points: [Coordinate]
    /// Where a loop begins, in meters from the start. The part before it is the way to the
    /// loop. Nil if the end doesn't meet the route anywhere.
    public let loopStart: Double?
    /// How far each point is from the start, in meters.
    let distances: [Double]
    /// The speeds of a car that keeps to the limits. Nil for a constant speed.
    private(set) var pace: Pace?

    public var length: Double { distances.last! }
    public var isLoop: Bool { loopStart != nil }

    /// Returns nil if there is nothing to move along.
    ///
    /// The end is connected to the point with the index `loop`. Without one, it is
    /// connected to the start if it is close to it. With `limits`, it is for a car.
    public init?(_ line: [Coordinate], loop: Int? = nil, limits: [Limit]? = nil) {
        var points: [Coordinate] = []
        // Where each point of the line ended up.
        let indices = line.map { point in
            if point != points.last { points.append(point) }
            return points.count - 1
        }
        guard points.count > 1 else { return nil }

        let loopPoint = loop.map { indices[$0] } ?? (Self.endMeetsStart(points) ? 0 : nil)
        if let loopPoint, points.last != points[loopPoint] { points.append(points[loopPoint]) }
        let distances = zip(points, points.dropFirst()).reduce(into: [0.0]) { distances, side in
            distances.append(distances.last! + side.0.distance(to: side.1))
        }
        guard let length = distances.last, length > 0 else { return nil }

        self.points = points
        self.distances = distances
        // Without a length, there is nothing to go round.
        loopStart = loopPoint.map { distances[$0] }.flatMap { $0 < length ? $0 : nil }
        if let limits {
            pace = Pace(self, limits: limits.map { (distances[indices[$0.point]], $0.speed) })
        }
    }

    /// The same 30 meters as in PearPort for the desktop. It takes three sides to go round.
    private static func endMeetsStart(_ points: [Coordinate]) -> Bool {
        points.count > 3 && points.last!.distance(to: points[0]) < 30
    }

    /// Finds the point where a loop begins in a line from a file.
    public static func loop(in line: [Coordinate]) -> Int? {
        guard let last = line.last else { return nil }
        if let index = line.dropLast(3).firstIndex(of: last) { return index }
        return endMeetsStart(line) ? 0 : nil
    }

    /// The same line in the other direction.
    public var reversed: Route { Route(points.reversed()) ?? self }

    /// Whether someone who has followed the other route this far is on this one, too.
    func begins(like other: Route, for distance: Double) -> Bool {
        let passed = other.distances.count { $0 <= distance }
        return points.prefix(passed) == other.points.prefix(passed)
            && position(at: distance).coordinate
                .distance(to: other.position(at: distance).coordinate) < 0.5
    }

    /// Where someone is after some meters.
    public func position(at distance: Double) -> Position {
        // The last point that was passed, found by halving.
        var (low, high) = (0, points.count - 2)
        while low < high {
            let middle = (low + high + 1) / 2
            if distances[middle] <= distance { low = middle } else { high = middle - 1 }
        }
        let (from, to) = (points[low], points[low + 1])
        let side = distances[low + 1] - distances[low]
        let fraction = side > 0 ? min(max((distance - distances[low]) / side, 0), 1) : 0
        return Position(coordinate: from.point(at: fraction, to: to), course: from.course(to: to))
    }
}
