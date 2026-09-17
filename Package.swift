// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ScreenVeil",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "ScreenVeilCore", targets: ["ScreenVeilCore"])
    ],
    dependencies: [
        .package(url: "https://github.com/pointfreeco/swift-composable-architecture", from: "1.10.0"),
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.9.4")
    ],
    targets: [
        // Core logic library - testable, no main entry point
        .target(
            name: "ScreenVeilCore",
            dependencies: [
                .product(name: "ComposableArchitecture", package: "swift-composable-architecture"),
                .product(name: "Sparkle", package: "Sparkle")
            ],
            path: "Sources",
            exclude: ["App"],
            resources: [
                .process("Resources")
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Vision"),
                .linkedFramework("CoreImage"),
                .linkedFramework("CoreMotion"),
                .linkedFramework("IOBluetooth")
            ]
        ),
        // Executable target
        .executableTarget(
            name: "ScreenVeil",
            dependencies: ["ScreenVeilCore"],
            path: "Sources/App"
        ),
        // Test target
        .testTarget(
            name: "ScreenVeilTests",
            dependencies: [
                "ScreenVeilCore",
                .product(name: "ComposableArchitecture", package: "swift-composable-architecture")
            ],
            path: "Tests"
        )
    ]
)
