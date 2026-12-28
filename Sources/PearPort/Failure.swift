import Foundation

/// Something that went wrong, as text for the user.
struct Failure: LocalizedError {
    enum Reason {
        /// The developer image isn't installed, or this iOS can't use it.
        case imageMissing
        /// UI automation is off, because the passcode wasn't entered.
        case notAllowed
        /// UI automation was switched off, usually with the volume buttons.
        case automationOff
        /// The service is gone, and with it the location it simulated.
        case connectionLost
        case other
    }

    let reason: Reason
    let errorDescription: String?

    init(_ description: String, reason: Reason = .other) {
        self.reason = reason
        errorDescription = description
    }
}
