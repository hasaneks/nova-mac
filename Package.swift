// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NovaMac",
    platforms: [.macOS(.v15)],
    products: [.library(name: "NovaCore", targets: ["NovaCore"])],
    targets: [
        .target(name: "NovaCore"),
        .testTarget(name: "NovaCoreTests", dependencies: ["NovaCore"])
    ]
)
