import Foundation

/// Apple's developer image, which contains the location simulation. The iPhone only
/// accepts it with a signature from Apple, so a changed file can't be installed.
enum DeveloperImage {
    private static let source = URL(
        string: "https://raw.githubusercontent.com/doronz88/DeveloperDiskImage/main/PersonalizedImages/Xcode_iOS_DDI_Cryptex/")!
    private static let files = [
        "BuildManifest.plist", "Image.dmg", "Image.dmg.trustcache", "Image.dmg.cryptex_info",
        "Image.dmg.root_hash",
    ]

    /// Downloads the files that aren't there yet, about 20 MB, and returns their folder.
    static func download() async throws -> URL {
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
