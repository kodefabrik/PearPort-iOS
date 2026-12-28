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
                let limits = way.limits.map { "\(Int(($0.speed * 3.6).rounded()))" }.joined(separator: " ")
                Log.write("Way found: \(route.steps.count) steps, \(way.turns.count) turns, limits \(limits)")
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

    /// Leads past the point between two ways if it is beside the road, so that a loop
    /// doesn't drive out to it in every round.
    static func passing(
        _ before: Way, _ after: Way, on roads: [MKDirectionsTransportType]
    ) async -> (before: Way, after: Way)? {
        // Someone who turns the corner there is on the road already.
        guard after.turnsBack(after: before, within: 6) || before.isDetour || after.isDetour else { return nil }
        for isWide in [false, true] {
            // Far from the point, only a detour is worth another question.
            guard !isWide || before.isDetour || after.isDetour else { return nil }
            let (start, end) = Way.surroundings(of: before, after, isWide: isWide)
            let from = before.split(at: start).after.path[0]
            let to = after.split(at: end).after.path[0]
            if let direct = await way(from: from, to: to, on: roads),
                let found = Way.passing(before, after, from: start, to: end, by: direct) {
                return found
            }
        }
        return nil
    }
}

extension Way {
    /// Much longer than it is far.
    fileprivate var isDetour: Bool { length > path[0].distance(to: path.last!) * 2.5 + 100 }

    /// Apple's directions have a step for every turn.
    fileprivate init(_ route: MKRoute) {
        let path = route.polyline.coordinates
        var turns: [Int] = []
        // The first step begins at the start.
        for step in route.steps.dropFirst() {
            guard let start = step.polyline.coordinates.first,
                let index = path[(turns.last ?? 0)...].firstIndex(where: { $0.isClose(to: start) })
            else { continue }
            turns.append(index)
        }
        let whole = Way(path: path, turns: turns)
        guard route.transportType == .automobile else {
            self = whole
            return
        }
        // The first stretch begins at the start, too.
        let starts = [0] + turns.filter { $0 > 0 && $0 < path.count - 1 }
        let limits = Limit.estimates(
            for: whole.lengths(from: starts), seconds: route.expectedTravelTime, hasHighways: route.hasHighways)
        self.init(path: path, turns: turns, limits: zip(starts, limits).map { Limit(point: $0, speed: $1) })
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
