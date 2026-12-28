import Foundation
import PearPortCore

/// Apple's developer image, which contains the service that sets the location. It is
/// installed together with PearPort. This is for when it is missing later.
///
/// The iPhone only accepts it with a signature from Apple, so a changed file can't be
/// installed.
enum DeveloperImage {
    private static let source = URL(
        string: "https://raw.githubusercontent.com/doronz88/DeveloperDiskImage/main/PersonalizedImages/Xcode_iOS_DDI_Cryptex/")!
    private static let files = [
        "BuildManifest.plist", "Image.dmg", "Image.dmg.trustcache", "Image.dmg.cryptex_info",
        "Image.dmg.root_hash",
    ]

    /// Downloads and installs the image. Needs Wi-Fi with internet.
    static func install() async throws {
        guard let record = PairingRecord.load() else {
            throw Failure("Connect the iPhone to a computer and install PearPort again.")
        }
        let folder = try await download()
        // The function blocks, so it runs outside the threads the app shares.
        let outcome = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: install(record: record, folder: folder))
            }
        }
        Log.write(outcome.message)
        guard outcome.succeeded else { throw Failure(outcome.message) }
    }

    private static func install(record: Data, folder: URL) -> (succeeded: Bool, message: String) {
        withUnsafeTemporaryAllocation(of: CChar.self, capacity: 512) { buffer in
            let message = buffer.baseAddress!
            message.pointee = 0
            let succeeded = record.withUnsafeBytes { bytes in
                pearport_install_image(
                    bytes.bindMemory(to: UInt8.self).baseAddress!, bytes.count,
                    folder.path, message, buffer.count)
            }
            return (succeeded, String(cString: message))
        }
    }

    /// Downloads the files that aren't there yet, about 20 MB, and returns their folder.
    private static func download() async throws -> URL {
        let folder = URL.cachesDirectory.appending(path: "DeveloperImage", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for file in files {
            let destination = folder.appending(path: file)
            guard !FileManager.default.fileExists(atPath: destination.path) else { continue }
            let (temporary, response) = try await URLSession.shared.download(
                from: source.appending(path: file))
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw URLError(.badServerResponse)
            }
            try FileManager.default.moveItem(at: temporary, to: destination)
        }
        return folder
    }
}
