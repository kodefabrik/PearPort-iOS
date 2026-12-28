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

/// Moves along one route.
private func playback(_ route: Route, wayBack: Route? = nil, speed: Double = 10, rounds: Int? = 1) -> Playback {
    Playback(Trip(parts: [Trip.Part(route: route, wayBack: wayBack, speed: speed, rounds: rounds)]))!
}

extension Playback {
    /// Changes the trip on the way.
    fileprivate mutating func change(_ change: (inout Trip) -> Void) {
        var new = trip
        change(&new)
        update(new)
    }
}

struct PlaybackTests {
    @Test func movesAtItsSpeed() {
        var playback = playback(line, speed: 2)
        playback.advance(by: 10)
        #expect(abs(east(playback) - 20) < 0.001)
        playback.change { $0.parts[0].speed = 5 }
        playback.advance(by: 10)
        #expect(abs(east(playback) - 70) < 0.001)
        #expect(abs(playback.remaining!.meters - 30) < 0.001)
        #expect(abs(playback.remaining!.seconds - 6) < 0.001)
        #expect(abs(playback.progress - 0.7) < 0.001)
    }

    @Test func needsAPart() {
        #expect(Playback(Trip(parts: [])) == nil)
    }

    @Test func manySmallStepsEqualOneLargeStep() {
        var small = playback(square, speed: 1.7, rounds: nil)
        var large = small
        for _ in 0..<2000 { small.advance(by: 0.5) }
        large.advance(by: 1000)
        #expect(small.position.coordinate.distance(to: large.position.coordinate) < 0.01)
    }

    @Test func stopsAtTheEndAndWalksBackNextTime() {
        var playback = playback(line)
        playback.advance(by: 60)
        #expect(playback.isFinished && !playback.hasMore)
        #expect(playback.position.coordinate == line.points.last)
        #expect(playback.remaining == Extent())
        playback.advance(by: 60)
        #expect(playback.position.coordinate == line.points.last)

        playback.goOn()
        #expect(!playback.isFinished)
        playback.advance(by: 3)
        #expect(abs(east(playback) - 70) < 0.001)
        #expect(abs(playback.position.course - 270) < 0.001)
        playback.advance(by: 60)
        #expect(playback.position.coordinate == line.points.first)
        playback.goOn()
        playback.advance(by: 1)
        #expect(abs(east(playback) - 10) < 0.001)
    }

    @Test func goesThereAndBack() {
        var playback = playback(line, rounds: nil)
        #expect(playback.remaining == nil)
        for (seconds, position) in [(12.0, 80.0), (8, 0), (3, 30), (20, 30), (45, 80)] {
            playback.advance(by: seconds)
            #expect(abs(east(playback) - position) < 0.001)
            #expect(!playback.isFinished)
        }
    }

    @Test func goesRoundALoop() {
        var playback = playback(square, rounds: nil)
        playback.advance(by: 41)
        #expect(abs(east(playback) - 10) < 0.01)
        #expect(abs(playback.position.course - 90) < 0.01)
        #expect(playback.round == 2)
        playback.change { $0.parts[0].rounds = 1 }
        playback.advance(by: 100)
        #expect(playback.isFinished)
        playback.goOn()
        #expect(playback.position.coordinate == square.points.first)
    }

    @Test func countsRounds() {
        var round = playback(square, rounds: 3)
        #expect(abs(round.remaining!.meters - 1200) < 0.01)
        round.advance(by: 50)
        #expect(round.round == 2 && abs(round.remaining!.meters - 700) < 0.01)
        round.advance(by: 69.9)
        #expect(!round.isFinished && round.round == 3)
        round.advance(by: 0.2)
        #expect(round.isFinished)

        // There, back, and there again.
        var there = playback(line, rounds: 2)
        #expect(abs(there.remaining!.meters - 300) < 0.01)
        there.advance(by: 15)
        #expect(abs(there.remaining!.meters - 150) < 0.01 && there.round == 1)
        there.advance(by: 10)
        #expect(there.round == 2 && abs(there.remaining!.meters - 50) < 0.01)
        there.advance(by: 10)
        #expect(there.isFinished && there.position.coordinate == line.points.last)
    }

