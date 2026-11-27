// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "QueBitCore",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "QueBitCore", targets: ["QueBitCore"])
    ],
    targets: [
        .target(
            name: "QueBitCore",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "QueBitCoreTests",
            dependencies: ["QueBitCore"],
            resources: [.copy("Fixtures")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        )
    ]
)
