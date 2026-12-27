// swift-tools-version: 6.4
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "ImageRenamerApp",
    platforms: [
        .macOS(.v27),
    ],
    targets: [
        .executableTarget(
            name: "ImageRenamerApp"
        ),
        .testTarget(
            name: "ImageRenamerAppTests",
            dependencies: ["ImageRenamerApp"]
        ),
    ]
)
