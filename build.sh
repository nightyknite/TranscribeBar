#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
version=$(plutil -extract CFBundleShortVersionString raw -o - Info.plist)
app="build/$version/TranscribeBar.app"
case "${1:-local}" in
    local) optimization=-Onone ;;
    package) optimization=-O ;;
    *) echo "Usage: bash build.sh [local|package]" >&2; exit 2 ;;
esac
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" build/cache
if [[ ! -f build/TranscribeBar.icns || Tools/Icon.swift -nt build/TranscribeBar.icns ]]; then
    swiftc -module-cache-path "$PWD/build/cache" Tools/Icon.swift -o build/renderIcon
    build/renderIcon build/TranscribeBar.iconset
    iconutil --convert icns --output build/TranscribeBar.icns build/TranscribeBar.iconset
fi
cp build/TranscribeBar.icns "$app/Contents/Resources/"
cp LICENSE PRIVACY.md TERMS.md SECURITY.md THIRD_PARTY_NOTICES.md "$app/Contents/Resources/"
for locale in ja en; do
    mkdir -p "$app/Contents/Resources/$locale.lproj"
    for strings in Resources/"$locale.lproj"/*.strings; do
        plutil -lint "$strings"
        cp "$strings" "$app/Contents/Resources/$locale.lproj/"
    done
done
cp Info.plist "$app/Contents/"
source Tools/whisper.sh
cp "$model" "$app/Contents/Resources/"
cp "$src/LICENSE" "$app/Contents/Resources/whisper.cpp-LICENSE.txt"
cp Tools/Whisper-LICENSE.txt "$app/Contents/Resources/"
swiftc -swift-version 5 -target arm64-apple-macos26.0 -module-cache-path "$PWD/build/cache" \
    "$optimization" "${whisper_flags[@]}" Sources/*.swift -o "$app/Contents/MacOS/TranscribeBar"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
printf 'Built %s\n' "$app"
