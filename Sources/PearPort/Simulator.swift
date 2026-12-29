import CoreLocation
import Observation
import PearPortKit

/// Keeps this iPhone at another location, also while other apps are in front.
@MainActor @Observable
final class Simulator: NSObject {
    struct Problem {
        let title: String
        let message: String
        /// Whether PearPort can solve it by installing the developer image.
        var canInstallImage = false
        /// Whether a computer can solve it. The instructions are in the README.
        var needsComputer = false

        static let instructions = URL(string: "https://github.com/kodefabrik/PearPort-iOS#troubleshooting")!
        static let unknownLocation = Problem(
            title: "Location Unknown",
            message: "iOS hasn't found this iPhone yet. Try again in a moment, or let the route begin "
                + "at its first point.")
    }

    /// Where the iPhone is kept now.
    private(set) var place: Place?
    /// Where the iPhone really is, as far as iOS has said so since the last change.
    private(set) var realLocation: CLLocation?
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
    /// Where the iPhone should report to be now. Differs from the place on a route.
    @ObservationIgnored private var target: CLLocation?
    @ObservationIgnored private var hasArrived = false
    /// Reports in a row that are somewhere else.
    @ObservationIgnored private var strays = 0
    /// Since when reports are about the real location, unless a place is set.
    @ObservationIgnored private var released = Date.now
    @ObservationIgnored private var hasNotedMark = false
    /// Leaves room in the log for everything else.
    @ObservationIgnored private var strayNotes = 0
    @ObservationIgnored private var realNotes = 0
    @ObservationIgnored private var lastStep = Date.distantPast

