import CoreLocation
import Observation

/// Keeps this iPhone at another location, also while other apps are in front.
@MainActor @Observable
final class Simulator: NSObject {
    struct Problem {
        let title: String
        let message: String
        /// Whether installing the developer image can solve it.
        var needsImage = false
    }

    /// Where the iPhone is kept now.
    private(set) var place: Place?
    /// What takes a moment right now, for the button that started it.
    private(set) var activity: String?
    var problem: Problem?

    @ObservationIgnored private let service = TestService()
    @ObservationIgnored private let locationManager = CLLocationManager()
    /// The latest choice. Tried again after the developer image is installed.
    @ObservationIgnored private var wanted: Place?
    /// What the service has accepted.
    @ObservationIgnored private var confirmed: Place?
    @ObservationIgnored private var isChanging = false
    @ObservationIgnored private var hasArrived = false

    override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        locationManager.pausesLocationUpdatesAutomatically = false
        locationManager.showsBackgroundLocationIndicator = true
        locationManager.requestWhenInUseAuthorization()
    }

    func teleport(to place: Place) async {
        guard activity == nil else { return }
        activity = "Teleporting"
        await change(to: place)
        activity = nil
    }

    /// Follows a pin that was dragged away from the place that is set. The screen changes
    /// at once, so that it doesn't flicker while the service catches up.
    func follow(from old: Place, to new: Place) async {
        guard activity == nil, old.isSamePoint(as: place) else { return }
        place = new
        await change(to: new)
    }

    private func change(to place: Place) async {
        wanted = place
        // The change that is running continues with the new place.
        guard !isChanging else { return }
        isChanging = true
        let error = await catchUp()
        isChanging = false

        guard let wanted else {
            // Stopped in the meantime.
            await close()
            return
        }
        if let error {
            self.place = confirmed
            show(error)
        } else if !wanted.isSamePoint(as: self.place) {
            self.place = wanted
        }
        if confirmed != nil {
            hasArrived = false
            stayAwake()
        }
    }

    /// Sets the latest choice, until there is no newer one.
    private func catchUp() async -> (any Error)? {
        while let next = wanted, !next.isSamePoint(as: confirmed) {
            do {
                try await service.set(CLLocation(latitude: next.latitude, longitude: next.longitude))
                confirmed = next
                Log.write("Location set")
            } catch {
                Log.write("Teleport failed: \(error.localizedDescription)")
                return error
            }
        }
        return nil
    }

    /// Takes over the name of the place, which can be found after teleporting.
    func update(_ found: Place?) {
        if let found, found.isSamePoint(as: place) { place = found }
    }

    func stop() async {
        letSleep()
        wanted = nil
        place = nil
        // A change that is still running closes the connection when it is done.
        if !isChanging { await close() }
    }

    private func close() async {
        confirmed = nil
        await service.close()
        Log.write("Stopped")
    }

    func installImage() async {
        guard activity == nil else { return }
        activity = "Installing"
        do {
            try await DeveloperImage.install()
        } catch {
            activity = nil
            Log.write("Image failed: \(error.localizedDescription)")
            problem = Problem(
                title: "Couldn't Install the Image", message: error.localizedDescription, needsImage: true)
            return
        }
        activity = nil
        if let wanted { await teleport(to: wanted) }
    }

    private func show(_ error: any Error) {
        let details = error.localizedDescription
        switch (error as? Failure)?.reason {
        case .imageMissing:
            problem = Problem(
                title: "Developer Image Missing",
                message: "PearPort needs a file from Apple to change the location. "
                    + "Connect to Wi-Fi to install it, about 20 MB.",
                needsImage: true)
        case .notAllowed:
            problem = Problem(
                title: "Passcode Needed",
                message: "iOS asks for it once after every restart, before PearPort can change the location. "
                    + "Teleport again and enter it.")
        case .connectionLost:
            letSleep()
            confirmed = nil
            place = nil
            problem = Problem(title: "Connection Lost", message: "Try again.\n\n\(details)")
        case .other, nil:
            problem = Problem(title: "Couldn't Change the Location", message: details)
        }
    }

    /// Receiving locations is what lets PearPort keep running in the background. The
    /// simulated location would end with it.
    private func stayAwake() {
        locationManager.allowsBackgroundLocationUpdates = true
        locationManager.startUpdatingLocation()
    }

    private func letSleep() {
        locationManager.stopUpdatingLocation()
        locationManager.allowsBackgroundLocationUpdates = false
    }
}

extension Simulator: @MainActor CLLocationManagerDelegate {
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let place, !isChanging, let reported = locations.last else { return }
        let target = CLLocation(latitude: place.latitude, longitude: place.longitude)
        // The change takes a moment, so the old location doesn't count at first.
        if reported.distance(from: target) < 1000 {
            hasArrived = true
        } else if hasArrived {
            Log.write("Lost: the iPhone reports another location")
            problem = Problem(
                title: "Location Lost", message: "This iPhone reports its real location again.")
            Task { await stop() }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        // iOS says "unknown" while it looks for a new location, which passes.
        guard (error as? CLError)?.code != .locationUnknown else { return }
        Log.write("Location: \(error.localizedDescription)")
    }
}
