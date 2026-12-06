#!/usr/bin/env bash
# Builds a universal (Apple Silicon + Intel) Birkin.app into ./build,
# plus a zip ready to attach to a GitHub release.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${VERSION:-$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Support/Info.plist)}"
APP="build/Birkin.app"

for arch in arm64 x86_64; do
  swift build -c release --triple "$arch-apple-macosx13.0"
done

rm -rf build && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create \
  .build/arm64-apple-macosx/release/Birkin \
  .build/x86_64-apple-macosx/release/Birkin \
  -output "$APP/Contents/MacOS/Birkin"
cp Support/Info.plist "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
cp Support/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# Scanned leather grain; the app falls back to procedural grain without it.
cp -R .build/arm64-apple-macosx/release/Birkin_Birkin.bundle "$APP/Contents/Resources/"

# Sign with a Developer ID if one is provided, otherwise ad-hoc.
codesign --force --options runtime --sign "${SIGN_IDENTITY:--}" "$APP" >/dev/null

(cd build && ditto -c -k --keepParent Birkin.app "Birkin-$VERSION.zip")
echo "Built $APP and build/Birkin-$VERSION.zip"