    override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        locationManager.pausesLocationUpdatesAutomatically = false
        locationManager.showsBackgroundLocationIndicator = true
        locationManager.requestWhenInUseAuthorization()
    }

    /// Returns whether it worked. Also switches automation on again if it is off.
    @discardableResult
    func teleport(to place: Place) async -> Bool {
        guard activity == nil else { return false }
        activity = "Teleporting"
        defer { activity = nil }
        return await change(to: place)
    }

    /// Follows a pin that was dragged away from the place that is set. The screen changes
    /// at once, so that it doesn't flicker while the service catches up.
    func follow(from old: Place, to new: Place) async {
        guard activity == nil, old.isSamePoint(as: place) else { return }
        place = new
        _ = await change(to: new)
    }

    private func change(to place: Place) async -> Bool {
        wanted = place
        // The change that is running continues with the new place.
        guard !isChanging else { return false }
        isChanging = true
        let error = await catchUp()
        isChanging = false

        guard let wanted else {
            // Stopped in the meantime.
            await close()
            return false
        }
        if let error {
            self.place = confirmed
            show(error)
        } else if !wanted.isSamePoint(as: self.place) {
            self.place = wanted
        }
        if let confirmed {
            target = CLLocation(latitude: confirmed.latitude, longitude: confirmed.longitude)
            hasArrived = false
            strays = 0
            stayAwake()
        }
        return error == nil
    }

    /// Sets the latest choice at least once, and again while there is a newer one.
    private func catchUp() async -> (any Error)? {
        var isFirst = true
        while let next = wanted, isFirst || !next.isSamePoint(as: confirmed) {
            isFirst = false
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

    /// The place that is set, or else the real location. Waits if iOS is still looking for
    /// it, which takes about 12 seconds after Stop.
    func whereabouts() async -> Coordinate? {
        for _ in 0..<200 {
            if let place { return Coordinate(place.coordinate) }
            if let realLocation { return Coordinate(realLocation.coordinate) }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return nil
    }

    /// Takes one step on a route. The place stays the same, so that the screen has
    /// nothing to do for it. Returns false if no location is set any more.
    func step(to position: Coordinate, course: Double, speed: Double) async throws -> Bool {
        guard place != nil, !isChanging else { return false }
        // With the direction and speed, other apps show the movement properly.
        let location = CLLocation(
            coordinate: position.onMap, altitude: 0,
            horizontalAccuracy: 5, verticalAccuracy: -1,
            course: course, speed: speed, timestamp: .now)
        target = location
        lastStep = .now
        try await service.move(to: location)
        return true
    }

    /// Names the point where a route ended or was paused.
    func arrive(at position: Route.Position) {
        guard place != nil, !isChanging else { return }
        let here = Place(position.coordinate.onMap)
        // Already there, and its name is known.
        guard !here.isSamePoint(as: place) else { return }
        (place, confirmed, wanted) = (here, here, here)
        Task {
            let found = await here.lookedUp()
            update(found)
        }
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
        // What was reported until now can still be about the simulated location.
        released = .now
        realLocation = nil
        realNotes = 0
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
                title: "Couldn't Install the Image", message: error.localizedDescription,
                canInstallImage: true, needsComputer: true)
            return
        }
        activity = nil
        if let wanted { await teleport(to: wanted) }
    }

    func show(_ error: any Error) {
        let details = error.localizedDescription
        switch (error as? Failure)?.reason {
        case .imageMissing where PairingRecord.load() != nil:
            problem = Problem(
                title: "Developer Image Missing",
                message: "PearPort needs a file from Apple to change the location. "
                    + "Connect to Wi-Fi to install it, about 20 MB.",
                canInstallImage: true)
        case .imageMissing:
            // Without a pairing record, only a computer can install it.
            problem = Problem(
                title: "Developer Image Missing",
                message: "PearPort needs a file from Apple to change the location. "
                    + "Connect this iPhone to a computer with a cable to install it. "
                    + "After that, changing the location works without the computer.",
                needsComputer: true)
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
        case .automationOff:
            problem = Problem(
                title: "Route Paused",
                message: "The location stays where it is. To go on, press Continue. The text about "
                    + "automation then comes back, because every step needs it.")
        case .other, nil:
            problem = Problem(title: "Couldn't Change the Location", message: details)
        }
    }

    /// Receiving locations is what lets PearPort keep running in the background. The
    /// simulated location would end with it.
    private func stayAwake() {
        realLocation = nil
        locationManager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        locationManager.allowsBackgroundLocationUpdates = true
        locationManager.startUpdatingLocation()
    }

    /// Goes on receiving locations, but only while PearPort is in front.
    private func letSleep() {
        released = .now
        realLocation = nil
        locationManager.allowsBackgroundLocationUpdates = false
        locationManager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        // Starting again makes iOS look for the real location at once.
        locationManager.stopUpdatingLocation()
        locationManager.startUpdatingLocation()
    }

    /// Shows in the log whether the real location slips through between two steps, and when.
    /// The log doesn't say how far away that is. Also shows when iOS loses track of the steps.
    private func noteStray(_ report: CLLocation, from target: CLLocation) {
        let distance = report.distance(from: target)
        let isVague = report.horizontalAccuracy > 30
        guard hasArrived, !isLate(report), isVague || distance > 25 + max(target.speed, 0) * 3, strayNotes < 100
        else { return }
        strayNotes += 1
        let isSimulated = report.sourceInformation?.isSimulatedBySoftware ?? false
        let details = "simulated, \(Int(distance)) m away, accuracy \(Int(report.horizontalAccuracy)) m"
        Log.write("Stray report: \(isSimulated ? details : "real"), "
            + "\(timing(of: report)), \(Int(Date.now.timeIntervalSince(lastStep) * 1000)) ms after a step")
    }

    /// The part of the second, and how old it is. Shows when iOS finds the real location.
    private func timing(of report: CLLocation) -> String {
        let part = report.timestamp.timeIntervalSince1970.truncatingRemainder(dividingBy: 1)
        return "at .\(String(format: "%03d", Int(part * 1000))), "
            + "\(Int(-report.timestamp.timeIntervalSinceNow * 1000)) ms old"
    }

    /// iOS can hold reports back for 20 seconds, and then deliver all of them at once. They
    /// are about places the route has passed already.
    private func isLate(_ report: CLLocation) -> Bool {
        report.sourceInformation?.isSimulatedBySoftware == true && report.timestamp.timeIntervalSinceNow < -3
    }

    /// The place that is set, or else the real location, if one is known already.
    var knownLocation: Coordinate? { (place?.coordinate ?? realLocation?.coordinate).map { Coordinate($0) } }

    /// Takes over a report while nothing is set. After Stop, the first ones can still be
    /// about the simulated location.
    private func noteRealLocation(_ report: CLLocation) {
        guard report.timestamp > released, report.sourceInformation?.isSimulatedBySoftware != true
        else { return }
        if realNotes < 10 {
            realNotes += 1
            Log.write("Real report: \(timing(of: report))")
        }
        if let target, report.distance(from: target) < 30, released.timeIntervalSinceNow > -15 { return }
        // The screen doesn't need to know about every meter.
        if let realLocation, report.distance(from: realLocation) < 10 { return }
        realLocation = report
    }
}

extension Simulator: @MainActor CLLocationManagerDelegate {
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        manager.startUpdatingLocation()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard !isChanging, let reported = locations.last else { return }
        guard place != nil, let target else { return noteRealLocation(reported) }
        // Several can come at once, and a real one doesn't have to be the last.
        for report in locations { noteStray(report, from: target) }
        // At high speeds, the report can be a few seconds behind.
        if reported.distance(from: target) < 1000 + max(target.speed, 0) * 5 {
            hasArrived = true
            strays = 0
            if !hasNotedMark {
                hasNotedMark = true
                let mark = reported.sourceInformation?.isSimulatedBySoftware
                Log.write("Marked as simulated: \(mark.map(String.init) ?? "no information")")
            }
            return
        }
        // The change takes a moment, so the old location doesn't count at first.
        guard hasArrived, !isLate(reported) else { return }
        strays += 1
        // A single one can slip in between two steps of a route.
        if strays == 3 {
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
