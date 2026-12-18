#!/bin/bash
set -eu
cd "$(dirname "$0")"
version=$(plutil -extract CFBundleShortVersionString raw -o - Info.plist)
app="build/$version/TranscribeBar.app"
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/"
swiftc -swift-version 5 -target arm64-apple-macos26.0 -module-cache-path "$PWD/build/cache" Sources/*.swift -o "$app/Contents/MacOS/TranscribeBar"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
printf 'Built %s\n' "$app"
