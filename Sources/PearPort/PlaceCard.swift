import MapKit
import SwiftUI

/// A selected place, laid out like the one in Apple Maps, with the button that moves
/// the iPhone there.
struct PlaceCard: View {
    let place: Place
    let map: MapController
    let simulator: Simulator

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                action
                if isSet { hints }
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
        HStack(spacing: 8) {
            ShareLink(item: place.link) { roundIcon("square.and.arrow.up") }
                .accessibilityLabel("Share")
            VStack(spacing: 1) {
                Text(place.title)
                    .font(.title3.bold())
                    .minimumScaleFactor(0.7)
                if let subtitle {
                    Text(subtitle)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Button { map.deselect() } label: { roundIcon("xmark") }
                .accessibilityLabel("Close")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.top, 16)
    }

    private func roundIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 19, weight: .medium))
            .frame(width: 44, height: 44)
            .contentShape(.circle)
            .glassEffect(.regular.interactive(), in: .circle)
    }

    private var subtitle: String? {
        if isSet { return "Location of this iPhone" }
        guard let reported = map.reportedLocation else { return nil }
        let place = CLLocation(latitude: place.latitude, longitude: place.longitude)
        let distance = Measurement(value: reported.distance(from: place), unit: UnitLength.meters)
        // Right after Stop, iOS still reports the place itself for a moment.
        guard distance.value > 20 else { return nil }
        return "\(distance.formatted(.measurement(width: .abbreviated, usage: .road))) away"
    }

    // MARK: Action

    @ViewBuilder private var action: some View {
        if isSet {
            tile("Stop", systemImage: "stop.fill", color: .red) { await simulator.stop() }
        } else {
            tile("Teleport", systemImage: "location.fill", color: .accentColor) {
                await simulator.teleport(to: place)
            }
        }
    }

    private func tile(
        _ title: String, systemImage: String, color: Color, action: @escaping () async -> Void
    ) -> some View {
        Button {
            Task { await action() }
        } label: {
            VStack(spacing: 3) {
                Group {
                    if simulator.activity == nil {
                        Image(systemName: systemImage).font(.system(size: 17, weight: .semibold))
                    } else {
                        ProgressView().controlSize(.small).tint(.white)
                    }
                }
                .frame(height: 20)
                Text(simulator.activity ?? title)
                    .font(.footnote.weight(.semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(color, in: .rect(cornerRadius: 16))
        }
        .buttonStyle(PressedTileStyle())
        .allowsHitTesting(simulator.activity == nil)
    }

    // MARK: Text

    private var hints: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("To hide the text about automation, hold both volume buttons. The location stays.",
                  systemImage: "eye.slash")
            Label("Keep PearPort open in the background. Swiping it away brings the real location back.",
                  systemImage: "rectangle.stack")
        }
        .font(.footnote)
        .labelStyle(HintLabelStyle())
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

private struct PressedTileStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(.smooth(duration: 0.15), value: configuration.isPressed)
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
