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
    var hasMissingRoad: Bool { parts.contains { $0.legs.contains(where: \.hasNoRoad) } }
    var hasEndlessPart: Bool { parts.dropLast().contains { $0.rounds == nil } }
    var selected: RoutePart { parts[selectedIndex] }
    var selectedIndex: Int { parts.firstIndex { $0.id == selection } ?? parts.count - 1 }
    var isSelectionStarted: Bool { selectedIndex < started }
    var isSelectionOver: Bool { selectedIndex < started - 1 }
    var canAddPart: Bool { !parts.last!.legs.isEmpty }
    var canUndo: Bool { parts.count > 1 || start != nil }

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

    var drawing: RouteDrawing {
        var drawing = RouteDrawing()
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
        parts[0].start = points[0]
        parts[0].legs = [.init(from: points[0], to: points.last!, way: Way(path: points))]
        parts[0].join()
    }

    func close() {
        clear()
        isOpen = false
    }

    private func clear() {
        let old = parts[0]
        parts = [RoutePart(
            travel: old.travel, customSpeed: old.customSpeed, keepsLimits: old.keepsLimits,
            followsRoads: old.followsRoads)]
        selection = parts[0].id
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
        var part = RoutePart(
            travel: last.travel, customSpeed: last.customSpeed, keepsLimits: last.keepsLimits,
            followsRoads: last.followsRoads)
        part.start = last.stops.last
        part.startsAtPoint = last.endsAtPoint && !last.isClosed
        // After going back, the iPhone isn't at the end any more.
        if isLastPartUsedUp, let playback = playback(), playback.isFinished {
            part.start = playback.position.coordinate
        }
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
            parts[last].legs.removeLast()
            parts[last].join()
        } else if last > 0 {
            parts.removeLast()
            selection = parts[last - 1].id
        } else {
            parts[0].start = nil
            hasOrigin = false
        }
    }

    /// Lets the trip begin at this location, or at the first point without one.
    func setOrigin(_ origin: Coordinate?) {
        guard playback() == nil else { return }
        if hasOrigin {
            parts[0].start = parts[0].legs.isEmpty ? nil : parts[0].legs.removeFirst().end
            hasOrigin = false
        }
        if let origin {
            if let first = parts[0].start {
                // Already there.
                guard origin.distance(to: first) > 20 else { return parts[0].join() }
                parts[0].legs.insert(.init(from: origin, to: first), at: 0)
            }
            parts[0].start = origin
            hasOrigin = true
        }
        parts[0].join()
        findRoads()
    }

    // MARK: On the way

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
        parts[last].legs[leg].moveEnd(to: distance)
        parts[last].join()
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
        parts[selectedIndex].join()
        save(travel.rawValue, "travel")
        save(nil, "customSpeed")
        findRoads()
    }

    var customSpeed: Double? {
        get { selected.customSpeed }
        set {
            parts[selectedIndex].customSpeed = newValue
            parts[selectedIndex].join()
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
            parts[index].join()
            guard index + 1 < parts.count, index + 1 >= started else { return }
            parts[index + 1].startsAtPoint = newValue > 0 && !parts[index].isClosed
            parts[index + 1].join()
        }
    }

    /// Searches for the pieces that don't have the right roads yet.
    private func findRoads() {
        let current = playback().flatMap { playback in parts.firstIndex { $0.id == playback.part.id } } ?? -1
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
            if hasChanged { parts[index].join() }
        }
    }

    private func findRoad(for index: Int, of part: Int, _ search: UUID) {
        let leg = parts[part].legs[index]
        let previous = index > 0 ? parts[part].legs[index - 1] : part > 0 ? parts[part - 1].legs.last : nil
        let hasOneWayStreets = parts[part].hasOneWayStreets
        let roads = parts[part].roads
        Task {
            let way = if hasOneWayStreets, let previous, let ahead = previous.ahead {
                await Directions.way(
                    from: leg.start, to: leg.end, on: roads, after: previous.way, ahead: ahead)
            } else {
                await Directions.way(from: leg.start, to: leg.end, on: roads)
            }
            update(search) {
                $0.isSearching = false
                $0.hasNoRoad = way == nil
                if let way { $0.replace(with: way) }
            }
            if way != nil, hasOneWayStreets { findWayBack(for: leg, on: roads, search) }
        }
    }

    private func findWayBack(for leg: RoutePart.Leg, on roads: [MKDirectionsTransportType], _ search: UUID) {
        Task {
            let wayBack = await Directions.way(from: leg.end, to: leg.start, on: roads)
            update(search) { $0.wayBack = wayBack }
        }
    }

    /// Changes a piece, unless it is gone by now or was searched again.
    private func update(_ search: UUID, _ change: (inout RoutePart.Leg) -> Void) {
        for part in parts.indices {
            guard let leg = parts[part].legs.firstIndex(where: { $0.search == search }) else { continue }
            change(&parts[part].legs[leg])
            parts[part].join()
        }
    }

    private func save(_ value: Any?, _ key: String) {
        UserDefaults.standard.set(value, forKey: key)
    }
}
