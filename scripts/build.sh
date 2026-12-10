#!/bin/bash
set -euo pipefail

project_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
project="$project_dir/OpenNativeMonitor.xcodeproj"
scheme="OpenNative Monitor"
build_dir="${OPENNATIVE_MONITOR_BUILD_DIR:-$project_dir/.build/release}"
app="$build_dir/Build/Products/Release/OpenNative Monitor.app"

fail() { printf '%s\n' "$*" >&2; exit 1; }

[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] ||
    fail "Use an Apple Silicon Mac and a native arm64 terminal."
version="$(/usr/bin/sw_vers -productVersion)"
[[ "${version%%.*}" -ge 13 ]] || fail "macOS 13 or newer is required."
[[ -f "$project/project.pbxproj" && -f "$project/xcshareddata/xcschemes/$scheme.xcscheme" ]] ||
    fail "The OpenNative Monitor project or shared scheme is missing."
/usr/bin/xcodebuild -version >/dev/null 2>&1 ||
    fail "Install full Xcode, complete its first launch, and select it as the command-line toolchain."
/usr/bin/xcrun --sdk macosx --show-sdk-path >/dev/null 2>&1 ||
    fail "The selected Xcode installation does not provide a macOS SDK."

mkdir -p -- "$build_dir"
/usr/bin/xcodebuild -project "$project" -scheme "$scheme" -configuration Release \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath "$build_dir" \
    -disableAutomaticPackageResolution COMPILER_INDEX_STORE_ENABLE=NO ONLY_ACTIVE_ARCH=YES \
    CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
    "OTHER_SWIFT_FLAGS=${OPENNATIVE_MONITOR_SWIFT_FLAGS:-}" build
/usr/bin/codesign --verify --deep --strict "$app"
[[ "$(/usr/bin/lipo -archs "$app/Contents/MacOS/OpenNative Monitor")" == arm64 ]] ||
    fail "The executable is not arm64."
printf '\nRelease app: %s\n' "$app"
