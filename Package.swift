// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AIUsageMeter",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "AIUsageCore", targets: ["AIUsageCore"]),
    ],
    targets: [
        .target(name: "AIUsageCore"),
        .testTarget(name: "AIUsageCoreTests", dependencies: ["AIUsageCore"]),
    ]
)
