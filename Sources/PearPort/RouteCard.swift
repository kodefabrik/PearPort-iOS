import PearPortKit
import SwiftUI

/// The trip on the map: its parts, how to travel, and the buttons to move along it.
struct RouteCard: View {
    let map: MapController
    @Bindable var planner: RoutePlanner
    let player: RoutePlayer
    let simulator: Simulator

    @Bindable private var settings = Settings.shared
    @State private var isPreparing = false
    @State private var typing: Typing?
    @State private var text = ""
    @State private var isSaving = false
    /// The trip as it was when saving began.
    @State private var file: RouteFile?

    /// What is typed into the alert.
    private enum Typing { case speed, stay }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if isActive, let playback = player.playback {
                    ProgressView(value: playback.progress)
                }
                VStack(alignment: .leading, spacing: 14) {
                    actions
                    if let prompt {
                        Hint(prompt, systemImage: "hand.tap.fill", isPrompt: true)
                    }
                }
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
        .swipeActionsContainer()
        .safeAreaBar(edge: .top, spacing: 0) { header }
        .animation(.smooth(duration: 0.25), value: planner.parts.count)
        .fileExporter(
            isPresented: $isSaving, item: file, contentTypes: [.geoJSON], defaultFilename: "Route"
        ) { result in
            if case .failure(let error) = result { simulator.show(error) }
        }
        .alert(
            typing == .stay ? "Wait at the End" : "Custom Speed",
            isPresented: Binding { typing != nil } set: { if !$0 { typing = nil } },
            presenting: typing
        ) { typing in
            TextField(typing == .stay ? "Minutes" : settings.unit.name, text: $text).keyboardType(.decimalPad)
            Button("Set") { set(typing) }
            Button("Cancel", role: .cancel) {}
        } message: { typing in
            Text(typing == .stay ? "In minutes." : "Up to \(RouteText.speed(Travel.customSpeeds.upperBound.rounded())).")
        }
    }

    private var isActive: Bool { player.state != .idle }

    // MARK: Header

    private var header: some View {
        CardHeader(title: title, subtitle: subtitle) {
            if let parts = planner.saved {
                ShareLink(item: RouteFile(parts: parts), preview: SharePreview("Route")) {
                    RoundIcon("square.and.arrow.up")
                }
                .accessibilityLabel("Share")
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
            return "\(RouteText.speed(of: playback)), \(left)"
        }
        if player.playback?.hasMore == false { return "Arrived" }
        guard let trip = planner.trip else { return "No points yet" }
        return trip.extent.map(RouteText.describe) ?? "Goes on without end"
    }

    // MARK: Actions

    private var actions: some View {
        HStack(spacing: 8) {
            if player.state == .playing {
                ActionTile("Pause", systemImage: "pause.fill") { player.pause() }
            } else {
                ActionTile(
                    startTitle, systemImage: "play.fill", isMain: !goesBack,
                    activity: isPreparing ? "Preparing" : simulator.activity
                ) { await play() }
                .disabled(planner.trip == nil && !isPreparing)
            }
            if isActive {
                if player.playback?.canMoveOn == true {
                    ActionTile("Next", systemImage: "forward.end.fill", isMain: false) { player.moveOn() }
                }
                // Filled as long as a new place has to be chosen.
                ActionTile("Change", systemImage: "arrow.triangle.branch", isMain: !planner.canChangeCourse) {
                    let isPlaying = player.state == .playing
                    if planner.canChangeCourse { player.change(to: planner.changeCourse()) }
                    planner.isEditing = isPlaying
                }
                EndMenu(map: map, planner: planner, player: player, simulator: simulator) {
                    TileLabel(title: "End", systemImage: "stop.fill")
                }
                .buttonBorderShape(.roundedRectangle(radius: 16))
            } else if player.playback != nil {
                ActionTile("Start Over", systemImage: "arrow.counterclockwise", isMain: false) {
                    player.reset()
                    await play()
                }
            }
        }
    }

    /// What to do next, right below the buttons.
    private var prompt: String? {
        if planner.isSearching { return nil }
        if planner.start == nil { return "Tap the map where the route should start." }
        if planner.parts.count == 1, planner.parts[0].legs.isEmpty {
            return "Tap the map to choose where to go."
        }
        if player.state == .playing {
            return planner.isEditing ? "Tap the map to choose where to go next." : nil
        }
        if player.state == .paused {
            guard planner.canChangeCourse else { return "Tap the map to choose where to go next." }
            return "Tap the map to go on from the end, or press Change to go somewhere else from here."
        }
        if player.playback?.hasMore == false { return "Tap the map to go on from here." }
        return player.playback == nil ? "Tap the map to add points. Tap an earlier one to make a loop." : nil
    }

    private var startTitle: String {
        guard let playback = player.playback else { return "Start" }
        if player.state == .paused || playback.hasMore { return "Continue" }
        return goesBack ? "Go Back" : "Start Again"
    }

    /// Whether there is nothing left but the way back. Never the main button, so that
    /// nobody drives backwards by surprise.
    private var goesBack: Bool {
        guard player.state == .idle, let playback = player.playback else { return false }
        return !playback.hasMore && !playback.part.route.isLoop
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
        while planner.isBusy { try? await Task.sleep(for: .milliseconds(100)) }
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
                ForEach(Array(planner.parts.enumerated()), id: \.element.id) { index, part in
                    let row = PartRow(
                        number: index + 1, part: part, isSelected: part.id == planner.selected.id,
                        isCurrent: part.id == player.part
                    ) { planner.selection = part.id }
                    // Two different rows, because iOS keeps the swipe of a row the way it
                    // was at first.
                    if index >= planner.started {
                        row
                            .swipeActions { deleteButton(part) }
                            .contextMenu { deleteButton(part) }
                    } else {
                        row
                    }
                    Divider().padding(.leading, 56)
                }
                AddPartRow { planner.addPart() }
                    .disabled(!planner.canAddPart || (player.state == .playing && !planner.isEditing))
            }
            .background(.fill.quaternary, in: .rect(cornerRadius: 20))
            .clipShape(.rect(cornerRadius: 20))
        }
    }

    private func deleteButton(_ part: RoutePart) -> some View {
        Button("Delete", systemImage: "trash", role: .destructive) { planner.remove(part.id) }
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
        return RouteText.speed(of: playback)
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
            let speed = number * settings.unit.kilometersPerHour
            planner.customSpeed = min(max(speed, limits.lowerBound), limits.upperBound)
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
            Divider()
            HStack {
                Text("Units")
                Spacer()
                Picker("Units", selection: $settings.unit) {
                    ForEach(SpeedUnit.allCases, id: \.self) { Text($0.name) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            .padding(.vertical, 9)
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
            Divider()
            SaveRow {
                file = planner.saved.map(RouteFile.init)
                isSaving = file != nil
            }
            .disabled(planner.saved == nil)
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
                Hint("Undo removes points that lie ahead. When only the stretch you are on is left, tap its "
                        + "line to end the route there.", systemImage: "arrow.uturn.backward")
                Hint("The text about automation stays while the route is moving. Holding both volume "
                        + "buttons hides it and pauses the route.", systemImage: "eye.slash")
                Hint("Keep PearPort open in the background. Swiping it away brings the real location back.",
                     systemImage: "rectangle.stack")
            } else if planner.canAddPart {
                Hint("To delete a part, swipe it to the left. After a loop, the next tap begins a new part.",
                     systemImage: "arrow.triangle.2.circlepath")
            }
        }
    }
}
