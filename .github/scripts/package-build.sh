#!/bin/bash
# Builds the libraries the Swift package offers the way an app takes them: a package that depends on the SDK checkout
# and imports Countly, CountlySessionReplay and CountlySessionReplaySwiftUI, for every platform the SDK supports. The
# Xcode project, which the other builds use, does not cover these libraries.
#   bash .github/scripts/package-build.sh [the SDK checkout, the current directory by default]
set -euo pipefail
sdk=$(cd "${1:-.}" && pwd)
identity=$(basename "$sdk" | tr '[:upper:]' '[:lower:]')
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

mkdir -p "$work/Sources/Consumer"
cat > "$work/Package.swift" <<EOF
// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Consumer",
    platforms: [.iOS(.v15), .macOS(.v12), .tvOS(.v15), .watchOS(.v9), .visionOS(.v1)],
    products: [.library(name: "Consumer", targets: ["Consumer"])],
    dependencies: [.package(path: "$sdk")],
    targets: [
        .target(name: "Consumer", dependencies: [
            .product(name: "Countly", package: "$identity"),
            .product(name: "CountlySessionReplay", package: "$identity"),
            .product(name: "CountlySessionReplaySwiftUI", package: "$identity"),
        ]),
    ]
)
EOF

cat > "$work/Sources/Consumer/Consumer.swift" <<'EOF'
import Countly
import CountlySessionReplay
import CountlySessionReplaySwiftUI
#if os(iOS)
import SwiftUI
#endif

/// Starts the SDK with Session Replay, as an app does.
public func startCountly() {
    let config = CountlyConfig()
    config.appKey = "key"
    config.host = "https://example.com"
    config.consents = [CLYConsent.sessionReplay]
    #if os(iOS)
    let replayConfig = CountlySessionReplayConfig()
    replayConfig.enableRecording()
    replayConfig.setMaskingLevel(.strict)
    CountlySessionReplay.sharedInstance().enable(with: replayConfig)
    #endif
    Countly.sharedInstance().start(with: config)
}

#if os(iOS)
/// A screen that masks a text and blocks a picture in recordings.
public struct MarkedScreen: View {
    public init() {}

    /// The screen.
    public var body: some View {
        VStack {
            Text("4111 1111 1111 1111").countlyMask()
            Circle().frame(width: 40, height: 40).countlyBlock()
        }
    }
}
#endif
EOF

for destination in "iOS Simulator" "macOS" "tvOS Simulator" "watchOS Simulator" "visionOS Simulator"; do
    echo "package-build, building the libraries for $destination"
    (cd "$work" && xcodebuild build -scheme Consumer -destination "generic/platform=$destination" \
        -derivedDataPath "$work/derived" CODE_SIGNING_ALLOWED=NO -quiet)
done
echo "package-build, the libraries build for every platform"
