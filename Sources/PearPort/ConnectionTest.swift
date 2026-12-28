import CoreLocation
import Network
import Observation

/// Tries the connection and records what happens, to find out where it works.
@MainActor @Observable
final class ConnectionTest: NSObject {
    /// Far away from most places, so a change is easy to see.
    static let target = CLLocationCoordinate2D(latitude: 48.8584, longitude: 2.2945)

    private(set) var log: [String]
    private(set) var isBusy = false
    private(set) var isConnected = false
    private(set) var isHolding = false
    private(set) var reported: CLLocation?

    private let link = DeviceLink()
    private let service = TestService()
    private let locationManager = CLLocationManager()
    private let network = NWPathMonitor()
    private var holding: Task<Void, Never>?
    private var lastNetwork = ""
    private static let logFile = URL.cachesDirectory.appending(path: "log.txt")

    override init() {
        // The log survives a restart of the app, to show what happened before it.
        let saved = try? String(contentsOf: Self.logFile, encoding: .utf8)
        log = saved?.split(separator: "\n").map(String.init) ?? []
        super.init()
        write("App opened")

        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        locationManager.pausesLocationUpdatesAutomatically = false
        locationManager.requestWhenInUseAuthorization()

        network.pathUpdateHandler = { [weak self] path in
            let name =
                path.usesInterfaceType(.wifi) ? "Wi-Fi"
                : path.usesInterfaceType(.cellular) ? "mobile data"
                : path.status == .satisfied ? "other" : "none"
            Task { @MainActor in self?.networkChanged(to: name) }
        }
        network.start(queue: .main)
    }

    func connect() async {
        await run("Connect") {
            let file = URL.documentsDirectory.appending(path: "PairingRecord.plist")
            guard let record = try? Data(contentsOf: file) else {
                throw Failure("Pairing record missing. Run ./build.sh pair on the computer.")
            }
            let result = try await self.link.connect(record: record)
            self.isConnected = true
            return result
        }
    }

    func installImage() async {
        await run("Developer image") {
            let folder = try await DeveloperImage.download()
            return try await self.link.prepareImage(folder: folder)
        }
    }

    func setLocation() async {
        await run("Set") {
            let result = try await self.link.set(
                latitude: Self.target.latitude, longitude: Self.target.longitude)
            self.hold {
                _ = try await self.link.set(
                    latitude: Self.target.latitude, longitude: Self.target.longitude)
            }
            return result
        }
    }

    /// Sets the location once and only watches it after that, to see whether it stays.
    func setLocationWithoutNetwork() async {
        await run("Set without network") {
            try await self.service.set(CLLocation(
                latitude: Self.target.latitude, longitude: Self.target.longitude))
            var arrived = false
            self.hold {
                // The change takes a moment, so the old location doesn't count at first.
                if self.reportsTarget == true {
                    arrived = true
                } else if arrived {
                    throw Failure("the iPhone reports another location")
                }
            }
            return "Location set"
        }
    }

    func checkWithoutNetwork() async {
        await run("Check") {
            guard let location = try await self.service.current() else {
                return "The service simulates no location"
            }
            return Self.isTarget(location)
                ? "The service simulates the test location" : "The service simulates another location"
        }
    }

    func clearLocationWithoutNetwork() async {
        stopHolding()
        await service.close()
        write("Clear without network: connection closed")
    }

    func clearLocation() async {
        stopHolding()
        await run("Clear") { try await self.link.clear() }
    }

    func disconnect() async {
        stopHolding()
        await link.disconnect()
        isConnected = false
        write("Disconnected")
    }

    func clearLog() {
        log = []
        try? FileManager.default.removeItem(at: Self.logFile)
    }

    /// Does something every 4 seconds, also in the background, and notes for how long
    /// that worked and whether iOS paused the app in between.
    private func hold(by repeating: @escaping () async throws -> Void) {
        holding?.cancel()
        isHolding = true
        // Receiving locations is what lets the app keep running in the background.
        locationManager.allowsBackgroundLocationUpdates = true
        locationManager.showsBackgroundLocationIndicator = true
        holding = Task {
            let start = ContinuousClock.now
            var last = start
            var minutes = 0
            while true {
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                let now = ContinuousClock.now
                if now - last > .seconds(15) {
                    write("App was paused for \((now - last).components.seconds) s")
                }
                last = now
                do {
                    try await repeating()
                } catch {
                    guard !Task.isCancelled else { return }
                    write("Lost after \((now - start).components.seconds) s: \(error.localizedDescription)")
                    stopHolding()
                    return
                }
                let elapsed = Int((now - start).components.seconds) / 60
                if elapsed >= minutes + 5 {
                    minutes = elapsed
                    write("Held for \(minutes) min")
                }
            }
        }
    }

    private func stopHolding() {
        holding?.cancel()
        holding = nil
        isHolding = false
        locationManager.allowsBackgroundLocationUpdates = false
    }

    private func run(_ name: String, _ work: () async throws -> String) async {
        isBusy = true
        defer { isBusy = false }
        do {
            write("\(name): \(try await work())")
        } catch {
            write("\(name) failed: \(error.localizedDescription)")
        }
    }

    private var reportsTarget: Bool? { reported.map(Self.isTarget) }

    private static func isTarget(_ location: CLLocation) -> Bool {
        location.distance(from: CLLocation(latitude: target.latitude, longitude: target.longitude)) < 1000
    }

    private func networkChanged(to name: String) {
        guard name != lastNetwork else { return }
        lastNetwork = name
        write("Network: \(name)")
    }

    private func write(_ text: String) {
        let time = Date.now.formatted(date: .omitted, time: .standard)
        log.append("\(time)  \(text)")
        try? log.joined(separator: "\n").write(to: Self.logFile, atomically: true, encoding: .utf8)
    }
}

extension ConnectionTest: @MainActor CLLocationManagerDelegate {
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways: manager.startUpdatingLocation()
        case .denied, .restricted: write("Location access is off for PearPort")
        default: break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        let jumped = reported.map { $0.distance(from: location) > 1000 } ?? true
        reported = location
        // Only says whether it is the test location: the log gets shared, and the real
        // location shouldn't be in it.
        if jumped {
            write(Self.isTarget(location)
                ? "iPhone reports the test location" : "iPhone reports another location")
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        write("Location: \(error.localizedDescription)")
    }
}
