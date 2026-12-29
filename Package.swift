// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CueKeyCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "CueKeyCore",
            targets: ["CueKeyCore"]
        )
    ],
    targets: [
        .target(
            name: "CueKeyCore",
            path: "Shared/CueKeyCore"
        ),
        .testTarget(
            name: "CueKeyCoreTests",
            dependencies: ["CueKeyCore"],
            path: "Tests/CueKeyCoreTests",
            resources: [
                .copy("Fixtures")
            ]
        )
    ]
)
