// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "IdeaCore",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [.library(name: "IdeaCore", targets: ["IdeaCore"])],
    targets: [
        .target(name: "IdeaCore"),
        .testTarget(name: "IdeaCoreTests", dependencies: ["IdeaCore"]),
    ]
)
