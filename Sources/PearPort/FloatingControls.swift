import SwiftUI

/// Buttons on glass that sit on top of the sheet and move with it.
struct FloatingControls: View {
    @Bindable var map: MapController
    let search: PlaceSearch
    let simulator: Simulator
    let planner: RoutePlanner
    let player: RoutePlayer
    let position: SheetPosition

    var body: some View {
        GeometryReader { screen in
            let height = screen.size.height
            let covered = max(height - position.top, 0)
            // Past the middle height the sheet takes over the screen.
            let limit = height * SheetPosition.middle
            let fade = min(max((covered - limit) / 60, 0), 1)
            // The open card of the same place or route has a Stop button of its own.
            let isInCard = covered > limit * 0.7 && !search.isInFront
                && (map.selection.map { $0.isSamePoint(as: simulator.place) }
                    ?? (planner.isOpen && player.state != .idle))

            GlassEffectContainer(spacing: 12) {
                HStack(alignment: .bottom, spacing: 12) {
                    if let place = simulator.place, !isInCard {
                        Group {
                            if player.state == .idle {
                                StatusIsland(place: place, map: map, simulator: simulator, planner: planner, player: player) {
                                    if !planner.isOpen { map.select(place) }
                                    map.show(place.coordinate)
                                }
                            } else {
                                RouteIsland(map: map, player: player, planner: planner, simulator: simulator)
                            }
                        }
                        .transition(.blurReplace)
                    }
                    Spacer(minLength: 0)
                    mapButtons
                }
            }
            .animation(.smooth(duration: 0.3), value: simulator.place)
            .animation(.smooth(duration: 0.3), value: isInCard)
            .padding(.horizontal, 22)
            .padding(.bottom, min(covered, limit) + 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .opacity(1 - fade)
            .allowsHitTesting(fade == 0)
        }
        .ignoresSafeArea()
    }

    private var mapButtons: some View {
        VStack(spacing: 0) {
            if planner.isOpen || map.selection != nil, !search.isInFront {
                Button { search.isInFront = true } label: { icon("magnifyingglass") }
                    .accessibilityLabel("Search")
            }
            if planner.isOpen {
                if player.state == .playing {
                    Button { planner.isEditing.toggle() } label: {
                        icon("pencil").foregroundStyle(
                            planner.isEditing ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                    }
                    .accessibilityLabel("Change the Route")
                    .accessibilityAddTraits(planner.isEditing ? .isSelected : [])
                }
                if player.state != .playing || planner.isEditing, planner.canUndo {
                    Button { planner.undo() } label: { icon("arrow.uturn.backward") }
                        .accessibilityLabel("Remove Last Point")
                }
            }

            Menu {
                // The map styles are between them, so that nobody clears it by accident.
                #if DEBUG
                Section {
                    Button("Copy Log", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = Log.text
                    }
                }
                #endif
                Picker("Map", selection: $map.style) {
                    ForEach(MapController.Style.allCases, id: \.self) { style in
                        Label(style.rawValue, systemImage: style.symbol)
                    }
                }
                #if DEBUG
                Section {
                    Button("Clear Log", systemImage: "trash", role: .destructive) { Log.clear() }
                }
                #endif
            } label: {
                icon(map.style.symbol)
            }
            .accessibilityLabel("Map Style")

            Button { map.showReportedLocation() } label: { icon("location") }
                .accessibilityLabel("Show Location")
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .animation(.smooth(duration: 0.25), value: planner.isOpen || map.selection != nil)
        .animation(.smooth(duration: 0.25), value: search.isInFront)
        .animation(.smooth(duration: 0.25), value: planner.canUndo)
        .animation(.smooth(duration: 0.25), value: planner.isEditing)
        .animation(.smooth(duration: 0.25), value: player.state)
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 18, weight: .medium))
            .frame(width: 48, height: 48)
            .contentShape(.rect)
    }
}

/// Shows where the iPhone is kept, and ends it.
private struct StatusIsland: View {
    let place: Place
    let map: MapController
    let simulator: Simulator
    let planner: RoutePlanner
    let player: RoutePlayer
    let show: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: show) {
                HStack(spacing: 8) {
                    Image(systemName: "location.fill")
                        .foregroundStyle(.tint)
                    Text(place.label)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                }
                .frame(minHeight: 48)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Location is set to \(place.label)")

            stop
                .buttonBorderShape(.capsule)
                .disabled(simulator.activity != nil)
        }
        .padding(.leading, 16)
        .padding(.trailing, 7)
        .glassEffect(.regular.interactive(), in: .capsule)
    }

    /// At the end of a trip, there are the same two choices as on the way.
    @ViewBuilder private var stop: some View {
        let label = Text("Stop").font(.subheadline.weight(.semibold))
        if player.playback != nil {
            EndMenu(map: map, planner: planner, player: player, simulator: simulator) { label }
        } else {
            Button { Task { await simulator.stop() } } label: { label }
                .buttonStyle(.borderedProminent)
                .tint(.red)
        }
    }
}

/// Shows how far it still is on a trip, with the buttons to pause and end it.
private struct RouteIsland: View {
    let map: MapController
    let player: RoutePlayer
    let planner: RoutePlanner
    let simulator: Simulator

    private var status: String {
        guard let playback = player.playback else { return "" }
        if playback.isStaying { return "Waiting \(RouteText.time(playback.waiting))" }
        return player.state == .paused ? "Paused" : RouteText.speed(of: playback)
    }

    private var left: String? {
        guard let playback = player.playback else { return nil }
        return playback.remaining.map { "\(RouteText.distance($0.meters)) left" } ?? "Round \(playback.round)"
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: (planner.parts.first { $0.id == player.part } ?? planner.selected).travel.symbol)
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 0) {
                Text(status)
                    .font(.subheadline.weight(.semibold))
                if let left {
                    Text(left)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }
            .monospacedDigit()
            .lineLimit(1)

            Button {
                if player.state == .playing {
                    player.pause()
                } else if let trip = planner.trip {
                    Task { await player.play(trip) }
                }
            } label: {
                Image(systemName: player.state == .playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 40, height: 48)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(player.state == .playing ? "Pause" : "Continue")

            EndMenu(map: map, planner: planner, player: player, simulator: simulator) {
                Text("End").font(.subheadline.weight(.semibold))
            }
            .buttonBorderShape(.capsule)
        }
        .disabled(simulator.activity != nil)
        .padding(.leading, 16)
        .padding(.trailing, 7)
        .glassEffect(.regular.interactive(), in: .capsule)
    }
}
