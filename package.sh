#!/bin/bash
# Local builds are always marked as such. Only release mode calls Apple.
set -euo pipefail
cd "$(dirname "$0")"
version=$(plutil -extract CFBundleShortVersionString raw -o - Info.plist)
mode=${1:-local}
base="TranscribeBar-$version-arm64"
check_release() {
    local identities
    identities=$(security find-identity -v -p codesigning)
    if [[ "$identities" != *'"Developer ID Application: '* ]]; then
        echo 'No valid Developer ID Application signing identity was found in the Mac keychain.' >&2
        return 2
    fi
    if [[ "${DEVELOPER_ID:-}" != "Developer ID Application: "* ]] ||
        ! grep -F -- "\"$DEVELOPER_ID\"" <<< "$identities" >/dev/null; then
        echo 'Set DEVELOPER_ID to the full name of a valid Developer ID Application identity.' >&2
        return 2
    fi
    if [[ -z "${NOTARY_PROFILE:-}" ]]; then
        echo 'Set NOTARY_PROFILE to the name of the notarytool credentials in the keychain.' >&2
        return 2
    fi
    if ! xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" --output-format json >/dev/null; then
        echo 'The notarytool profile could not authenticate. Check the keychain profile and Apple service connection.' >&2
        return 2
    fi
}
case "$mode" in
    local) base="$base-local" ;;
    check-release) check_release; echo 'Signing identity and notarytool profile verified.'; exit ;;
    release) check_release ;;
    *) echo "Usage: bash package.sh [local|check-release|release]" >&2; exit 2 ;;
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
for locale in ja en; do
    mkdir -p "$app/Contents/Resources/$locale.lproj"
    for strings in Resources/"$locale.lproj"/*.strings; do
        plutil -lint "$strings"
        cp "$strings" "$app/Contents/Resources/$locale.lproj/"
    done
done
cp Info.plist "$app/Contents/"
cp "build/$version/TranscribeBar.app/Contents/Resources/"{TranscribeBar.icns,ggml-small-q5_1.bin,Whisper-LICENSE.txt,whisper.cpp-LICENSE.txt,LICENSE,PRIVACY.md,TERMS.md,SECURITY.md,THIRD_PARTY_NOTICES.md} "$app/Contents/Resources/"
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
    submission="$work/submission.plist"
    submit_status=0
    xcrun notarytool submit "$image" --keychain-profile "$NOTARY_PROFILE" --wait --output-format plist > "$submission" || submit_status=$?
    status=$(plutil -extract status raw -o - "$submission" 2>/dev/null || true)
    if [[ "$submit_status" -ne 0 || "$status" != Accepted ]]; then
        if [[ -s "$submission" ]]; then
            report=$(mktemp "$out/notarization.XXXXXXXX")
            cp "$submission" "$report"
            printf 'Submission result: %s\n' "$report" >&2
            submission_id=$(plutil -extract id raw -o - "$submission" 2>/dev/null || true)
            if [[ "$status" == Invalid && -n "$submission_id" ]]; then
                if xcrun notarytool log "$submission_id" --keychain-profile "$NOTARY_PROFILE" "$work/notarization.json"; then
                    cp "$work/notarization.json" "$report.json"
                    printf 'Apple notarization log: %s.json\n' "$report" >&2
                fi
            fi
        fi
        echo 'Notarization did not complete successfully. No new distribution DMG was exported.' >&2
        exit 1
    fi
    xcrun stapler staple "$image"
    xcrun stapler validate "$image"
    codesign --verify --verbose "$image"
    spctl --assess --type open --context context:primary-signature --verbose "$image"
fi
hdiutil verify "$image"
(cd "$work" && shasum -a 256 "$base.dmg" > "$base.dmg.sha256")
mv "$image" "$image.sha256" "$out/"
printf 'Package: %s/%s.dmg\n' "$out" "$base"
