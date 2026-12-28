import MapKit
import Observation
import PearPortKit

/// The trip that is drawn on the map. It can change on the way, but only ahead of the
/// iPhone.
@MainActor @Observable
final class RoutePlanner {
    private(set) var isOpen = false
    /// In the order they are travelled. There is always one, and points go to the last.
    private(set) var parts: [RoutePart]
    /// The part that the card shows.
    var selection: RoutePart.ID
    /// Whether the trip begins where the iPhone was, and not at the first point.
    private(set) var hasOrigin = false
    /// How many parts the iPhone has reached.
    private(set) var started = 0
    /// The lines that were followed before the course changed.
    private var trail: [[Coordinate]] = []
    /// The part that is left after changing the course, until there is a new place to go.
    private var openCourse: RoutePart.ID?
    /// Where it ends, unless another end was chosen.
    private var openEnd: Coordinate?
    /// Counts what can't be removed any more, so that it can be felt.
    private(set) var refusals = 0
    /// Lets a tap on the map change the trip while it is moving.
    var isEditing = false

    /// Where the iPhone is on the trip right now.
    @ObservationIgnored var playback: () -> Playback? = { nil }

    init() {
        let saved = UserDefaults.standard
        let first = RoutePart(
            travel: saved.string(forKey: "travel").flatMap(Travel.init) ?? .walk,
            customSpeed: saved.object(forKey: "customSpeed") as? Double,
            keepsLimits: saved.object(forKey: "keepsLimits") as? Bool ?? true,
            followsRoads: saved.object(forKey: "followsRoads") as? Bool ?? true)
        parts = [first]
        selection = first.id
    }

    var start: Coordinate? { parts[0].start }
    var stops: [Coordinate] { parts.flatMap(\.stops) }
    var isSearching: Bool { parts.contains(where: \.isSearching) }
    /// Whether something about the line can still change by itself.
    var isBusy: Bool { isSearching || parts.contains(where: \.isSmoothing) }
    var hasMissingRoad: Bool { parts.contains { $0.legs.contains(where: \.hasNoRoad) } }
    var hasEndlessPart: Bool { parts.dropLast().contains { $0.rounds == nil } }
    var selected: RoutePart { parts[selectedIndex] }
    var selectedIndex: Int { parts.firstIndex { $0.id == selection } ?? parts.count - 1 }
    var isSelectionStarted: Bool { selectedIndex < started }
    var isSelectionOver: Bool { selectedIndex < started - 1 }
    var canAddPart: Bool { !parts.last!.legs.isEmpty }
    /// The current location stays as the start.
    var canUndo: Bool { parts.count > 1 || !parts[0].legs.isEmpty || (start != nil && !hasOrigin) }

    /// What can be travelled already. Nil if that is nothing.
    var trip: Trip? {
        var ready: [Trip.Part] = []
        for part in parts {
            if let found = part.tripPart { ready.append(found) }
            if part.isSearching { break }
        }
        guard !ready.isEmpty else { return nil }
        return Trip(parts: ready, isGrowing: isSearching)
    }

    /// Whether there is something ahead to give up.
    var canChangeCourse: Bool {
        parts.count > 1 || parts[0].id != openCourse || parts[0].legs.count != 1
            || parts[0].legs[0].end != openEnd
    }

    /// What goes into a file. Nil while the way is still changing.
    var saved: [SavedPart]? {
        let parts = parts.filter { !$0.legs.isEmpty }
        return isBusy || parts.isEmpty ? nil : parts.map(\.saved)
    }

    var drawing: RouteDrawing {
        var drawing = RouteDrawing(lines: trail.map { .init(path: $0, isTrail: true) })
        for part in parts {
            let isFaded = parts.count > 1 && part.id != selection
            for (index, leg) in part.legs.enumerated() {
                drawing.lines.append(.init(
                    path: leg.way.path, isLoop: part.loopLeg.map { index >= $0 } ?? false,
                    isPending: leg.isSearching, isFaded: isFaded))
            }
            // The next part begins at the last dot.
            drawing.dots += part.stops.drop { $0 == drawing.dots.last }
        }
        // The end can be moved along this.
        if let ahead = parts.last?.legs.last?.ahead {
            drawing.lines.append(.init(path: ahead.path, isPending: true))
        }
        return drawing
    }

    // MARK: Opening

