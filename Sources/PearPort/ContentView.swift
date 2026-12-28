import MapKit
import SwiftUI

/// The map, with a sheet over it and buttons that follow the sheet.
struct ContentView: View {
    @State private var map = MapController()
    @State private var simulator = Simulator()
    @State private var position = SheetPosition()

    var body: some View {
        MapView(controller: map)
            .ignoresSafeArea()
            .overlay { FloatingControls(map: map, simulator: simulator, position: position) }
            .sheet(isPresented: .constant(true)) {
                PlaceSheet(map: map, simulator: simulator, position: position)
            }
            .onAppear {
                map.coveredFraction = SheetPosition.middle
                map.pinMoved = { old, new in Task { await simulator.follow(from: old, to: new) } }
            }
            .sensoryFeedback(.impact, trigger: map.pinsDropped)
            // The name can be found before or after the location is set.
            .onChange(of: map.selection) { simulator.update(map.selection) }
            .onChange(of: simulator.place) { simulator.update(map.selection) }
            .sensoryFeedback(trigger: simulator.place) { old, new in
                guard let new else { return .impact(weight: .light) }
                return new.isSamePoint(as: old) ? nil : .success
            }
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
