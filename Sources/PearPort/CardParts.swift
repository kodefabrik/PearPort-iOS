import SwiftUI

/// The upper part of a card, which stays visible when the sheet is closed.
struct CardHeader<Leading: View, Trailing: View>: View {
    let title: String
    let subtitle: String?
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 8) {
            leading.frame(width: 44, height: 44)
            VStack(spacing: 1) {
                Text(title)
                    .font(.title3.bold())
                    .minimumScaleFactor(0.7)
                if let subtitle {
                    Text(subtitle)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            trailing.frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.top, 16)
    }
}

/// The picture of a round glass button.
struct RoundIcon: View {
    let name: String

    init(_ name: String) { self.name = name }

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 19, weight: .medium))
            .frame(width: 44, height: 44)
            .contentShape(.circle)
            .glassEffect(.regular.interactive(), in: .circle)
    }
}

/// A wide button with a symbol above its text, as in Apple Maps.
struct ActionTile: View {
    let title: String
    let systemImage: String
    let color: Color
    /// The main button of a card is filled, the others are tinted.
    let isMain: Bool
    /// What takes a moment right now. Shown instead of the title.
    let activity: String?
    let action: () async -> Void

    init(
        _ title: String, systemImage: String, color: Color = .accentColor, isMain: Bool = true,
        activity: String? = nil, action: @escaping () async -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.color = color
        self.isMain = isMain
        self.activity = activity
        self.action = action
    }

    var body: some View {
        // A plain red background turns pink on glass, the system's buttons don't.
        if isMain {
            button.buttonStyle(.borderedProminent)
        } else {
            button.buttonStyle(.bordered)
        }
    }

    private var button: some View {
        Button {
            Task { await action() }
        } label: {
            // Tinted text on tinted glass looks as if the button was switched off.
            TileLabel(
                title: activity ?? title, systemImage: activity == nil ? systemImage : nil,
                spinner: isMain ? .white : color)
                .foregroundStyle(isMain ? Color.white : .primary)
        }
        .buttonBorderShape(.roundedRectangle(radius: 16))
        .tint(color)
        .allowsHitTesting(activity == nil)
    }
}

/// What is on a wide button.
struct TileLabel: View {
    let title: String
    /// Without one, it is busy.
    let systemImage: String?
    var spinner = Color.white

    var body: some View {
        VStack(spacing: 3) {
            Group {
                if let systemImage {
                    Image(systemName: systemImage).font(.system(size: 17, weight: .semibold))
                } else {
                    ProgressView().controlSize(.small).tint(spinner)
                }
            }
            .frame(height: 20)
            Text(title)
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: 40)
    }
}

/// A short explanation with a symbol. The texts of several hints line up.
struct Hint: View {
    let text: String
    let systemImage: String
    /// Says what to do next.
    let isPrompt: Bool

    init(_ text: String, systemImage: String, isPrompt: Bool = false) {
        self.text = text
        self.systemImage = systemImage
        self.isPrompt = isPrompt
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: systemImage)
                .foregroundStyle(isPrompt ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .frame(width: 22)
            // Stronger than secondary, which gets lost on glass over a colourful map.
            Text(text)
                .foregroundStyle(.primary.opacity(0.8))
        }
        .font(.footnote)
        .accessibilityElement(children: .combine)
    }
}
