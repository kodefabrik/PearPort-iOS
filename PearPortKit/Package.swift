// swift-tools-version: 6.4
import PackageDescription

// The parts of PearPort without a screen. A package of its own, so that its tests run on
// the computer, where the app itself can't.
let package = Package(
    name: "PearPortKit",
    // macOS is only there for the tests.
    platforms: [.iOS(.v27), .macOS(.v26)],
    products: [.library(name: "PearPortKit", targets: ["PearPortKit"])],
    targets: [
        .target(name: "PearPortKit"),
        .testTarget(name: "PearPortKitTests", dependencies: ["PearPortKit"]),
    ]
)
