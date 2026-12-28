import Foundation
import os
import PearPortKit

/// Notes what happens, to find problems on a real iPhone. It never contains
/// coordinates or place names, because it is made to be shared.
enum Log {
    private static let file = URL.cachesDirectory.appending(path: "log.txt")
    /// Protects the file, and knows the time of its first line.
    private static let oldest = OSAllocatedUnfairLock<Date?>(initialState: nil)

    static func write(_ text: String) {
        #if DEBUG
        oldest.withLock { oldest in
            let now = Date.now
            // Not with every line, because all of the file is written again.
            if oldest.map({ now.timeIntervalSince($0) > Journal.span + 600 }) ?? true { oldest = trim(at: now) ?? now }
            let line = Data(Journal.line(text, at: now).utf8)
            guard let handle = try? FileHandle(forWritingTo: file) else {
                try? line.write(to: file)
                return
            }
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: line)
        }
        #endif
    }

    /// The last two hours.
    static var text: String {
        oldest.withLock { oldest in
            oldest = trim(at: .now)
            return read().text()
        }
    }

    static func clear() {
        oldest.withLock { oldest in
            try? FileManager.default.removeItem(at: file)
            oldest = nil
        }
    }

    private static func read() -> Journal {
        Journal((try? String(contentsOf: file, encoding: .utf8)) ?? "")
    }

    /// Returns the time of the first line that is left.
    private static func trim(at now: Date) -> Date? {
        var journal = read()
        journal.dropOld(at: now)
        try? Data(journal.file.utf8).write(to: file, options: .atomic)
        return journal.oldest
    }
}
