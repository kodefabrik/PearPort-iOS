/// Moves along a route. It doesn't know about time itself, but is told how much passed.
public struct Playback: Equatable, Sendable {
    public let route: Route
    /// In meters per second. Can change on the way.
    public var speed: Double
    /// Goes round a loop again, or there and back on any other route.
    public var repeats: Bool

    /// From the start of the route, also on the way back.
    private var distance = 0.0
    private var isForward = true
    public private(set) var isFinished = false

    public init(route: Route, speed: Double, repeats: Bool) {
        self.route = route
        self.speed = speed
        self.repeats = repeats
    }

    public var position: Route.Position {
        let position = route.position(at: distance)
        guard !isForward else { return position }
        return .init(
            coordinate: position.coordinate,
            course: (position.course + 180).truncatingRemainder(dividingBy: 360))
    }

    /// The meters to the end, in the current direction.
    public var remaining: Double { isForward ? route.length - distance : distance }

    public var progress: Double { 1 - remaining / route.length }

    public mutating func advance(by seconds: Double) {
        guard !isFinished else { return }
        var way = max(speed * seconds, 0)
        guard way >= remaining else {
            distance += isForward ? way : -way
            return
        }
        guard repeats else {
            distance = isForward ? route.length : 0
            isFinished = true
            return
        }
        // What is left after the end. A very short route can be passed several times.
        way -= remaining
        if route.isLoop {
            distance = way.truncatingRemainder(dividingBy: route.length)
        } else {
            way = way.truncatingRemainder(dividingBy: 2 * route.length)
            isForward.toggle()
            if way >= route.length {
                isForward.toggle()
                way -= route.length
            }
            distance = isForward ? way : route.length - way
        }
    }

    /// Starts again after the end: from the start of a loop, or back on any other route.
    public mutating func restart() {
        guard isFinished else { return }
        isFinished = false
        if route.isLoop { distance = 0 } else { isForward.toggle() }
    }
}
