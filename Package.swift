// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Lookout",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Lookout", targets: ["Lookout"]),
        .executable(name: "lookout-inspect", targets: ["LookoutInspect"]),
        .library(name: "LookoutCore", targets: ["LookoutCore"])
    ],
    targets: [
        .target(name: "CProcess", publicHeadersPath: "include"),
        .target(name: "LookoutCore", dependencies: ["CProcess"]),
        .executableTarget(name: "Lookout", dependencies: ["LookoutCore", "CProcess"]),
        .executableTarget(name: "LookoutInspect", dependencies: ["LookoutCore", "CProcess"]),
        .testTarget(name: "LookoutCoreTests", dependencies: ["LookoutCore", "CProcess"]),
        .testTarget(name: "LookoutAppTests", dependencies: ["Lookout", "LookoutCore", "CProcess"])
    ]
)
