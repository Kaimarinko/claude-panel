// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ClaudePanel",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "PanelCore"),
        .executableTarget(name: "ClaudePanel", dependencies: ["PanelCore"]),
        .testTarget(name: "PanelCoreTests", dependencies: ["PanelCore"]),
    ]
)
