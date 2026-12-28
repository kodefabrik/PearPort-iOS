/// One part of a trip the way it is saved, with everything needed to travel it again.
public struct SavedPart: Equatable, Sendable {
    /// The way between two points that were tapped.
    public struct Leg: Equatable, Sendable {
        public var start: Coordinate
        public var end: Coordinate
        public var way: Way
        /// Its own way back, if one-way streets make it different.
        public var wayBack: Way?
        /// Whether the line stays, whatever the speed is.
        public var isFixed: Bool
        /// Whether the line is from another app, and can contain a loop.
        public var isFromFile: Bool

        public init(
            start: Coordinate, end: Coordinate, way: Way, wayBack: Way? = nil, isFixed: Bool = false,
            isFromFile: Bool = false
        ) {
            (self.start, self.end, self.way, self.wayBack) = (start, end, way, wayBack)
            (self.isFixed, self.isFromFile) = (isFixed, isFromFile)
        }
    }

    public var legs: [Leg]
    public var travel: Travel
    /// In kilometers per hour.
    public var customSpeed: Double?
    public var keepsLimits: Bool
    public var followsRoads: Bool
    /// Nil goes on without end.
    public var rounds: Int?
    /// The seconds it waits at the end.
    public var stay: Double

    public init(
        legs: [Leg], travel: Travel, customSpeed: Double? = nil, keepsLimits: Bool = true,
        followsRoads: Bool = true, rounds: Int? = 1, stay: Double = 0
    ) {
        (self.legs, self.travel, self.customSpeed) = (legs, travel, customSpeed)
        (self.keepsLimits, self.followsRoads) = (keepsLimits, followsRoads)
        (self.rounds, self.stay) = (rounds, stay)
    }
}