    @Test func goesToALoopOnceAndThenRoundIt() {
        // 100 meters to the loop, which is 40 meters long.
        let route = Route([
            point(east: 0), point(east: 100), point(east: 110), point(east: 110, north: 10),
            point(east: 100, north: 10),
        ], loop: 1)!
        #expect(abs(playback(route, rounds: 4).remaining!.meters - 260) < 0.01)
        var playback = playback(route, rounds: nil)
        playback.advance(by: 10)
        #expect(abs(east(playback) - 100) < 0.001)
        for _ in 0..<500 {
            playback.advance(by: 0.7)
            #expect(east(playback) > 99.99)
        }
        playback.change { $0.parts[0].rounds = 1 }
        playback.advance(by: 10)
        #expect(playback.isFinished)
        // Again round the loop, not from the very beginning.
        playback.goOn()
        #expect(abs(east(playback) - 100) < 0.001)
        playback.advance(by: 0.5)
        #expect(abs(east(playback) - 105) < 0.001)
    }

    @Test func takesItsOwnWayBack() {
        // Back through a street 50 meters further north.
        let back = Route([point(east: 100), point(east: 100, north: 50), point(east: 0, north: 50), point(east: 0)])!
        var playback = playback(line, wayBack: back, rounds: nil)
        playback.advance(by: 20)
        #expect(playback.position.coordinate.distance(to: point(east: 50, north: 50)) < 0.01)
        #expect(abs(playback.position.course - 270) < 0.1)
        playback.advance(by: 12)
        #expect(playback.position.coordinate.distance(to: point(east: 20)) < 0.01)
        // One full round is 300 meters.
        playback.advance(by: 90)
        #expect(playback.position.coordinate.distance(to: point(east: 20)) < 0.01)
    }

    @Test func changesTheWayBackOnlyAtATurn() {
        var playback = playback(line, rounds: nil)
        playback.advance(by: 12)
        playback.change {
            $0.parts[0].wayBack = Route([point(east: 100), point(east: 100, north: 50), point(east: 0)])!
        }
        playback.advance(by: 1)
        #expect(playback.position.coordinate.distance(to: point(east: 70)) < 0.01)
    }

    @Test func ignoresTimeRunningBackwards() {
        var playback = playback(line)
        playback.advance(by: 2)
        playback.advance(by: -5)
        #expect(abs(east(playback) - 20) < 0.001)
    }

    @Test func survivesVeryShortRoutes() {
        var playback = playback(Route([point(east: 0), point(east: 0.01)])!, speed: 4000, rounds: nil)
        playback.advance(by: 5)
        #expect(!playback.isFinished)
    }
}

struct TripTests {
    /// 100 meters to the square, three times round it, and 50 meters on at twice the speed.
    private let trip = Trip(parts: [
        .init(route: Route([point(east: -100), point(east: 0)])!, speed: 10),
        .init(route: square, speed: 10, rounds: 3),
        .init(route: Route([point(east: 0), point(east: 0, north: 50)])!, speed: 20),
    ])

    @Test func playsAllParts() {
        var playback = Playback(trip)!
        #expect(abs(trip.extent!.meters - 1350) < 0.01 && abs(trip.extent!.seconds - 132.5) < 0.01)
        playback.advance(by: 10)
        #expect(playback.index == 1 && playback.speed == 10)
        playback.advance(by: 119)
        #expect(playback.index == 1 && playback.round == 3)
        // The rest of the time counts for the next part, at its own speed.
        playback.advance(by: 2)
        #expect(playback.index == 2 && !playback.hasNext)
        #expect(playback.position.coordinate.distance(to: point(east: 0, north: 20)) < 0.01)
        #expect(abs(playback.remaining!.seconds - 1.5) < 0.01 && playback.progress > 0.97)
        playback.advance(by: 2)
        #expect(playback.isFinished && playback.progress == 1)
    }

