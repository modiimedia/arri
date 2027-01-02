// swift-tools-version: 6.0
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "swift-codegen-reference",
    platforms: [
        .iOS(.v13),
        .macCatalyst(.v13),
        .macOS(.v10_15),
        .tvOS(.v13),
        .watchOS(.v6),
    ],
    products: [
        // Products define the executables and libraries a package produces, making them visible to other packages.
        .library(
            name: "SwiftCodegenReference",
            targets: ["SwiftCodegenReference"]
        ),
        .executable(
            name: "SwiftCodegenReferenceMain",
            targets: ["SwiftCodegenReferenceMain"]
        )
    ],
    dependencies: [
        .package(name: "ArriClient", path: "../swift-client"),
    ],
    targets: [
        // Targets are the basic building blocks of a package, defining a module or a test suite.
        // Targets can depend on other targets in this package and products from dependencies.
        .executableTarget(
            name: "SwiftCodegenReferenceMain",
            dependencies: [
                "ArriClient",
                "SwiftCodegenReference"
            ]

        ),
        .target(
            name: "SwiftCodegenReference",
            dependencies: ["ArriClient"]
        ),
        .testTarget(
            name: "SwiftCodegenReferenceTests",
            dependencies: ["SwiftCodegenReference", "ArriClient"]),
    ],
    swiftLanguageModes: [.v5]
)
