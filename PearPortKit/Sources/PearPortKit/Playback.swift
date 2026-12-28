/// Moves along a route. It doesn't know about time itself, but is told how much passed.
public struct Playback: Equatable, Sendable {
    public let route: Route
    /// The way back to the start. With a car, that isn't always the same line, because of
    /// one-way streets. A change counts from the next time it turns.
    public var wayBack: Route
    /// In meters per second. Can change on the way.
    public var speed: Double
    /// Goes round a loop again, or there and back on any other route.
    public var repeats: Bool
    public private(set) var isFinished = false

    /// The line it is on: the route or the way back.
    private var current: Route
    private var isGoingBack = false
    private var distance = 0.0

    public init(route: Route, wayBack: Route? = nil, speed: Double, repeats: Bool) {
        self.route = route
        self.wayBack = wayBack ?? route.reversed
        self.speed = speed
        self.repeats = repeats
        current = route
    }

    public var position: Route.Position { current.position(at: distance) }

    /// The meters to the end, or until it turns or goes round again.
    public var remaining: Double { current.length - distance }

    public var progress: Double { distance / current.length }

    public mutating func advance(by seconds: Double) {
        guard !isFinished else { return }
        var way = max(speed * seconds, 0)
        guard way >= remaining else {
            distance += way
            return
        }
        guard repeats else {
            distance = current.length
            isFinished = true
            return
        }
        // What is left after the end. A very short route can be passed several times.
        way -= remaining
        if let start = route.loopStart {
            distance = start + way.truncatingRemainder(dividingBy: route.length - start)
        } else {
            turn()
            way = way.truncatingRemainder(dividingBy: route.length + wayBack.length)
            while way >= current.length {
                way -= current.length
                turn()
            }
            distance = way
        }
    }

    /// Goes on after the end: round a loop again, or back on any other route.
    public mutating func restart() {
        guard isFinished else { return }
        isFinished = false
        if let start = route.loopStart {
            distance = start
        } else {
            turn()
            distance = 0
        }
    }

    private mutating func turn() {
        isGoingBack.toggle()
        current = isGoingBack ? wayBack : route
    }
}
