import MapKit
import SwiftUI

/// The map, with a sheet over it and buttons that follow the sheet.
struct ContentView: View {
    @State private var map = MapController()
    @State private var search = PlaceSearch()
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
                    map: map, search: search, simulator: simulator, planner: planner, player: player,
                    position: position)
            }
            .overlay(alignment: .topLeading) {
                Wordmark(style: map.style)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .padding(.leading, 22)
            }
            .sheet(isPresented: .constant(true)) {
                PlaceSheet(
                    map: map, search: search, simulator: simulator, planner: planner, player: player,
                    position: position)
            }
            .onAppear(perform: connect)
            // The name can be found before or after the location is set.
            .onChange(of: map.selection) { simulator.update(map.selection) }
            .onChange(of: simulator.place) { simulator.update(map.selection) }
            .modifier(RouteChanges(
                map: map, search: search, simulator: simulator, planner: planner, player: player))
            .sensoryFeedback(.impact, trigger: map.pinsDropped)
            .sensoryFeedback(trigger: simulator.place) { old, new in
                guard let new else { return .impact(weight: .light) }
                return new.isSamePoint(as: old) ? nil : .success
            }
    }

    private func connect() {
        map.coveredFraction = SheetPosition.middle
        map.pinMoved = { old, new in Task { await simulator.follow(from: old, to: new) } }
        map.tapped = { planner.add($0, tolerance: $1) }
        planner.playback = { player.playback }
    }
}

/// Passes changes of the trip on to the map and to the player.
private struct RouteChanges: ViewModifier {
    let map: MapController
    let search: PlaceSearch
    let simulator: Simulator
    let planner: RoutePlanner
    let player: RoutePlayer

    /// Whether a tap on the map adds a point. Not while something else is in front.
    private var isDrawing: Bool {
        planner.isOpen && (player.state != .playing || planner.isEditing)
            && map.selection == nil && !search.isInFront
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: planner.isOpen) { map.hasRoute = planner.isOpen }
            .onChange(of: isDrawing) { map.isDrawing = isDrawing }
            .onChange(of: planner.drawing) { map.draw(planner.drawing) }
            .onChange(of: planner.trip) { player.update(planner.trip) }
            .onChange(of: player.part) { planner.follow(player.part) }
            .onChange(of: player.state) { planner.isEditing = false }
            .onChange(of: simulator.place == nil) { _, isGone in
                guard isGone else { return }
                player.reset()
                map.forgetReportedLocation()
            }
            .sensoryFeedback(.selection, trigger: planner.stops)
            .sensoryFeedback(.error, trigger: planner.refusals)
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
