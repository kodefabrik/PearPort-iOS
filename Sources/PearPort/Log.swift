import Foundation
import os

/// Notes what happens, to find problems on a real iPhone. It never contains
/// coordinates or place names, because it is made to be shared.
enum Log {
    private static let file = URL.cachesDirectory.appending(path: "log.txt")
    private static let lock = OSAllocatedUnfairLock()

    static func write(_ text: String) {
        #if DEBUG
        let line = "\(Date.now.formatted(date: .omitted, time: .standard))  \(text)\n"
        lock.withLock {
            guard let handle = try? FileHandle(forWritingTo: file) else {
                try? Data(line.utf8).write(to: file)
                return
            }
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
        }
        #endif
    }

    static var text: String { (try? String(contentsOf: file, encoding: .utf8)) ?? "" }
}
