// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Dictation",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Dictation"),
        .testTarget(name: "DictationTests", dependencies: ["Dictation"]),
    ],
    swiftLanguageModes: [.v6]
)
