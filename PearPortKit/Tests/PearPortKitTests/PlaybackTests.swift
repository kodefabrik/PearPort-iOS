import Testing

@testable import PearPortKit

/// On the equator, where one degree is always the same length.
private let degree = 6_371_000 * Double.pi / 180

private func point(east: Double, north: Double = 0) -> Coordinate {
    Coordinate(latitude: north / degree, longitude: east / degree)
}

/// 100 meters east, in two unequal parts.
private let line = Route([point(east: 0), point(east: 30), point(east: 100)])!

private let square = Route([
    point(east: 0), point(east: 100), point(east: 100, north: 100), point(east: 0, north: 100),
    point(east: 0),
])!

private func east(_ playback: Playback) -> Double { playback.position.coordinate.longitude * degree }

struct RouteTests {
    @Test func needsTwoDifferentPoints() {
        #expect(Route([]) == nil)
        #expect(Route([point(east: 1)]) == nil)
        #expect(Route([point(east: 1), point(east: 1)]) == nil)
        #expect(Route([point(east: 1), point(east: 1), point(east: 2)])?.points.count == 2)
    }

    @Test func findsPositions() {
        #expect(abs(line.length - 100) < 0.001)
        for distance in [0.0, 10, 30, 65, 100] {
            #expect(abs(line.position(at: distance).coordinate.longitude * degree - distance) < 0.001)
        }
        #expect(abs(line.position(at: 65).course - 90) < 0.001)
        #expect(line.position(at: -5).coordinate == line.points.first)
        #expect(line.position(at: 500).coordinate == line.points.last)
    }

    @Test func recognisesLoops() {
        #expect(square.isLoop)
        #expect(!line.isLoop)
        // There and back over the same point isn't a loop.
        #expect(!Route([point(east: 0), point(east: 100), point(east: 0)])!.isLoop)
    }

    @Test func closesASmallGap() {
        let open = Route([
            point(east: 0), point(east: 100), point(east: 100, north: 100), point(east: 0, north: 20),
        ])!
        #expect(open.isLoop)
        #expect(open.points.last == open.points.first)
    }

    @Test func connectsTheEndToAnyPoint() {
        // The second point is there twice, which must not shift the start of the loop.
        let route = Route([
            point(east: 0), point(east: 50), point(east: 50), point(east: 50, north: 40),
            point(east: 80, north: 40),
        ], loop: 2)!
        #expect(route.isLoop)
        #expect(abs(route.loopStart! - 50) < 0.001)
        #expect(route.points.last == point(east: 50))
        #expect(abs(route.length - 170) < 0.001)
    }

    @Test func findsLoopsInFiles() {
        let approach = [point(east: 0), point(east: 500)] + square.points.map {
            Coordinate(latitude: $0.latitude, longitude: $0.longitude + 500 / degree)
        }
        #expect(Route.loop(in: approach) == 1)
        #expect(Route.loop(in: square.points) == 0)
        #expect(Route.loop(in: line.points) == nil)
        #expect(Route.loop(in: [point(east: 0), point(east: 100), point(east: 0)]) == nil)
        #expect(Route.loop(in: []) == nil)
    }

    @Test func reverses() {
        #expect(line.reversed.points == line.points.reversed())
        #expect(!line.reversed.isLoop)
    }
}

struct PlaybackTests {
    @Test func movesAtItsSpeed() {
        var playback = Playback(route: line, speed: 2, repeats: false)
        playback.advance(by: 10)
        #expect(abs(east(playback) - 20) < 0.001)
        playback.speed = 5
        playback.advance(by: 10)
        #expect(abs(east(playback) - 70) < 0.001)
        #expect(abs(playback.remaining - 30) < 0.001)
        #expect(abs(playback.progress - 0.7) < 0.001)
    }

    @Test func manySmallStepsEqualOneLargeStep() {
        var small = Playback(route: square, speed: 1.7, repeats: true)
        var large = small
        for _ in 0..<2000 { small.advance(by: 0.5) }
        large.advance(by: 1000)
        #expect(small.position.coordinate.distance(to: large.position.coordinate) < 0.01)
    }

