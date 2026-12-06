// swift-tools-version: 6.0
import PackageDescription

let package=Package(
name:"RawCam",
platforms:[.iOS(.v17),.macOS(.v14)],
products:[.library(name:"RawCam",targets:["RawCam"])],
targets:[.target(name:"RawCam",swiftSettings:[.swiftLanguageMode(.v5)])]
)
