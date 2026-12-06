// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Birkin",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "Birkin",
            path: "Sources/Birkin",
            // Scanned leather grain (CC0, see LEATHER-CREDITS.md).
            resources: [.copy("Resources/Leather"), .copy("Resources/Fabric")]
        )
    ]
)