    @Test func stopsAtTheEndAndWalksBackNextTime() {
        var playback = Playback(route: line, speed: 10, repeats: false)
        playback.advance(by: 60)
        #expect(playback.isFinished)
        #expect(playback.position.coordinate == line.points.last)
        #expect(playback.remaining == 0)
        playback.advance(by: 60)
        #expect(playback.position.coordinate == line.points.last)

        playback.restart()
        #expect(!playback.isFinished)
        playback.advance(by: 3)
        #expect(abs(east(playback) - 70) < 0.001)
        #expect(abs(playback.position.course - 270) < 0.001)
        playback.advance(by: 60)
        #expect(playback.position.coordinate == line.points.first)
    }

    @Test func goesThereAndBack() {
        var playback = Playback(route: line, speed: 10, repeats: true)
        for (seconds, position) in [(12.0, 80.0), (8, 0), (3, 30), (20, 30), (45, 80)] {
            playback.advance(by: seconds)
            #expect(abs(east(playback) - position) < 0.001)
            #expect(!playback.isFinished)
        }
    }

    @Test func goesRoundALoop() {
        var playback = Playback(route: square, speed: 10, repeats: true)
        playback.advance(by: 41)
        #expect(abs(east(playback) - 10) < 0.01)
        #expect(abs(playback.position.course - 90) < 0.01)
        playback.repeats = false
        playback.advance(by: 100)
        #expect(playback.isFinished)
        playback.restart()
        #expect(playback.position.coordinate == square.points.first)
    }

    @Test func goesToALoopOnceAndThenRoundIt() {
        // 100 meters to the loop, which is 40 meters long.
        let route = Route([
            point(east: 0), point(east: 100), point(east: 110), point(east: 110, north: 10),
            point(east: 100, north: 10),
        ], loop: 1)!
        var playback = Playback(route: route, speed: 10, repeats: true)
        playback.advance(by: 10)
        #expect(abs(east(playback) - 100) < 0.001)
        for _ in 0..<500 {
            playback.advance(by: 0.7)
            #expect(east(playback) > 99.99)
        }
        playback.repeats = false
        playback.advance(by: 10)
        #expect(playback.isFinished)
        // Again round the loop, not from the very beginning.
        playback.restart()
        #expect(abs(east(playback) - 100) < 0.001)
        playback.advance(by: 0.5)
        #expect(abs(east(playback) - 105) < 0.001)
    }

    @Test func takesItsOwnWayBack() {
        // Back through a street 50 meters further north.
        let back = Route([point(east: 100), point(east: 100, north: 50), point(east: 0, north: 50), point(east: 0)])!
        var playback = Playback(route: line, wayBack: back, speed: 10, repeats: true)
        playback.advance(by: 20)
        #expect(playback.position.coordinate.distance(to: point(east: 50, north: 50)) < 0.01)
        #expect(abs(playback.position.course - 270) < 0.1)
        #expect(abs(playback.remaining - 100) < 0.01)
        playback.advance(by: 12)
        #expect(playback.position.coordinate.distance(to: point(east: 20)) < 0.01)
        // One full round is 300 meters.
        playback.advance(by: 90)
        #expect(playback.position.coordinate.distance(to: point(east: 20)) < 0.01)
    }

    @Test func changesTheWayBackOnlyAtATurn() {
        var playback = Playback(route: line, speed: 10, repeats: true)
        playback.advance(by: 12)
        playback.wayBack = Route([point(east: 100), point(east: 100, north: 50), point(east: 0)])!
        playback.advance(by: 1)
        #expect(playback.position.coordinate.distance(to: point(east: 70)) < 0.01)
    }

    @Test func ignoresTimeRunningBackwards() {
        var playback = Playback(route: line, speed: 10, repeats: false)
        playback.advance(by: 2)
        playback.advance(by: -5)
        #expect(abs(east(playback) - 20) < 0.001)
    }
}
