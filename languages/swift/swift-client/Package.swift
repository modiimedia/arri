// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "ArriClient",
    platforms: [
        .iOS(.v13),
        .macCatalyst(.v13),
        .macOS(.v10_15),
        .tvOS(.v13),
        .watchOS(.v6),
    ],
    products: [
        .library(
            name: "ArriClient",
            targets: ["ArriClient"]),
    ],
    dependencies: [
        .package(url: "https://github.com/swift-server/async-http-client.git", from: "1.25.2")
    ],
    targets: [
        .target(
            name: "ArriClient",
            dependencies: [
                .product(name: "AsyncHTTPClient", package: "async-http-client")
            ]
        ),
        .testTarget(
            name: "ArriClientTests",
            dependencies: ["ArriClient"]),
    ],
    swiftLanguageModes: [.v6]
)
