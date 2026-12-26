#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
test "$(uname -s)" = Darwin
# Intel and Apple Silicon macOS SDKs can both target arm64. Only ship the verified arm64 binary.
version="$(cat VERSION)"
swift build -c release --arch arm64 -Xswiftc -warnings-as-errors
bin="$(swift build -c release --arch arm64 --show-bin-path)/Daybar"
test -x "$bin"
test "$(lipo -archs "$bin")" = arm64
rm -rf release
mkdir -p release/Daybar.app/Contents/MacOS release/Daybar.app/Contents/Resources
app="$PWD/release/Daybar.app"
cp "$bin" "$app/Contents/MacOS/Daybar"
cp Resources/Info.plist "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $version" "$app/Contents/Info.plist"
iconset="$PWD/release/Daybar.iconset"
mkdir -p "$iconset"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" Resources/icon.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
  double=$((size*2))
  sips -z "$double" "$double" Resources/icon.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$app/Contents/Resources/Daybar.icns"
rm -rf "$iconset"
# Personal/test build: explicit ad-hoc signature; no Apple Developer ID or notarization.
codesign --force --sign - --timestamp=none "$app"
codesign --verify --deep --strict --verbose=2 "$app"
stage="$PWD/release/staging"
mkdir -p "$stage"
ditto "$app" "$stage/Daybar.app"
ln -s /Applications "$stage/Applications"
hdiutil create -volname Daybar -srcfolder "$stage" -ov -format UDZO "$PWD/release/Daybar-macos-arm64.dmg"
hdiutil verify release/Daybar-macos-arm64.dmg
mount="$(mktemp -d)"
trap 'hdiutil detach "$mount" >/dev/null 2>&1 || true; rmdir "$mount" || true' EXIT
hdiutil attach -nobrowse -readonly -mountpoint "$mount" release/Daybar-macos-arm64.dmg
test -d "$mount/Daybar.app"
test -L "$mount/Applications"
test "$(lipo -archs "$mount/Daybar.app/Contents/MacOS/Daybar")" = arm64
codesign --verify --deep --strict "$mount/Daybar.app"
(cd release && shasum -a 256 Daybar-macos-arm64.dmg > Daybar-macos-arm64.sha256)
