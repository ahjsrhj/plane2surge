// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Plane2Surge",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "Plane2SurgeCore",
            targets: ["Plane2SurgeCore"]
        ),
        .executable(
            name: "Plane2SurgeApp",
            targets: ["Plane2SurgeApp"]
        ),
    ],
    dependencies: [
        .package(
            url: "https://github.com/jpsim/Yams.git",
            from: "6.4.1"
        ),
        .package(
            url: "https://github.com/swiftlang/swift-testing.git",
            from: "6.2.4"
        ),
    ],
    targets: [
        .target(
            name: "Plane2SurgeCore",
            dependencies: [
                .product(name: "Yams", package: "Yams"),
            ]
        ),
        .executableTarget(
            name: "Plane2SurgeApp",
            dependencies: [
                "Plane2SurgeCore",
            ]
        ),
        .testTarget(
            name: "Plane2SurgeCoreTests",
            dependencies: [
                "Plane2SurgeCore",
                .product(name: "Testing", package: "swift-testing"),
            ]
        ),
        .testTarget(
            name: "Plane2SurgeAppTests",
            dependencies: [
                "Plane2SurgeApp",
                "Plane2SurgeCore",
                .product(name: "Testing", package: "swift-testing"),
            ]
        ),
    ]
)
