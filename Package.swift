// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RecallaAgentKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "RecallaAgentKit", targets: ["RecallaAgentKit"])],
    targets: [
        .target(name: "RecallaAgentKit", resources: [.process("Resources")]),
        .testTarget(name: "RecallaAgentKitTests", dependencies: ["RecallaAgentKit"])
    ]
)
