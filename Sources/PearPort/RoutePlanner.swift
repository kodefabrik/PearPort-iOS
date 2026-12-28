import MapKit
import Observation
import PearPortKit

/// The route that is drawn on the map, and how to move along it.
@MainActor @Observable
final class RoutePlanner {
    /// The part between two points that were tapped.
    struct Leg: Identifiable, Equatable {
        let id = UUID()
        let start: Coordinate
        let end: Coordinate
        var path: [Coordinate]
        /// Its own way back, if one-way streets can make it different.
        fileprivate(set) var wayBack: [Coordinate]?
        /// From a file, so that it stays the way it is.
        var isFixed = false
        fileprivate(set) var isSearching = false
        fileprivate(set) var hasNoRoad = false
        /// The roads it was searched for, and the search that may change it.
        fileprivate var roads: [MKDirectionsTransportType] = []
        fileprivate var search: UUID?
    }

    private(set) var isOpen = false
    private(set) var start: Coordinate?
    private(set) var legs: [Leg] = []
    /// Whether the route begins where the iPhone was, and not at the first point.
    private(set) var hasOrigin = false
    /// The whole line, once every part of it is found.
    private(set) var route: Route?
    /// Nil if it is the same line in the other direction.
    private(set) var wayBack: Route?
    /// The part of the route where the loop begins.
    private(set) var loopLeg: Int?

    private(set) var travel: Travel
    /// In kilometers per hour. Replaces the usual speed for the way of travelling.
    var customSpeed: Double? { didSet { save(customSpeed, "customSpeed") } }
    var followsRoads: Bool {
        didSet {
            save(followsRoads, "followsRoads")
            findRoads()
        }
    }
    var repeats: Bool { didSet { save(repeats, "repeats") } }

    var isSearching: Bool { legs.contains(where: \.isSearching) }
    var hasMissingRoad: Bool { legs.contains(where: \.hasNoRoad) }
    var stops: [Coordinate] { [start].compactMap(\.self) + legs.map(\.end) }
    /// In meters per second.
    var speed: Double { (customSpeed ?? travel.kilometersPerHour) / 3.6 }

    init() {
        let saved = UserDefaults.standard
        travel = saved.string(forKey: "travel").flatMap(Travel.init) ?? .walk
        customSpeed = saved.object(forKey: "customSpeed") as? Double
        followsRoads = saved.object(forKey: "followsRoads") as? Bool ?? true
        repeats = saved.bool(forKey: "repeats")
    }

    func open() {
        clear()
        isOpen = true
    }

    func open(_ file: URL) throws {
        // The file belongs to another app, such as Files.
        let isScoped = file.startAccessingSecurityScopedResource()
        defer { if isScoped { file.stopAccessingSecurityScopedResource() } }
        let points = try GeoJSON.points(from: Data(contentsOf: file))
        open()
        start = points[0]
        legs = [Leg(start: points[0], end: points.last!, path: points, isFixed: true)]
        join()
    }

    func close() {
        clear()
        isOpen = false
    }

    private func clear() {
        (start, legs, hasOrigin) = (nil, [], false)
        join()
    }

    // MARK: Points

    /// Adds a point. If it is one of the earlier points, the route becomes a loop there.
    func add(_ point: Coordinate) {
        guard let last = legs.last?.end ?? start else {
            start = point
            return
        }
        guard point != last else { return }
        legs.append(Leg(start: last, end: point, path: [last, point]))
        findRoads()
    }

    func undo() {
        if legs.popLast() == nil { (start, hasOrigin) = (nil, false) }
        join()
    }

    /// Lets the route begin at this location, or at the first point without one.
    func setOrigin(_ origin: Coordinate?) {
        if hasOrigin {
            start = legs.isEmpty ? nil : legs.removeFirst().end
            hasOrigin = false
        }
        if let origin {
            if let first = start {
                // Already there.
                guard origin.distance(to: first) > 20 else { return join() }
                legs.insert(Leg(start: origin, end: first, path: [origin, first]), at: 0)
            }
            start = origin
            hasOrigin = true
        }
        findRoads()
    }

