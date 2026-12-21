// swift-tools-version: 6.0
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "MemoKit",
    platforms: [
      .iOS(.v18),
      .visionOS(.v1),
      .macCatalyst(.v18),
    ],
    products: [
        .library(
            name: "MemoKit",
            targets: ["MemoKit"]
        ),
    ],
    dependencies: [
        .package(name: "Models", path: "../Models"),
        .package(name: "MemoData", path: "../MemoData"),
        .package(name: "DesignSystem", path: "../DesignSystem"),
        .package(url: "https://github.com/hmlongco/Factory", from: "3.7.1"),
    ],
    targets: [
        .target(
            name: "MemoKit",
            dependencies: [
                .product(name: "Models", package: "Models"),
                .product(name: "MemoData", package: "MemoData"),
                .product(name: "DesignSystem", package: "DesignSystem"),
                .product(name: "FactoryKit", package: "Factory"),
            ]
        ),
        .testTarget(
            name: "MemoKitTests",
            dependencies: ["MemoKit"],
            path: "Tests/MemoKitTests"
        ),
    ]
)
