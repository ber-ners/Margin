#!/usr/bin/env bash
# Package exactly one Xcode archive. Public releases fail closed.
set -euo pipefail
die() { echo "package-release: $*" >&2; exit 1; }
app='' version='' out=dist public=${MARGIN_REQUIRE_NOTARIZED:-0}
while (( $# )); do
    case "$1" in
        --app) app=$2; shift ;;
        --version) version=$2; shift ;;
        --output-dir) out=$2; shift ;;
        --require-notarized) public=1 ;;
        *) die "unknown argument $1" ;;
    esac
    shift
done

[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "${app##*/}" == Margin.app ]] || die "expected --app Margin.app --version X.Y.Z"
codesign --verify --deep --strict "$app"
if [[ $public == 1 ]]; then
    signature=$(codesign -dv --verbose=4 "$app" 2>&1)
    [[ "$signature" == *"Authority=Developer ID Application:"* ]] || die "ad-hoc signature is not eligible"
    : "${MARGIN_NOTARY_KEYCHAIN_PROFILE:?missing notary credentials}"
fi
plist="$app/Contents/Info.plist"
id=io.github.ber-ners.Margin
[[ $(plutil -extract CFBundleIdentifier raw "$plist") == "$id" ]] || die "wrong bundle ID"
[[ $(plutil -extract CFBundleShortVersionString raw "$plist") == "$version" ]] || die "wrong bundle version"
echo "packaged bundle version verified: $version"
minimum=$(plutil -extract LSMinimumSystemVersion raw "$plist")
agent="$app/Contents/Library/LaunchAgents/$id.launcher.plist"
program=$(plutil -extract BundleProgram raw "$agent")
[[ $(plutil -extract Label raw "$agent") == "$id.launcher" && "$program" == Contents/MacOS/MarginLauncher.app/Contents/MacOS/MarginLauncher && -x "$app/$program" ]] || die "invalid launcher"
[[ -x "$app/Contents/MacOS/marginctl" ]] || die "missing bundled marginctl"
mkdir -p "$out"
for notice in LICENSE THIRD_PARTY_NOTICES.md; do
    cmp "$notice" "$app/Contents/Resources/$notice"
    cp "$notice" "$out/"
done
zip="Margin-$version.zip"
dmg="Margin-$version.dmg"
if [[ $public == 1 ]]; then
    submit() { xcrun notarytool submit "$1" --keychain-profile "$MARGIN_NOTARY_KEYCHAIN_PROFILE" --wait; }
    ditto -c -k --keepParent "$app" "$out/submission.zip"
    submit "$out/submission.zip"
    rm -f "$out/submission.zip"
    xcrun stapler staple "$app"
    xcrun stapler validate "$app"
    spctl --assess --type execute "$app"
fi
ditto -c -k --sequesterRsrc --keepParent "$app" "$out/$zip"
hdiutil create -volname Margin -srcfolder "$app" -ov -format UDZO "$out/$dmg"
if [[ $public == 1 ]]; then
    codesign --timestamp --sign "$MARGIN_SIGN_IDENTITY" "$out/$dmg"
    submit "$out/$dmg"
    xcrun stapler staple "$out/$dmg"
    xcrun stapler validate "$out/$dmg"
fi
cd "$out"
for file in "$zip" "$dmg"; do shasum -a 256 "$file" > "$file.sha256"; done
zip_sha256=$(awk '{print $1}' "$zip.sha256")
printf 'MARKETING_VERSION=%s\nMACOSX_DEPLOYMENT_TARGET=%s\nARCHIVE_SHA256=%s\n' \
    "$version" "$minimum" "$zip_sha256" > "update.txt"
