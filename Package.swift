// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "DynamicIsland",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "DynamicIsland", targets: ["DynamicIsland"]),
        // Uygulamaya bağlanmaz: /usr/bin/perl tarafından yüklenir (bkz. NowPlayingBridge.m).
        .library(name: "NowPlayingBridge", type: .dynamic, targets: ["NowPlayingBridge"]),
    ],
    targets: [
        .executableTarget(
            name: "DynamicIsland",
            path: "Sources/DynamicIsland"
        ),
        .target(
            name: "NowPlayingBridge",
            path: "Sources/NowPlayingBridge"
        ),
        // Arayüzden bağımsız mantık: `swift test`.
        .testTarget(
            name: "DynamicIslandTests",
            dependencies: ["DynamicIsland"]
        ),
    ]
)
