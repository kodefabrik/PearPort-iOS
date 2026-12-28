import Foundation
import Testing

@testable import PearPortKit

struct JournalTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func file(_ notes: [(hoursAgo: Double, text: String)]) -> String {
        notes.map { Journal.line($0.text, at: now - $0.hoursAgo * 3600) }.joined()
    }

    @Test func keepsTheLastTwoHours() {
        var journal = Journal(file([(5, "Old"), (2.01, "Just over"), (1.99, "Just under"), (0, "New")]))
        #expect(journal.oldest == now - 5 * 3600)
        journal.dropOld(at: now)
        #expect(journal.file == file([(1.99, "Just under"), (0, "New")]))
        #expect(journal.oldest == Journal(journal.file).oldest)
    }

    @Test func dropsWhatItCannotRead() {
        // The lines had no date before.
        let journal = Journal("19:42:07  App opened\n0:00:23  Route finished\n\nnan x\n" + file([(1, "Two  words")]))
        #expect(journal.file == file([(1, "Two  words")]))
        #expect(Journal("").oldest == nil && Journal("").text().isEmpty)
    }

    @Test func showsTheTimeOfTheZone() {
        let journal = Journal(Journal.line("Location set\nand more", at: now))
        let (utc, paris) = (TimeZone(identifier: "UTC")!, TimeZone(identifier: "Europe/Paris")!)
        #expect(journal.text(in: utc) != journal.text(in: paris))
        #expect(journal.text(in: utc).hasSuffix("  Location set and more\n"))
    }
}
