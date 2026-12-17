// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Sway",
    platforms: [.macOS(.v14)],
    products: [
        // For SwayCam.xcodeproj, which builds the virtual camera from it.
        .library(name: "SwayEngine", targets: ["SwayEngine"]),
        .executable(name: "Sway", targets: ["Sway"]),
        .executable(name: "SwayCam", targets: ["SwayCam"]),
    ],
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
        ),
        // A prototype: the camera with a theme behind the person.
        // Built by scripts/build-cam.sh, not released.
        .executableTarget(
            name: "SwayCam",
            dependencies: ["SwayEngine"],
            path: "Sources/SwayCam",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
