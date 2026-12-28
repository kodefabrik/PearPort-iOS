import CoreLocation
import MapKit
import PearPortKit

/// A point on the map, with what is known about it.
struct Place: Equatable, Sendable {
    let latitude: Double
    let longitude: Double
    /// Missing for a point that isn't a known place.
    var name: String?
    /// These are missing until they are looked up. The address has several lines.
    var street: String?
    var address: String?
    var timeZone: TimeZone?

    init(_ coordinate: CLLocationCoordinate2D, name: String? = nil) {
        latitude = coordinate.latitude
        longitude = coordinate.longitude
        self.name = name
    }

    init(_ item: MKMapItem) {
        self.init(item.location.coordinate, name: item.name)
        address = item.addressRepresentations?.fullAddress(includingRegion: true, singleLine: false)
            ?? item.address?.fullAddress
        timeZone = item.timeZone
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var title: String { name ?? "Marked Location" }

    /// Tells places apart where the address isn't shown.
    var label: String { name ?? street ?? title }

    /// Opens the place in Apple Maps, or on its website.
    var link: URL {
        let coordinate = String(format: "%.6f,%.6f", latitude, longitude)
        return URL(string: "https://maps.apple.com/")!
            .appending(queryItems: [.init(name: "ll", value: coordinate), .init(name: "q", value: label)])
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
        place.street = found.name
        place.address = found.address
        place.timeZone = found.timeZone
        return place
    }
}

extension Coordinate {
    init(_ coordinate: CLLocationCoordinate2D) {
        self.init(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    var onMap: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}
