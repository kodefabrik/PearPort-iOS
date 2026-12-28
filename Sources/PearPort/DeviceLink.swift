import Foundation
import PearPortCore

/// The connection to this iPhone's location simulation.
///
/// The Rust functions block, so they run on a queue of their own instead of the
/// threads that the rest of the app shares.
actor DeviceLink {
    struct Failure: LocalizedError {
        let errorDescription: String?
    }

    private let queue = DispatchSerialQueue(label: "DeviceLink", qos: .userInitiated)
    private var link: OpaquePointer?

    nonisolated var unownedExecutor: UnownedSerialExecutor {
        queue.asUnownedSerialExecutor()
    }

    isolated deinit {
        pearport_disconnect(link)
    }

    func connect(record: Data) throws -> String {
        disconnect()
        return try call { message, capacity in
            link = record.withUnsafeBytes { bytes in
                pearport_connect(
                    bytes.bindMemory(to: UInt8.self).baseAddress!, bytes.count, message, capacity)
            }
            return link != nil
        }
    }

    func prepareImage(folder: URL) throws -> String {
        let link = try connected()
        return try call { pearport_prepare_image(link, folder.path, $0, $1) }
    }

    func set(latitude: Double, longitude: Double) throws -> String {
        let link = try connected()
        return try call { pearport_set(link, latitude, longitude, $0, $1) }
    }

    func clear() throws -> String {
        let link = try connected()
        return try call { pearport_clear(link, $0, $1) }
    }

    func disconnect() {
        pearport_disconnect(link)
        link = nil
    }

    private func connected() throws -> OpaquePointer {
        guard let link else { throw Failure(errorDescription: "Not connected.") }
        return link
    }

    /// Runs a function that reports through a message, and throws that message if it failed.
    private func call(_ body: (UnsafeMutablePointer<CChar>, Int) -> Bool) throws -> String {
        try withUnsafeTemporaryAllocation(of: CChar.self, capacity: 512) { buffer in
            let message = buffer.baseAddress!
            message.pointee = 0
            let succeeded = body(message, buffer.count)
            let text = String(cString: message)
            guard succeeded else { throw Failure(errorDescription: text) }
            return text
        }
    }
}
