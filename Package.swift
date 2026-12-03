// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "PasteLite",
    defaultLocalization: "zh-Hans",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "PasteLite", targets: ["PasteLite"])
    ],
    targets: [
        .target(name: "PasteCore"),
        .target(name: "PasteInfra", dependencies: ["PasteCore"]),
        .target(name: "PasteUI", dependencies: ["PasteCore", "PasteInfra"]),
        .executableTarget(
            name: "PasteLite",
            dependencies: ["PasteCore", "PasteInfra", "PasteUI"]
        ),
        .testTarget(name: "PasteCoreTests", dependencies: ["PasteCore"]),
        .testTarget(name: "PasteInfraTests", dependencies: ["PasteInfra", "PasteCore"]),
    ]
)
