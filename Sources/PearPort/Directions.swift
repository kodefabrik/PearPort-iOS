import MapKit
import PearPortKit

/// Asks Apple Maps for the way.
@MainActor
enum Directions {
    static func way(
        from start: Coordinate, to end: Coordinate, on roads: [MKDirectionsTransportType]
    ) async -> Way? {
        await ways(from: start, to: end, on: roads).first
    }

    /// Tries the next kind of road if there is no way on the first. The best way comes first,
    /// and others only if they are asked for.
    private static func ways(
        from start: Coordinate, to end: Coordinate, on roads: [MKDirectionsTransportType], all: Bool = false
    ) async -> [Way] {
        for kind in roads {
            let request = MKDirections.Request()
            request.source = MKMapItem(location: start.location, address: nil)
            request.destination = MKMapItem(location: end.location, address: nil)
            request.transportType = kind
            request.requestsAlternateRoutes = all
            let ways = await routes(for: request).filter { $0.polyline.pointCount > 1 }.map { Way($0).starting(near: start) }
            if let way = ways.first {
                let limits = way.limits.map { "\(Int(($0.speed * 3.6).rounded()))" }.joined(separator: " ")
                Log.write("Way found: \(ways.count) to choose, \(way.turns.count) turns, limits \(limits)")
                return ways
            }
        }
        return []
    }

    /// Apple only answers about 50 questions in a minute, and then wants a break.
    private static func routes(for request: MKDirections.Request) async -> [MKRoute] {
        for pause in [2, 5, 10, 20, 30] {
            do {
                return try await MKDirections(request: request).calculate().routes
            } catch let error as MKError where error.code == .loadingThrottled {
                Log.write("Apple Maps wants a break")
                try? await Task.sleep(for: .seconds(pause))
            } catch {
                return []
            }
        }
        return []
    }

    /// The same for someone who arrives there and can't turn on the spot. Apple doesn't know
    /// which way they are going, so its best way can begin by turning round. Then they go on
    /// ahead to a place from where there is another way.
    ///
    /// With `canMoveStart`, they pass a start that is just beside the road. The way before
    /// changes, too, and is returned as well.
    static func way(
        from start: Coordinate, to end: Coordinate, on roads: [MKDirectionsTransportType],
        canMoveStart: Bool, after leg: () async -> RoutePart.Leg?
    ) async -> (before: Way?, way: Way)? {
        // Doesn't wait for the leg before, which can still be searched itself.
        async let search = ways(from: start, to: end, on: roads, all: true)
        let leg = await leg()
        let found = await search
        guard let best = found.first else { return nil }
        guard let leg, !best.goesOn(after: leg.way) else { return (nil, best) }
        if canMoveStart, let (before, after) = await passing(leg.way, best, on: roads) { return (before, after) }
        if let way = found.first(where: { $0.goesOn(after: leg.way) }) { return (nil, way) }
        return (nil, await goOn(after: leg.way, ahead: leg.ahead, to: end, on: roads, insteadOf: best))
    }

    /// Goes on ahead until another way begins there. If there is none, turning round is all
    /// that is left.
    private static func goOn(
        after before: Way, ahead: Way?, to end: Coordinate, on roads: [MKDirectionsTransportType],
        insteadOf best: Way
    ) async -> Way {
        var road = ahead
        if road.map({ $0.length < 500 }) ?? true {
            let known = road.map { before + $0 } ?? before
            if let more = await street(after: known, on: roads) { road = road.map { $0 + more } ?? more }
        }
        guard let road else { return best }
        if let way = await leave(road, to: end, on: roads, exits: 5) { return way }

        // Round the block, through the side street that is closer to the goal.
        for exit in road.exits.prefix(2) {
            let stretch = road.split(at: exit).before
            let place = stretch.path.last!
            let angle = place.course(to: end) - stretch.lastCourse
            // Also a bit ahead, so that the way there doesn't lead back to the last corner.
            let side = sin(angle * .pi / 180) < 0 ? -50.0 : 50
            for side in [side, -side] {
                guard let street = await street(after: stretch, turning: side, on: roads) else { continue }
                if let way = await leave(street, to: end, on: roads, exits: 3) { return stretch + way }
            }
        }

        Log.write("No way without turning round")
        // At the next corner is still better than on the spot.
        if let exit = road.exits.first {
            let stretch = road.split(at: exit).before
            if let way = await way(from: stretch.path.last!, to: end, on: roads) { return stretch + way }
        }
        return best
    }

    /// Follows a road to the first place from where a way goes on without turning round.
    private static func leave(
        _ road: Way, to end: Coordinate, on roads: [MKDirectionsTransportType], exits: Int
    ) async -> Way? {
        // Not all of them, because Apple only answers so many questions.
        for exit in road.exits.prefix(exits) {
            let stretch = road.split(at: exit).before
            let place = stretch.path.last!
            let ways = await ways(from: place, to: end, on: roads, all: true)
            if let way = ways.first(where: { $0.goesOn(after: stretch) }) {
                Log.write("Goes on for \(Int(exit)) m before it turns off")
                return stretch + way
            }
        }
        return nil
    }

    /// The street that goes on where a way ends, or turns off there by some degrees. Nil if
    /// there is none.
    private static func street(
        after before: Way, turning side: Double = 0, on roads: [MKDirectionsTransportType]
    ) async -> Way? {
        let end = before.path.last!
        for meters in side == 0 ? [500.0, 200] : [400] {
            let ahead = end.moved(by: meters, toward: before.lastCourse + side)
            let ways = await ways(from: end, to: ahead, on: roads, all: true)
            if let way = ways.first(where: { $0.goesOn(after: before) }) { return way }
        }
        return nil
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
