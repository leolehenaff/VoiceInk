// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VoiceInk",
    platforms: [
        .macOS(.v14)
    ],
    dependencies: [
        .package(url: "https://github.com/sindresorhus/KeyboardShortcuts.git", from: "2.4.0")
    ],
    targets: [
        .executableTarget(
            name: "VoiceInk",
            dependencies: ["KeyboardShortcuts"],
            path: "Sources/VoiceInk"
        ),
        .testTarget(
            name: "VoiceInkTests",
            dependencies: ["VoiceInk"],
            path: "Tests/VoiceInkTests"
        )
    ]
)
