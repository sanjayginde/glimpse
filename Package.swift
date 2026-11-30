// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Glimpse",
    platforms: [.macOS(.v13)],
    dependencies: [],
    targets: [
        .executableTarget(name: "Glimpse", path: "Sources"),
        // Calendar correctness suite — run by build-macos-app.sh before every build (Swift Testing; works with Command Line Tools)
        .testTarget(name: "GlimpseTests", dependencies: ["Glimpse"], path: "Tests/GlimpseTests"),
    ]
)
