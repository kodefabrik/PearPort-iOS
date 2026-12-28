/// How to move, with the same speeds as PearPort for the desktop.
public enum Travel: String, CaseIterable, Codable, Sendable {
    case walk, run, ride, drive

    public var kilometersPerHour: Double {
        switch self {
        case .walk: 6
        case .run: 12
        case .ride: 20
        case .drive: 50
        }
    }

    /// The speeds that can be typed.
    public static let customSpeeds = 1.0...15_000
}
