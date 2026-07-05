// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "WhisperBubble",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "WhisperBubble", targets: ["WhisperBubble"]),
        .executable(name: "WhisperBubbleChromeHost", targets: ["WhisperBubbleChromeHost"])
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
                .linkedFramework("ServiceManagement"),
                .linkedFramework("Speech")
            ]
        ),
        .executableTarget(
            name: "WhisperBubbleChromeHost",
            path: "Sources/WhisperBubbleChromeHost"
        ),
        .testTarget(
            name: "WhisperBubbleTests",
            dependencies: ["WhisperBubble"],
            path: "Tests/WhisperBubbleTests"
        )
    ]
)
