// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "PenLibraryCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "PenLibraryCore",
            targets: ["PenLibraryCore"]
        ),
    ],
    targets: [
        .target(
            name: "PenLibraryCore",
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ]
        ),
        .testTarget(
            name: "PenLibraryCoreTests",
            dependencies: ["PenLibraryCore"],
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ]
        ),
    ]
)
