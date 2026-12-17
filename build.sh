#!/bin/bash
set -eu
cd "$(dirname "$0")"
app=build/0.3/TranscribeBar.app
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/"
swiftc -swift-version 5 -target arm64-apple-macos26.0 -module-cache-path "$PWD/build/cache" Sources/*.swift -o "$app/Contents/MacOS/TranscribeBar"
codesign --force --sign - "$app"
