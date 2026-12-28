import Foundation
import Observation
import PearPortKit

/// How speeds and distances are shown. No country uses anything else on its roads.
enum SpeedUnit: String, CaseIterable {
    case kilometers, miles

    var name: String { self == .miles ? "mph" : "km/h" }
    /// Kilometers per hour for one of this unit.
    var kilometersPerHour: Double { self == .miles ? 1.609344 : 1 }
}

@MainActor @Observable
final class Settings {
    static let shared = Settings()
    private static let unitKey = "speedUnit"

    var unit: SpeedUnit {
        didSet { UserDefaults.standard.set(unit.rawValue, forKey: Self.unitKey) }
    }

    private init() {
        unit = UserDefaults.standard.string(forKey: Self.unitKey).flatMap(SpeedUnit.init) ?? .kilometers
    }
}

/// Lengths, times and speeds the way they are shown everywhere.
@MainActor
enum RouteText {
    private static var unit: SpeedUnit { Settings.shared.unit }

    static func distance(_ meters: Double) -> String {
        let (large, small, scale) = unit == .miles
            ? (UnitLength.miles, UnitLength.feet, 1609.344) : (UnitLength.kilometers, UnitLength.meters, 1000)
        let isLarge = meters >= scale * (unit == .miles ? 0.1 : 1)
        let length = Measurement(value: meters, unit: UnitLength.meters).converted(to: isLarge ? large : small)
        // Tens of meters, because nobody needs to see every single one.
        let step = isLarge ? (length.value < 10 ? 0.1 : 1) : 10
        let rounded = Measurement(value: (length.value / step).rounded() * step, unit: length.unit)
        return rounded.formatted(.measurement(
            width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0...1))))
    }

    static func speed(_ kilometersPerHour: Double) -> String {
        let value = kilometersPerHour / unit.kilometersPerHour
        return "\(value.formatted(.number.precision(.fractionLength(0...1)).grouping(.never))) \(unit.name)"
    }

    /// The speed right now, in whole numbers like on a dashboard.
    static func speed(of playback: Playback) -> String {
        "\(Int((playback.speed * 3.6 / unit.kilometersPerHour).rounded())) \(unit.name)"
    }

    static func time(_ seconds: Double) -> String {
        let duration = Duration.seconds(seconds.rounded())
        let units: Set<Duration.UnitsFormatStyle.Unit> =
            duration < .seconds(60) ? [.seconds] : [.days, .hours, .minutes]
        return duration.formatted(.units(allowed: units, width: .abbreviated))
    }

    static func describe(_ extent: Extent) -> String {
        "\(distance(extent.meters)), \(time(extent.seconds))"
    }
}
