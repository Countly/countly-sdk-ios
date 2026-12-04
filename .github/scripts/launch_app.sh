#!/usr/bin/env bash
# Builds the launch benchmark app (Benchmarks/LaunchApp) for the iOS simulator: with an SDK checkout linked statically,
# as Swift Package Manager links it, and started in didFinishLaunching, or without the SDK at all. Its executable is
# stripped as Xcode strips an app it archives, so its size is what the app ships.
#   $1 SDK checkout, or "-" for the app without the SDK
#   $2 bundle identifier
#   $3 the .app to write
#   $4 a folder for the SDK build
#   $5 "full-queue" for the build that launches with 1000 stored requests and no connection, optional
set -euo pipefail
sdk=$1
bundle_id=$2
app=$3
work=$4
variant=${5:-}
sources=$(cd "$(dirname "$0")/../../Benchmarks/LaunchApp" && pwd)

rm -rf "$app"
mkdir -p "$app" "$work"
flags=()
if [ "$sdk" != "-" ]; then
  xcodebuild -project "$sdk/Countly.xcodeproj" -target Countly -configuration Release -sdk iphonesimulator \
    ARCHS=arm64 ONLY_ACTIVE_ARCH=NO MACH_O_TYPE=staticlib SYMROOT="$work" OBJROOT="$work/obj" CODE_SIGNING_ALLOWED=NO \
    build -quiet
  # -ObjC keeps the SDK's category-only object files, which a static link would otherwise drop
  flags=("$sources/../Tests/CountlyBenchmarks/ServerAnswers.swift" -D WITH_SDK -F "$work/Release-iphonesimulator" -framework Countly -Xlinker -ObjC
    -framework WebKit -framework CoreTelephony -framework UserNotifications -framework CoreLocation
    -framework WatchConnectivity)
  if [ "$variant" = full-queue ]; then flags+=(-D FULL_QUEUE); fi
fi
xcrun --sdk iphonesimulator swiftc -target arm64-apple-ios15.0-simulator -O -parse-as-library -Xlinker -dead_strip \
  ${flags[@]+"${flags[@]}"} "$sources/LaunchApp.swift" -o "$app/LaunchApp"
# no flags removes every symbol, Xcode's strip style for an application
xcrun strip "$app/LaunchApp"
sed "s/BUNDLE_ID/$bundle_id/" "$sources/Info.plist" > "$app/Info.plist"
codesign --force --sign - "$app"
