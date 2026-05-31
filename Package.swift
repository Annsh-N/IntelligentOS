// swift-tools-version: 6.1

import PackageDescription

let package = Package(
    name: "FlowLayer",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "FlowLayerCore", targets: ["FlowLayerCore"]),
        .executable(name: "FlowLayer", targets: ["FlowLayerApp"])
    ],
    targets: [
        .target(
            name: "FlowLayerCore",
            swiftSettings: [
                .enableUpcomingFeature("ExistentialAny")
            ]
        ),
        .executableTarget(
            name: "FlowLayerApp",
            dependencies: ["FlowLayerCore"],
            swiftSettings: [
                .enableUpcomingFeature("ExistentialAny")
            ]
        ),
        .testTarget(
            name: "FlowLayerCoreTests",
            dependencies: ["FlowLayerCore"],
            swiftSettings: [
                .enableUpcomingFeature("ExistentialAny")
            ]
        )
    ]
)
