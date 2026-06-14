// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "WhisperBubble",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "WhisperBubble", targets: ["WhisperBubble"])
    ],
    targets: [
        .executableTarget(
            name: "WhisperBubble",
            path: "Sources/WhisperBubble",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Carbon"),
                .linkedFramework("Network"),
                .linkedFramework("Security"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .testTarget(
            name: "WhisperBubbleTests",
            dependencies: ["WhisperBubble"],
            path: "Tests/WhisperBubbleTests"
        )
    ]
)
