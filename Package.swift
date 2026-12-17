// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Sway",
    platforms: [.macOS(.v14)],
    targets: [
        .target(
            name: "SwayEngine",
            path: "Sources/SwayEngine",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "Sway",
            dependencies: ["SwayEngine"],
            path: "Sources/Sway",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
