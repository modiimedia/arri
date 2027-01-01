// swift-tools-version: 5.10

import PackageDescription

let package = Package(
    name: "TestClientSwift",
    platforms: [
        .macOS(.v12),
    ],
    dependencies: [
        .package(name: "ArriClient", path: "../../../languages/swift/swift-client"),
    ],
    targets: [
        .target(
            name: "TestClientSwift",
            dependencies: ["ArriClient"]
        ),
        .testTarget(name: "TestClientSwiftTests", dependencies: ["TestClientSwift", "ArriClient"])
    ]
)
