import MapKit
import PearPortKit

/// One part of the trip, with its own speed and number of rounds. The next one begins where
/// it ends.
struct RoutePart: Identifiable, Equatable {
    /// The part between two points that were tapped.
    struct Leg: Equatable {
        let start: Coordinate
        /// The point that was tapped. The end can be moved to a place before it.
        let destination: Coordinate
        fileprivate(set) var end: Coordinate
        fileprivate(set) var way: Way
        /// Its own way back, if one-way streets can make it different.
        var wayBack: Way?
        /// What comes after the end, if it was moved.
        fileprivate(set) var ahead: Way?
        /// From a file, so that it stays the way it is.
        var isFixed = false
        var isSearching = false
        var hasNoRoad = false
        /// The roads it was searched for, and the search that may change it.
        var roads: [MKDirectionsTransportType]?
        var search: UUID?

        init(from start: Coordinate, to end: Coordinate, way: Way? = nil) {
            self.start = start
            self.destination = end
            self.end = end
            self.way = way ?? Way(path: [start, end])
            isFixed = way != nil
        }

        /// All of it, wherever it ends now.
        var whole: Way { ahead.map { way + $0 } ?? way }

        mutating func replace(with way: Way) {
            (self.way, ahead, wayBack, end) = (way, nil, nil, destination)
        }

        mutating func moveEnd(to distance: Double) {
            let whole = whole
            replace(with: whole)
            guard distance < whole.length - 5 else { return }
            let (before, after) = whole.split(at: distance)
            (way, ahead, end) = (before, after, before.path.last!)
        }
    }

    let id = UUID()
    var start: Coordinate?
    var legs: [Leg] = []
    var travel: Travel
    /// In kilometers per hour. Replaces the usual speed for the way of travelling.
    var customSpeed: Double?
    /// Whether a car keeps to the speed limits, and slows down in curves.
    var keepsLimits: Bool
    var followsRoads: Bool
    /// Nil goes on without end.
    var rounds: Int? = 1
    /// The seconds it waits at the end.
    var stay = 0.0
    /// Whether it leaves the road at the end and goes to the point itself, for example in
    /// a parking lot.
    var endsAtPoint = false
    /// The same for the start, because the part before ended there.
    var startsAtPoint = false

    /// The line up to the first piece that is still being searched.
    private(set) var route: Route?
    private(set) var wayBack: Route?
    /// Where the loop begins.
    private(set) var loopLeg: Int?

    var stops: [Coordinate] { [start].compactMap(\.self) + legs.map(\.end) }
    var isSearching: Bool { legs.contains(where: \.isSearching) }
    /// Whether the last point closes a loop.
    var isClosed: Bool {
        loopLeg != nil || legs.last.map { stops.dropLast().contains($0.end) } ?? false
    }
    var drivesAtLimit: Bool { travel == .drive && customSpeed == nil && keepsLimits }
    /// In meters per second.
    var speed: Double { (customSpeed ?? travel.kilometersPerHour) / 3.6 }
    var roads: [MKDirectionsTransportType] { followsRoads ? travel.roads : [] }
    /// Cars and bicycles can't go back the same way everywhere, or turn on the spot.
    var hasOneWayStreets: Bool { followsRoads && (travel == .ride || travel == .drive) }

    var tripPart: Trip.Part? {
        route.map { Trip.Part(id: id, route: $0, wayBack: wayBack, speed: speed, rounds: rounds, stay: stay) }
    }

    /// Makes one line out of the pieces, after any change to them or to the speed limits.
    mutating func join() {
        let ready = legs.prefix { !$0.isSearching }
        var loop: (way: Int, point: Int)?
        if ready.count == legs.count, let last = legs.last {
            if last.isFixed {
                loop = Route.loop(in: last.way.path).map { (legs.count - 1, $0) }
            } else {
                loop = stops.dropLast().firstIndex(of: last.end).map { ($0, 0) }
            }
        }
        var ways = ready.map(\.way)
        var waysBack = ready.reversed().map { $0.wayBack ?? $0.way.reversed }
        let legLoop = loop?.way
        if startsAtPoint, let start, !ways.isEmpty {
            ways.insert(Way(path: [start]), at: 0)
            waysBack.append(Way(path: [start]))
            loop?.way += 1
        }
        if endsAtPoint, loop == nil, ready.count == legs.count, let end = legs.last?.end {
            ways.append(Way(path: [end]))
            waysBack.insert(Way(path: [end]), at: 0)
        }
        route = Route(along: ways, loop: loop, keepsLimits: drivesAtLimit)
        wayBack = Route(along: waysBack, keepsLimits: drivesAtLimit)
        loopLeg = route?.isLoop == true ? legLoop ?? 0 : nil
    }

    /// The piece at some meters from the start, and how far it was followed.
    func leg(at distance: Double) -> (index: Int, passed: Double)? {
        var start = 0.0
        if startsAtPoint, let point = self.start, let first = legs.first {
            start = point.distance(to: first.way.path[0])
        }
        for (index, leg) in legs.enumerated() {
            if index > 0 { start += legs[index - 1].way.path.last!.distance(to: leg.way.path[0]) }
            if distance < start + leg.way.length || index == legs.count - 1 {
                return (index, max(distance - start, 0))
            }
            start += leg.way.length
        }
        return nil
    }
}

/// What the map shows of the trip.
struct RouteDrawing: Equatable {
    struct Line: Equatable {
        let path: [Coordinate]
        var isLoop = false
        /// Still being searched, or after the end.
        var isPending = false
        /// Belongs to a part that isn't selected.
        var isFaded = false
    }

    var lines: [Line] = []
    var dots: [Coordinate] = []
}

extension Travel {
    /// Cycling directions don't exist everywhere, so paths are the second choice.
    fileprivate var roads: [MKDirectionsTransportType] {
        switch self {
        case .walk, .run: [.walking]
        case .ride: [.cycling, .walking]
        case .drive: [.automobile]
        }
    }
}
