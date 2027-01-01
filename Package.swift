// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "G49SE",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "MouseKit"),
        .target(name: "InputKit"),
        .executableTarget(name: "G49SE", dependencies: ["MouseKit", "InputKit"]),
        .executableTarget(name: "hwcheck", dependencies: ["MouseKit"]),
        .testTarget(name: "MouseKitTests", dependencies: ["MouseKit"]),
        .testTarget(name: "InputKitTests", dependencies: ["InputKit"], resources: [.copy("Fixtures")]),
    ]
)
