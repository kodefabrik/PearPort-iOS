import MapKit
import Observation

/// The map and the place that is selected on it.
@MainActor @Observable
final class MapController: NSObject {
    enum Style: String, CaseIterable {
        case standard = "Standard"
        case hybrid = "Hybrid"
        case satellite = "Satellite"

        var symbol: String {
            switch self {
            case .standard: "map.fill"
            case .hybrid: "square.2.layers.3d"
            case .satellite: "globe.americas.fill"
            }
        }

        fileprivate var configuration: MKMapConfiguration {
            switch self {
            case .standard: MKStandardMapConfiguration(elevationStyle: .realistic)
            case .hybrid: MKHybridMapConfiguration(elevationStyle: .realistic)
            case .satellite: MKImageryMapConfiguration(elevationStyle: .realistic)
            }
        }
    }

    private(set) var selection: Place?
    /// Where this iPhone reports to be, whether it is real or simulated.
    private(set) var reportedLocation: CLLocation?
    /// Counts the pins, so that each one can be felt.
    private(set) var pinsDropped = 0
    var style: Style {
        didSet {
            view.preferredConfiguration = style.configuration
            UserDefaults.standard.set(style.rawValue, forKey: Self.styleKey)
        }
    }

    @ObservationIgnored let view = MKMapView()
    /// How much of the screen the sheet covers at its middle height.
    @ObservationIgnored var coveredFraction = 0.0
    @ObservationIgnored private let pin = MKPointAnnotation()
    @ObservationIgnored private var lookup: Task<Void, Never>?
    @ObservationIgnored private var hasFoundUser = false
    private static let styleKey = "mapStyle"

    override init() {
        style = UserDefaults.standard.string(forKey: Self.styleKey).flatMap(Style.init) ?? .standard
        super.init()
        view.delegate = self
        view.preferredConfiguration = style.configuration
        view.showsUserLocation = true
        // Keeps Apple's label above the closed sheet.
        view.layoutMargins.bottom = 90
        // Places on the map can be tapped, as in Apple Maps.
        view.selectableMapFeatures = .pointsOfInterest

        let press = UILongPressGestureRecognizer(target: self, action: #selector(pressed))
        press.minimumPressDuration = 0.4
        press.delegate = self
        view.addGestureRecognizer(press)
    }

    /// Puts the pin on a place and finds out what is missing about it.
    func select(_ place: Place) {
        selection = place
        pinsDropped += 1
        pin.coordinate = place.coordinate
        pin.title = place.label
        view.addAnnotation(pin)
        // A pin can only be dragged while it is selected.
        view.selectAnnotation(pin, animated: true)

        lookup?.cancel()
        guard place.address == nil || place.timeZone == nil else { return }
        lookup = Task {
            let found = await place.lookedUp()
            guard !Task.isCancelled else { return }
            selection = found
            pin.title = found.label
        }
    }

    func deselect() {
        lookup?.cancel()
        selection = nil
        view.removeAnnotation(pin)
    }

    /// Moves the map so that the place is in the middle of what the sheet leaves free.
    func show(_ coordinate: CLLocationCoordinate2D, meters: Double = 1500) {
        let region = MKCoordinateRegion(
            center: coordinate, latitudinalMeters: meters, longitudinalMeters: meters)
        let corners = [-0.5, 0.5].map { side in
            MKMapPoint(CLLocationCoordinate2D(
                latitude: region.center.latitude - side * region.span.latitudeDelta,
                longitude: region.center.longitude + side * region.span.longitudeDelta))
        }
        let area = MKMapRect(
            x: corners[0].x, y: corners[0].y,
            width: corners[1].x - corners[0].x, height: corners[1].y - corners[0].y)
        let padding = UIEdgeInsets(
            top: view.safeAreaInsets.top, left: 0,
            bottom: view.bounds.height * coveredFraction, right: 0)
        view.setVisibleMapRect(area, edgePadding: padding, animated: true)
    }

    func showReportedLocation() {
        guard let reportedLocation else { return }
        show(reportedLocation.coordinate)
    }

    @objc private func pressed(_ press: UILongPressGestureRecognizer) {
        guard press.state == .began else { return }
        let point = press.location(in: view)
        select(Place(view.convert(point, toCoordinateFrom: view)))
        moveOutFromUnderSheet(point)
    }

    /// The sheet opens when a place is selected and could cover it.
    private func moveOutFromUnderSheet(_ point: CGPoint) {
        let free = view.bounds.height * (1 - coveredFraction)
        guard point.y > free - 40 else { return }
        let middle = CGPoint(x: view.bounds.midX, y: view.bounds.midY + point.y - free / 2)
        view.setCenter(view.convert(middle, toCoordinateFrom: view), animated: true)
    }
}

extension MapController: MKMapViewDelegate {
    func mapView(_ mapView: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
        guard annotation === pin else { return nil }
        let marker = mapView.dequeueReusableAnnotationView(withIdentifier: "pin") as? MKMarkerAnnotationView
            ?? MKMarkerAnnotationView(annotation: pin, reuseIdentifier: "pin")
        marker.annotation = pin
        marker.isDraggable = true
        marker.animatesWhenAdded = true
        marker.displayPriority = .required
        // The sheet shows the name, and here the blue dot would cover it.
        marker.titleVisibility = .hidden
        return marker
    }

    func mapView(
        _ mapView: MKMapView, annotationView view: MKAnnotationView,
        didChange newState: MKAnnotationView.DragState, fromOldState oldState: MKAnnotationView.DragState
    ) {
        if newState == .ending { select(Place(pin.coordinate)) }
    }

    func mapView(_ mapView: MKMapView, didSelect annotation: any MKAnnotation) {
        guard let feature = annotation as? MKMapFeatureAnnotation else { return }
        mapView.deselectAnnotation(feature, animated: false)
        let point = mapView.convert(feature.coordinate, toPointTo: mapView)
        select(Place(feature.coordinate, name: feature.title ?? nil))
        moveOutFromUnderSheet(point)
    }

    func mapView(_ mapView: MKMapView, didUpdate userLocation: MKUserLocation) {
        reportedLocation = userLocation.location
        guard !hasFoundUser, reportedLocation != nil else { return }
        hasFoundUser = true
        if selection == nil { showReportedLocation() }
    }
}

extension MapController: UIGestureRecognizerDelegate {
    /// Pressing the pin itself starts dragging it instead of dropping a new one.
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var view = touch.view
        while let current = view {
            if current is MKAnnotationView { return false }
            view = current.superview
        }
        return true
    }
}
