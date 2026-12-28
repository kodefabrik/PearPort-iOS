import MapKit
import SwiftUI

/// The map, with a sheet over it and buttons that follow the sheet.
struct ContentView: View {
    @State private var map = MapController()
    @State private var planner = RoutePlanner()
    @State private var position = SheetPosition()
    @State private var simulator: Simulator
    @State private var player: RoutePlayer

    init() {
        let simulator = Simulator()
        _simulator = State(initialValue: simulator)
        _player = State(initialValue: RoutePlayer(simulator: simulator))
    }

    var body: some View {
        MapView(controller: map)
            .ignoresSafeArea()
            .overlay {
                FloatingControls(
                    map: map, simulator: simulator, planner: planner, player: player, position: position)
            }
            .sheet(isPresented: .constant(true)) {
                PlaceSheet(
                    map: map, simulator: simulator, planner: planner, player: player, position: position)
            }
            .onAppear(perform: connect)
            // The name can be found before or after the location is set.
            .onChange(of: map.selection) { simulator.update(map.selection) }
            .onChange(of: simulator.place) { simulator.update(map.selection) }
            .modifier(RouteChanges(map: map, simulator: simulator, planner: planner, player: player))
            .sensoryFeedback(.impact, trigger: map.pinsDropped)
            .sensoryFeedback(trigger: simulator.place) { old, new in
                guard let new else { return .impact(weight: .light) }
                return new.isSamePoint(as: old) ? nil : .success
            }
    }

    private func connect() {
        map.coveredFraction = SheetPosition.middle
        map.pinMoved = { old, new in Task { await simulator.follow(from: old, to: new) } }
        map.tapped = { planner.add($0) }
    }
}

/// Passes changes of the route on to the map and to the player.
private struct RouteChanges: ViewModifier {
    let map: MapController
    let simulator: Simulator
    let planner: RoutePlanner
    let player: RoutePlayer

    func body(content: Content) -> some View {
        content
            .onChange(of: planner.isOpen) { map.hasRoute = planner.isOpen }
            .onChange(of: planner.isOpen && player.state == .idle) { _, isDrawing in
                map.isDrawing = isDrawing
            }
            .onChange(of: planner.start, draw)
            .onChange(of: planner.legs, draw)
            .onChange(of: planner.speed) { updatePlayer() }
            .onChange(of: planner.repeats) { updatePlayer() }
            .onChange(of: planner.wayBack) { updatePlayer() }
            .onChange(of: simulator.place == nil) { _, isGone in
                guard isGone else { return }
                player.reset()
                map.forgetReportedLocation()
            }
            .sensoryFeedback(.selection, trigger: planner.legs.count)
    }

    private func draw() {
        map.draw(planner.legs, from: planner.start, loopLeg: planner.loopLeg)
    }

    private func updatePlayer() {
        player.change(wayBack: planner.wayBack, speed: planner.speed, repeats: planner.repeats)
    }
}

private struct MapView: UIViewRepresentable {
    let controller: MapController

    func makeUIView(context: Context) -> MKMapView { controller.view }
    func updateUIView(_ view: MKMapView, context: Context) {}
}

/// Where the sheet is. Separate from the views, because it changes with every frame of a
/// drag and only the floating buttons need it.
@MainActor @Observable
final class SheetPosition {
    /// The middle height, as a part of the screen.
    static let middle = 0.45

    /// The upper edge of the sheet on the screen.
    var top = CGFloat.infinity
}
