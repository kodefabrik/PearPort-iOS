import Foundation
import Observation
import PearPortKit

/// Moves the iPhone along a route, also while other apps are in front.
@MainActor @Observable
final class RoutePlayer {
    enum State { case idle, playing, paused }

    private(set) var state = State.idle
    /// Changes with every step.
    private(set) var playback: Playback?

    @ObservationIgnored private let simulator: Simulator
    /// Belongs to the steps that are running, so that older ones stop.
    @ObservationIgnored private var run: UUID?

    init(simulator: Simulator) {
        self.simulator = simulator
    }

    /// Starts a route, or goes on after a pause or after the end.
    func play(_ route: Route, wayBack: Route?, speed: Double, repeats: Bool) async {
        guard state != .playing else { return }
        if playback?.route != route { playback = Playback(route: route, speed: speed, repeats: repeats) }
        change(wayBack: wayBack, speed: speed, repeats: repeats)
        playback?.restart()
        guard let start = playback?.position else { return }

        // Setting the location switches automation on if that is needed. Steps don't.
        let place = Place(start.coordinate.onMap, name: "Route")
        guard await simulator.teleport(to: place) else { return }
        state = .playing
        Log.write("Route started")
        await move()
    }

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

    func change(wayBack: Route?, speed: Double, repeats: Bool) {
        guard let route = playback?.route else { return }
        playback?.wayBack = wayBack ?? route.reversed
        playback?.speed = speed
        playback?.repeats = repeats
    }

    private func move() async {
        let run = UUID()
        self.run = run
        let clock = ContinuousClock()
        var last = clock.now
        while true {
            try? await Task.sleep(for: .milliseconds(500))
            guard self.run == run, var playback else { return }
            let now = clock.now
            // After a longer break, go on from here instead of jumping ahead.
            playback.advance(by: min((now - last) / .seconds(1), 5))
            last = now
            do {
                guard try await simulator.step(to: playback.position, speed: playback.speed) else {
                    if self.run == run { reset() }
                    return
                }
            } catch {
                guard self.run == run else { return }
                Log.write("Route: \(error.localizedDescription)")
                simulator.show(error)
                if simulator.place == nil { reset() } else { pause() }
                return
            }
            guard self.run == run else { return }
            // These can have changed during the step.
            if let current = self.playback {
                playback.wayBack = current.wayBack
                playback.speed = current.speed
                playback.repeats = current.repeats
            }
            self.playback = playback
            if playback.isFinished {
                self.run = nil
                state = .idle
                simulator.arrive(at: playback.position)
                Log.write("Route finished")
                return
            }
        }
    }
}
