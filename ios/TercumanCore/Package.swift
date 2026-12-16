// swift-tools-version: 6.0
import PackageDescription

// The app's logic. Foundation only, so it builds and tests on Linux as well as on Apple platforms.
let package = Package(
    name: "TercumanCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "TercumanCore", targets: ["TercumanCore"]),
    ],
    targets: [
        .target(name: "TercumanCore"),
        .testTarget(name: "TercumanCoreTests", dependencies: ["TercumanCore"]),
    ],
    swiftLanguageModes: [.v6]
)
