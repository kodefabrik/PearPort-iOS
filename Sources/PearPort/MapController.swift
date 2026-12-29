import MapKit
import Observation
import PearPortKit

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
    /// Called after the pin was dragged, with the old and the new place.
    @ObservationIgnored var pinMoved: (Place, Place) -> Void = { _, _ in }
    /// Called with the points that are tapped while a route is drawn, and how many meters
    /// a finger can be off.
    @ObservationIgnored var tapped: (Coordinate, Double) -> Void = { _, _ in }
    /// While a route is drawn, a tap adds a point and there is no pin.
    @ObservationIgnored var isDrawing = false {
        didSet {
            tap.isEnabled = isDrawing
            doubleTap.isEnabled = isDrawing
        }
    }
    /// While a route is open, places can't be selected.
    @ObservationIgnored var hasRoute = false {
        didSet {
            gestures.isEnabled = !hasRoute
            view.selectableMapFeatures = hasRoute ? [] : .pointsOfInterest
        }
    }
    @ObservationIgnored private let tap = UITapGestureRecognizer()
    @ObservationIgnored private let doubleTap = UITapGestureRecognizer()
    @ObservationIgnored private var dots: [RouteDot] = []
    @ObservationIgnored private let pin = MKPointAnnotation()
    @ObservationIgnored private let gestures: PinGestures
    @ObservationIgnored private var lookup: Task<Void, Never>?
    @ObservationIgnored private var hasFoundUser = false
    private static let styleKey = "mapStyle"

    override init() {
        style = UserDefaults.standard.string(forKey: Self.styleKey).flatMap(Style.init) ?? .standard
        gestures = PinGestures(map: view, pin: pin)
        super.init()
        view.delegate = self
        view.preferredConfiguration = style.configuration
        view.showsUserLocation = true
        // Keeps Apple's label above the closed sheet.
        view.layoutMargins.bottom = 90
        // Places on the map can be tapped, as in Apple Maps.
        view.selectableMapFeatures = .pointsOfInterest

        // Waits for a second tap, which zooms instead.
        doubleTap.numberOfTapsRequired = 2
        tap.require(toFail: doubleTap)
        tap.addTarget(self, action: #selector(addPoint))
        for gesture in [tap, doubleTap] {
            gesture.isEnabled = false
            gesture.delegate = self
            view.addGestureRecognizer(gesture)
        }

        gestures.dropped = { [unowned self] in select(Place($0)) }
        gestures.dragged = { [unowned self] coordinate in
            guard let old = selection else { return }
            let new = Place(coordinate)
            hold(new)
            pinMoved(old, new)
        }
        gestures.released = { [unowned self] isNewPin in
            if isNewPin { moveOutFromUnderSheet(view.convert(pin.coordinate, toPointTo: view)) }
        }
    }

    /// Puts the pin on a place and finds out what is missing about it.
    func select(_ place: Place) {
        pinsDropped += 1
        hold(place)
    }

    /// The same for a place that can be outside of what the map shows, or under the sheet.
    func selectInView(_ place: Place) {
        select(place)
        let point = view.convert(place.coordinate, toPointTo: view)
        if view.bounds.contains(point) { moveOutFromUnderSheet(point) } else { show(place.coordinate) }
    }

    private func hold(_ place: Place) {
        selection = place
        pin.coordinate = place.coordinate
        pin.title = place.label
        if !view.annotations.contains(where: { $0 === pin }) { view.addAnnotation(pin) }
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
        view.setVisibleMapRect(area, edgePadding: padding(0), animated: true)
    }

    /// Leaves out what the sheet and the status bar cover.
    private func padding(_ margin: CGFloat) -> UIEdgeInsets {
        UIEdgeInsets(
            top: view.safeAreaInsets.top + margin, left: margin,
            bottom: view.bounds.height * coveredFraction + margin, right: margin)
    }

    /// Goes to the blue dot, whether that location is real or simulated.
    func showReportedLocation() {
        guard let location = view.userLocation.location else { return }
        show(location.coordinate)
    }

    /// Removes the blue dot until iOS knows the location again.
    func forgetReportedLocation() {
        view.showsUserLocation = false
        view.showsUserLocation = true
    }

    /// Drops a pin in the middle of the part of the map that the sheet leaves free.
    func dropPin() {
        let top = view.safeAreaInsets.top
        let bottom = view.bounds.height * (1 - coveredFraction)
        let middle = CGPoint(x: view.bounds.midX, y: (top + bottom) / 2 + 30)
        select(Place(view.convert(middle, toCoordinateFrom: view)))
    }

    /// The sheet opens when a place is selected and could cover it.
    private func moveOutFromUnderSheet(_ point: CGPoint) {
        let free = view.bounds.height * (1 - coveredFraction)
        guard point.y > free - 40 else { return }
        let middle = CGPoint(x: view.bounds.midX, y: view.bounds.midY + point.y - free / 2)
        view.setCenter(view.convert(middle, toCoordinateFrom: view), animated: true)
    }
}

