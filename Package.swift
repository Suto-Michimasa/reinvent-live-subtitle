// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "live-subtitle",
    platforms: [.macOS("26.0"), .iOS("26.0")],
    products: [
        .library(name: "LiveSubtitleCore", targets: ["LiveSubtitleCore"]),
    ],
    dependencies: [
        .package(url: "https://github.com/argmaxinc/WhisperKit.git", exact: "1.1.1"),
    ],
    targets: [
        .target(name: "LiveSubtitleCore", dependencies: [.product(name: "WhisperKit", package: "WhisperKit")]),
        .executableTarget(name: "transcribe-file", dependencies: ["LiveSubtitleCore"]),
        .executableTarget(name: "LiveSubtitle", dependencies: ["LiveSubtitleCore"]),
        .testTarget(name: "LiveSubtitleCoreTests", dependencies: ["LiveSubtitleCore"]),
    ],
    swiftLanguageModes: [.v5]
)
