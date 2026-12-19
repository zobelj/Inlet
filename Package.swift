// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Inlet",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Inlet",
            path: "Sources/Inlet",
            linkerSettings: [.linkedFramework("IOKit")]
        )
    ]
)