// MARK: Routes

extension MapController {
    func draw(_ drawing: RouteDrawing) {
        view.removeOverlays(view.overlays)
        for line in drawing.lines {
            let overlay = RouteLine(coordinates: line.path.map(\.onMap), count: line.path.count)
            overlay.color = line.isTrail ? .systemGray : line.isLoop ? .systemGreen : .systemBlue
            overlay.alpha = line.isPending ? 0.35 : line.isFaded ? 0.55 : 1
            view.addOverlay(overlay, level: .aboveRoads)
        }
        view.removeAnnotations(dots)
        dots = drawing.dots.map(RouteDot.init)
        view.addAnnotations(dots)
    }

    /// Shows the whole route above the sheet.
    func fit(_ points: [Coordinate]) {
        guard let first = points.first else { return }
        let area = points.reduce(MKMapRect.null) {
            $0.union(MKMapRect(origin: MKMapPoint($1.onMap), size: MKMapSize()))
        }
        // One point, or a few very close to each other.
        guard max(area.width, area.height) > 100 else { return show(first.onMap) }
        view.setVisibleMapRect(area, edgePadding: padding(48), animated: true)
    }

    @objc private func addPoint(_ tap: UITapGestureRecognizer) {
        let point = tap.location(in: view)
        // A tap on an earlier point closes a loop there.
        let near = dots.dropLast().map { dot in
            let center = view.convert(dot.coordinate, toPointTo: view)
            return (dot: dot, distance: hypot(center.x - point.x, center.y - point.y))
        }.min { $0.distance < $1.distance }
        if let near, near.distance < 22 {
            tapped(Coordinate(near.dot.coordinate), 0)
        } else {
            let place = Coordinate(view.convert(point, toCoordinateFrom: view))
            let beside = CGPoint(x: point.x + 18, y: point.y)
            tapped(place, place.distance(to: Coordinate(view.convert(beside, toCoordinateFrom: view))))
        }
    }
}

private final class RouteLine: MKPolyline {
    /// Green shows a loop, as in the desktop version.
    var color = UIColor.systemBlue
    var alpha = 1.0
}

private final class RouteDot: NSObject, MKAnnotation {
    let coordinate: CLLocationCoordinate2D

    init(_ point: Coordinate) { coordinate = point.onMap }

    @MainActor static let image = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16)).image { context in
        UIColor.white.setFill()
        context.cgContext.fillEllipse(in: CGRect(x: 0, y: 0, width: 16, height: 16))
        UIColor.systemBlue.setFill()
        context.cgContext.fillEllipse(in: CGRect(x: 3, y: 3, width: 10, height: 10))
    }
}

extension MapController: UIGestureRecognizerDelegate {
    /// The map keeps its own taps, for example to zoom.
    func gestureRecognizer(
        _ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
        true
    }
}

extension MapController: MKMapViewDelegate {
    func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
        guard let line = overlay as? RouteLine else { return MKOverlayRenderer(overlay: overlay) }
        let renderer = MKPolylineRenderer(polyline: line)
        renderer.strokeColor = line.color
        renderer.alpha = line.alpha
        renderer.lineWidth = 6
        renderer.lineCap = .round
        renderer.lineJoin = .round
        return renderer
    }

    func mapView(_ mapView: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
        if annotation is RouteDot {
            let dot = mapView.dequeueReusableAnnotationView(withIdentifier: "dot")
                ?? MKAnnotationView(annotation: annotation, reuseIdentifier: "dot")
            dot.annotation = annotation
            dot.image = RouteDot.image
            dot.displayPriority = .required
            dot.isEnabled = false
            return dot
        }
        guard annotation === pin else { return nil }
        let marker = mapView.dequeueReusableAnnotationView(withIdentifier: "pin") as? MKMarkerAnnotationView
            ?? MKMarkerAnnotationView(annotation: pin, reuseIdentifier: "pin")
        marker.annotation = pin
        marker.animatesWhenAdded = true
        marker.displayPriority = .required
        // The sheet shows the name, and here the blue dot would cover it.
        marker.titleVisibility = .hidden
        return marker
    }

    func mapView(_ mapView: MKMapView, didSelect annotation: any MKAnnotation) {
        guard let feature = annotation as? MKMapFeatureAnnotation else { return }
        mapView.deselectAnnotation(feature, animated: false)
        let point = mapView.convert(feature.coordinate, toPointTo: mapView)
        select(Place(feature.coordinate, name: feature.title ?? nil))
        moveOutFromUnderSheet(point)
    }

    func mapView(_ mapView: MKMapView, didUpdate userLocation: MKUserLocation) {
        guard !hasFoundUser, userLocation.location != nil else { return }
        hasFoundUser = true
        if selection == nil { showReportedLocation() }
    }
}
