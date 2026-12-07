// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LeftOpen",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "LeftOpenCore", targets: ["LeftOpenCore"]),
        .executable(name: "LeftOpenApp", targets: ["LeftOpenApp"]),
        .executable(name: "leftopen", targets: ["LeftOpenCLI"]),
    ],
    targets: [
        .target(name: "LeftOpenCore", path: "Sources/LeftOpenCore"),
        // Focusing a session's terminal or browser: AppKit, shared by the app and the CLI.
        .target(name: "LeftOpenControl", dependencies: ["LeftOpenCore"], path: "Sources/LeftOpenControl"),
        .executableTarget(name: "LeftOpenApp", dependencies: ["LeftOpenCore", "LeftOpenControl"], path: "Sources/LeftOpenApp",
                          resources: [.copy("Resources/FranklinSignature.svg"), .copy("Resources/GitHubMark.svg"),
                                      .copy("Resources/DoorClose.aiff"), .copy("Resources/DoorOpen.aiff"),
                                      .copy("Resources/DancingDog.gif"),
                                      .copy("Resources/AgentClaude.svg"), .copy("Resources/AgentGemini.svg")]),
        .executableTarget(name: "LeftOpenCLI", dependencies: ["LeftOpenCore", "LeftOpenControl"], path: "Sources/LeftOpenCLI"),
        .testTarget(name: "LeftOpenAppTests", dependencies: ["LeftOpenApp"], path: "Tests/LeftOpenAppTests"),
        .testTarget(name: "LeftOpenCoreTests", dependencies: ["LeftOpenCore"], path: "Tests/LeftOpenCoreTests"),
    ]
)
