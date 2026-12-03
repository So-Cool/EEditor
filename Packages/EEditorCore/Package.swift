// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "EEditorCore",
    // Display text is in Sources/EEditorCore/Localizable.xcstrings (English only for now).
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "EEditorCore", targets: ["EEditorCore"]),
    ],
    targets: [
        // macOS system zlib (libz): matches the engine's level-9 streams byte-for-byte.
        .systemLibrary(name: "CZlib"),
        .target(
            name: "EEditorCore",
            dependencies: ["CZlib"],
            resources: [.process("Localizable.xcstrings")]
        ),
        .testTarget(
            name: "EEditorCoreTests",
            dependencies: ["EEditorCore"],
            exclude: ["Fixtures"]
        ),
    ]
)
