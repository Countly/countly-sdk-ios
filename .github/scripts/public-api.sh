#!/bin/bash
# The public API of the SDK on each platform it supports, as Swift sees its Objective-C headers, written by Apple's
# swift-api-digester to api/<platform>/<module>.json. Countly is the module SwiftPM builds from include/;
# CountlyNotificationService is the header apps add to their notification service extension, or take from the
# Countly/NotificationService pod; CountlySessionReplay is the Session Replay library, from
# CountlySessionReplay/include, which has API on iOS only. The headers declare some API for some platforms only, so
# every platform has its own files.
#   bash .github/scripts/public-api.sh check    fails when the headers no longer match the api/ files
#   bash .github/scripts/public-api.sh update   rewrites the api/ files after a deliberate change; add a CHANGELOG.md line
# The files depend on the Xcode version, so write them with the Xcode the Public API workflow selects, or take the files
# that workflow uploads when the check fails. In check mode, PUBLIC_API_OUT names a folder for the files this Xcode
# wrote, and on GitHub the job summary lists what changed.
# In check mode, PUBLIC_API_BASE can name a checkout of another revision, the base branch of a pull request: its headers
# are compared with these the same way, and PUBLIC_API_CHANGES names the folder that gets breaking.txt, each change that
# breaks apps, and added.txt, each declaration only these headers have, one per line, for public_api_report.sh. They are
# written once every platform is compared, so a comparison that stops half way leaves none.
set -euo pipefail
cd "$(dirname "$0")/../.."
mode=${1:-check}
case "$mode" in
    check|update) ;;
    *)
        echo "usage: bash $0 check|update" >&2
        exit 2
        ;;
esac
modules="Countly CountlyNotificationService CountlySessionReplay"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
xcode=$(xcodebuild -version | sed -n 1p)
status=0
base=${PUBLIC_API_BASE:-}
if [ -n "$base" ]; then
    base=$(cd "$base" && pwd)
    : "${PUBLIC_API_CHANGES:?PUBLIC_API_CHANGES must name a folder when PUBLIC_API_BASE is set}"
    : > "$work/changes-breaking.txt"
    : > "$work/changes-added.txt"
fi

# Writes the module map that makes the headers of the tree in $1 the modules, into folder $2. A tree without the
# notification service header gets an empty module, so each of its declarations in the other tree counts as new.
modulemap() {
    local service="$1/CountlyNotificationService.h"
    mkdir -p "$2"
    if [ ! -f "$service" ]; then
        service="$2/CountlyNotificationService.h"
        echo '#import <Foundation/Foundation.h>' > "$service"
    fi
    cat > "$2/module.modulemap" <<EOF
module Countly {
    umbrella header "$1/include/Countly.h"
    export *
}

module CountlyNotificationService {
    header "$service"
    export *
}

module CountlySessionReplay {
    umbrella header "$PWD/CountlySessionReplay/include/CountlySessionReplay.h"
    export *
}
EOF
}

modulemap "$PWD" "$work"
if [ -n "$base" ]; then
    modulemap "$base" "$work/base-modules"
fi

# Prints what differs between a recorded API file and the API the headers declare now: the changes swift-api-digester
# finds breaking, then the declarations only the headers have. On GitHub the job summary gets the same lines.
#   $1 the platform's SDK
#   $2 the recorded file
#   $3 the file written from the headers
#   $4 the module and platform, for the summary's heading
report() {
    local breaking added text
    rm -f "$work/breaking.txt" "$work/reverse.txt"
    xcrun --sdk "$1" swift-api-digester -diagnose-sdk -input-paths "$2" -input-paths "$3" -o "$work/breaking.txt" >/dev/null 2>&1 || true
    xcrun --sdk "$1" swift-api-digester -diagnose-sdk -input-paths "$3" -input-paths "$2" -o "$work/reverse.txt" >/dev/null 2>&1 || true
    if [ ! -f "$work/breaking.txt" ] || [ ! -f "$work/reverse.txt" ]; then
        text="swift-api-digester could not compare the files; the difference below shows what changed."
    else
        breaking=$(grep -v -e '^/\*' -e '^$' "$work/breaking.txt" | sed 's/^/- /' || true)
        # Compared the other way round, a declaration only the headers have is one the digester calls removed.
        added=$(awk '/^\/\*/ { removed = ($0 == "/* Removed Decls */"); next } removed && NF { sub(/ has been removed$/, ""); print "+ " $0 }' "$work/reverse.txt")
        text="Breaks apps that use it (start the CHANGELOG.md line with \"! Minor breaking change !\"):
${breaking:-  nothing}
New declarations:
${added:-  none}"
    fi
    echo "$text"
    if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
        printf '### Public API changes: %s\n```\n%s\n```\n' "$4" "$text" >> "$GITHUB_STEP_SUMMARY"
    fi
}

