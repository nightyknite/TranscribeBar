#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(plutil -extract CFBundleShortVersionString raw -o - Info.plist)
mode=${1:-local}
base="TranscribeBar-$version-arm64"
case "$mode" in
    local) base="$base-local" ;;
    release) ;;
    *) echo "Usage: bash Tools/verify-dmg.sh [local|release]" >&2; exit 2 ;;
esac
root="$PWD"
cd "build/$version/$mode"
shasum -a 256 -c "$base.dmg.sha256"
if [[ "$mode" == release ]]; then
    codesign --verify --strict "$base.dmg"
    xcrun stapler validate "$base.dmg"
fi
mount=$(mktemp -d "$PWD/verification.XXXXXXXX")
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$mount" "$base.dmg"
trap 'hdiutil detach "$mount"; rmdir "$mount" 2>/dev/null || true' EXIT
app="$mount/TranscribeBar.app"
[[ $(readlink "$mount/Applications") == /Applications ]]
[[ $(plutil -extract CFBundleShortVersionString raw -o - "$app/Contents/Info.plist") == "$version" ]]
[[ -s "$app/Contents/Resources/TranscribeBar.icns" ]]
for document in ja.lproj/InfoPlist.strings en.lproj/{InfoPlist,Localizable}.strings LICENSE PRIVACY.md TERMS.md SECURITY.md THIRD_PARTY_NOTICES.md; do
    [[ -s "$app/Contents/Resources/$document" ]]
    case "$document" in
        *.lproj/*) original="$root/Resources/$document" ;;
        *) original="$root/$document" ;;
    esac
    cmp "$original" "$app/Contents/Resources/$document"
done
[[ -s "$app/Contents/Resources/Whisper-LICENSE.txt" && -s "$app/Contents/Resources/whisper.cpp-LICENSE.txt" ]]
echo "ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb  $app/Contents/Resources/ggml-small-q5_1.bin" | shasum -a 256 -c -
[[ -x "$app/Contents/MacOS/TranscribeBar" ]]
lipo "$app/Contents/MacOS/TranscribeBar" -verify_arch arm64
codesign --verify --strict --verbose "$app"
if [[ "$mode" == release ]]; then
    spctl --assess --type execute --verbose "$app"
fi
find "$app" -type f -print
