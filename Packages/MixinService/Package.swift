// swift-tools-version: 6.3

import PackageDescription

let package = Package(
    name: "MixinService",
    platforms: [
        .iOS(.v16),
    ],
    products: [
        .library(name: "XKCP_FIPS202", targets: ["XKCP_FIPS202"]),
        .library(name: "MixinFoundation", targets: ["MixinFoundation"]),
        .library(name: "MixinAuth", targets: ["MixinAuth"]),
        .library(name: "MixinStorage", targets: ["MixinStorage"]),
        .library(name: "MixinTransport", targets: ["MixinTransport"]),
        .library(name: "MessagingCrypto", targets: ["MessagingCrypto"]),
        .library(name: "MessagingEngine", targets: ["MessagingEngine"]),
        .library(name: "MixinClient", targets: ["MixinClient"]),
        .library(name: "MixinReporting", targets: ["MixinReporting"]),
    ],
    dependencies: [
        .package(url: "https://github.com/Alamofire/Alamofire.git", from: "5.11.2"),
        .package(url: "https://github.com/SDWebImage/SDWebImage.git", from: "5.21.7"),
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.12.0"),
        .package(url: "https://github.com/MixinNetwork/libsignal-protocol-c.git", branch: "master"),
        .package(url: "https://github.com/bugsnag/bugsnag-cocoa.git", from: "6.38.1"),
        .package(url: "https://github.com/firebase/firebase-ios-sdk.git", from: "12.19.2"),
    ],
    targets: [
        .target(
            name: "MixinMarkdown",
            cSettings: [.headerSearchPath("md4c")],
            cxxSettings: [.headerSearchPath("md4c")],
        ),
        .binaryTarget(
            name: "XKCP_FIPS202",
            path: "Binaries/XKCP_FIPS202.xcframework",
        ),
        .target(
            name: "MixinFoundation",
            dependencies: [
                "XKCP_FIPS202",
            ],
        ),
        .target(
            name: "MixinAuth",
            dependencies: [
                "MixinFoundation",
            ],
        ),
        .target(
            name: "MixinStorage",
            dependencies: [
                "MixinFoundation",
                .product(name: "GRDB", package: "GRDB.swift"),
            ],
        ),
        .target(
            name: "MixinTransport",
            dependencies: [
                "MixinFoundation",
                "MixinAuth",
            ],
        ),
        .target(
            name: "MessagingCrypto",
            dependencies: [
                "MixinFoundation",
                "MixinStorage",
                .product(name: "libsignal-protocol-c", package: "libsignal-protocol-c"),
            ],
        ),
        .target(
            name: "MessagingEngine",
            dependencies: [
                "MixinFoundation",
                "MixinAuth",
                "MixinStorage",
                "MixinTransport",
                "MessagingCrypto",
            ],
        ),
        .target(
            name: "MixinClient",
            dependencies: [
                "MixinMarkdown",
                .product(name: "GRDB", package: "GRDB.swift"),
                "MixinFoundation",
                "MixinAuth",
                "MixinStorage",
                "MixinTransport",
                "MessagingCrypto",
                "MessagingEngine",
            ],
        ),
        .target(
            name: "MixinReporting",
            dependencies: [
                "MixinFoundation",
                .product(name: "Bugsnag", package: "bugsnag-cocoa"),
                .product(name: "FirebaseCore", package: "firebase-ios-sdk"),
                .product(name: "FirebaseCrashlytics", package: "firebase-ios-sdk"),
            ],
        ),
        .testTarget(
            name: "MixinClientTests",
            dependencies: [
                "MixinClient",
            ],
        ),
    ],
    swiftLanguageModes: [.v6],
)
