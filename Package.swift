// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "PearPort",
    platforms: [.iOS(.v27)],
    products: [
        // xtool turns the only library product into the app.
        .library(name: "PearPort", targets: ["PearPort"])
    ],
    targets: [
        .target(name: "PearPort")
    ]
)
