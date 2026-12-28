import Foundation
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
], loop: 0)!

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
        let line = [
            point(east: 0), point(east: 100), point(east: 100, north: 100), point(east: 0, north: 20),
        ]
        #expect(Route.loop(in: line) == 0)
        let route = Route(line, loop: 0)!
        #expect(route.isLoop && route.points.last == route.points.first)
        // Only if it is meant to be one: coming home isn't a loop.
        #expect(!Route(line)!.isLoop)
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
        var playback = Playback(Trip(parts: parts))!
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

struct WayTests {
    /// 1 kilometer east with turns after 300 and 900 meters.
    private let way = Way(
        path: [0, 100, 300, 900, 1000].map { point(east: $0) }, turns: [2, 3])

    @Test func turnsAtTheNextTurn() {
        #expect(abs(way.turningPlace(after: 50, lead: 42, keepsForward: true)! - 300) < 0.01)
        // Too close to brake for the first one, and the second is far.
        #expect(abs(way.turningPlace(after: 290, lead: 42, keepsForward: true)! - 440) < 0.01)
        #expect(abs(way.turningPlace(after: 500, lead: 42, keepsForward: true)! - 900) < 0.01)
        #expect(way.turningPlace(after: 890, lead: 42, keepsForward: true) == nil)
    }

    @Test func turnsAnywhereOnFoot() {
        #expect(abs(way.turningPlace(after: 50, lead: 6, keepsForward: false)! - 56) < 0.01)
        #expect(way.turningPlace(after: 999, lead: 6, keepsForward: false) == nil)
    }

