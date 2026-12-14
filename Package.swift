// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Sway",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Sway",
            path: "Sources/Sway",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
