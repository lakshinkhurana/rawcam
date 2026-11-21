// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RawCam",
    platforms: [
        .iOS(.v17)
    ],
    products: [
        .library(
            name: "RawCam",
            targets: ["RawCam"]
        ),
        .library(
            name: "RawCamCore",
            targets: ["RawCamCore"]
        )
    ],
    targets: [
        .target(
            name: "RawCamCore",
            path: "Sources/RawCamCore",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .target(
            name: "RawCam",
            dependencies: [
                "RawCamCore"
            ],
            path: "Sources/RawCam",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "RawCamTests",
            dependencies: [
                "RawCamCore"
            ],
            path: "RawCamTests",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
