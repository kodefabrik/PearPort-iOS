import MapKit
import PearPortKit

/// One part of the trip, with its own speed and number of rounds. The next one begins where
/// it ends.
struct RoutePart: Identifiable, Equatable {
    /// The part between two points that were tapped.
    struct Leg: Equatable {
        fileprivate(set) var start: Coordinate
        /// The point that was tapped. The end can be moved to a place before it.
        fileprivate(set) var destination: Coordinate
        fileprivate(set) var end: Coordinate
        fileprivate(set) var way: Way
        /// Its own way back, if one-way streets can make it different.
        var wayBack: Way?
        /// What comes after the end, if it was moved.
        fileprivate(set) var ahead: Way?
        /// Stays the way it is, because it is from a file or was already begun.
        private(set) var isFixed = false
        private(set) var isFromFile = false
        var isSearching = false
        var hasNoRoad = false
        /// The roads it was searched for, and the search that may change it.
        var roads: [MKDirectionsTransportType]?
        var search: UUID?

        init(from start: Coordinate, to end: Coordinate) {
            self.start = start
            self.destination = end
            self.end = end
            self.way = Way(path: [start, end])
        }

        init(_ way: Way, isFromFile: Bool = false) {
            self.init(from: way.path[0], to: way.path.last!)
            self.way = way
            self.isFromFile = isFromFile
            isFixed = true
        }

        /// Leads somewhere else, for which another road has to be found.
        mutating func reroute(from start: Coordinate? = nil, to end: Coordinate? = nil) {
            self.start = start ?? self.start
            self.destination = end ?? destination
            replace(with: Way(path: [self.start, destination]))
            roads = nil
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
    /// Where the part before ends exactly, so that nobody jumps to the start of this one.
    var entry: Coordinate?

    /// The line up to the first piece that is still being searched.
    private(set) var route: Route?
    private(set) var wayBack: Route?
    /// The same with its turns.
    private var way: Way?
    private var returnWay: Way?
    /// The searches of the loop that was smoothed, or is being smoothed.
    private(set) var smoothed: [UUID?] = []
    private(set) var isSmoothing = false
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
            if last.isFromFile {
                loop = Route.loop(in: last.way.path).map { (legs.count - 1, $0) }
            } else {
                loop = stops.dropLast().firstIndex(of: last.end).map { ($0, 0) }
            }
        }
        var ways = ready.map(\.way)
        var waysBack = ready.reversed().map { $0.wayBack ?? $0.way.reversed }
        let legLoop = loop?.way
        if let entry, !ways.isEmpty {
            ways.insert(Way(path: [entry]), at: 0)
            waysBack.append(Way(path: [entry]))
            loop?.way += 1
        }
        if endsAtPoint, loop == nil, ready.count == legs.count, let end = legs.last?.end {
            ways.append(Way(path: [end]))
            waysBack.insert(Way(path: [end]), at: 0)
        }
        way = ways.isEmpty ? nil : ways.dropFirst().reduce(ways[0], +)
        returnWay = waysBack.isEmpty ? nil : waysBack.dropFirst().reduce(waysBack[0], +)
        route = Route(along: ways, loop: loop, keepsLimits: drivesAtLimit)
        wayBack = Route(along: waysBack, keepsLimits: drivesAtLimit)
        loopLeg = route?.isLoop == true ? legLoop ?? 0 : nil
    }

