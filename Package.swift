// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "wallvid",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "wallvid", path: "Sources/wallvid")
    ]
)
