// swift-tools-version: 6.4
import PackageDescription

// The parts of PearPort without a screen. A package of its own, so that its tests run on
// Linux, where the app itself can't be built for the computer.
let package = Package(
    name: "PearPortKit",
    platforms: [.iOS(.v27)],
    products: [.library(name: "PearPortKit", targets: ["PearPortKit"])],
    targets: [
        .target(name: "PearPortKit"),
        .testTarget(name: "PearPortKitTests", dependencies: ["PearPortKit"]),
    ]
)
