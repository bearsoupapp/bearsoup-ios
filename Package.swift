// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Bearsoup",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "Bearsoup", targets: ["Bearsoup"]),
    ],
    targets: [
        .target(name: "Bearsoup"),
        .testTarget(name: "BearsoupTests", dependencies: ["Bearsoup"]),
    ]
)
