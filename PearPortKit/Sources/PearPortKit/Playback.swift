/// Moves along a trip. It doesn't know about time itself, but is told how much passed.
public struct Playback: Equatable, Sendable {
    public private(set) var trip: Trip
    /// The part it is on.
    public private(set) var index = 0
    public private(set) var isFinished = false
    /// The seconds until it goes on after the end of a part.
    public private(set) var waiting = 0.0
    /// Whether it has reached the end of a part, where it waits as long as it was told to.
    public private(set) var isStaying = false
    /// Whether the next part begins after this round, however many are left.
    public private(set) var movesOn = false

    /// The line it is on: the route or the way back.
    private var line: Route
    /// How often it moved along a line of this part, with this time.
    private var pass = 1
    private var isGoingBack = false
    private var distance = 0.0
    /// The speed of a car, which takes a while to change.
    private var velocity = 0.0
    private var drift: Drift?

    /// Returns nil for a trip without parts. With a seed, the speeds drift a little, like
    /// those of a person. Without one, they are exact.
    public init?(_ trip: Trip, driftSeed: UInt64? = nil) {
        guard let first = trip.parts.first else { return nil }
        self.trip = trip
        line = first.route
        drift = driftSeed.map(Drift.init)
    }

    public var part: Trip.Part { trip.parts[index] }
    public var hasNext: Bool { index + 1 < trip.parts.count }
    public var position: Route.Position { line.position(at: distance) }
    /// The direction to where it is a second later. Maps go on in it until they hear about
    /// the next step. Along the line, they would leave a roundabout at every step.
    public var heading: Double {
        var later = self
        later.advance(by: 1)
        let (here, there) = (position, later.position.coordinate)
        return here.coordinate.distance(to: there) > 0.5 ? here.coordinate.course(to: there) : here.course
    }
    /// In meters per second, and zero while it waits.
    public var speed: Double {
        if waiting > 0 || isFinished { return 0 }
        return line.pace == nil ? drifting(around: part.speed) : velocity
    }
    /// The meters it needs to react to a change. A car has to brake.
    public var lead: Double {
        guard line.pace != nil else { return max(part.speed * 3, 3) }
        return 10 + velocity * 2 + velocity * velocity / (2 * Pace.braking)
    }
    /// The time round a loop, or the time to the end of any other route.
    public var round: Int { part.route.isLoop ? pass : (pass + 1) / 2 }
    /// Whether something was added after the end.
    public var hasMore: Bool { hasNext || (followed ?? .infinity) < line.length }
    /// How far this part was followed. The rest can still change. Nil if it was followed
    /// to its end before, so that all of it has to stay.
    public var followed: Double? { pass == 1 && !isGoingBack ? distance : nil }
    /// The meters along the line it is on, which can be the way back.
    public var place: (distance: Double, isGoingBack: Bool) { (distance, isGoingBack) }
    /// Whether there is something to skip before the next part.
    public var canMoveOn: Bool {
        hasNext && (isStaying ? waiting > 0 : !movesOn && part.passes.map { pass < $0 } ?? true)
    }

    /// What is left of the trip. Nil if it has no end.
    public var remaining: Extent? {
        guard let passes = movesOn ? pass : part.passes,
            let later = trip.extent(of: trip.parts.dropFirst(index + 1))
        else { return nil }
        var left = max(passes - pass, 0)
        if left == 0, isGoingBack, hasNext { left = 1 }
        let stay = isStaying ? waiting : waiting + part.stay
        return trip.extent(of: line, from: distance, speed: part.speed) + Extent(seconds: stay)
            + trip.extent(of: part, passes: left, startsBack: !isGoingBack) + later
    }

    /// Of the trip, or of this round if the trip has no end.
    public var progress: Double {
        guard let total = trip.extent, let remaining else { return distance / line.length }
        return min(max(1 - remaining.meters / total.meters, 0), 1)
    }

    // MARK: Changes on the way

    /// Takes over a changed trip. What was followed already stays, so that nobody jumps.
    public mutating func update(_ new: Trip) {
        guard let index = new.parts.firstIndex(where: { $0.id == part.id }) else {
            trip.isGrowing = new.isGrowing
            return
        }
        let old = part.route
        if isStaying { waiting = max(waiting + new.parts[index].stay - part.stay, 0) }
        trip = new
        self.index = index
        guard part.route != old else { return }
        let same = isGoingBack ? part.wayBack : part.route
        if same.points == line.points, same.loopStart == line.loopStart {
            // Only the speeds are different.
            line = same
        } else if let followed, part.route.begins(like: old, for: followed) {
            line = part.route
            // The end is somewhere else now.
            if followed < line.length { isStaying = false }
        } else {
            trip.parts[index].route = old
        }
    }

