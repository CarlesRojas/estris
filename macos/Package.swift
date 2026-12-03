// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Estris",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0"),
    ],
    targets: [
        .executableTarget(
            name: "Estris",
            dependencies: [.product(name: "Sparkle", package: "Sparkle"), "EstrisPowerShared"],
            path: "Sources/Estris"
        ),
        // Runs as root to keep the Mac awake with the lid closed; see its main.swift.
        .executableTarget(
            name: "EstrisPowerHelper",
            dependencies: ["EstrisPowerShared"],
            path: "Sources/EstrisPowerHelper"
        ),
        .target(
            name: "EstrisPowerShared",
            path: "Sources/EstrisPowerShared"
        ),
    ]
)