    @Test func movesOnAfterThisRound() {
        var endless = trip
        endless.parts[1].rounds = nil
        #expect(endless.extent == nil)
        var playback = Playback(endless)!
        #expect(!playback.canMoveOn)
        playback.advance(by: 10 + 40 * 7 + 5)
        #expect(playback.index == 1 && playback.round == 8 && playback.remaining == nil && playback.canMoveOn)
        playback.moveOn()
        #expect(!playback.canMoveOn && abs(playback.remaining!.meters - 400) < 0.01)
        playback.advance(by: 34)
        #expect(playback.index == 1)
        playback.advance(by: 2)
        #expect(playback.index == 2 && !playback.movesOn)
    }

    @Test func endsWhereTheNextPartBegins() {
        // On the way back when the repeat is switched off: it has to come here again.
        var playback = Playback(Trip(parts: [
            .init(route: line, speed: 10, rounds: nil),
            .init(route: Route([point(east: 100), point(east: 200)])!, speed: 10),
        ]))!
        playback.advance(by: 15)
        playback.change { $0.parts[0].rounds = 1 }
        #expect(abs(playback.remaining!.meters - 250) < 0.01)
        playback.advance(by: 17)
        #expect(playback.index == 1 && abs(east(playback) - 120) < 0.01)
    }

    @Test func growsOnTheWay() {
        var playback = playback(line)
        playback.advance(by: 5)
        playback.change { $0.parts[0].route = Route(line.points + [point(east: 300)])! }
        #expect(abs(east(playback) - 50) < 0.001)
        playback.advance(by: 10)
        #expect(abs(east(playback) - 150) < 0.001 && !playback.isFinished)
        // Shorter again, but not than what was followed.
        playback.change { $0.parts[0].route = Route(line.points + [point(east: 200)])! }
        #expect(abs(playback.remaining!.meters - 50) < 0.01)
        playback.change { $0.parts[0].route = line }
        #expect(abs(east(playback) - 150) < 0.001 && abs(playback.remaining!.meters - 50) < 0.01)
    }

    @Test func neverJumps() {
        var playback = playback(line)
        playback.advance(by: 5)
        playback.change { $0.parts[0].route = Route([point(east: 0, north: 80), point(east: 300)])! }
        #expect(abs(east(playback) - 50) < 0.001 && playback.position.coordinate.latitude == 0)
        // Another trip has nothing to do with this one.
        playback.update(Trip(parts: [.init(route: square, speed: 1)]))
        #expect(abs(east(playback) - 50) < 0.001)
        // The second time round, the whole loop was followed.
        var round = Trip.Part(route: square, speed: 10, rounds: 2)
        var second = Playback(Trip(parts: [round]))!
        second.advance(by: 45)
        #expect(second.followed == nil)
        round.route = Route([point(east: 0), point(east: 100), point(east: 500)])!
        second.update(Trip(parts: [round]))
        #expect(second.part.route == square)
    }

    @Test func goesOnWithWhatWasAddedAtTheEnd() {
        var longer = playback(line)
        longer.advance(by: 20)
        #expect(longer.isFinished)
        longer.change { $0.parts[0].route = Route(line.points + [point(east: 300)])! }
        #expect(longer.isFinished && longer.hasMore)
        longer.goOn()
        longer.advance(by: 1)
        #expect(abs(east(longer) - 110) < 0.001)

        var next = playback(line)
        next.advance(by: 20)
        next.change { $0.parts.append(.init(route: Route([point(east: 100), point(east: 200)])!, speed: 20)) }
        #expect(next.hasMore)
        next.goOn()
        next.advance(by: 1)
        #expect(next.index == 1 && abs(east(next) - 120) < 0.001)
    }