    /// Goes on with another trip, which has to begin at this position. The speed stays.
    public mutating func change(to trip: Trip) {
        guard var new = Playback(trip) else { return }
        (new.velocity, new.drift) = (velocity, drift)
        self = new
    }

    /// Goes on with the next part after this round, or without waiting any longer.
    public mutating func moveOn() {
        if isStaying { waiting = 0 } else { movesOn = hasNext }
    }

    /// Goes on after the end: with a part that was added, round a loop again, or back on
    /// any other route.
    public mutating func goOn() {
        guard isFinished else { return }
        isFinished = false
        if let followed, followed < line.length {
            // This part became longer.
            return
        } else if hasNext {
            enter(index + 1)
        } else if part.route.isLoop {
            pass = 1
            startPass()
            distance = part.route.loopStart ?? 0
        } else {
            pass = part.passes ?? 1
            isGoingBack.toggle()
            startPass()
        }
    }

    // MARK: Moving

    public mutating func advance(by seconds: Double) {
        var seconds = max(seconds, 0)
        // A very short route can be passed many times in one step, but not without end.
        for _ in 0..<1000 {
            guard seconds > 0, !isFinished else { return }
            if waiting > 0 {
                let pause = min(waiting, seconds)
                waiting -= pause
                seconds -= pause
                continue
            }
            if let pace = line.pace {
                guard drive(pace, for: &seconds) else { return }
            } else {
                guard keepOn(for: &seconds) else { return }
            }
            distance = line.length
            if trip.isGrowing, !hasNext {
                // Waits here for what is being searched.
                velocity = 0
                return
            } else {
                endPass()
            }
        }
    }

    private func drifting(around speed: Double) -> Double { drift?.speed(around: speed) ?? speed }

    /// Moves at the speed of the part. Returns whether it reached the end before the time
    /// was over.
    private mutating func keepOn(for seconds: inout Double) -> Bool {
        let usual = part.speed
        while seconds > 0 {
            let time = drift == nil ? seconds : min(seconds, 0.1)
            drift?.advance(by: time, at: usual)
            let speed = drifting(around: usual)
            let needed = (line.length - distance) / speed
            guard needed > time else {
                seconds -= needed
                return true
            }
            distance += speed * time
            seconds -= time
        }
        return false
    }

    /// Moves like a car. Returns whether it reached the end before the time was over.
    private mutating func drive(_ pace: Pace, for seconds: inout Double) -> Bool {
        let end = endSpeed
        while seconds > 0 {
            let time = min(seconds, 0.1)
            let left = line.length - distance
            let usual = pace.speed(at: distance)
            drift?.advance(by: time, at: usual)
            velocity = min(
                velocity + Pace.acceleration * time, drifting(around: usual),
                (end * end + 2 * Pace.braking * left).squareRoot())
            // Never so slow that it doesn't arrive.
            let way = max(velocity, 0.5) * time
            if way >= left - 0.05 {
                seconds -= time * min(max(left / way, 0), 1)
                return true
            }
            distance += way
            seconds -= time
        }
        return false
    }

    /// How fast a car can be at the end of the line.
    private var endSpeed: Double {
        if trip.isGrowing, !hasNext { return 0 }
        // Faster than any limit, so that it doesn't brake.
        let free = 100.0
        guard isPassLast else { return part.route.isLoop ? free : 0 }
        guard hasNext, part.stay == 0 else { return 0 }
        // Round the corner into the next part.
        let turn = position.course.turn(to: trip.parts[index + 1].route.position(at: 0).course)
        return turn > 20 ? Pace.speed(turning: turn, within: 15) : free
    }

    /// Whether this part is over after this pass. The next part begins at the end of this
    /// one, not at its start.
    private var isPassLast: Bool {
        (movesOn || part.passes.map { pass >= $0 } ?? false) && !(isGoingBack && hasNext)
    }

    private mutating func endPass() {
        if !isPassLast {
            pass += 1
            if !part.route.isLoop {
                isGoingBack.toggle()
                velocity = 0
            }
            startPass()
        } else if !isStaying, part.stay > 0 {
            isStaying = true
            velocity = 0
            waiting = part.stay
        } else if hasNext {
            enter(index + 1)
        } else {
            isFinished = true
            velocity = 0
        }
    }

    private mutating func enter(_ index: Int) {
        self.index = index
        pass = 1
        isGoingBack = false
        movesOn = false
        startPass()
    }

    private mutating func startPass() {
        isStaying = false
        line = isGoingBack ? part.wayBack : part.route
        // The way to a loop is only taken once.
        distance = pass > 1 ? part.route.loopStart ?? 0 : 0
    }
}
