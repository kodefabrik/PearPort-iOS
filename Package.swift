// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "PearPort",
    platforms: [.iOS(.v27)],
    products: [
        // xtool turns the only library product into the app.
        .library(name: "PearPort", targets: ["PearPort"])
    ],
    dependencies: [.package(path: "PearPortKit")],
    targets: [
        .target(name: "PearPort", dependencies: ["PearPortCore", "PearPortKit"]),
        // The Rust library. build.sh compiles it before every build.
        .binaryTarget(name: "PearPortCore", path: "core/PearPortCore.xcframework"),
    ]
)
