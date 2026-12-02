// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "MP3deck",
    platforms: [.macOS(.v15)],
    targets: [
        // The playlist, file collection and the other logic that needs no audio device, tested.
        .target(name: "DeckCore"),
        .executableTarget(name: "MP3deck", dependencies: ["DeckCore"]),
        .testTarget(name: "DeckCoreTests", dependencies: ["DeckCore"]),
    ]
)
