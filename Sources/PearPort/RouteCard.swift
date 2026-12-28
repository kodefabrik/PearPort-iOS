import CoreTransferable
import PearPortKit
import SwiftUI

/// The route on the map: how to travel, and the buttons to move along it.
struct RouteCard: View {
    @Bindable var planner: RoutePlanner
    let player: RoutePlayer
    let simulator: Simulator

    @State private var isPreparing = false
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
            let left = RouteText.describe(playback.remaining, speed: playback.speed)
            return player.state == .paused ? "Paused, \(left) left" : "\(left) left"
        }
        if planner.isSearching { return "Finding the way" }
        if planner.start == nil { return "Tap the map to set the start" }
        guard let route = planner.route else { return "Tap the map to add points" }
        return RouteText.describe(route.length, speed: planner.speed)
    }

    // MARK: Actions

    private var actions: some View {
        HStack(spacing: 8) {
            if player.state == .playing {
                ActionTile("Pause", systemImage: "pause.fill") { player.pause() }
            } else {
                ActionTile(
                    startTitle, systemImage: "play.fill",
                    activity: isPreparing ? "Preparing" : simulator.activity
                ) { await play() }
                .disabled(planner.route == nil && !isPreparing)
            }
            if isActive {
                ActionTile("Stay Here", systemImage: "mappin.and.ellipse", isMain: false) {
                    player.stay()
                    await updateOrigin()
                }
                ActionTile("Stop", systemImage: "stop.fill", color: .red) {
                    player.reset()
                    await simulator.stop()
                }
            }
        }
    }

    private func play() async {
        if player.playback?.route != planner.route {
            isPreparing = true
            defer { isPreparing = false }
            guard await updateOrigin() else {
                simulator.problem = .unknownLocation
                return
            }
            // The way from a new origin takes a moment to find.
            while planner.isSearching { try? await Task.sleep(for: .milliseconds(100)) }
        }
        guard let route = planner.route else { return }
        await player.play(
            route, wayBack: planner.wayBack, speed: planner.speed, repeats: planner.repeats)
    }

    /// Lets the route begin at the current location if it changed in the meantime. Returns
    /// false if that location is unknown.
    @discardableResult
    private func updateOrigin() async -> Bool {
        guard planner.hasOrigin else { return true }
        let here = await simulator.whereabouts()
        // Closed or changed in the meantime.
        guard planner.hasOrigin, let start = planner.start else { return true }
        guard let here else { return false }
        if here.distance(to: start) > 50 { planner.setOrigin(here) }
        return true
    }

    private var hasOrigin: Binding<Bool> {
        Binding {
            planner.hasOrigin
        } set: { isOn in
            guard isOn else { return planner.setOrigin(nil) }
            isPreparing = true
            Task {
                defer { isPreparing = false }
                let here = await simulator.whereabouts()
                // Closed in the meantime.
                guard planner.isOpen else { return }
                planner.setOrigin(here)
                if here == nil { simulator.problem = .unknownLocation }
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
                ) {
                    // On the way, only the speed changes.
                    planner.choose(travel, keepsRoute: isActive)
                }
                .accessibilityLabel(travel.rawValue.capitalized)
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
            Toggle(isOn: hasOrigin) {
                Text("From My Location")
                Text(planner.hasOrigin ? "Travels to the first point" : "Jumps to the first point")
            }
            .padding(.vertical, 10)
            .disabled(isActive || isPreparing)
            Divider()
            Toggle("Follow Roads", isOn: $planner.followsRoads)
                .padding(.vertical, 12)
                .disabled(isActive)
            Divider()
            Toggle(isOn: $planner.repeats) {
                Text("Repeat")
                Text(planner.route?.isLoop == true ? "Goes round the loop" : "Goes there and back")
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
                Hint("Stay Here ends the route and keeps the location. Stop brings the real location back.",
                     systemImage: "mappin.and.ellipse")
                Hint("The text about automation stays while the route is moving. Holding both volume "
                        + "buttons hides it and pauses the route.", systemImage: "eye.slash")
                Hint("Keep PearPort open in the background. Swiping it away brings the real location back.",
                     systemImage: "rectangle.stack")
            } else if planner.route?.isLoop == false {
                Hint("For a loop, tap one of the earlier points. With Repeat, it goes round from there "
                        + "without end.", systemImage: "arrow.triangle.2.circlepath")
            }
        }
    }
}

private struct SpeedTile: View {
    let symbol: String
    let text: String
    let isSelected: Bool
    let select: () -> Void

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
