import Foundation

/// Something that went wrong, as text for the user.
struct Failure: LocalizedError {
    let errorDescription: String?

    init(_ description: String) {
        errorDescription = description
    }
}
