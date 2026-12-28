import CoreTransferable
import PearPortKit
import SwiftUI

/// The route on the map: how to travel, and the buttons to move along it.
struct RouteCard: View {
    @Bindable var planner: RoutePlanner
    let player: RoutePlayer
    let simulator: Simulator

    @State private var isTypingSpeed = false
    @State private var speedText = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if isActive, let playback = player.playback {
                    ProgressView(value: min(max(playback.progress, 0), 1))
                }
                actions
                speeds
                options
                hints
            }
            .padding(.horizontal, 16)
            .padding(.top, 20)
            .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaBar(edge: .top, spacing: 0) { header }
        .alert("Custom Speed", isPresented: $isTypingSpeed) {
            TextField("km/h", text: $speedText).keyboardType(.decimalPad)
            Button("Set", action: setSpeed)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("In kilometers per hour, up to 15000.")
        }
    }

    private var isActive: Bool { player.state != .idle }

    // MARK: Header

    private var header: some View {
        CardHeader(title: title, subtitle: subtitle) {
            if let route = planner.route, !isActive {
                ShareLink(item: RouteFile(route: route), preview: SharePreview("Route")) {
                    RoundIcon("square.and.arrow.up")
                }
                .accessibilityLabel("Export")
            } else {
                Color.clear
            }
        } trailing: {
            if isActive {
                Color.clear
            } else {
                Button {
                    planner.close()
                    player.reset()
                } label: {
                    RoundIcon("xmark")
                }
                .accessibilityLabel("Close")
            }
        }
    }

    private var title: String {
        guard let route = planner.route else { return "New Route" }
        return route.isLoop ? "Loop" : "Route"
    }

    private var subtitle: String {
        if isActive, let playback = player.playback {
            let state = player.state == .paused ? "Paused, " : ""
            return state + "\(RouteText.describe(playback.remaining, speed: playback.speed)) left"
        }
        if planner.isSearching { return "Finding the way" }
        if planner.isEmpty { return "Tap the map to set the start" }
        guard let route = planner.route else { return "Tap the map to add points" }
        return RouteText.describe(route.length, speed: planner.speed)
    }

    // MARK: Actions

    private var actions: some View {
        HStack(spacing: 8) {
            if player.state == .playing {
                ActionTile("Pause", systemImage: "pause.fill") { player.pause() }
            } else {
                ActionTile(startTitle, systemImage: "play.fill", activity: simulator.activity) {
                    guard let route = planner.route else { return }
                    await player.play(route, speed: planner.speed, repeats: planner.repeats)
                }
                .disabled(planner.route == nil)
            }
            if isActive {
                ActionTile("Stop", systemImage: "stop.fill", color: .red) {
                    player.reset()
                    await simulator.stop()
                }
            }
        }
    }

    private var startTitle: String {
        if player.state == .paused { return "Continue" }
        guard let playback = player.playback, playback.route == planner.route else { return "Start" }
        return playback.route.isLoop ? "Start Again" : "Go Back"
    }

    // MARK: Speed

    private var speeds: some View {
        HStack(spacing: 8) {
            ForEach(Travel.allCases, id: \.self) { travel in
                SpeedTile(
                    symbol: travel.symbol, text: RouteText.speed(travel.kilometersPerHour),
                    isSelected: planner.customSpeed == nil && planner.travel == travel
                ) { planner.travel = travel }
                .accessibilityLabel(travel.rawValue.capitalized)
                .disabled(isActive && planner.needsOtherRoads(for: travel))
            }
            SpeedTile(
                symbol: "speedometer", text: planner.customSpeed.map(RouteText.speed) ?? "Custom",
                isSelected: planner.customSpeed != nil
            ) {
                speedText = ""
                isTypingSpeed = true
            }
            .accessibilityLabel("Custom Speed")
        }
    }

    private func setSpeed() {
        guard let speed = Double(speedText.replacing(",", with: ".")), speed > 0 else { return }
        let limits = Travel.customSpeeds
        planner.customSpeed = min(max(speed, limits.lowerBound), limits.upperBound)
    }

    // MARK: Options

    private var options: some View {
        VStack(spacing: 0) {
            Toggle("Follow Roads", isOn: $planner.followsRoads)
                .padding(.vertical, 10)
                .disabled(isActive)
            Divider()
            Toggle(isOn: $planner.repeats) {
                Text("Repeat")
                Text(planner.route?.isLoop == true ? "Goes round again" : "Goes there and back")
            }
            .padding(.vertical, 10)
        }
        .padding(.horizontal, 16)
        .background(.fill.quaternary, in: .rect(cornerRadius: 20))
    }

    private var hints: some View {
        VStack(alignment: .leading, spacing: 10) {
            if planner.hasMissingRoad {
                Hint("No road was found for a part of the route. It's a straight line there.",
                     systemImage: "exclamationmark.triangle")
            }
            if isActive {
                Hint("The text about automation stays while the route is moving. Holding both volume "
                        + "buttons hides it and pauses the route.", systemImage: "eye.slash")
                Hint("Keep PearPort open in the background. Swiping it away brings the real location back.",
                     systemImage: "rectangle.stack")
            } else if planner.legs.count > 1, planner.route?.isLoop == false {
                Hint("Tap the first point to close the route to a loop.", systemImage: "arrow.triangle.2.circlepath")
            }
        }
    }
}

private struct SpeedTile: View {
    let symbol: String
    let text: String
    let isSelected: Bool
    let select: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: select) {
            VStack(spacing: 3) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .frame(height: 20)
                Text(text)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .background(
                isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.fill.quaternary),
                in: .rect(cornerRadius: 16))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.4)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Lengths, times and speeds the way they are shown everywhere.
enum RouteText {
    static func distance(_ meters: Double) -> String {
        Measurement(value: meters, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .road))
    }

    static func speed(_ kilometersPerHour: Double) -> String {
        "\(kilometersPerHour.formatted(.number.precision(.fractionLength(0...1)).grouping(.never))) km/h"
    }

    /// The length, and how long it takes at this speed.
    static func describe(_ meters: Double, speed: Double) -> String {
        let seconds = Duration.seconds((meters / max(speed, 0.1)).rounded())
        let units: Set<Duration.UnitsFormatStyle.Unit> =
            seconds < .seconds(60) ? [.seconds] : [.days, .hours, .minutes]
        let time = seconds.formatted(.units(allowed: units, width: .abbreviated))
        return "\(distance(meters)), \(time)"
    }
}

extension Travel {
    var symbol: String {
        switch self {
        case .walk: "figure.walk"
        case .run: "figure.run"
        case .ride: "bicycle"
        case .drive: "car.fill"
        }
    }
}

/// The route as a file for PearPort on the desktop, and for other map apps.
private struct RouteFile: Transferable {
    let route: Route

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .geoJSON) { try GeoJSON.data(for: $0.route.points) }
            .suggestedFileName("Route.geojson")
    }
}
