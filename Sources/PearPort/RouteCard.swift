import PearPortKit
import SwiftUI

/// The trip on the map: its parts, how to travel, and the buttons to move along it.
struct RouteCard: View {
    @Bindable var planner: RoutePlanner
    let player: RoutePlayer
    let simulator: Simulator

    @State private var isPreparing = false
    @State private var typing: Typing?
    @State private var text = ""

    /// What is typed into the alert.
    private enum Typing { case speed, stay }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if isActive, let playback = player.playback {
                    ProgressView(value: playback.progress)
                }
                actions
                parts
                VStack(alignment: .leading, spacing: 12) {
                    if planner.parts.count > 1 {
                        Text("Part \(planner.selectedIndex + 1)").font(.headline)
                    }
                    Group {
                        speeds
                        partOptions
                    }
                    .disabled(planner.isSelectionOver)
                    .opacity(planner.isSelectionOver ? 0.4 : 1)
                }
                tripOptions
                hints
            }
            .padding(.horizontal, 16)
            .padding(.top, 20)
            .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaBar(edge: .top, spacing: 0) { header }
        .animation(.smooth(duration: 0.25), value: planner.parts.count)
        .alert(
            typing == .stay ? "Wait at the End" : "Custom Speed",
            isPresented: Binding { typing != nil } set: { if !$0 { typing = nil } },
            presenting: typing
        ) { typing in
            TextField(typing == .stay ? "Minutes" : "km/h", text: $text).keyboardType(.decimalPad)
            Button("Set") { set(typing) }
            Button("Cancel", role: .cancel) {}
        } message: { typing in
            Text(typing == .stay ? "In minutes." : "In kilometers per hour, up to 15000.")
        }
    }

    private var isActive: Bool { player.state != .idle }

    // MARK: Header

    private var header: some View {
        CardHeader(title: title, subtitle: subtitle) {
            if let trip = planner.trip, !isActive {
                ShareLink(item: RouteFile(trip: trip), preview: SharePreview("Route")) {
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
        guard let trip = planner.trip else { return "New Route" }
        if trip.parts.count > 1 { return "Trip" }
        return trip.parts[0].route.isLoop ? "Loop" : "Route"
    }

    private var subtitle: String {
        if planner.isSearching { return "Finding the way" }
        if isActive, let playback = player.playback {
            let left = playback.remaining.map { "\(RouteText.describe($0)) left" } ?? "no end"
            if player.state == .paused { return "Paused, \(left)" }
            if playback.isStaying { return "Waiting \(RouteText.time(playback.waiting)), \(left)" }
            return left == "no end" ? "Goes on without end" : left
        }
        if planner.start == nil { return "Tap the map to set the start" }
        guard let trip = planner.trip else { return "Tap the map to add points" }
        return trip.extent.map(RouteText.describe) ?? "Goes on without end"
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
                .disabled(planner.trip == nil && !isPreparing)
            }
            if isActive {
                if player.playback?.canMoveOn == true {
                    ActionTile("Next", systemImage: "forward.end.fill", isMain: false) { player.moveOn() }
                }
                ActionTile("Stay Here", systemImage: "mappin.and.ellipse", isMain: false) {
                    player.stay()
                    await updateOrigin()
                }
                ActionTile("Stop", systemImage: "stop.fill", color: .red) {
                    player.reset()
                    await simulator.stop()
                }
            } else if player.playback != nil {
                ActionTile("Start Over", systemImage: "arrow.counterclockwise", isMain: false) {
                    player.reset()
                    await play()
                }
            }
        }
    }

    private var startTitle: String {
        guard let playback = player.playback else { return "Start" }
        if player.state == .paused || playback.hasMore { return "Continue" }
        return playback.part.route.isLoop ? "Start Again" : "Go Back"
    }

    private func play() async {
        if let trip = await preparedTrip() { await player.play(trip) }
    }

    /// Waits until the way is found, from the current location if the trip begins there.
    private func preparedTrip() async -> Trip? {
        isPreparing = true
        defer { isPreparing = false }
        if player.playback == nil {
            guard await updateOrigin() else {
                simulator.problem = .unknownLocation
                return nil
            }
        }
        while planner.isSearching { try? await Task.sleep(for: .milliseconds(100)) }
        return planner.trip
    }

    /// Lets the trip begin at the current location if it changed in the meantime. Returns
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

    // MARK: Parts

    @ViewBuilder private var parts: some View {
        if planner.canAddPart || planner.parts.count > 1 {
            VStack(spacing: 0) {
                if planner.parts.count > 1 {
                    ForEach(Array(planner.parts.enumerated()), id: \.element.id) { index, part in
                        PartRow(
                            number: index + 1, part: part, isSelected: part.id == planner.selected.id,
                            isCurrent: part.id == player.part
                        ) { planner.selection = part.id }
                        Divider().padding(.leading, 56)
                    }
                }
                AddPartRow { planner.addPart() }
                    .disabled(!planner.canAddPart || (player.state == .playing && !planner.isEditing))
            }
            .background(.fill.quaternary, in: .rect(cornerRadius: 20))
            .clipShape(.rect(cornerRadius: 20))
        }
    }

    // MARK: Speed

    private var speeds: some View {
        HStack(spacing: 8) {
            ForEach(Travel.allCases, id: \.self) { travel in
                SpeedTile(
                    symbol: travel.symbol, text: speedText(for: travel),
                    isSelected: planner.customSpeed == nil && planner.selected.travel == travel
                ) { planner.choose(travel) }
                .accessibilityLabel(travel.rawValue.capitalized)
            }
            SpeedTile(
                symbol: "speedometer", text: planner.customSpeed.map(RouteText.speed) ?? "Custom",
                isSelected: planner.customSpeed != nil
            ) { type(.speed) }
            .accessibilityLabel("Custom Speed")
        }
    }

    /// The usual speed, or that of the car right now if it keeps to the limits.
    private func speedText(for travel: Travel) -> String {
        guard travel == .drive, planner.selected.keepsLimits else {
            return RouteText.speed(travel.kilometersPerHour)
        }
        guard planner.drivesAtLimit, player.state == .playing, planner.selected.id == player.part,
            let playback = player.playback
        else { return "Limit" }
        return RouteText.speed((playback.speed * 3.6).rounded())
    }

    private func type(_ typing: Typing) {
        text = ""
        self.typing = typing
    }

    private func set(_ typing: Typing) {
        guard let number = Double(text.replacing(",", with: ".")), number > 0 else { return }
        switch typing {
        case .speed:
            let limits = Travel.customSpeeds
            planner.customSpeed = min(max(number, limits.lowerBound), limits.upperBound)
        case .stay:
            planner.stay = min(number, 24 * 60) * 60
        }
    }

    // MARK: Options

    private var partOptions: some View {
        VStack(spacing: 0) {
            if planner.selected.travel == .drive {
                Toggle(isOn: $planner.drivesAtLimit) {
                    Text("Speed Limits")
                    Text("Estimated, and slower in turns and roundabouts")
                }
                .padding(.vertical, 10)
                Divider()
            }
            RepeatRow(
                rounds: $planner.rounds, isLoop: planner.selected.isClosed,
                round: isActive && planner.selected.id == player.part ? player.playback?.round : nil)
            Divider()
            StayRow(stay: $planner.stay) { type(.stay) }
            Divider()
            Toggle("Follow Roads", isOn: $planner.followsRoads)
                .padding(.vertical, 12)
                .disabled(planner.isSelectionStarted)
        }
        .padding(.horizontal, 16)
        .background(.fill.quaternary, in: .rect(cornerRadius: 20))
    }

    private var tripOptions: some View {
        VStack(spacing: 0) {
            Toggle(isOn: hasOrigin) {
                Text("From My Location")
                Text(planner.hasOrigin ? "Travels to the first point" : "Jumps to the first point")
            }
            .padding(.vertical, 10)
            .disabled(player.playback != nil || isPreparing)
        }
        .padding(.horizontal, 16)
        .background(.fill.quaternary, in: .rect(cornerRadius: 20))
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

    // MARK: Hints

    private var hints: some View {
        VStack(alignment: .leading, spacing: 10) {
            if planner.hasMissingRoad {
                Hint("No road was found for a piece of the route. It's a straight line there.",
                     systemImage: "exclamationmark.triangle")
            }
            if planner.hasEndlessPart {
                Hint("A part repeats without end. The part after it begins when you press Next.",
                     systemImage: "forward.end.fill")
            }
            if isActive {
                Hint(
                    player.state == .paused || planner.isEditing
                        ? "Tap the map to add points at the end, and undo to remove them. To end the "
                            + "route sooner, remove what comes later and tap the line ahead of you."
                        : "To change what lies ahead, press the pencil on the map or Pause.",
                    systemImage: "pencil")
                Hint("Stay Here ends the route and keeps the location. Stop brings the real location back.",
                     systemImage: "mappin.and.ellipse")
                Hint("The text about automation stays while the route is moving. Holding both volume "
                        + "buttons hides it and pauses the route.", systemImage: "eye.slash")
                Hint("Keep PearPort open in the background. Swiping it away brings the real location back.",
                     systemImage: "rectangle.stack")
            } else if planner.canAddPart {
                Hint("For a loop, tap one of the earlier points. The next tap goes on from there as a "
                        + "new part.", systemImage: "arrow.triangle.2.circlepath")
            }
        }
    }
}
