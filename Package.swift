// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "passpop",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "PasspopCore"),
        .executableTarget(name: "passpop", dependencies: ["PasspopCore"]),
        .executableTarget(name: "PasspopApp", dependencies: ["PasspopCore"]),
        .testTarget(name: "PasspopCoreTests", dependencies: ["PasspopCore"]),
    ]
)
