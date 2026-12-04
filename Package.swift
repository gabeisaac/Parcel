// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Parcel",
    platforms: [
        .macOS(.v14),
        .iOS(.v17)
    ],
    products: [
        .library(name: "ParcelCore", targets: ["ParcelCore"]),
        .library(name: "ParcelKit", targets: ["ParcelKit"])
    ],
    dependencies: [
        .package(url: "https://github.com/orlandos-nl/Citadel.git", exact: "0.12.1")
    ],
    targets: [
        .target(
            name: "ParcelCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "ParcelKit",
            dependencies: [
                "ParcelCore",
                .product(name: "Citadel", package: "Citadel")
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "ParcelCoreTests",
            dependencies: ["ParcelCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
