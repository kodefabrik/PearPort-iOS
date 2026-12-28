import MapKit
import PearPortKit

/// Asks Apple Maps for the way.
@MainActor
enum Directions {
    /// Tries the next kind of road if there is no way on the first.
    static func way(
        from start: Coordinate, to end: Coordinate, on roads: [MKDirectionsTransportType]
    ) async -> Way? {
        for kind in roads {
            let request = MKDirections.Request()
            request.source = MKMapItem(location: start.location, address: nil)
            request.destination = MKMapItem(location: end.location, address: nil)
            request.transportType = kind
            let route = try? await MKDirections(request: request).calculate().routes.first
            if let route, route.polyline.pointCount > 1 {
                let way = Way(route)
                Log.write("Way found: \(route.steps.count) steps, \(way.turns.count) turns, "
                    + "\(way.lights.count) possible lights")
                return way
            }
        }
        return nil
    }

    /// The same for someone who is moving and can't turn on the spot. If the way starts by
    /// going back, it leads on to the next turn first.
    static func way(
        from start: Coordinate, to end: Coordinate, on roads: [MKDirectionsTransportType],
        after before: Way, ahead: Way
    ) async -> Way? {
        let found = await way(from: start, to: end, on: roads)
        guard let found, found.turnsBack(after: before), let turn = ahead.firstTurn, turn < 2000 else {
            return found
        }
        let stretch = ahead.split(at: turn).before
        let rest = await way(from: stretch.path.last!, to: end, on: roads)
        return rest.map { stretch + $0 } ?? found
    }
}

extension Way {
    /// Apple's directions have a step for every turn.
    fileprivate init(_ route: MKRoute) {
        let path = route.polyline.coordinates
        var turns: [Int] = []
        var lights: [Int] = []
        var last = 0
        // The first step begins at the start.
        for (before, step) in zip(route.steps, route.steps.dropFirst()) {
            guard let start = step.polyline.coordinates.first,
                let index = path[last...].firstIndex(where: { $0.isClose(to: start) })
            else { continue }
            last = index
            turns.append(index)
            // Several kilometers without a turn are probably a highway, which has none.
            if before.distance < 3000, step.distance < 3000 { lights.append(index) }
        }
        self.init(path: path, turns: turns, lights: lights)
    }
}

extension Coordinate {
    var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }

    /// About two meters.
    fileprivate func isClose(to other: Coordinate) -> Bool {
        abs(latitude - other.latitude) < 0.00002 && abs(longitude - other.longitude) < 0.00002
    }
}

extension MKPolyline {
    fileprivate var coordinates: [Coordinate] {
        UnsafeBufferPointer(start: points(), count: pointCount).map { Coordinate($0.coordinate) }
    }
}
