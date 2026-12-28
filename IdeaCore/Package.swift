// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "IdeaCore",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [.library(name: "IdeaCore", targets: ["IdeaCore"])],
    targets: [
        .target(name: "IdeaCore"),
        // Scores the AI on made-up ideas. Not part of the app.
        .executableTarget(name: "compare", dependencies: ["IdeaCore"], path: "Sources/Compare"),
        .testTarget(name: "IdeaCoreTests", dependencies: ["IdeaCore"]),
    ]
)
