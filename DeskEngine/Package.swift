// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "DeskEngine",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [
        .library(name: "DeskEngine", targets: ["DeskEngine"]),
        .executable(name: "desk-replay", targets: ["DeskReplay"]),
    ],
    targets: [
        .target(name: "DeskEngine"),
        .executableTarget(name: "DeskReplay", dependencies: ["DeskEngine"]),
        .testTarget(name: "DeskEngineTests", dependencies: ["DeskEngine"]),
    ]
)
