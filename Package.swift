// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Clipshelf",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "ClipshelfCore"),
        .executableTarget(name: "Clipshelf", dependencies: ["ClipshelfCore"]),
        .testTarget(name: "ClipshelfCoreTests", dependencies: ["ClipshelfCore"]),
        .testTarget(name: "ClipshelfTests", dependencies: ["Clipshelf", "ClipshelfCore"]),
    ],
    swiftLanguageModes: [.v5]
)
