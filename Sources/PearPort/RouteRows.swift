import CoreTransferable
import PearPortKit
import SwiftUI

/// One part in the list of a trip.
struct PartRow: View {
    let number: Int
    let part: RoutePart
    let isSelected: Bool
    /// Whether the iPhone is on this part now.
    let isCurrent: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            HStack(spacing: 14) {
                Image(systemName: part.travel.symbol)
                    .font(.title3)
                    .foregroundStyle(.tint)
                    .frame(width: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(number). \(part.isClosed ? "Loop" : "Route")")
                        .fontWeight(isSelected ? .semibold : .regular)
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Spacer(minLength: 0)
                if isCurrent {
                    Image(systemName: "location.fill")
                        .foregroundStyle(.tint)
                        .accessibilityLabel("Now")
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 56)
            .background(isSelected ? Color.accentColor.opacity(0.14) : .clear)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var detail: String {
        if part.isSearching { return "Finding the way" }
        guard let trip = part.tripPart else { return "Tap the map to add points" }
        var texts: [String] = []
        if part.rounds == nil { texts.append("No end") }
        if let extent = Trip(parts: [trip]).extent { texts.append(RouteText.describe(extent)) }
        if let rounds = part.rounds, rounds > 1 { texts.append("\(rounds) times") }
        if part.stay > 0 { texts.append("waits \(RouteText.time(part.stay))") }
        return texts.joined(separator: ", ")
    }
}

struct AddPartRow: View {
    let add: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: add) {
            HStack(spacing: 14) {
                Image(systemName: "plus")
                    .font(.title3)
                    .foregroundStyle(.tint)
                    .frame(width: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Add Next Part")
                    Text("Goes on from the end, with its own speed")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 56)
            .contentShape(.rect)
            .opacity(isEnabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
    }
}

/// How often a part is travelled. The button works like the one of a music player: once
/// more, without end, off.
struct RepeatRow: View {
    @Binding var rounds: Int?
    let isLoop: Bool
    /// The one that is running now.
    let round: Int?

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Repeat")
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer(minLength: 0)
            Stepper("Rounds", value: Binding { rounds ?? 1 } set: { rounds = $0 }, in: 1...999)
                .labelsHidden()
            Button(action: next) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(rounds == 1 ? AnyShapeStyle(.secondary) : AnyShapeStyle(.white))
                    .frame(width: 44, height: 34)
                    .background(
                        rounds == 1 ? AnyShapeStyle(.fill.tertiary) : AnyShapeStyle(Color.accentColor),
                        in: .capsule)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Repeat")
            .accessibilityValue(detail)
        }
        .padding(.vertical, 10)
        .sensoryFeedback(.selection, trigger: rounds)
    }

    private var symbol: String {
        switch rounds {
        case nil: "infinity"
        case 2: "repeat.1"
        default: "repeat"
        }
    }

    private var detail: String {
        if let round, rounds != 1 {
            return rounds.map { "Round \(round) of \($0)" } ?? "Round \(round), no end"
        }
        return switch (rounds, isLoop) {
        case (nil, true): "Without end"
        case (nil, false): "There and back, without end"
        case (1, _): "Off"
        case (let rounds?, true): "\(rounds) rounds"
        case (let rounds?, false): "Goes there \(rounds) times"
        }
    }

    private func next() {
        rounds = switch rounds {
        case 1: 2
        case nil: 1
        default: nil
        }
    }
}

/// How long it waits at the end of a part.
struct StayRow: View {
    @Binding var stay: Double
    let type: () -> Void

    private static let minutes = [1, 2, 5, 10, 15, 30, 45, 60, 120]

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Wait at the End")
                Text("Stops at the point itself, also off the road")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Menu {
                Button("Off") { stay = 0 }
                ForEach(Self.minutes, id: \.self) { minutes in
                    Button(RouteText.time(Double(minutes) * 60)) { stay = Double(minutes) * 60 }
                }
                Button("Custom", systemImage: "pencil", action: type)
            } label: {
                Text(stay > 0 ? RouteText.time(stay) : "Off")
                    .fontWeight(.medium)
                    .frame(minWidth: 44, minHeight: 34, alignment: .trailing)
                    .contentShape(.rect)
            }
        }
        .padding(.vertical, 10)
    }
}

struct SaveRow: View {
    let save: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: save) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Save Route")
                    Text("A file with its speeds, rounds and waits")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "square.and.arrow.down")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.tint)
                    .frame(width: 44, height: 34)
            }
            .padding(.vertical, 10)
            .contentShape(.rect)
            .opacity(isEnabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
    }
}

struct SpeedTile: View {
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

/// The trip as a file, with its speeds, rounds and waits. PearPort on the desktop and other
/// map apps see its line.
struct RouteFile: Transferable {
    let parts: [SavedPart]

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .geoJSON) {
            try GeoJSON.data(for: $0.parts)
        }
        .suggestedFileName("Route.geojson")
    }
}
