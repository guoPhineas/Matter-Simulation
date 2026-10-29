// swift-tools-version: 6.0
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "Swift-Matter",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        // Products define the executables and libraries a package produces, making them visible to other packages.
        .library(
            name: "Swift-Matter",
            targets: ["Swift_Matter"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/leif-ibsen/SwiftECC", revision: "85c529c9c56b649a8d8edcef60aab3925ab0f69f"),
        .package(url: "https://github.com/leif-ibsen/BigInt", from: "1.21.0"),
    ],
    targets: [
        .target(name: "MatterCryptoPrimitives", publicHeadersPath: "include"),
        // Targets are the basic building blocks of a package, defining a module or a test suite.
        // Targets can depend on other targets in this package and products from dependencies.
        .target(
            name: "Swift_Matter",
            dependencies: ["MatterCryptoPrimitives", .product(name: "SwiftECC", package: "SwiftECC"), .product(name: "BigInt", package: "BigInt")],
            resources: [.process("Resources")]
        ),
        .testTarget(
            name: "Swift_MatterTests",
            dependencies: ["Swift_Matter"]
        ),

    ]
)
