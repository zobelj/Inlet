// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Inlet",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.11.0"),
    ],
    targets: [
        .executableTarget(
            name: "Inlet",
            dependencies: [.product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/Inlet",
            linkerSettings: [
                .linkedFramework("IOKit"),
                // Sparkle.framework is embedded in Inlet.app/Contents/Frameworks.
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"]),
            ]
        )
    ]
)
