import PearPortKit
import SwiftUI

/// A selected place, laid out like the one in Apple Maps, with the button that moves
/// the iPhone there.
struct PlaceCard: View {
    let place: Place
    let map: MapController
    let simulator: Simulator
    /// Whether it is in front of a route, which can go on to this place.
    let hasRoute: Bool
    let teleport: () async -> Void
    let startRoute: () async -> Void
    let addToRoute: () -> Void

    @State private var isLocating = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                actions
                hints
                details
            }
            .padding(.horizontal, 16)
            .padding(.top, 20)
            .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaBar(edge: .top, spacing: 0) { header }
    }

    private var isSet: Bool { place.isSamePoint(as: simulator.place) }

    // MARK: Header

    private var header: some View {
        CardHeader(title: place.title, subtitle: subtitle) {
            ShareLink(item: place.link) { RoundIcon("square.and.arrow.up") }
                .accessibilityLabel("Share")
        } trailing: {
            Button { map.deselect() } label: { RoundIcon("xmark") }
                .accessibilityLabel("Close")
        }
    }

    private var subtitle: String? {
        if isSet { return "Location of this iPhone" }
        guard let here = simulator.knownLocation else { return nil }
        let meters = here.distance(to: Coordinate(place.coordinate))
        return meters > 20 ? "\(RouteText.distance(meters)) away" : nil
    }

    // MARK: Action

    private var actions: some View {
        HStack(spacing: 8) {
            if hasRoute {
                ActionTile("Add to Route", systemImage: "plus") { addToRoute() }
                    .disabled(simulator.activity != nil)
            }
            if isSet {
                ActionTile("Stop", systemImage: "stop.fill", color: .red) { await simulator.stop() }
            } else {
                // Ends the route, so it isn't the main button then.
                ActionTile(
                    "Teleport", systemImage: "location.fill", isMain: !hasRoute, activity: simulator.activity
                ) { await teleport() }
            }
            if !hasRoute {
                ActionTile(
                    "Route", systemImage: "arrow.triangle.turn.up.right.diamond.fill", isMain: false,
                    activity: isLocating ? "Locating" : nil
                ) {
                    isLocating = true
                    await startRoute()
                    isLocating = false
                }
                .disabled(simulator.activity != nil)
            }
        }
    }

    // MARK: Text

    @ViewBuilder private var hints: some View {
        if isSet {
            VStack(alignment: .leading, spacing: 10) {
                Hint("To hide the text about automation, hold both volume buttons. The location stays.",
                     systemImage: "eye.slash")
                Hint("Keep PearPort open in the background. Swiping it away brings the real location back.",
                     systemImage: "rectangle.stack")
            }
        } else if hasRoute {
            Hint("Teleporting ends your route.", systemImage: "info.circle")
        } else if place.name == nil {
            Hint("To move the pin, hold it for a moment and drag it.", systemImage: "hand.draw")
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Details")
                .font(.title3.bold())
                .accessibilityAddTraits(.isHeader)
            if let address = place.address {
                row("Address", address)
                Divider()
            }
            row("Coordinates", place.coordinateText)
            if let time = localTime {
                Divider()
                row("Local Time", time)
                if !isSet {
                    Text("The iPhone's clock and alarms may change to this time.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Text(title)
                .foregroundStyle(.secondary)
            Text(value)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    /// The time at the place, if it differs from the iPhone's.
    private var localTime: String? {
        guard let zone = place.timeZone,
            zone.secondsFromGMT() != TimeZone.autoupdatingCurrent.secondsFromGMT()
        else { return nil }
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = zone
        return Date.now.formatted(style)
    }
}
