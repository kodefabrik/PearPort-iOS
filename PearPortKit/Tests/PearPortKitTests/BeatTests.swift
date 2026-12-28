import Foundation
import Testing

@testable import PearPortKit

struct BeatTests {
    @Test func stepsBetweenTwoReports() {
        for hundredths in 0..<100 {
            let now = Date(timeIntervalSince1970: 1_800_000_000 + Double(hundredths) / 100)
            let delay = Beat.delay(after: now)
            #expect(delay >= 0.25 && delay < 1.25)
            let step = (now.timeIntervalSince1970 + delay).truncatingRemainder(dividingBy: 1)
            #expect(abs(step - Beat.offset) < 0.001)
        }
    }
}