# Compares the public API the base headers declare with the one these headers declare, and adds the changes that break
# apps and the declarations only these headers have to the lists for PUBLIC_API_CHANGES.
#   $1 the platform's SDK
#   $2 the module
#   $3 the platform's folder in api/
#   $4 the target
#   $5 the file written from these headers
compare_with_base() {
    local based="$work/$3/base-$2.json"
    xcrun --sdk "$1" swift-api-digester -dump-sdk -module "$2" -I "$work/base-modules" -I "$base/include" \
        -sdk "$(xcrun --sdk "$1" --show-sdk-path)" -target "$4" \
        -avoid-location -avoid-tool-args -abort-on-module-fail -o "$based"
    xcrun --sdk "$1" swift-api-digester -diagnose-sdk -input-paths "$based" -input-paths "$5" -o "$work/$3/base-breaking.txt"
    grep -v -e '^/\*' -e '^$' "$work/$3/base-breaking.txt" >> "$work/changes-breaking.txt" || true
    xcrun --sdk "$1" swift-api-digester -diagnose-sdk -input-paths "$5" -input-paths "$based" -o "$work/$3/base-reverse.txt"
    # Compared the other way round, a declaration only these headers have is one the digester calls removed.
    awk '/^\/\*/ { removed = ($0 == "/* Removed Decls */"); next } removed && NF { sub(/ has been removed$/, ""); print }' \
        "$work/$3/base-reverse.txt" >> "$work/changes-added.txt"
}

# Writes api/<platform>/<module>.json for each module, or compares it with the public API the headers declare on that
# platform, and with the base's when PUBLIC_API_BASE is set.
#   $1 the platform's folder in api/
#   $2 the platform's SDK
#   $3 the target, at the lowest version of the platform that Package.swift supports
platform() {
    local module file dumped
    mkdir -p "$work/$1"
    for module in $modules; do
        if [ "$module" = CountlySessionReplay ] && [ "$1" != ios ]; then
            continue
        fi
        file="api/$1/$module.json"
        dumped="$work/$1/$module.json"
        xcrun --sdk "$2" swift-api-digester -dump-sdk -module "$module" -I "$work" -I include -I CountlySessionReplay/include \
            -sdk "$(xcrun --sdk "$2" --show-sdk-path)" -target "$3" \
            -avoid-location -avoid-tool-args -abort-on-module-fail -o "$dumped"
        if [ "$mode" = check ] && [ -n "$base" ]; then
            compare_with_base "$2" "$module" "$1" "$3" "$dumped"
        fi
        if [ "$mode" = update ]; then
            mkdir -p "api/$1"
            cp "$dumped" "$file"
            echo "public-api, wrote $file with $xcode"
            continue
        fi
        if [ -f "$file" ] && cmp -s "$file" "$dumped"; then
            echo "public-api, the public API of $module on $1 is the one $file records ($xcode)"
            continue
        fi
        status=1
        echo "::error file=$file::The public API of $module on $1 differs from $file. If the change is deliberate, run bash .github/scripts/public-api.sh update with $xcode, or take the files the Public API workflow uploads, and add a CHANGELOG.md line."
        if [ -f "$file" ]; then
            report "$2" "$file" "$dumped" "$module on $1"
            diff -u "$file" "$dumped" | head -200 || true
        fi
        if [ -n "${PUBLIC_API_OUT:-}" ]; then
            mkdir -p "$PUBLIC_API_OUT/$1"
            cp "$dumped" "$PUBLIC_API_OUT/$1/"
        fi
    done
}

platform ios iphonesimulator arm64-apple-ios15.0-simulator
platform macos macosx arm64-apple-macos12.0
platform tvos appletvsimulator arm64-apple-tvos15.0-simulator
platform watchos watchsimulator arm64-apple-watchos9.0-simulator
platform visionos xrsimulator arm64-apple-xros1.0-simulator
if [ -n "$base" ]; then
    mkdir -p "$PUBLIC_API_CHANGES"
    sort -u "$work/changes-breaking.txt" > "$PUBLIC_API_CHANGES/breaking.txt"
    sort -u "$work/changes-added.txt" > "$PUBLIC_API_CHANGES/added.txt"
fi
exit $status
