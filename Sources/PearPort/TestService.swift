import CoreLocation
import Darwin

/// Sets the location through the test service in Apple's developer image.
///
/// The service is made for UI tests and is reached over XPC, inside iOS itself. That
/// makes it independent of any network: it also works on mobile data and in Airplane
/// Mode. It accepts every app with the debug permission, which all test builds have.
///
/// It ties the location to the connection: once PearPort closes it, or stops running,
/// the service brings the real location back.
///
/// Nothing here is public. The names are looked up while running, so that a change by
/// Apple leads to a message instead of a crash.
actor TestService {
    private static let framework =
        "/System/Developer/Library/Frameworks/XCUIAutomation.framework/XCUIAutomation"

    private var session: Session?
    private var automationIsOn = false

    /// Sets the location. The first time, iOS asks for the passcode to allow UI
    /// automation, because the service refuses to change anything without it.
    func set(_ location: CLLocation) async throws {
        let session = try await open()
        if automationIsOn, (try? await send(location, to: session)) != nil { return }

        // It can also be switched off in between, with the volume buttons.
        automationIsOn = false
        do {
            try await allowAutomation(in: session)
        } catch {
            // The connection may be the problem, so the next try starts with a new one.
            close()
            throw error
        }
        automationIsOn = true
        try await send(location, to: session)
    }

    /// The location the service simulates now, if any.
    func current() async throws -> CLLocation? {
        guard let session else { return nil }
        let answer: Reply<CLLocation> = try await answer("Current location", within: .seconds(5)) {
            reply in
            session.calls.getSimulatedLocation { reply(.success(Reply(value: $0, error: $1))) }
        }
        if let error = answer.error { throw Self.failure("Current location", error) }
        return answer.value
    }

    /// Ends the connection. The service then clears the location and switches UI
    /// automation off again.
    func close() {
        session?.calls.connection?.invalidate()
        session = nil
        automationIsOn = false
    }

    private func open() async throws -> Session {
        if let session { return session }
        let type = try Self.loadSessionType()
        // Selects the service of the developer image instead of the one in iOS.
        setenv("XCTestManagerVariant", "DDI", 1)

        let answer: Reply<Session> = try await answer("Test service", within: .seconds(10)) {
            reply in
            type.initiateSession { object, error in
                reply(.success(Reply(value: object.map(Session.init), error: error)))
            }
        }
        guard let opened = answer.value else { throw Self.failure("Test service", answer.error) }
        guard opened.calls.supportsLocationSimulation else {
            opened.calls.connection?.invalidate()
            throw Failure("Test service: it doesn't offer location simulation.")
        }
        session = opened
        return opened
    }

    private func allowAutomation(in session: Session) async throws {
        // Leaves time to type the passcode. The call blocks, so it gets its own thread.
        let _: Bool = try await answer("UI automation", within: .seconds(120)) { reply in
            Thread.detachNewThread {
                reply(Result {
                    try session.calls.enableAutomationMode()
                    return true
                })
            }
        }
    }

    private func send(_ location: CLLocation, to session: Session) async throws {
        // The first time, the service also starts its automation, which takes longer.
        let answer: Reply<Bool> = try await answer("Set location", within: .seconds(30)) { reply in
            session.calls.setSimulatedLocation(location) {
                reply(.success(Reply(value: $0, error: $1)))
            }
        }
        guard answer.value == true, answer.error == nil else {
            throw Self.failure("Set location", answer.error)
        }
    }

    /// Loads Apple's framework from the developer image and checks that it still has
    /// everything that is used here.
    private static func loadSessionType() throws -> any SessionType {
        guard dlopen(framework, RTLD_NOW) != nil else {
            let reason = dlerror().map { String(cString: $0) } ?? "no reason given"
            throw Failure("Developer image missing or not usable: \(reason)")
        }
        guard let type = NSClassFromString("XCTRunnerDaemonSession") else {
            throw Failure("Test framework: the session class is missing.")
        }
        let start = #selector((any SessionType).initiateSession(completion:))
        let calls = [
            #selector(getter: (any SessionCalls).supportsLocationSimulation),
            #selector(getter: (any SessionCalls).connection),
            #selector((any SessionCalls).enableAutomationMode),
            #selector((any SessionCalls).setSimulatedLocation(_:completion:)),
            #selector((any SessionCalls).getSimulatedLocation(reply:)),
        ]
        let missing =
            calls.filter { class_getInstanceMethod(type, $0) == nil }
            + [start].filter { class_getClassMethod(type, $0) == nil }
        guard missing.isEmpty else {
            let names = missing.map(NSStringFromSelector).joined(separator: ", ")
            throw Failure("Test framework: missing \(names)")
        }
        return unsafeBitCast(type as AnyObject, to: (any SessionType).self)
    }

    /// Waits for one answer. Without a limit, a lost connection would never answer.
    private func answer<Value: Sendable>(
        _ step: String, within limit: Duration,
        to ask: (@escaping @Sendable (Result<Value, any Error>) -> Void) -> Void
    ) async throws -> Value {
        // A stream ignores a second or late answer, unlike a continuation.
        let (answers, continuation) = AsyncStream.makeStream(of: Result<Value, any Error>.self)
        let timer = Task {
            try await Task.sleep(for: limit)
            continuation.yield(.failure(Failure("\(step): no answer within \(limit.components.seconds) s")))
        }
        defer { timer.cancel() }
        ask { continuation.yield($0) }
        for await answer in answers {
            do {
                return try answer.get()
            } catch let failure as Failure {
                throw failure
            } catch {
                throw Self.failure(step, error)
            }
        }
        throw CancellationError()
    }

    /// Names the step, and keeps Apple's domain and code, which say more than the text.
    private static func failure(_ step: String, _ error: (any Error)?) -> Failure {
        guard let error = error as NSError? else { return Failure("\(step): refused without a reason") }
        return Failure("\(step): \(error.localizedDescription) (\(error.domain) \(error.code))")
    }
}

/// What Apple's calls answer: a value, an error, or neither.
private struct Reply<Value: Sendable>: Sendable {
    let value: Value?
    let error: (any Error)?
}

/// Apple's session object. It only passes calls on to an XPC connection, which can be
/// used from any thread.
private struct Session: @unchecked Sendable {
    private let object: AnyObject

    init(_ object: AnyObject) {
        self.object = object
    }

    var calls: any SessionCalls { unsafeBitCast(object, to: (any SessionCalls).self) }
}

// The parts of Apple's private XCTRunnerDaemonSession that are used here. The types
// follow the ones in the framework of Xcode 27.3.

@objc private protocol SessionType {
    @objc(initiateSessionWithCompletion:)
    func initiateSession(completion: @escaping @Sendable (AnyObject?, (any Error)?) -> Void)
}

@objc private protocol SessionCalls {
    var supportsLocationSimulation: Bool { get }
    var connection: (any SessionConnection)? { get }

    @objc(enableAutomationModeWithError:)
    func enableAutomationMode() throws

    @objc(setSimulatedLocation:completion:)
    func setSimulatedLocation(
        _ location: CLLocation, completion: @escaping @Sendable (Bool, (any Error)?) -> Void)

    @objc(getSimulatedLocationWithReply:)
    func getSimulatedLocation(reply: @escaping @Sendable (CLLocation?, (any Error)?) -> Void)
}

@objc private protocol SessionConnection {
    func invalidate()
}
