// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Loud",
    platforms: [.macOS(.v13)],
    products: [.library(name: "LoudKit", targets: ["LoudKit"])],
    targets: [
        .target(name: "LoudKit"),
        .testTarget(name: "LoudKitTests", dependencies: ["LoudKit"]),
    ]
)