    private func join() {
        guard !isSearching else {
            (route, wayBack, loopLeg) = (nil, nil, nil)
            return
        }
        // Where the line enters the loop: the leg, and the point on the line.
        var loop: (leg: Int, point: Int)?
        if let last = legs.last {
            if last.isFixed {
                loop = Route.loop(in: last.path).map { (legs.count - 1, pointCount(before: legs.count - 1) + $0) }
            } else if let stop = stops.dropLast().firstIndex(of: last.end) {
                loop = (stop, pointCount(before: stop))
            }
        }
        route = Route(legs.flatMap(\.path), loop: loop?.point)
        loopLeg = route?.isLoop == true ? loop?.leg ?? 0 : nil
        let hasWayBack = legs.contains { $0.wayBack != nil }
        wayBack = hasWayBack ? Route(legs.reversed().flatMap { $0.wayBack ?? $0.path.reversed() }) : nil
    }

    private func pointCount(before leg: Int) -> Int {
        legs.prefix(leg).reduce(0) { $0 + $1.path.count }
    }

    // MARK: Roads

    /// Changes the speed, and the roads that go with it unless the route must stay.
    func choose(_ travel: Travel, keepsRoute: Bool) {
        self.travel = travel
        customSpeed = nil
        save(travel.rawValue, "travel")
        if !keepsRoute { findRoads() }
    }

    /// Searches for the parts that don't have the right roads yet.
    private func findRoads() {
        let roads = followsRoads ? travel.roads : []
        for index in legs.indices where !legs[index].isFixed && legs[index].roads != roads {
            legs[index].roads = roads
            legs[index].path = [legs[index].start, legs[index].end]
            legs[index].wayBack = nil
            legs[index].hasNoRoad = false
            legs[index].isSearching = !roads.isEmpty
            legs[index].search = roads.isEmpty ? nil : UUID()
            if let search = legs[index].search { findRoad(for: legs[index], search) }
        }
        join()
    }

    private func findRoad(for leg: Leg, _ search: UUID) {
        let hasOneWayStreets = travel == .ride || travel == .drive
        Task {
            let path = await Self.directions(from: leg.start, to: leg.end, on: leg.roads)
            update(search) {
                $0.isSearching = false
                $0.hasNoRoad = path == nil
                if let path { $0.path = path }
            }
            guard path != nil, hasOneWayStreets else { return }
            let wayBack = await Self.directions(from: leg.end, to: leg.start, on: leg.roads)
            update(search) { $0.wayBack = wayBack }
        }
    }

    /// Changes a part, unless it is gone by now or was searched again.
    private func update(_ search: UUID, _ change: (inout Leg) -> Void) {
        guard let index = legs.firstIndex(where: { $0.search == search }) else { return }
        change(&legs[index])
        join()
    }

    /// Asks Apple Maps. Tries the next kind of road if there is no way on the first.
    private static func directions(
        from start: Coordinate, to end: Coordinate, on roads: [MKDirectionsTransportType]
    ) async -> [Coordinate]? {
        for kind in roads {
            let request = MKDirections.Request()
            request.source = MKMapItem(location: start.location, address: nil)
            request.destination = MKMapItem(location: end.location, address: nil)
            request.transportType = kind
            let line = try? await MKDirections(request: request).calculate().routes.first?.polyline
            if let line, line.pointCount > 1 { return line.coordinates }
        }
        return nil
    }

    private func save(_ value: Any?, _ key: String) {
        UserDefaults.standard.set(value, forKey: key)
    }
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

extension Coordinate {
    var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }
}

extension MKPolyline {
    fileprivate var coordinates: [Coordinate] {
        UnsafeBufferPointer(start: points(), count: pointCount).map { Coordinate($0.coordinate) }
    }
}
