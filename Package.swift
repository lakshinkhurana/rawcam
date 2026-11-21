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
        )
    ],
    targets: [
        .target(
            name: "RawCam",
            path: "Sources/RawCam",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "RawCamTests",
            dependencies: ["RawCam"],
            path: "RawCamTests",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
