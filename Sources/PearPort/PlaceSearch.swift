import MapKit
import Observation
import PearPortKit

/// Suggests places while typing.
@MainActor @Observable
final class PlaceSearch: NSObject {
    var text = "" {
        didSet {
            guard text != oldValue else { return }
            coordinates = Coordinate(text).map { Place($0.onMap) }
            // An empty text would make the completer report an error.
            if text.isEmpty || coordinates != nil {
                completer.cancel()
                suggestions = []
            } else {
                completer.queryFragment = text
            }
        }
    }
    private(set) var suggestions: [MKLocalSearchCompletion] = []
    /// The place, if the text is a pair of coordinates.
    private(set) var coordinates: Place?

    /// Whether it is in front of the card of a place or a route, which stays the way it is.
    var isInFront = false {
        didSet { if !isInFront { text = "" } }
    }

    @ObservationIgnored private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest, .physicalFeature]
    }

    /// Prefers places near this part of the map.
    func prefer(_ region: MKCoordinateRegion) {
        completer.region = region
    }

    func place(for suggestion: MKLocalSearchCompletion) async throws -> Place? {
        let search = MKLocalSearch(request: MKLocalSearch.Request(completion: suggestion))
        return try await search.start().mapItems.first.map(Place.init)
    }
}

extension PlaceSearch: @MainActor MKLocalSearchCompleterDelegate {
    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        // A late answer to a text that is gone.
        guard !text.isEmpty, coordinates == nil else { return }
        suggestions = completer.results
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: any Error) {
        suggestions = []
    }
}