    @Test func staysAtTheEndOfAPart() {
        // 10 seconds to a parking lot, 10 minutes there, and on.
        var parts = [
            Trip.Part(route: line, speed: 10, stay: 600),
            Trip.Part(route: Route([point(east: 100), point(east: 200)])!, speed: 10),
        ]
        #expect(abs(Trip(parts: parts).extent!.seconds - 620) < 0.01)
        var playback = Playback(Trip(parts: parts, stopsAtLights: false))!
        #expect(abs(playback.remaining!.seconds - 620) < 0.01 && !playback.canMoveOn)
        playback.advance(by: 70)
        #expect(playback.isStaying && abs(playback.waiting - 540) < 0.01 && playback.speed == 0)
        #expect(playback.position.coordinate == line.points.last && playback.index == 0)
        #expect(abs(playback.remaining!.seconds - 550) < 0.01)
        // Longer after all.
        parts[0].stay = 660
        playback.update(Trip(parts: parts))
        #expect(abs(playback.waiting - 600) < 0.01)
        var skipped = playback
        #expect(skipped.canMoveOn)
        skipped.moveOn()
        skipped.advance(by: 1)
        #expect(skipped.index == 1 && abs(east(skipped) - 110) < 0.01 && !skipped.isStaying)
        for _ in 0..<1210 { playback.advance(by: 0.5) }
        #expect(playback.index == 1 && abs(east(playback) - 150) < 0.01)
        // Not longer than it waited already.
        parts[0].stay = 1
        var short = Playback(Trip(parts: [parts[0]]))!
        short.advance(by: 11)
        #expect(!short.isFinished || short.isStaying)
        short.advance(by: 1)
        #expect(short.isFinished && short.remaining == Extent())
    }

    @Test func staysOnlyAfterTheLastRound() {
        var playback = Playback(Trip(parts: [.init(route: square, speed: 10, rounds: 2, stay: 60)]))!
        playback.advance(by: 79)
        #expect(!playback.isStaying && playback.round == 2)
        playback.advance(by: 2)
        #expect(playback.isStaying && abs(playback.waiting - 59) < 0.01)
        playback.advance(by: 60)
        playback.goOn()
        playback.advance(by: 1)
        #expect(!playback.isFinished && !playback.isStaying && playback.speed == 10)
    }

    @Test func waitsForWhatIsBeingSearched() {
        var playback = playback(line)
        playback.change { $0.isGrowing = true }
        playback.advance(by: 30)
        #expect(!playback.isFinished && playback.position.coordinate == line.points.last)
        playback.change {
            $0.isGrowing = false
            $0.parts[0].route = Route(line.points + [point(east: 300)])!
        }
        playback.advance(by: 1)
        #expect(abs(east(playback) - 110) < 0.001)
        // Nothing came of it.
        var alone = playback
        alone.change { $0.isGrowing = true }
        alone.advance(by: 100)
        alone.change { $0.isGrowing = false }
        alone.advance(by: 0.5)
        #expect(alone.isFinished)
    }
}

struct RedLightTests {
    /// 2 kilometers with a turn every 200 meters.
    private let street = Route((0...10).map { point(east: Double($0) * 200) }, junctions: Array(1...9))!

    @Test func findsCrossings() {
        #expect(street.crossings.count == 9)
        #expect(street.reversed.crossings.count == 9)
        // Not close to an end or to each other.
        let short = Route([0, 10, 100, 150, 190, 200].map { point(east: $0) }, junctions: [1, 2, 3, 4])!
        #expect(short.crossings.count == 1 && abs(short.crossings[0] - 100) < 0.01)
        // On the way to a roundabout, but not in it.
        let roundabout = Route([
            point(east: 0), point(east: 200), point(east: 400), point(east: 450), point(east: 450, north: 50),
        ], loop: 2, junctions: [1, 3, 4])!
        #expect(roundabout.crossings.count == 1)
    }

    @Test func waitsAtSomeOfThem() {
        var stops = 0
        for seed in 0..<200 {
            let trip = Trip(parts: [.init(route: street, speed: 10)], stopsAtLights: true)
            var playback = Playback(trip, seed: UInt64(seed))!
            var seconds = 0.0
            var wasWaiting = false
            while !playback.isFinished {
                playback.advance(by: 0.5)
                seconds += 0.5
                if playback.waiting > 0, !wasWaiting {
                    stops += 1
                    #expect(playback.speed == 0 && playback.waiting <= 40)
                    #expect(street.crossings.contains { abs($0 - east(playback)) < 0.01 })
                }
                wasWaiting = playback.waiting > 0
            }
            #expect(seconds >= 200 && seconds <= 200 + 9 * 40 + 1)
        }
        // About 40 percent of 1800.
        #expect((600...840).contains(stops))
        #expect(abs(Trip(parts: [.init(route: street, speed: 10)], stopsAtLights: true).extent!.seconds - 281) < 0.1)
    }

