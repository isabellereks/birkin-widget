// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Birkin",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Birkin", path: "Sources/Birkin")
    ]
)
