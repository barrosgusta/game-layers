// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "GameLayers",
    platforms: [.macOS(.v27)],
    products: [.executable(name: "GameLayers", targets: ["GameLayers"])],
    targets: [
        .target(name: "GameLayersCore"),
        .executableTarget(name: "GameLayers", dependencies: ["GameLayersCore"]),
        .testTarget(name: "GameLayersCoreTests", dependencies: ["GameLayersCore"]),
    ]
)
