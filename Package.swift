// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "Upkeep",
    platforms: [.macOS(.v27)],
    targets: [
        .executableTarget(name: "Upkeep"),
        .testTarget(name: "UpkeepTests", dependencies: ["Upkeep"]),
    ]
)
