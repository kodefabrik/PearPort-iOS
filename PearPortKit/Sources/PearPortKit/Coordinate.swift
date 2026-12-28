import Foundation

/// A point on the earth, in degrees.
public struct Coordinate: Hashable, Sendable {
    public let latitude: Double
    public let longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    public var isValid: Bool { abs(latitude) <= 90 && abs(longitude) <= 180 }

    /// The distance in meters along the surface.
    public func distance(to other: Coordinate) -> Double {
        let (from, to) = (latitude * .pi / 180, other.latitude * .pi / 180)
        let north = sin((to - from) / 2)
        let east = sin((other.longitude - longitude) * .pi / 360)
        let a = north * north + cos(from) * cos(to) * east * east
        return 2 * 6_371_000 * asin(min(sqrt(a), 1))
    }

    /// The point some meters away in a direction. Good enough for a few kilometers.
    public func moved(by meters: Double, toward course: Double) -> Coordinate {
        let degree = Coordinate(latitude: 0, longitude: 0).distance(to: Coordinate(latitude: 1, longitude: 0))
        let (north, east) = (cos(course * .pi / 180) * meters, sin(course * .pi / 180) * meters)
        return Coordinate(
            latitude: latitude + north / degree,
            longitude: longitude + east / (degree * max(cos(latitude * .pi / 180), 0.01)))
    }

    /// The direction to another point in degrees: 0 is north, 90 is east.
    public func course(to other: Coordinate) -> Double {
        let (from, to) = (latitude * .pi / 180, other.latitude * .pi / 180)
        let east = (other.longitude - longitude) * .pi / 180
        let angle = atan2(sin(east) * cos(to), cos(from) * sin(to) - sin(from) * cos(to) * cos(east))
        return (angle * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
    }

    /// A point on the way to another one: 0 is this point, 1 is the other.
    func point(at fraction: Double, to other: Coordinate) -> Coordinate {
        // The short way round, also between Fiji and Samoa, where the longitude jumps.
        var east = other.longitude - longitude
        if east > 180 { east -= 360 } else if east < -180 { east += 360 }
        var longitude = longitude + east * fraction
        if longitude > 180 { longitude -= 360 } else if longitude < -180 { longitude += 360 }
        return Coordinate(
            latitude: latitude + (other.latitude - latitude) * fraction, longitude: longitude)
    }

    /// Reads coordinates that were typed or pasted, such as "48.8584, 2.2945" or
    /// "48,85840° N, 2,29450° E", which is how Apple Maps writes them in many countries.
    public init?(_ text: String) {
        let withPoint = /\s*([+-]?\d{1,3}(?:\.\d+)?)\s*°?\s*([NS])?\s*[,;\s]\s*([+-]?\d{1,3}(?:\.\d+)?)\s*°?\s*([EW])?\s*/
        let withComma = /\s*([+-]?\d{1,3},\d+)\s*°?\s*([NS])?\s*[,;\s]\s*([+-]?\d{1,3},\d+)\s*°?\s*([EW])?\s*/
        guard
            let match = text.wholeMatch(of: withPoint.ignoresCase())
                ?? text.wholeMatch(of: withComma.ignoresCase()),
            var latitude = Double(match.1.replacing(",", with: ".")),
            var longitude = Double(match.3.replacing(",", with: "."))
        else { return nil }
        if match.2?.uppercased() == "S" { latitude.negate() }
        if match.4?.uppercased() == "W" { longitude.negate() }
        self.init(latitude: latitude, longitude: longitude)
        guard isValid else { return nil }
    }
}
