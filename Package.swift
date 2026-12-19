// swift-tools-version: 6.2
import PackageDescription

let projectSwiftSettings: [SwiftSetting] = [
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("MemberImportVisibility"),
    .treatAllWarnings(as: .error),
]

let package = Package(
    name: "Dictate",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(
            name: "DictateCore",
            targets: ["DictateCore"]
        ),
        .executable(
            name: "Dictate",
            targets: ["Dictate"]
        ),
    ],
    dependencies: [
        // Opt out of TTS, Diarizer, and the prebuilt Rust NemoTextProcessing xcframework.
        .package(
            url: "https://github.com/FluidInference/FluidAudio.git",
            from: "0.18.7",
            traits: []
        ),
        .package(
            url: "https://github.com/argmaxinc/argmax-oss-swift.git",
            from: "1.1.1"
        ),
        .package(
            url: "https://github.com/sparkle-project/Sparkle",
            from: "2.11.0"
        ),
    ],
    targets: [
        .target(
            name: "DictateCore",
            swiftSettings: projectSwiftSettings
        ),
        .executableTarget(
            name: "Dictate",
            dependencies: [
                "DictateCore",
                .product(name: "FluidAudio", package: "FluidAudio"),
                .product(name: "WhisperKit", package: "argmax-oss-swift"),
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            swiftSettings: projectSwiftSettings
        ),
        .testTarget(
            name: "DictateCoreTests",
            dependencies: ["DictateCore"],
            swiftSettings: projectSwiftSettings
        ),
    ],
    swiftLanguageModes: [.v6]
)
