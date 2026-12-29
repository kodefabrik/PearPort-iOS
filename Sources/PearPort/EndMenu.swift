import SwiftUI

/// The two ways to end a trip. A menu, because the wrong one can't be undone.
struct EndMenu<Label: View>: View {
    let map: MapController
    let planner: RoutePlanner
    let player: RoutePlayer
    let simulator: Simulator
    @ViewBuilder let label: Label

    var body: some View {
        Menu {
            // Then everything looks as if someone had teleported there.
            Button("Stay Here", systemImage: "mappin.and.ellipse") {
                player.stay()
                planner.close()
                if let place = simulator.place { map.selectInView(place) }
            }
            Button("Back to Real Location", systemImage: "location.fill") {
                player.reset()
                Task { await simulator.stop() }
            }
        } label: {
            label
        }
        .menuStyle(.button)
        .buttonStyle(.borderedProminent)
        .tint(.red)
    }
}
