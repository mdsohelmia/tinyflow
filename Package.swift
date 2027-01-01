// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TinyFlow",
    platforms: [.macOS(.v14)],
    targets: [
        // Built by scripts/build-tinyasr.sh
        .binaryTarget(name: "CTinyASR", path: "Vendor/CTinyASR.xcframework"),
        .target(name: "SpeechEngine", dependencies: ["CTinyASR"]),
        .target(
            name: "TinyFlowCore",
            dependencies: ["SpeechEngine"],
            linkerSettings: [.linkedLibrary("z")]
        ),
        .executableTarget(name: "TinyFlow", dependencies: ["SpeechEngine", "TinyFlowCore"]),
        .testTarget(name: "SpeechEngineTests", dependencies: ["SpeechEngine"]),
        .testTarget(name: "TinyFlowCoreTests", dependencies: ["TinyFlowCore", "SpeechEngine"]),
        .testTarget(name: "TinyFlowTests", dependencies: ["TinyFlow", "TinyFlowCore"]),
    ]
)