    @Test func splitsAnywhere() {
        for distance in stride(from: 0.0, through: 1000, by: 50) {
            let (before, after) = way.split(at: distance)
            #expect(abs(before.length - distance) < 0.01 && abs(after.length - 1000 + distance) < 0.01)
            #expect(before.path.last == after.path.first)
            #expect(before.turns.count + after.turns.count == 2)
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

    @Test func passesAPointBesideTheRoad() {
        // The point is 40 meters south of a street, at the end of a driveway.
        let before = Way(path: [point(east: 0), point(east: 300), point(east: 300, north: -40)])
        let after = Way(path: [point(east: 300, north: -40), point(east: 300), point(east: 700)])
        let (start, end) = Way.surroundings(of: before, after, isWide: false)
        #expect(abs(start - 170) < 0.01 && abs(end - 220) < 0.01)
        let direct = Way(path: [point(east: 170), point(east: 480)])
        let passing = Way.passing(before, after, from: start, to: end, by: direct)!
        #expect(abs(passing.before.length - 300) < 0.01 && abs(passing.after.length - 400) < 0.01)
        #expect(passing.before.path.last == passing.after.path.first)
        #expect(!passing.after.turnsBack(after: passing.before))

        // On the way already, so that there is nothing to change.
        let (west, east) = way.split(at: 400)
        let middle = Way.surroundings(of: west, east, isWide: false)
        let same = Way(path: [point(east: middle.start), point(east: 400 + middle.end)])
        #expect(Way.passing(west, east, from: middle.start, to: middle.end, by: same) == nil)

        // 90 meters into a side street: someone wants to go there.
        let far = Way(path: [point(east: 0), point(east: 300), point(east: 300, north: -90)])
        let back = Way(path: [point(east: 300, north: -90), point(east: 300), point(east: 700)])
        let wide = Way.surroundings(of: far, back, isWide: false)
        let past = Way(path: [point(east: wide.start), point(east: 300 + wide.end - 90)])
        #expect(Way.passing(far, back, from: wide.start, to: wide.end, by: past) == nil)
    }

    @Test func goesOnWithoutTurningRound() {
        let before = Way(path: [point(east: 0), point(east: 300)])
        #expect(Way(path: [point(east: 300), point(east: 500)]).goesOn(after: before))
        #expect(Way(path: [point(east: 300), point(east: 300, north: 90)]).goesOn(after: before))
        #expect(!Way(path: [point(east: 300), point(east: 100)]).goesOn(after: before))
        // It is 6 meters past the corner, and would have to go back to it.
        #expect(!Way(path: [point(east: 300), point(east: 294), point(east: 294, north: 90)]).goesOn(after: before))
        // Forward at first, and then back the same way.
        #expect(!Way(path: [point(east: 300), point(east: 400), point(east: 100)]).goesOn(after: before))
        // Round a roundabout with a radius of 15 meters, and back.
        let ring = (0...12).map { step in
            let angle = Double(step) / 12 * 2 * .pi
            return point(east: 365 - 15 * cos(angle), north: -15 * sin(angle))
        }
        #expect(Way(path: [point(east: 300)] + ring + [point(east: 300, north: 3)]).goesOn(after: before))
    }

    @Test func findsPlacesToLeave() {
        let long = Way(path: [0, 10, 100, 110, 700, 2000].map { point(east: $0) }, turns: [1, 2, 3, 4])
        let expected = [100.0, 250, 600, 700, 1200, 2000]
        #expect(long.exits.count == expected.count)
        #expect(zip(long.exits, expected).allSatisfy { abs($0 - $1) < 0.01 })
        #expect(Way(path: [point(east: 0), point(east: 20)]).exits.isEmpty)
    }

    @Test func beginsWhereSomeoneIs() {
        let way = Way(path: [point(east: 0), point(east: 200)])
        #expect(abs(way.starting(near: point(east: 8, north: 2)).length - 192) < 0.01)
        // Too far away to be meant.
        #expect(way.starting(near: point(east: 8, north: 40)) == way)
        #expect(way.starting(near: point(east: -5)) == way)
        let moved = point(east: 100).moved(by: 50, toward: way.lastCourse)
        #expect(moved.distance(to: point(east: 150)) < 0.1)
    }

    @Test func noticesTurningOnTheSpot() {
        let back = Way(path: [point(east: 1000), point(east: 0)])
        let on = Way(path: [point(east: 1000), point(east: 1500), point(east: 1500, north: 20), point(east: 0, north: 20)])
        let left = Way(path: [point(east: 1000), point(east: 1000, north: 400)])
        #expect(back.turnsBack(after: way) && !on.turnsBack(after: way) && !left.turnsBack(after: way))
    }

    @Test func joinsAndReverses() {
        #expect(way.reversed.turns == [1, 2])
        #expect(way.reversed.reversed == way)
        let up = Way(path: [point(east: 1000), point(east: 1000, north: 500), point(east: 1000, north: 900)])
        let route = Route(along: [way, up], loop: (way: 1, point: 0))!
        #expect(abs(route.loopStart! - 1000) < 0.01 && route.isLoop)
    }
}

struct PaceTests {
    private func drive(_ ways: [Way], loop: (way: Int, point: Int)? = nil) -> Route {
        Route(along: ways, loop: loop, keepsLimits: true)!
    }

    /// Drives to the end and notes the distance, speed and time of every tenth of a second.
    private func record(_ playback: inout Playback, seconds: Double) -> [(position: Coordinate, speed: Double)] {
        var record: [(position: Coordinate, speed: Double)] = []
        for _ in 0..<Int(seconds * 10) where !playback.isFinished {
            playback.advance(by: 0.1)
            record.append((playback.position.coordinate, playback.speed * 3.6))
        }
        return record
    }

    /// 400 meters east, then north.
    private var corner: Route {
        drive([Way(path: [point(east: 0), point(east: 400), point(east: 400, north: 400)])])
    }

    @Test func slowsDownForACorner() {
        var playback = Playback(Trip(parts: [.init(route: corner, speed: 1)]))!
        let record = record(&playback, seconds: 200)
        #expect(playback.isFinished && playback.position.coordinate == corner.points.last)
        // At the corner about 20 km/h, and 50 km/h well before and after it.
        let turning = record.filter { $0.position.distance(to: point(east: 400)) < 7 }.map(\.speed)
        #expect(turning.min()! > 15 && turning.max()! < 25)
        for place in [point(east: 250), point(east: 400, north: 200)] {
            #expect(record.filter { $0.position.distance(to: place) < 20 }.allSatisfy { $0.speed > 45 })
        }
        #expect(record.map(\.speed).max()! < 50.01)
        #expect(record[0].speed < 1 && record.dropLast().last!.speed < 5)
        // Nobody is thrown out of the seat, and nothing jumps.
        for (a, b) in zip(record, record.dropFirst().dropLast()) {
            #expect(b.speed - a.speed < 0.7 && a.speed - b.speed < 1.2)
            #expect(a.position.distance(to: b.position) < 1.5)
        }
    }

    @Test func circlesARoundabout() {
        // A radius of 15 meters, with a point every 20 degrees.
        let circle = stride(from: 0.0, through: 360, by: 20).map { degrees -> Coordinate in
            let angle = degrees * .pi / 180
            return point(east: 200 + 15 - 15 * cos(angle), north: 15 * sin(angle))
        }
        let route = drive([Way(path: [point(east: 0), point(east: 200)]), Way(path: circle)], loop: (way: 1, point: 0))
        #expect(route.isLoop && abs(route.loopStart! - 200) < 0.1)
        var playback = Playback(Trip(parts: [.init(route: route, speed: 1, rounds: 5)]))!
        while playback.round < 2 { playback.advance(by: 0.1) }
        var speeds: [Double] = []
        while playback.round < 5 {
            playback.advance(by: 0.1)
            speeds.append(playback.speed * 3.6)
        }
        #expect(speeds.min()! > 17 && speeds.max()! < 30, "\(speeds.min()!) \(speeds.max()!)")
    }

    @Test func turnsRoundAtWalkingPace() {
        let there = Way(path: [point(east: 0), point(east: 203)])
        let back = Way(path: [point(east: 203), point(east: 0)])
        let trip = Trip(parts: [Trip.Part(route: Route(along: [there, back], keepsLimits: true)!, speed: 14)])
        var playback = Playback(trip)!
        var (steps, slow, last) = (0, 0, 0.0)
        while !playback.isFinished, steps < 200 {
            playback.advance(by: 1)
            steps += 1
            if abs(east(playback) - 203) < 5 {
                slow += 1
                #expect(playback.speed < 5.5)
            }
            if last > 0, playback.heading.turn(to: last) > 150 { #expect(playback.speed < 3) }
            last = playback.heading
        }
        // It takes a few seconds, but not half a minute.
        #expect(playback.isFinished && (5...14).contains(slow))
    }

    @Test func headsForTheNextStep() {
        let circle = (0...36).map { step in
            let angle = Double(step) * 10 * .pi / 180
            return point(east: 9 * cos(angle), north: 9 * sin(angle))
        }
        var playback = Playback(Trip(parts: [Trip.Part(route: Route(circle, loop: 0)!, speed: 5, rounds: nil)]))!
        for _ in 0..<60 {
            playback.advance(by: 1)
            let (here, heading) = (playback.position, playback.heading)
            func gap(_ course: Double) -> Double {
                let there = here.coordinate.moved(by: 5, toward: course)
                return abs(there.distance(to: point(east: 0)) - 9)
            }
            // What a map assumes until the next step stays on the road.
            #expect(gap(heading) < 0.35)
            #expect(gap(here.course) > 0.7)
        }
        // Someone who stands still keeps looking ahead.
        var end = Playback(Trip(parts: [Trip.Part(route: line, speed: 5)]))!
        end.advance(by: 60)
        #expect(end.isFinished && abs(end.heading - 90) < 0.001)
    }

    @Test func keepsToTheLimits() {
        // 1 kilometer at 50, 4 at 120, and 1 at 30.
        let way = Way(
            path: [0, 1000, 5000, 6000].map { point(east: $0) },
            limits: [Limit(point: 0, speed: 50 / 3.6), Limit(point: 1, speed: 120 / 3.6), Limit(point: 2, speed: 30 / 3.6)])
        for (way, isReversed) in [(way, false), (way.reversed, true)] {
            var playback = Playback(Trip(parts: [.init(route: drive([way]), speed: 1)]))!
            let expected = playback.remaining!.seconds
            let record = record(&playback, seconds: 1000)
            for (position, speed) in record {
                let east = position.longitude * degree
                let limit = east < 995 ? 50.0 : east < 5000 ? 120 : 30
                #expect(isReversed || speed < limit + 3)
            }
            #expect(record.map(\.speed).max()! > 119)
            #expect(abs(Double(record.count) / 10 - expected) < 25, "\(record.count) \(expected)")
        }
    }

    @Test func keepsLimitsWhenDivided() {
        let way = Way(
            path: [0, 100, 200, 300].map { point(east: $0) },
            limits: [Limit(point: 0, speed: 10), Limit(point: 1, speed: 20), Limit(point: 2, speed: 30)])
        #expect(way.reversed.limits.map(\.speed) == [30, 20, 10] && way.reversed.limits.map(\.point) == [0, 1, 2])
        #expect(way.reversed.reversed == way)
        let (before, after) = way.split(at: 150)
        #expect(before.limits.map(\.speed) == [10, 20] && after.limits.map(\.speed) == [20, 30])
        #expect((before + after).limits.map(\.point) == [0, 1, 3, 4])
        #expect(Way(path: way.path).limits == [Limit(point: 0, speed: Limit.usual)])
    }

    @Test func brakesForAStay() {
        let trip = Trip(parts: [
            .init(route: corner, speed: 1, stay: 30),
            .init(route: drive([Way(path: [point(east: 400, north: 400), point(east: 400, north: 900)])]), speed: 1),
        ])
        var playback = Playback(trip)!
        var last = 0.0
        while !playback.isStaying {
            last = playback.speed
            playback.advance(by: 0.1)
        }
        #expect(last < 1.5 && playback.speed == 0 && playback.index == 0)
        playback.advance(by: 30.5)
        #expect(playback.index == 1 && playback.speed > 0 && playback.speed < 1.5)
    }

    @Test func switchesOnTheWay() {
        // In the second round of a loop, whose line has to stay.
        let path = Way(path: square.points)
        var part = Trip.Part(route: Route(along: [path], loop: (way: 0, point: 0))!, speed: 10, rounds: nil)
        var playback = Playback(Trip(parts: [part]))!
        playback.advance(by: 45)
        let place = playback.position
        part.route = drive([path], loop: (way: 0, point: 0))
        playback.update(Trip(parts: [part]))
        #expect(playback.position == place && playback.followed == nil)
        playback.advance(by: 0.5)
        #expect(playback.speed > 0 && playback.speed < 1.5)
        part.route = Route(along: [path], loop: (way: 0, point: 0))!
        playback.update(Trip(parts: [part]))
        #expect(playback.speed == 10)
    }

    @Test func passesFromPartToPart() {
        // Straight on at 50, and then round a corner.
        let first = Trip.Part(route: drive([Way(path: [point(east: 0), point(east: 300)])]), speed: 1)
        for (next, range) in [(point(east: 600), 45.0...51), (point(east: 300, north: 300), 14.0...26)] {
            let second = Trip.Part(route: drive([Way(path: [point(east: 300), next])]), speed: 1)
            var playback = Playback(Trip(parts: [first, second]))!
            while playback.index == 0 { playback.advance(by: 0.1) }
            #expect(range.contains(playback.speed * 3.6), "\(playback.speed * 3.6)")
        }
    }

    @Test func keepsTheSpeedOnAnotherTrip() {
        var playback = Playback(Trip(parts: [.init(route: corner, speed: 1)]))!
        playback.advance(by: 15)
        let (speed, place) = (playback.speed, playback.position.coordinate)
        #expect(speed > 13 && !playback.place.isGoingBack && playback.place.distance > 100)
        let on = drive([Way(path: [place, point(east: 390), point(east: 390, north: -300)])])
        playback.change(to: Trip(parts: [.init(route: on, speed: 1)]))
        #expect(playback.position.coordinate == place && playback.speed == speed)
        playback.advance(by: 0.5)
        #expect(playback.position.coordinate.distance(to: place) < 8 && playback.speed > 12)
        playback.change(to: Trip(parts: []))
        #expect(playback.speed > 12)
    }

    @Test func leavesRoomToBrake() {
        var playback = Playback(Trip(parts: [.init(route: corner, speed: 1)]))!
        #expect(playback.lead == 10)
        playback.advance(by: 15)
        #expect(playback.lead > 70 && playback.lead < 100)
    }

    @Test func estimatesLimits() {
        func estimate(_ stretches: [Double], _ seconds: Double, _ hasHighways: Bool = false) -> [Double] {
            Limit.estimates(for: stretches, seconds: seconds, hasHighways: hasHighways).map { ($0 * 3.6).rounded() }
        }
        // Through a town, and from one town to another on a highway.
        #expect(estimate([300, 800, 250, 1000], 230).allSatisfy { (30...60).contains($0) })
        let long = estimate([500, 1200, 40_000, 800, 300], 1500, true)
        #expect((100...130).contains(long[2]) && long[0] < 70 && long[4] < 60, "\(long)")
        // A traffic jam or a wrong time doesn't lead to something absurd.
        for seconds in [0.0, 1, 100_000] {
            #expect(estimate([300, 40_000], seconds, true).allSatisfy { (30...130).contains($0) })
        }
        #expect(estimate([], 0).isEmpty)
    }
}

struct DriftTests {
    /// The speeds every half a second, in kilometers per hour.
    private func speeds(at speed: Double, isCar: Bool, seed: UInt64) -> [Double] {
        let limits = isCar ? [Limit(point: 0, speed: speed / 3.6)] : nil
        let route = Route([point(east: 0), point(east: 60_000)], limits: limits)!
        var playback = Playback(Trip(parts: [.init(route: route, speed: speed / 3.6)]), driftSeed: seed)!
        // Until the car is at its speed.
        playback.advance(by: 40)
        return (0..<1200).map { _ in
            playback.advance(by: 0.5)
            return playback.speed * 3.6
        }
    }

    @Test(arguments: [(40.0, true, 2.7), (40, false, 2.7), (6, false, 0.4), (90, true, 1.01), (130, true, 1.01)])
    func variesTheSpeed(_ speed: Double, _ isCar: Bool, _ most: Double) {
        for seed in UInt64(1)...5 {
            let speeds = speeds(at: speed, isCar: isCar, seed: seed)
            #expect(speeds.allSatisfy { abs($0 - speed) <= most })
            #expect(speeds.max()! - speeds.min()! > most)
            // Neither faster nor slower on the whole, and nothing sudden.
            #expect(abs(speeds.reduce(0, +) / 1200 - speed) < most / 4)
            #expect(zip(speeds, speeds.dropFirst()).allSatisfy { abs($0 - $1) < most / 2 })
        }
    }

    @Test func showsManySpeedsInTown() {
        let shown = Set(speeds(at: 40, isCar: true, seed: 1).map { Int($0.rounded()) })
        #expect(shown.isSuperset(of: [38, 39, 40, 41, 42]) && shown.isSubset(of: Set(37...43)))
    }

    @Test func isTheSameForACopy() {
        let route = Route([point(east: 0), point(east: 5000)])!
        let trip = Trip(parts: [.init(route: route, speed: 10)])
        var playback = Playback(trip, driftSeed: 7)!
        for _ in 0..<50 {
            var copy = playback
            copy.advance(by: 0.5)
            playback.advance(by: 0.5)
            #expect(copy == playback)
        }
        let speed = playback.speed
        playback.change(to: trip)
        #expect(playback.speed == speed && speed != 10)
        playback.advance(by: 600)
        #expect(playback.isFinished)
    }
}
