import CoreLocation
import MapKit

/// A point on the map, with what is known about it.
struct Place: Equatable, Sendable {
    let latitude: Double
    let longitude: Double
    /// Missing until it is looked up.
    var name: String?
    var address: String?
    var timeZone: TimeZone?

    init(_ coordinate: CLLocationCoordinate2D, name: String? = nil) {
        latitude = coordinate.latitude
        longitude = coordinate.longitude
        self.name = name
    }

    init(_ item: MKMapItem) {
        self.init(item.location.coordinate, name: item.name)
        address = item.address?.fullAddress.replacing("\n", with: ", ")
        timeZone = item.timeZone
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var title: String { name ?? "Dropped Pin" }

    /// The address, without repeating a title that is the beginning of it.
    var subtitle: String {
        guard let address else { return coordinateText }
        let start = title + ", "
        return address.hasPrefix(start) ? String(address.dropFirst(start.count)) : address
    }

    /// The coordinates the way Apple Maps shows them: 48.85840° N, 2.29450° E
    var coordinateText: String {
        let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(5))
        let north = "\(abs(latitude).formatted(format))° \(latitude < 0 ? "S" : "N")"
        let east = "\(abs(longitude).formatted(format))° \(longitude < 0 ? "W" : "E")"
        return "\(north), \(east)"
    }

    func isSamePoint(as other: Place?) -> Bool {
        latitude == other?.latitude && longitude == other?.longitude
    }

    /// Finds the name, address and time zone. The point itself stays exactly the same.
    func lookedUp() async -> Place {
        let location = CLLocation(latitude: latitude, longitude: longitude)
        guard let request = MKReverseGeocodingRequest(location: location),
            let item = try? await request.mapItems.first
        else { return self }
        let found = Place(item)
        var place = self
        place.name = name ?? found.name
        place.address = found.address
        place.timeZone = found.timeZone
        return place
    }

    /// Reads coordinates that were typed or pasted, such as "48.8584, 2.2945" or
    /// "48,85840° N, 2,29450° E", which is how Apple Maps writes them in many countries.
    init?(coordinates text: String) {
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
        let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        guard CLLocationCoordinate2DIsValid(coordinate) else { return nil }
        self.init(coordinate)
    }
}
