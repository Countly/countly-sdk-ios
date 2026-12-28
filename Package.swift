// swift-tools-version:5.9

import PackageDescription

let package = Package(

    name: "Countly",

    platforms:
    [
        .iOS(.v15),
        .macOS(.v12),
        .tvOS(.v15),
        .watchOS(.v9),
        .visionOS(.v1)
    ],

    products:
    [
        .library(
            name: "Countly",
            targets: ["Countly"]),
        .library(
            name: "CountlySessionReplay",
            targets: ["CountlySessionReplay"]),
        .library(
            name: "CountlySessionReplaySwiftUI",
            targets: ["CountlySessionReplaySwiftUI"])
    ],

    targets:
    [
        .target(
            name: "Countly",
            dependencies: [],
            path: ".",

            exclude:
            [
                "Info.plist",
                "Countly.podspec",
                "Countly-PL.podspec",
                "LICENSE",
                "README.md",
                "countly_dsym_uploader.sh",
                "format.sh",
                "CHANGELOG.md",
                "SECURITY.md",
                "CountlyTests/",
                "CountlySessionReplay/",
                "CountlySessionReplaySwiftUI/",
                "api/",
                "Benchmarks/"
            ],

            resources:
            [
                .copy("PrivacyInfo.xcprivacy")
            ],

            // the sources in the AI folder and the ones at the top level import each other's internal headers
            cSettings:
            [
                .headerSearchPath("."),
                .headerSearchPath("AI")
            ],

            linkerSettings:
            [
                .linkedFramework("Foundation"),
                .linkedFramework("UIKit", .when(platforms: [.iOS, .tvOS, .visionOS])),
                .linkedFramework("WatchKit", .when(platforms: [.watchOS])),
                .linkedFramework("WatchConnectivity", .when(platforms: [.iOS, .watchOS])),
                .linkedFramework("AppKit", .when(platforms: [.macOS])),
                .linkedFramework("IOKit", .when(platforms: [.macOS])),
                .linkedFramework("UserNotifications", .when(platforms: [.iOS, .macOS, .visionOS])),
                .linkedFramework("CoreLocation"),
                .linkedFramework("WebKit", .when(platforms: [.iOS, .visionOS])),
                .linkedFramework("CoreTelephony", .when(platforms: [.iOS]))
            ]),
        .target(
            name: "CountlySessionReplay",
            dependencies: ["Countly"],
            path: "CountlySessionReplay",

            exclude:
            [
                "README.md"
            ],

            cSettings:
            [
                // the recorder uses the SDK's own internals, which ship with it at the same version
                .headerSearchPath("..")
            ],

            linkerSettings:
            [
                .linkedFramework("UIKit", .when(platforms: [.iOS])),
                .linkedFramework("WebKit", .when(platforms: [.iOS]))
            ]),
        .target(
            name: "CountlySessionReplaySwiftUI",
            dependencies: ["CountlySessionReplay"],
            path: "CountlySessionReplaySwiftUI"),
        .testTarget(
            name: "CountlyTests",
            dependencies: ["Countly"]
        )
    ]
)
