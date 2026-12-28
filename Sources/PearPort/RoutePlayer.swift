import Foundation
import Observation
import PearPortKit

/// Moves the iPhone along a trip, also while other apps are in front.
@MainActor @Observable
final class RoutePlayer {
    enum State { case idle, playing, paused }

    private(set) var state = State.idle
    /// Changes with every step.
    private(set) var playback: Playback? {
        didSet {
            if playback?.part.id != part { part = playback?.part.id }
        }
    }
    /// The part it is on. Separate, because it changes rarely.
    private(set) var part: Trip.Part.ID?

    @ObservationIgnored private let simulator: Simulator
    /// Belongs to the steps that are running, so that older ones stop.
    @ObservationIgnored private var run: UUID?
    /// The latest version, which can change at any moment.
    @ObservationIgnored private var trip: Trip?

    init(simulator: Simulator) {
        self.simulator = simulator
    }

    /// Starts a trip, or goes on after a pause or after the end.
    func play(_ trip: Trip) async {
        self.trip = trip
        guard state != .playing, var next = playback ?? Playback(trip, driftSeed: .random(in: .min ... .max)) else { return }
        next.update(trip)
        next.goOn()

        // Setting the location switches automation on if that is needed. Steps don't.
        let place = Place(next.position.coordinate.onMap, name: "Route")
        guard await simulator.teleport(to: place) else { return }
        // It can have changed in the meantime.
        if let trip = self.trip { next.update(trip) }
        playback = next
        state = .playing
        Log.write("Route started")
        await move()
    }

    /// Takes over changes on the way.
    func update(_ trip: Trip?) {
        guard let trip else { return }
        self.trip = trip
        playback?.update(trip)
    }

    /// Goes on with another trip from here. Without one, it ends.
    func change(to trip: Trip?) {
        guard let trip else { return stay() }
        self.trip = trip
        playback?.change(to: trip)
        Log.write("Course changed")
    }

    /// Goes on with the next part after this round.
    func moveOn() { playback?.moveOn() }

    func pause() {
        guard state == .playing else { return }
        run = nil
        state = .paused
        if let position = playback?.position { simulator.arrive(at: position) }
        Log.write("Route paused")
    }

    /// Ends the route and stays there.
    func stay() {
        let position = playback?.position
        reset()
        if let position { simulator.arrive(at: position) }
        Log.write("Route ended")
    }

    /// Forgets the route. The location stays unless the simulator is stopped, too.
    func reset() {
        run = nil
        state = .idle
        playback = nil
    }

    private func move() async {
        let run = UUID()
        self.run = run
        let clock = ContinuousClock()
        var last = clock.now
        var sent: Route.Position?
        while true {
            try? await Task.sleep(for: .seconds(Beat.delay(after: .now)), tolerance: .milliseconds(20))
            guard self.run == run, var next = playback else { return }
            let now = clock.now
            // After a longer break, go on from here instead of jumping ahead.
            let seconds = min((now - last) / .seconds(1), 5)
            next.advance(by: seconds)
            last = now
            do {
                // Nothing to send while it waits, once it stands there.
                if next.position != sent || next.speed > 0 {
                    guard try await simulator.step(
                        to: next.position.coordinate, course: next.heading, speed: next.speed) else {
                        if self.run == run { reset() }
                        return
                    }
                    sent = next.speed > 0 ? nil : next.position
                }
            } catch {
                guard self.run == run else { return }
                Log.write("Route: \(error.localizedDescription)")
                simulator.show(error)
                if simulator.place == nil { reset() } else { pause() }
                return
            }
            guard self.run == run else { return }
            // The same step again, because the trip can have changed in the meantime.
            playback?.advance(by: seconds)
            if let playback, playback.isFinished {
                self.run = nil
                state = .idle
                simulator.arrive(at: playback.position)
                Log.write("Route finished")
                return
            }
        }
    }
}