    /// The piece at some meters from the start, and how far it was followed.
    func leg(at distance: Double) -> (index: Int, passed: Double)? {
        var start = 0.0
        if let entry, let first = legs.first { start = entry.distance(to: first.way.path[0]) }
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

// MARK: Saving

extension RoutePart {
    init(_ saved: SavedPart) {
        self.init(
            start: saved.legs.first?.start, travel: saved.travel, customSpeed: saved.customSpeed,
            keepsLimits: saved.keepsLimits, followsRoads: saved.followsRoads, rounds: saved.rounds,
            stay: saved.stay, endsAtPoint: saved.stay > 0)
        let roads = roads
        legs = saved.legs.map { Leg($0, roads: roads) }
    }

    var saved: SavedPart {
        SavedPart(
            legs: legs.map(\.saved), travel: travel, customSpeed: customSpeed, keepsLimits: keepsLimits,
            followsRoads: followsRoads, rounds: rounds, stay: stay)
    }
}

extension RoutePart.Leg {
    /// Has its roads already, so that nothing is searched again.
    fileprivate init(_ saved: SavedPart.Leg, roads: [MKDirectionsTransportType]) {
        self.init(from: saved.start, to: saved.end)
        (way, wayBack, self.roads) = (saved.way, saved.wayBack, roads)
        (isFixed, isFromFile) = (saved.isFixed, saved.isFromFile)
    }

    fileprivate var saved: SavedPart.Leg {
        SavedPart.Leg(
            start: start, end: end, way: way, wayBack: wayBack, isFixed: isFixed, isFromFile: isFromFile)
    }
}

// MARK: Changing it

extension RoutePart {
    /// An empty part with the same settings.
    init(like other: RoutePart, from start: Coordinate? = nil) {
        self.init(
            start: start, travel: other.travel, customSpeed: other.customSpeed,
            keepsLimits: other.keepsLimits, followsRoads: other.followsRoads)
    }

    /// Everything that comes after some meters on the line. A loop goes on for one round.
    func ahead(of distance: Double, isGoingBack: Bool) -> Way? {
        guard let line = isGoingBack ? returnWay : way, distance < line.length else { return nil }
        let rest = line.split(at: distance).after
        guard !isGoingBack else { return rest }
        if let loopStart = route?.loopStart { return rest + line.split(at: loopStart).after }
        // The road goes on after an end that was moved.
        guard !endsAtPoint, let more = legs.last?.ahead else { return rest }
        return rest + more
    }

    /// Lets the part begin somewhere else.
    mutating func start(at point: Coordinate) {
        if let first = legs.first, let start {
            if first.isFixed || isClosed && legs.last!.end == start {
                // The line or the loop stays where it is, and there is a way to it.
                legs.insert(Leg(from: point, to: start), at: 0)
            } else {
                legs[0].reroute(from: point)
            }
        }
        start = point
    }

    /// Moves the point before a leg to where the road passes it.
    mutating func movePoint(before leg: Int, to place: Coordinate, _ before: Way, _ after: Way) {
        legs[leg - 1].destination = place
        legs[leg - 1].replace(with: before)
        legs[leg].start = place
        legs[leg].replace(with: after)
    }

    /// Returns the ways of a loop if they weren't smoothed yet.
    mutating func beginSmoothing() -> (first: Int, ways: [Way], searches: [UUID?])? {
        guard followsRoads, !isSearching, let loopLeg, legs.count - loopLeg > 1,
            !legs[loopLeg...].contains(where: \.isFixed)
        else { return nil }
        let searches = legs[loopLeg...].map(\.search)
        guard smoothed != searches else { return nil }
        smoothed = searches
        isSmoothing = true
        return (loopLeg, legs[loopLeg...].map(\.way), searches)
    }

    /// Takes over the smooth loop, unless there is another one by now. `places` are the
    /// points that moved. Returns the new start of the loop if it did.
    mutating func endSmoothing(
        _ searches: [UUID?], ways: [Way], places: [Int: Coordinate], isAllowed: Bool
    ) -> Coordinate? {
        guard smoothed == searches else { return nil }
        isSmoothing = false
        guard isAllowed, let first = loopLeg, legs[first...].map(\.search) == searches else { return nil }
        for (index, way) in ways.enumerated() {
            let leg = first + index
            legs[leg].start = places[index] ?? legs[leg].start
            legs[leg].destination = places[(index + 1) % ways.count] ?? legs[leg].destination
            legs[leg].replace(with: way)
        }
        guard let start = places[0] else { return nil }
        if first > 0, !legs[first - 1].isFixed {
            legs[first - 1].reroute(to: start)
        } else if first > 0 {
            legs.insert(Leg(from: legs[first - 1].end, to: start), at: first)
        }
        return start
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
        /// Was followed before the course changed.
        var isTrail = false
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
