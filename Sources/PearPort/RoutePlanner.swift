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
        /// From a file, so that it stays the way it is.
        var isFixed = false
        /// The search for a way along roads, while it is running.
        fileprivate(set) var search: UUID?
        fileprivate(set) var hasNoRoad = false
        var isSearching: Bool { search != nil }
    }

    private(set) var isOpen = false
    private(set) var start: Coordinate?
    private(set) var legs: [Leg] = []
    /// The whole line, once every part of it is found.
    private(set) var route: Route?

    var travel: Travel {
        didSet {
            customSpeed = nil
            save(travel.rawValue, "travel")
            if transport(for: travel) != transport(for: oldValue) { findRoads() }
        }
    }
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
    var isEmpty: Bool { start == nil }
    /// In meters per second.
    var speed: Double { (customSpeed ?? travel.kilometersPerHour) / 3.6 }

    init() {
        let saved = UserDefaults.standard
        travel = saved.string(forKey: "travel").flatMap(Travel.init) ?? .walk
        customSpeed = saved.object(forKey: "customSpeed") as? Double
        followsRoads = saved.object(forKey: "followsRoads") as? Bool ?? true
        repeats = saved.bool(forKey: "repeats")
    }

    func open(with points: [Coordinate] = []) {
        clear()
        isOpen = true
        points.forEach(add)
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
        (start, legs, route) = (nil, [], nil)
    }

    func add(_ point: Coordinate) {
        guard let last = legs.last?.end ?? start else {
            start = point
            return
        }
        guard point != last else { return }
        legs.append(Leg(start: last, end: point, path: [last, point]))
        findRoad(for: legs.count - 1)
        join()
    }

    func undo() {
        if legs.popLast() == nil { start = nil }
        join()
    }

    private func join() {
        route = isSearching ? nil : Route(legs.flatMap(\.path))
    }

    // MARK: Roads

    private func findRoads() {
        legs.indices.forEach(findRoad)
        join()
    }

    private func findRoad(for index: Int) {
        guard !legs[index].isFixed else { return }
        let leg = legs[index]
        legs[index].path = [leg.start, leg.end]
        legs[index].hasNoRoad = false
        legs[index].search = nil
        guard followsRoads else { return }

        let search = UUID()
        legs[index].search = search
        let request = MKDirections.Request()
        request.source = MKMapItem(location: leg.start.location, address: nil)
        request.destination = MKMapItem(location: leg.end.location, address: nil)
        request.transportType = transport(for: travel)
        Task {
            let found = try? await MKDirections(request: request).calculate().routes.first
            // The part can be gone by now, or be searched again for another way of travelling.
            guard let index = legs.firstIndex(where: { $0.search == search }) else { return }
            legs[index].search = nil
            if let found, found.polyline.pointCount > 1 {
                legs[index].path = found.polyline.coordinates
            } else {
                legs[index].hasNoRoad = true
            }
            join()
        }
    }

    /// Whether the route would change with this way of travelling.
    func needsOtherRoads(for travel: Travel) -> Bool {
        followsRoads && transport(for: travel) != transport(for: self.travel)
            && !legs.allSatisfy(\.isFixed)
    }

    private func transport(for travel: Travel) -> MKDirectionsTransportType {
        switch travel {
        case .walk, .run: .walking
        case .ride: .cycling
        case .drive: .automobile
        }
    }

    private func save(_ value: Any?, _ key: String) {
        UserDefaults.standard.set(value, forKey: key)
    }
}

extension Coordinate {
    fileprivate var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }
}

extension MKPolyline {
    fileprivate var coordinates: [Coordinate] {
        UnsafeBufferPointer(start: points(), count: pointCount).map { Coordinate($0.coordinate) }
    }
}
