// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "AgentTrail",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(
            name: "AgentTrail",
            path: "Sources/AgentTrail",
            linkerSettings: [.linkedLibrary("sqlite3")]
        )
    ],
    swiftLanguageModes: [.v5]
)
