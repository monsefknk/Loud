// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Loud",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "loud", targets: ["loud"])],
    targets: [
        .target(name: "LoudKit"),
        .executableTarget(name: "loud", dependencies: ["LoudKit"]),
        .testTarget(name: "LoudKitTests", dependencies: ["LoudKit"]),
    ]
)
