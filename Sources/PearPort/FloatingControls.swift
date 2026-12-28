import SwiftUI

/// Buttons on glass that sit on top of the sheet and move with it.
struct FloatingControls: View {
    @Bindable var map: MapController
    let simulator: Simulator
    let position: SheetPosition

    var body: some View {
        GeometryReader { screen in
            let height = screen.size.height
            let covered = max(height - position.top, 0)
            // Past the middle height the sheet takes over the screen.
            let limit = height * SheetPosition.middle
            let fade = min(max((covered - limit) / 60, 0), 1)
            // The open card of the same place has a Stop button of its own.
            let isInCard = covered > limit * 0.7 && map.selection?.isSamePoint(as: simulator.place) == true

            GlassEffectContainer(spacing: 12) {
                HStack(alignment: .bottom, spacing: 12) {
                    if let place = simulator.place, !isInCard {
                        StatusIsland(place: place, simulator: simulator) {
                            map.select(place)
                            map.show(place.coordinate)
                        }
                        .transition(.blurReplace)
                    }
                    Spacer(minLength: 0)
                    mapButtons
                }
            }
            .animation(.smooth(duration: 0.3), value: simulator.place)
            .animation(.smooth(duration: 0.3), value: isInCard)
            .padding(.horizontal, 16)
            .padding(.bottom, min(covered, limit) + 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .opacity(1 - fade)
            .allowsHitTesting(fade == 0)
        }
        .ignoresSafeArea()
    }

    private var mapButtons: some View {
        VStack(spacing: 0) {
            Menu {
                Picker("Map", selection: $map.style) {
                    ForEach(MapController.Style.allCases, id: \.self) { style in
                        Label(style.rawValue, systemImage: style.symbol)
                    }
                }
                #if DEBUG
                Button("Copy Log", systemImage: "doc.on.doc") {
                    UIPasteboard.general.string = Log.text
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
    let simulator: Simulator
    let show: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: show) {
                HStack(spacing: 8) {
                    Image(systemName: "location.fill")
                        .foregroundStyle(.tint)
                    Text(place.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                }
                .frame(minHeight: 48)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Location is set to \(place.title)")

            Button("Stop") { Task { await simulator.stop() } }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .tint(.red)
                .disabled(simulator.activity != nil)
        }
        .padding(.leading, 16)
        .padding(.trailing, 7)
        .glassEffect(.regular.interactive(), in: .capsule)
    }
}
