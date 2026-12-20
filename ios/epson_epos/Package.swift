// swift-tools-version: 5.9
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "epson_epos",
    platforms: [
        .iOS("13.0")
    ],
    products: [
        .library(name: "epson-epos", targets: ["epson_epos"])
    ],
    dependencies: [
        .package(name: "FlutterFramework", path: "../FlutterFramework")
    ],
    targets: [
        .target(
            name: "epson_epos",
            dependencies: [
                .product(name: "FlutterFramework", package: "FlutterFramework"),
                "libepos2",
            ],
            resources: [
                .process("PrivacyInfo.xcprivacy")
            ]
        ),
        // Epson's dynamic ePOS2 SDK (2.39+). Xcode embeds it in the app; it carries Epson's own
        // privacy manifest. CocoaPods vendors the same xcframework (see ../epson_epos.podspec).
        .binaryTarget(name: "libepos2", path: "libepos2.xcframework"),
        // Native unit tests: run tool/test_ios_native.sh (needs Flutter's engine on the search path).
        .testTarget(name: "epson_eposTests", dependencies: ["epson_epos"]),
    ]
)
