// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "LPDeck",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "MusicCore"),
        .executableTarget(name: "LPDeck", dependencies: ["MusicCore"]),
        .testTarget(name: "MusicCoreTests", dependencies: ["MusicCore"]),
    ]
)
