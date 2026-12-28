import SwiftUI

/// A selected place, with the button that moves the iPhone there.
struct PlaceCard: View {
    let place: Place
    let simulator: Simulator
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(place.title)
                        .font(.title2.bold())
                        .lineLimit(1)
                    Text(place.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 12)
                Button("Close", systemImage: "xmark", action: close)
                    .labelStyle(.iconOnly)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)
                    .background(.fill.tertiary, in: .circle)
                    .contentShape(.circle.inset(by: -8))
                    .buttonStyle(.plain)
            }

            action

            VStack(alignment: .leading, spacing: 10) {
                if isSet {
                    Label("To hide the text about automation, hold both volume buttons. The location stays.",
                          systemImage: "eye.slash")
                    Label("Keep PearPort open in the background. Swiping it away brings the real location back.",
                          systemImage: "rectangle.stack")
                } else if let time = localTime {
                    Label("It's \(time) there. The iPhone's clock and alarms may change to that time.",
                          systemImage: "clock")
                }
                Label(place.coordinateText, systemImage: "mappin")
                    .textSelection(.enabled)
            }
            .font(.footnote)
            .labelStyle(HintLabelStyle())
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
    }

    private var isSet: Bool { place.isSamePoint(as: simulator.place) }

    @ViewBuilder private var action: some View {
        if isSet {
            wideButton("Stop") { await simulator.stop() }
                .tint(.red)
        } else {
            wideButton("Teleport") { await simulator.teleport(to: place) }
        }
    }

    private func wideButton(_ title: String, action: @escaping () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            HStack(spacing: 8) {
                if simulator.activity != nil { ProgressView().tint(.white) }
                Text(simulator.activity ?? title)
            }
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .allowsHitTesting(simulator.activity == nil)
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

/// Lines up the texts, although the symbols differ in width.
private struct HintLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            configuration.icon
                .foregroundStyle(.secondary)
                .frame(width: 22)
            // Stronger than secondary, which gets lost on glass over a colourful map.
            configuration.title
                .foregroundStyle(.primary.opacity(0.8))
        }
    }
}
