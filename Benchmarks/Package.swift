// swift-tools-version:5.9

import Foundation
import PackageDescription

/// The SDK checkout the benchmarks build against: this repository, or the one COUNTLY_SDK_PATH names, so CI can run
/// the same benchmarks against the base branch's SDK.
let sdkPath = Context.environment["COUNTLY_SDK_PATH"] ?? ".."

/// SwiftPM names a local package after its folder, so the product is looked up by that name.
let sdkPackage = URL(fileURLWithPath: sdkPath, relativeTo: URL(fileURLWithPath: Context.packageDirectory, isDirectory: true))
    .standardizedFileURL.lastPathComponent.lowercased()

let package = Package(
    name: "CountlyBenchmarks",
    platforms: [.iOS(.v16), .macOS(.v13)],
    dependencies: [.package(path: sdkPath)],
    targets: [
        .testTarget(
            name: "CountlyBenchmarks",
            dependencies: [.product(name: "Countly", package: sdkPackage)],
            path: "Tests/CountlyBenchmarks")
    ]
)
