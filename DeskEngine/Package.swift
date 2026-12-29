// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "DeskEngine",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [.library(name: "DeskEngine", targets: ["DeskEngine"])],
    targets: [
        .target(name: "DeskEngine"),
        .testTarget(name: "DeskEngineTests", dependencies: ["DeskEngine"]),
    ]
)
