import SwiftUI

/// The pear and the name, where Apple Maps shows the weather. Without it, the two apps are
/// hard to tell apart.
struct Wordmark: View {
    let style: MapController.Style

    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .headline) private var height = 26.0

    /// Pictures from above are dark in light mode, too.
    private var isOnDark: Bool { colorScheme == .dark || style != .standard }

    /// The gray of the weather in Apple Maps. It gets lost on a light map.
    private var gray: Color { isOnDark ? Color(red: 0.82, green: 0.816, blue: 0.839) : Color(white: 0.39) }

    var body: some View {
        HStack(spacing: 6) {
            Color.clear
                .frame(width: height * Pear.size.width / Pear.size.height, height: height)
                .glassEffect(.regular.tint(gray.opacity(0.6)), in: Pear())
                .environment(\.colorScheme, isOnDark ? .dark : .light)
                // Only around the edge, because glass shows what is behind it.
                .background {
                    Pear().stroke(isOnDark ? .black.opacity(0.6) : .white, lineWidth: 2).blur(radius: 1.5)
                }
                .accessibilityHidden(true)
            // The same font as on the desktop. Letters this thin can't be read as glass.
            Text("PearPort").font(.headline).padding(.top, 4)
                .foregroundStyle(gray)
                // Like the names on the map, which can be behind it.
                .shadow(color: isOnDark ? .black.opacity(0.5) : .white, radius: 1.5)
                .shadow(color: isOnDark ? .black.opacity(0.3) : .white.opacity(0.8), radius: 4)
        }
        .frame(minHeight: 32)
        .accessibilityElement(children: .combine)
        // The map can be moved from here, too.
        .allowsHitTesting(false)
    }
}

/// The outline of the logo, for any size and colour.
private struct Pear: Shape {
    static let size = CGSize(width: 690, height: 1130)

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width / Self.size.width, rect.height / Self.size.height)
        return Self.outline.applying(
            CGAffineTransform(translationX: rect.midX, y: rect.midY)
                .scaledBy(x: scale, y: scale)
                .translatedBy(x: -Self.size.width / 2, y: -Self.size.height / 2))
    }

    private static let outline = Path { path in
        for command in drawing.split(whereSeparator: \.isWhitespace) {
            let numbers = command.dropFirst().split(separator: ",").compactMap { Double($0) }
            let points = stride(from: 0, to: numbers.count, by: 2).map {
                CGPoint(x: numbers[$0], y: numbers[$0 + 1])
            }
            switch command.first {
            case "M": path.move(to: points[0])
            case "L": path.addLine(to: points[0])
            case "C": path.addCurve(to: points[2], control1: points[0], control2: points[1])
            default: path.closeSubpath()
            }
        }
    }

    /// From Icon/pear.svg, without its fractions.
    private static let drawing = """
        M357,311 L358,292 L358,274 L356,260 L355,240 L353,231 C351,209,348,187,344,166 L332,114
        C328,100,320,67,320,53 C320,40,318,22,327,11 C335,0,351,2,360,11 C367,18,372,35,373,44 L377,86
        L377,103 L378,122 L377,135 L377,170 L378,190 L379,204 L382,241 L383,261 L385,274 L389,311
        C391,319,405,318,411,320 C429,325,445,335,458,347 C485,372,498,405,512,438 L526,473 L531,486
        C533,492,529,494,525,497 C520,501,515,506,510,511 C494,528,477,555,470,577
        C460,611,458,643,467,677 C471,694,478,710,488,725 C519,776,571,807,630,811 L640,812
        C651,812,663,811,674,809 C677,809,685,806,688,808 C690,810,690,819,690,822 L690,846 L688,867
        C688,883,683,904,679,920 C664,970,637,1020,597,1055 C545,1101,482,1120,413,1127 L369,1129
        L357,1130 L340,1130 L326,1129 L312,1129 L293,1128 C280,1128,250,1123,236,1121 L209,1115
        C172,1106,132,1087,102,1063 C46,1016,12,947,2,875 C0,857,0,839,0,821 C0,810,2,799,4,788
        C20,683,96,620,140,529 C156,496,169,460,183,426 C196,396,210,367,234,345
        C257,325,283,317,312,314 C321,313,325,311,334,311 L357,311 Z M181,150 C181,149,181,148,182,147
        L202,133 C221,124,243,121,264,125 C271,126,279,127,285,130 C292,133,293,140,295,146
        C302,165,301,174,301,194 C301,212,290,235,279,249 C253,282,212,301,173,314 L128,326
        C125,327,115,330,113,327 C112,326,113,319,113,317 L117,285 L119,276 C126,242,135,207,154,178
        C156,175,160,169,163,166 L170,159 C174,155,175,151,181,150 Z
        """
}
