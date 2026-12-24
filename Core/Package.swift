// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PeriphyCore",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "PeriphyCore", targets: ["PeriphyCore"])
    ],
    targets: [
        .target(name: "PeriphyCore"),
        .testTarget(name: "PeriphyCoreTests", dependencies: ["PeriphyCore"], exclude: ["Fixtures"])
    ]
)