    /// Begins a trip at the current location, if it is known.
    func open(from origin: Coordinate? = nil) {
        clear()
        isOpen = true
        parts[0].start = origin
        hasOrigin = origin != nil
    }

    func open(_ file: URL) throws {
        // The file belongs to another app, such as Files.
        let isScoped = file.startAccessingSecurityScopedResource()
        defer { if isScoped { file.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: file)
        if let saved = GeoJSON.parts(from: data) {
            open()
            parts = saved.map(RoutePart.init)
            selection = parts[0].id
            // The others follow, because each one begins where the one before ends.
            return join(0)
        }
        let points = try GeoJSON.points(from: data)
        open()
        parts[0].start = points[0]
        parts[0].legs = [.init(Way(path: points), isFromFile: true)]
        join(0)
    }

    func close() {
        clear()
        isOpen = false
    }

    private func clear() {
        parts = [RoutePart(like: parts.last!)]
        selection = parts[0].id
        trail = []
        hasOrigin = false
        isEditing = false
        started = 0
    }

    // MARK: Points

    /// Adds a point after the last one. An earlier point of the same part closes a loop
    /// there. After a loop or a stay, the next point begins a new part.
    ///
    /// On the stretch that is being followed, a tap on the line ahead ends it there.
    func add(_ point: Coordinate, tolerance: Double = 0) {
        guard !moveEnd(to: point, tolerance: tolerance) else { return }
        if parts.last!.isClosed || parts.last!.endsAtPoint || isLastPartUsedUp { addPart() }
        let last = parts.count - 1
        guard let start = parts[last].stops.last else {
            parts[last].start = point
            return
        }
        guard point != start else { return }
        parts[last].legs.append(.init(from: start, to: point))
        findRoads()
    }

    /// Lets the next point begin a new part.
    func addPart() {
        guard let last = parts.last, !last.legs.isEmpty else { return }
        var part = RoutePart(like: last, from: last.stops.last)
        // After going back, the iPhone isn't at the end any more.
        if isLastPartUsedUp, let playback = playback(), playback.isFinished {
            part.start = playback.position.coordinate
        }
        part.entry = end(of: parts.count - 1)
        parts.append(part)
        selection = part.id
    }

    /// Removes the last point, or else the last part. Nothing that was followed already.
    func undo() {
        let last = parts.count - 1
        if isLastPartUsedUp {
            refusals += 1
        } else if let (leg, passed, lead) = followedLeg, leg == parts[last].legs.count - 1 {
            // Already on the way there, so the end can only come sooner.
            let way = parts[last].legs[leg].way
            let place = parts[last].legs[leg].whole.turningPlace(
                after: passed, lead: lead, keepsForward: parts[last].hasOneWayStreets)
            if let place, place < way.length - 5 { moveEnd(to: place) } else { refusals += 1 }
        } else if !parts[last].legs.isEmpty {
            // Rounds are for the loop. Without it, they would go there and back.
            if parts[last].isClosed { parts[last].rounds = 1 }
            parts[last].legs.removeLast()
            join(last)
        } else if last > 0 {
            parts.removeLast()
            selection = parts[last - 1].id
        } else if !hasOrigin {
            parts[0].start = nil
        }
    }

    /// Removes a part that wasn't reached yet. The one after it begins where the one before
    /// it ends.
    func remove(_ id: RoutePart.ID) {
        guard let index = parts.firstIndex(where: { $0.id == id }), index > current else {
            refusals += 1
            return
        }
        let old = parts.remove(at: index)
        if parts.isEmpty { parts = [RoutePart(like: old, from: hasOrigin ? old.start : nil)] }
        if selection == id { selection = parts[min(index, parts.count - 1)].id }
        guard index < parts.count else { return }
        if index > 0, let start = parts[index - 1].stops.last {
            parts[index].start(at: start)
            join(index - 1)
        } else if hasOrigin, let start = old.start {
            parts[index].start(at: start)
        }
        parts[index].entry = index > 0 ? end(of: index - 1) : nil
        join(index)
        findRoads()
    }

    /// Lets the trip begin at this location, or at the first point without one.
    func setOrigin(_ origin: Coordinate?) {
        guard playback() == nil else { return }
        if hasOrigin {
            parts[0].start = parts[0].legs.isEmpty ? nil : parts[0].legs.removeFirst().end
            hasOrigin = false
            findNextWayAgain(after: -1)
        }
        if let origin {
            if let first = parts[0].start {
                // Already there.
                guard origin.distance(to: first) > 20 else {
                    join(0)
                    return findRoads()
                }
                parts[0].legs.insert(.init(from: origin, to: first), at: 0)
                findNextWayAgain(after: 0)
            }
            parts[0].start = origin
            hasOrigin = true
        }
        join(0)
        findRoads()
    }

    /// The way that comes next can depend on the direction from which someone arrives. A loop
    /// stays, because they arrive from there only once.
    private func findNextWayAgain(after leg: Int) {
        guard parts[0].hasOneWayStreets, parts[0].legs.count > leg + 1, !parts[0].legs[leg + 1].isFixed,
            !parts[0].isClosed
        else { return }
        parts[0].legs[leg + 1].reroute()
    }

    /// Joins the pieces of a part. The next part sets off exactly where this one ends.
    private func join(_ index: Int) {
        parts[index].join()
        let next = index + 1
        guard next < parts.count, next > current, !parts[index].isSearching else { return }
        let end = end(of: index)
        guard end != parts[next].entry else { return }
        parts[next].entry = end
        join(next)
    }

    private func end(of index: Int) -> Coordinate? {
        if index == current, isLastPartUsedUp, let playback = playback(), playback.isFinished {
            return playback.position.coordinate
        }
        return parts[index].route?.points.last ?? parts[index].entry
    }

    // MARK: On the way

    /// The part the iPhone is on, or -1.
    private var current: Int {
        playback().flatMap { playback in parts.firstIndex { $0.id == playback.part.id } } ?? -1
    }

    /// Gives up everything ahead, to go somewhere else. What was followed stays on the map.
    /// A car goes on to a place where it can turn.
    ///
    /// Returns the new trip, which begins where the iPhone is. Without one, it is over.
    func changeCourse() -> Trip? {
        guard let playback = playback(), current >= 0 else { return nil }
        let (old, place) = (parts[current], playback.place)
        endTrip()
        guard !playback.isFinished, !playback.isStaying,
            let ahead = old.ahead(of: place.distance, isGoingBack: place.isGoingBack)
        else { return nil }
        var leg = RoutePart.Leg(ahead)
        let end = ahead.turningPlace(after: 0, lead: playback.lead, keepsForward: old.hasOneWayStreets)
        if let end { leg.moveEnd(to: end) }
        parts[0].legs = [leg]
        parts[0].join()
        (openCourse, openEnd) = (parts[0].id, leg.end)
        started = 1
        return trip
    }

    /// Lets the next trip begin where this one is now.
    func endTrip() {
        guard let playback = playback(), current >= 0 else { return }
        var lines = parts[..<current].compactMap { $0.route?.points }
        if let route = parts[current].route {
            // The part before this round, too.
            lines.append(playback.followed.map { Way(path: route.points).split(at: $0).before.path } ?? route.points)
        }
        trail += lines
        parts = [RoutePart(like: parts[current], from: playback.position.coordinate)]
        selection = parts[0].id
        hasOrigin = true
        started = 0
    }

    /// Called when the iPhone reaches another part, and without one when the trip is over.
    func follow(_ part: RoutePart.ID?) {
        let started = parts.firstIndex { $0.id == part }.map { $0 + 1 } ?? 0
        guard started != self.started else { return }
        let wasShown = self.started == 0 || selection == parts[min(self.started, parts.count) - 1].id
        self.started = started
        if let part, started > 0 {
            if wasShown { selection = part }
        } else {
            // The speed can have changed on the way, and other roads go with it.
            findRoads()
        }
    }

    /// Whether the last part was followed to its end before, so that all of it stays.
    private var isLastPartUsedUp: Bool {
        guard let playback = playback(), playback.part.id == parts.last!.id else { return false }
        return playback.followed == nil
    }

    /// The piece of the last part that the iPhone is on or reaches in a moment, and the
    /// meters it needs to react.
    private var followedLeg: (index: Int, passed: Double, lead: Double)? {
        guard let playback = playback(), playback.part.id == parts.last!.id, let followed = playback.followed,
            let soon = parts.last!.leg(at: followed + playback.lead),
            !parts.last!.legs[soon.index].isSearching
        else { return nil }
        // Zero if it hasn't reached this piece yet.
        let now = parts.last!.leg(at: followed)
        return (soon.index, now?.index == soon.index ? now!.passed : 0, playback.lead)
    }

    private func moveEnd(to point: Coordinate, tolerance: Double) -> Bool {
        let last = parts.count - 1
        guard tolerance > 0, !parts[last].stops.contains(point), let (leg, passed, lead) = followedLeg,
            leg == parts[last].legs.count - 1,
            let place = parts[last].legs[leg].whole.nearest(to: point, after: passed + lead),
            place.gap <= tolerance
        else { return false }
        moveEnd(to: place.distance)
        return true
    }

    private func moveEnd(to distance: Double) {
        let last = parts.count - 1
        let leg = parts[last].legs.count - 1
        if parts[last].isClosed { parts[last].rounds = 1 }
        parts[last].legs[leg].moveEnd(to: distance)
        join(last)
        guard parts[last].hasOneWayStreets, let roads = parts[last].legs[leg].roads else { return }
        let search = UUID()
        parts[last].legs[leg].search = search
        findWayBack(for: parts[last].legs[leg], on: roads, search)
    }

    // MARK: Speed and roads

    /// Changes the speed, and the roads that go with it. On a part that was reached, the
    /// roads stay.
    func choose(_ travel: Travel) {
        parts[selectedIndex].travel = travel
        parts[selectedIndex].customSpeed = nil
        join(selectedIndex)
        save(travel.rawValue, "travel")
        save(nil, "customSpeed")
        findRoads()
    }

    var customSpeed: Double? {
        get { selected.customSpeed }
        set {
            parts[selectedIndex].customSpeed = newValue
            join(selectedIndex)
            save(newValue, "customSpeed")
        }
    }

    /// Replaces a speed that was typed.
    var drivesAtLimit: Bool {
        get { selected.drivesAtLimit }
        set {
            parts[selectedIndex].keepsLimits = newValue
            save(newValue, "keepsLimits")
            customSpeed = nil
        }
    }

    var followsRoads: Bool {
        get { selected.followsRoads }
        set {
            parts[selectedIndex].followsRoads = newValue
            save(newValue, "followsRoads")
            findRoads()
        }
    }

    var rounds: Int? {
        get { selected.rounds }
        set { parts[selectedIndex].rounds = newValue }
    }

    /// The seconds to wait at the end of the part.
    var stay: Double {
        get { selected.stay }
        set {
            let index = selectedIndex
            parts[index].stay = newValue
            // The line that was followed can't become shorter.
            guard newValue > 0 || index >= started else { return }
            parts[index].endsAtPoint = newValue > 0
            join(index)
        }
    }

    /// Searches for the pieces that don't have the right roads yet.
    private func findRoads() {
        let current = current
        for index in parts.indices {
            let roads = parts[index].roads
            var hasChanged = false
            for leg in parts[index].legs.indices {
                let old = parts[index].legs[leg]
                guard !old.isFixed, old.roads != roads, index > current || old.roads == nil else { continue }
                hasChanged = true
                let search = UUID()
                parts[index].legs[leg].replace(with: Way(path: [old.start, old.destination]))
                parts[index].legs[leg].roads = roads
                parts[index].legs[leg].hasNoRoad = false
                parts[index].legs[leg].isSearching = !roads.isEmpty
                parts[index].legs[leg].search = search
                if !roads.isEmpty { findRoad(for: leg, of: index, search) }
            }
            if hasChanged { join(index) }
        }
    }

    /// A tap is rarely exactly on the road. A loop goes past such points, and doesn't
    /// drive out to them in every round.
    private func smooth(_ index: Int) {
        guard index > current, let (_, ways, searches) = parts[index].beginSmoothing() else { return }
        let (id, roads) = (parts[index].id, parts[index].roads)
        Task {
            var (ways, places) = (ways, [Int: Coordinate]())
            for point in ways.indices {
                let last = (point + ways.count - 1) % ways.count
                guard let (before, after) = await Directions.passing(ways[last], ways[point], on: roads)
                else { continue }
                (ways[last], ways[point]) = (before, after)
                places[point] = after.path[0]
            }
            guard let index = parts.firstIndex(where: { $0.id == id }) else { return }
            let start = parts[index].endSmoothing(searches, ways: ways, places: places, isAllowed: index > current)
            if let start { moveLoop(of: index, to: start) }
            join(index)
            findRoads()
        }
    }

    /// Lets the parts before and after a loop meet it at its new start.
    private func moveLoop(of index: Int, to start: Coordinate) {
        let isWholePart = parts[index].loopLeg == 0
        if isWholePart, index > 0, let before = parts[index].start {
            let last = parts[index - 1]
            if index - 1 > current, !last.isClosed, !last.endsAtPoint, last.legs.last?.isFixed == false {
                parts[index - 1].legs[last.legs.count - 1].reroute(to: start)
                parts[index].start = start
            } else {
                parts[index].legs.insert(.init(from: before, to: start), at: 0)
            }
        } else if isWholePart {
            parts[index].start = start
        }
        if index + 1 < parts.count { parts[index + 1].start(at: start) }
    }

    private func findRoad(for index: Int, of part: Int, _ search: UUID) {
        let (leg, roads) = (parts[part].legs[index], parts[part].roads)
        let hasOneWayStreets = parts[part].hasOneWayStreets
        let isMoving = hasOneWayStreets && arrivesMoving(at: index, of: part)
        let canMovePoint = canMovePoint(before: index, of: part)
        Task {
            var way: Way?
            if isMoving {
                let found = await Directions.way(
                    from: leg.start, to: leg.end, on: roads, canMoveStart: canMovePoint
                ) { await legBefore(search) }
                if let found, let before = found.before {
                    return movePoint(before: search, before, found.way, on: roads)
                }
                way = found?.way
            } else {
                way = await Directions.way(from: leg.start, to: leg.end, on: roads)
            }
            update(search) {
                $0.isSearching = false
                $0.hasNoRoad = way == nil
                if let way { $0.replace(with: way) }
            }
            if way != nil, hasOneWayStreets { findWayBack(for: leg, on: roads, search) }
        }
    }

    /// Whether the start of a leg is only passed. After a stay, or on foot, anyone can turn
    /// round there.
    private func arrivesMoving(at index: Int, of part: Int) -> Bool {
        index > 0 || part > 0 && parts[part - 1].hasOneWayStreets && !parts[part - 1].endsAtPoint
    }

    /// Whether the point before a leg can move a bit. Where a loop begins, `smooth` does that.
    private func canMovePoint(before leg: Int, of part: Int) -> Bool {
        guard part > current, leg > 0 else { return false }
        let (before, start) = (parts[part].legs[leg - 1], parts[part].legs[leg].start)
        return !before.isFixed && before.ahead == nil && parts[part].stops.count { $0 == start } == 1
    }

    /// A tap is rarely exactly on the road. The way goes past such a point, and doesn't
    /// drive out to it.
    private func movePoint(before search: UUID, _ before: Way, _ after: Way, on roads: [MKDirectionsTransportType]) {
        guard let part = parts.firstIndex(where: { $0.legs.contains { $0.search == search } }),
            let leg = parts[part].legs.firstIndex(where: { $0.search == search })
        else { return }
        guard canMovePoint(before: leg, of: part) else {
            // It was reached, or closes a loop by now.
            parts[part].legs[leg].reroute()
            return findRoads()
        }
        parts[part].movePoint(before: leg, to: after.path[0], before, after)
        update(search) { $0.isSearching = false }
        for leg in parts[part].legs[(leg - 1)...leg] {
            if let search = leg.search { findWayBack(for: leg, on: roads, search) }
        }
    }

    /// The leg before the one with this search, as soon as its own road is found.
    private func legBefore(_ search: UUID) async -> RoutePart.Leg? {
        while true {
            let legs = parts.flatMap(\.legs)
            guard let index = legs.firstIndex(where: { $0.search == search }), index > 0 else { return nil }
            if !legs[index - 1].isSearching { return legs[index - 1] }
            try? await Task.sleep(for: .milliseconds(30))
        }
    }

    private func findWayBack(for leg: RoutePart.Leg, on roads: [MKDirectionsTransportType], _ search: UUID) {
        Task {
            let wayBack = await Directions.way(from: leg.end, to: leg.start, on: roads)
            // Its points can have moved in the meantime.
            update(search) { if $0.start == leg.start, $0.end == leg.end { $0.wayBack = wayBack } }
        }
    }

    /// Changes a piece, unless it is gone by now or was searched again.
    private func update(_ search: UUID, _ change: (inout RoutePart.Leg) -> Void) {
        for part in parts.indices {
            guard let leg = parts[part].legs.firstIndex(where: { $0.search == search }) else { continue }
            change(&parts[part].legs[leg])
            join(part)
            smooth(part)
        }
    }

    private func save(_ value: Any?, _ key: String) {
        UserDefaults.standard.set(value, forKey: key)
    }
}
