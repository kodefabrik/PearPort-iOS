import Foundation

/// When a route takes its steps: once a second, like the reports of a real GPS.
///
/// Apple's service stops the simulation for a moment with every step. If iOS finds the real
/// location just then, every app gets it. GPS finds it right after each full second, so the
/// steps are taken halfway between.
public enum Beat {
    /// Seconds after a full second. The one report that got through came after 0.08.
    static let offset = 0.58

    /// The seconds until the next step.
    public static func delay(after now: Date) -> TimeInterval {
        let passed = (now.timeIntervalSince1970 - offset).truncatingRemainder(dividingBy: 1)
        let rest = 1 - passed
        // A step that is this close was just taken.
        return rest < 0.25 ? rest + 1 : rest
    }
}
