import Foundation

/// Notes with their time, of which only the last two hours are kept.
public struct Journal: Sendable {
    public static let span: TimeInterval = 2 * 60 * 60

    private var entries: [(time: Date, text: String)]

    /// Reads the lines of a file. Anything else in it is dropped.
    public init(_ file: String) {
        entries = file.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: " ", maxSplits: 1)
            guard parts.count == 2, let seconds = Double(parts[0]), seconds.isFinite else { return nil }
            return (Date(timeIntervalSince1970: seconds), String(parts[1]))
        }
    }

    /// One line of the file. The seconds don't depend on the time zone, which can follow the
    /// simulated location.
    public static func line(_ text: String, at time: Date) -> String {
        "\(Int(time.timeIntervalSince1970)) \(text.replacing("\n", with: " "))\n"
    }

    public var file: String { entries.map { Self.line($0.text, at: $0.time) }.joined() }
    public var oldest: Date? { entries.first?.time }

    public mutating func dropOld(at now: Date) {
        entries.removeAll { now.timeIntervalSince($0.time) > Self.span }
    }

    /// For people, in the time of the iPhone.
    public func text(in zone: TimeZone = .current) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .standard)
        style.timeZone = zone
        return entries.map { "\($0.time.formatted(style))  \($0.text)\n" }.joined()
    }
}
