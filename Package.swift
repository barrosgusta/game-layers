// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GameLayers",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "GameLayers", targets: ["GameLayers"])],
    targets: [
        .target(name: "GameLayersCore"),
        .executableTarget(name: "GameLayers", dependencies: ["GameLayersCore"]),
        .testTarget(name: "GameLayersCoreTests", dependencies: ["GameLayersCore"]),
    ]
)
