#!/bin/bash
# Local builds are always marked as such. Only release mode calls Apple.
set -euo pipefail
cd "$(dirname "$0")"
version=$(plutil -extract CFBundleShortVersionString raw -o - Info.plist)
mode=${1:-local}
base="TranscribeBar-$version-arm64"
case "$mode" in
    local) base="$base-local" ;;
    release)
        : "${DEVELOPER_ID:?Set DEVELOPER_ID to the Developer ID Application identity}"
        : "${NOTARY_PROFILE:?Set NOTARY_PROFILE to the notarytool keychain profile}"
        [[ "$DEVELOPER_ID" == "Developer ID Application: "* ]] || { echo "Developer ID Application identity required" >&2; exit 2; }
        security find-identity -v -p codesigning | grep -F "\"$DEVELOPER_ID\"" >/dev/null || { echo "Signing identity unavailable" >&2; exit 2; }
        ;;
    *) echo "Usage: bash package.sh [local|release]" >&2; exit 2 ;;
esac

bash build.sh package
out="$PWD/build/$version/$mode"
mkdir -p "$out"
work=$(mktemp -d "$PWD/build/dmg.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
stage="$work/contents"
app="$stage/TranscribeBar.app"
image="$work/$base.dmg"
# Use an explicit resource list. Never bundle caches or local app data.
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
cp "build/$version/TranscribeBar.app/Contents/Resources/"{TranscribeBar.icns,ggml-small-q5_1.bin,Whisper-LICENSE.txt,whisper.cpp-LICENSE.txt} "$app/Contents/Resources/"
cp "build/$version/TranscribeBar.app/Contents/MacOS/TranscribeBar" "$app/Contents/MacOS/"
ln -s /Applications "$stage/Applications"
if [[ "$mode" == release ]]; then
    codesign --force --options runtime --timestamp --entitlements Tools/TranscribeBar.entitlements --sign "$DEVELOPER_ID" "$app"
else
    codesign --force --sign - "$app"
fi
codesign --verify --strict --verbose "$app"
hdiutil create -fs HFS+ -srcfolder "$stage" -volname "TranscribeBar $version" -format UDZO "$image"
if [[ "$mode" == release ]]; then
    codesign --timestamp --sign "$DEVELOPER_ID" "$image"
    xcrun notarytool submit "$image" --keychain-profile "$NOTARY_PROFILE" --wait --output-format plist > "$work/submission.plist"
    plutil -p "$work/submission.plist"
    [[ $(plutil -extract status raw -o - "$work/submission.plist") == Accepted ]] || exit 1
    xcrun stapler staple "$image"
    xcrun stapler validate "$image"
    codesign --verify --verbose "$image"
    spctl --assess --type open --context context:primary-signature --verbose "$image"
fi
hdiutil verify "$image"
(cd "$work" && shasum -a 256 "$base.dmg" > "$base.dmg.sha256")
mv "$image" "$image.sha256" "$out/"
printf 'Package: %s/%s.dmg\n' "$out" "$base"