    @Test func canBeSwitchedOnTheWay() {
        var playback = Playback(Trip(parts: [.init(route: street, speed: 10)], stopsAtLights: true), seed: 1)!
        while playback.waiting == 0 { playback.advance(by: 0.5) }
        let place = east(playback)
        playback.change { $0.stopsAtLights = false }
        #expect(playback.waiting == 0)
        playback.advance(by: 1)
        #expect(abs(east(playback) - place - 10) < 0.01)
        // The lights that were passed don't count any more.
        playback.change { $0.stopsAtLights = true }
        playback.advance(by: 0.1)
        #expect(east(playback) > place + 10)
    }
}

struct WayTests {
    /// 1 kilometer east with turns after 300 and 900 meters.
    private let way = Way(
        path: [0, 100, 300, 900, 1000].map { point(east: $0) }, turns: [2, 3], lights: [3])

    @Test func turnsAtTheNextTurn() {
        #expect(abs(way.turningPlace(after: 50, speed: 14, keepsForward: true)! - 300) < 0.01)
        // Too close to brake for the first one, and the second is far.
        #expect(abs(way.turningPlace(after: 290, speed: 14, keepsForward: true)! - 440) < 0.01)
        #expect(abs(way.turningPlace(after: 500, speed: 14, keepsForward: true)! - 900) < 0.01)
        #expect(way.turningPlace(after: 890, speed: 14, keepsForward: true) == nil)
    }

    @Test func turnsAnywhereOnFoot() {
        #expect(abs(way.turningPlace(after: 50, speed: 2, keepsForward: false)! - 56) < 0.01)
        #expect(way.turningPlace(after: 999, speed: 2, keepsForward: false) == nil)
    }

    @Test func splitsAnywhere() {
        for distance in stride(from: 0.0, through: 1000, by: 50) {
            let (before, after) = way.split(at: distance)
            #expect(abs(before.length - distance) < 0.01 && abs(after.length - 1000 + distance) < 0.01)
            #expect(before.path.last == after.path.first)
            #expect(before.turns.count + after.turns.count == 2)
            #expect((before + after).lights.count == 1)
            for turn in after.turns { #expect(way.path.contains(after.path[turn])) }
            // Nobody who hasn't reached this place notices.
            #expect(distance < 1 || Route(along: [before])!.begins(like: Route(along: [way])!, for: distance - 1))
        }
    }

    @Test func findsTheNearestPlaceAhead() {
        let place = way.nearest(to: point(east: 420, north: 30), after: 0)!
        #expect(abs(place.distance - 420) < 0.01 && abs(place.gap - 30) < 0.01)
        // Behind someone who is at 600 meters.
        let behind = way.nearest(to: point(east: 420, north: 30), after: 600)!
        #expect(abs(behind.distance - 600) < 0.01 && behind.gap > 180)
        #expect(abs(way.nearest(to: point(east: 5000), after: 0)!.distance - 1000) < 0.01)
        // Far from the equator, too.
        let north = Way(path: [Coordinate(latitude: 60, longitude: 5), Coordinate(latitude: 60, longitude: 5.1)])
        let near = north.nearest(to: Coordinate(latitude: 60.001, longitude: 5.05), after: 0)!
        #expect(abs(near.distance / north.length - 0.5) < 0.001 && abs(near.gap - 111) < 1)
    }

    @Test func noticesTurningOnTheSpot() {
        let back = Way(path: [point(east: 1000), point(east: 0)])
        let on = Way(path: [point(east: 1000), point(east: 1500), point(east: 1500, north: 20), point(east: 0, north: 20)])
        let left = Way(path: [point(east: 1000), point(east: 1000, north: 400)])
        #expect(back.turnsBack(after: way) && !on.turnsBack(after: way) && !left.turnsBack(after: way))
    }

    @Test func joinsAndReverses() {
        #expect(way.reversed.turns == [1, 2] && way.reversed.lights == [1])
        #expect(way.reversed.reversed == way)
        let up = Way(path: [point(east: 1000), point(east: 1000, north: 500), point(east: 1000, north: 900)], lights: [1])
        let route = Route(along: [way, up], loop: (way: 1, point: 0))!
        #expect(abs(route.loopStart! - 1000) < 0.01 && route.crossings.count == 2)
    }
}
