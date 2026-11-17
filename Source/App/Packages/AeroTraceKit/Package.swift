// swift-tools-version: 6.0
// AeroTraceKit: the application's testable Swift code (D-021). No C dependency, no third-party code (D-009).
// Tested hostless, from the T7: Scripts/build-app.sh (xcodebuild test) or `swift test` in this directory.
import PackageDescription

let package = Package(
    name: "AeroTraceKit",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "AeroModel", targets: ["AeroModel"]),
        .library(name: "AeroServices", targets: ["AeroServices"]),
        .library(name: "AeroApp", targets: ["AeroApp"]),
    ],
    targets: [
        .target(name: "AeroModel"),
        .target(name: "AeroServices", dependencies: ["AeroModel"]),
        .target(name: "AeroApp", dependencies: ["AeroModel", "AeroServices"]),
        .testTarget(name: "AeroModelTests", dependencies: ["AeroModel"]),
        .testTarget(name: "AeroServicesTests", dependencies: ["AeroServices", "AeroModel"]),
        .testTarget(name: "AeroAppTests", dependencies: ["AeroApp", "AeroServices", "AeroModel"]),
    ]
)
