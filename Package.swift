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
        .executable(name: "SwayCamExtension", targets: ["SwayCamExtension"]),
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
        // The virtual camera: the camera with a theme behind the person.
        // SwayCam.xcodeproj builds and signs it (scripts/build-cam.sh), with
        // the extension inside the app; here they are only compiled, so CI
        // catches them breaking. Not released.
        .executableTarget(
            name: "SwayCam",
            dependencies: ["SwayEngine"],
            path: "Sources/SwayCam",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "SwayCamExtension",
            path: "Sources/SwayCamExtension",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
