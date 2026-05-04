// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "SuperTouchBar",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "SuperTouchBar",
            path: "Sources/SuperTouchBar",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
