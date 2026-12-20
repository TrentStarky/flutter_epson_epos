#!/bin/bash
# Runs the plugin's native iOS unit tests (ios/epson_epos/Tests) on a simulator.
#
# The Swift package depends on ../FlutterFramework, which only exists inside a Flutter app, so
# this stages a copy of the package next to a stub FlutterFramework package and puts the Flutter
# engine's Flutter.framework on the search path.
#
#   tool/test_ios_native.sh ["iPhone 18 Pro"]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FLUTTER_ROOT="${FLUTTER_ROOT:-$(dirname "$(dirname "$(readlink -f "$(command -v flutter)")")")}"
ENGINE="$FLUTTER_ROOT/bin/cache/artifacts/engine/ios/Flutter.xcframework/ios-arm64_x86_64-simulator"
[ -d "$ENGINE" ] || { echo "Flutter engine not found at $ENGINE (run flutter precache --ios)"; exit 1; }
SIM="${1:-$(xcrun simctl list devices available | grep -m1 -o 'iPhone[^(]*' | sed 's/ *$//')}"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
rsync -a --exclude .build --exclude .swiftpm "$ROOT/ios/epson_epos/" "$WORK/epson_epos/"
mkdir -p "$WORK/FlutterFramework/Sources/FlutterFramework"
touch "$WORK/FlutterFramework/Sources/FlutterFramework/FlutterFramework.swift"
cat > "$WORK/FlutterFramework/Package.swift" <<'SWIFT'
// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "FlutterFramework",
    products: [.library(name: "FlutterFramework", targets: ["FlutterFramework"])],
    targets: [.target(name: "FlutterFramework")]
)
SWIFT

cd "$WORK/epson_epos"
xcodebuild test -scheme epson_epos -destination "platform=iOS Simulator,name=$SIM" \
  -derivedDataPath "$WORK/dd" \
  FRAMEWORK_SEARCH_PATHS="$ENGINE" LD_RUNPATH_SEARCH_PATHS="$ENGINE" \
  2>&1 | grep -E "error:|Test Case .*(passed|failed)|XCTAssert|Executed|\*\* TEST" || true
