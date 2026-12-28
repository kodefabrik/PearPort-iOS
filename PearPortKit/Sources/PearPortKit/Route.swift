/// A line to move along.
public struct Route: Equatable, Sendable {
    public struct Position: Equatable, Sendable {
        public let coordinate: Coordinate
        /// The direction of travel in degrees: 0 is north, 90 is east.
        public let course: Double
    }

    /// Without points that repeat the one before.
    public let points: [Coordinate]
    /// Whether the end meets the start, so that it can be repeated without turning back.
    public let isLoop: Bool
    /// How far each point is from the start, in meters.
    private let distances: [Double]

    public var length: Double { distances.last! }

    /// Returns nil if there is nothing to move along.
    public init?(_ line: [Coordinate]) {
        var points: [Coordinate] = []
        for point in line where point != points.last { points.append(point) }
        guard points.count > 1 else { return nil }

        let gap = points.last!.distance(to: points[0])
        // The same 30 meters as in PearPort for the desktop. Three sides make a loop.
        isLoop = points.count > 3 && gap < 30
        if isLoop, gap > 0 { points.append(points[0]) }

        self.points = points
        distances = zip(points, points.dropFirst()).reduce(into: [0]) { distances, side in
            distances.append(distances.last! + side.0.distance(to: side.1))
        }
        guard length > 0 else { return nil }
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
