// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "PasteLite",
    defaultLocalization: "zh-Hans",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "PasteLite", targets: ["PasteLite"]),
        .executable(name: "pastelite-mcp", targets: ["PasteLiteMCP"])
    ],
    targets: [
        .target(name: "PasteCore"),
        .target(name: "PasteInfra", dependencies: ["PasteCore"]),
        .target(name: "PasteMCPKit"),
        .target(name: "PasteUI", dependencies: ["PasteCore", "PasteInfra"]),
        .executableTarget(
            name: "PasteLite",
            dependencies: ["PasteCore", "PasteInfra", "PasteUI"]
        ),
        .executableTarget(name: "PasteLiteMCP", dependencies: ["PasteMCPKit"]),
        .testTarget(name: "PasteCoreTests", dependencies: ["PasteCore"]),
        .testTarget(name: "PasteMCPKitTests", dependencies: ["PasteMCPKit"]),
        .testTarget(name: "PasteInfraTests", dependencies: ["PasteInfra", "PasteCore"]),
        .testTarget(name: "PasteUITests", dependencies: ["PasteUI", "PasteInfra", "PasteCore"]),
    ]
)
