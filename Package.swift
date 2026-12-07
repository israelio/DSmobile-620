// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DS620Scan",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "ScanCore", targets: ["ScanCore"]),
        .executable(name: "DS620Scan", targets: ["DS620Scan"]),
    ],
    targets: [
        .target(name: "ScanCore"),
        .executableTarget(name: "DS620Scan", dependencies: ["ScanCore"]),
        .testTarget(name: "ScanCoreTests", dependencies: ["ScanCore"]),
    ],
    swiftLanguageModes: [.v5]
)
