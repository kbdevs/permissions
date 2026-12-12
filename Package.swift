// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Permissions",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "Permissions",
            targets: ["Permissions"]
        ),
    ],
    targets: [
        .target(
            name: "Permissions",
            path: "Sources/Permissions"
        ),
        .testTarget(
            name: "PermissionsTests",
            dependencies: ["Permissions"],
            path: "Tests/PermissionsTests"
        ),
    ]
)
