#!/usr/bin/env bash
# Package exactly one Xcode archive. Public releases fail closed.
set -euo pipefail
die() { echo "package-release: $*" >&2; exit 1; }
app='' version='' out=dist public=${MARGIN_REQUIRE_NOTARIZED:-0} identity=''
while (( $# )); do
    case "$1" in
        --app) app=$2; shift 2 ;;
        --version) version=$2; shift 2 ;;
        --output-dir) out=$2; shift 2 ;;
        --require-notarized) public=1; shift ;;
        --fixed-identity) identity=$2; shift 2 ;;
        *) die "unknown argument $1" ;;
    esac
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
launcher="$app/Contents/MacOS/MarginLauncher.app"

# Fixed self-signed mode: re-sign the nested launcher BEFORE the outer bundle so
# the outer seal covers the launcher's final signature. The identity is supplied
# by the caller from the CI secret; there is no ad-hoc fallback.
if [[ -n "$identity" ]]; then
    [[ $public == 0 ]] || die "--fixed-identity and --require-notarized are mutually exclusive"
    sign_with_identity() {
        local bundle=$1
        local entitlements="$out/$(basename "$bundle").entitlements"
        rm -f "$entitlements"
        if codesign -d --entitlements "$entitlements" "$bundle" 2>/dev/null && [[ -s "$entitlements" ]]; then
            codesign --force --sign "$identity" --options runtime \
                --entitlements "$entitlements" "$bundle"
            rm -f "$entitlements"
        else
            rm -f "$entitlements"
            codesign --force --sign "$identity" --options runtime "$bundle"
        fi
    }
    sign_with_identity "$launcher"
    sign_with_identity "$app"
    for bundle in "$launcher" "$app"; do
        signature=$(codesign -dv --verbose=4 "$bundle" 2>&1)
        [[ "$signature" == *"Authority=$identity"* ]] || die "$bundle is not signed by the fixed identity"
    done
    codesign --verify --deep --strict "$app"
    echo "nested launcher and app signed by fixed identity: $identity"
fi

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
# Standard drag-to-Applications DMG: Margin.app beside an /Applications alias.
stage="$out/.dmg-stage-$version"
rm -rf "$stage"
mkdir -p "$stage"
ditto "$app" "$stage/Margin.app"
ln -s /Applications "$stage/Applications"
hdiutil create -volname Margin -srcfolder "$stage" -ov -format UDZO "$out/$dmg"
rm -rf "$stage"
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

# Generate a Homebrew Cask that always matches this exact release asset.
cat > "margin.rb" <<RUBY
cask "margin" do
  version "$version"
  sha256 "$zip_sha256"

  url "https://github.com/ber-ners/Margin/releases/download/margin-v#{version}/Margin-#{version}.zip"
  name "Margin"
  desc "Native macOS calendar, workspace, and edge dock"
  homepage "https://github.com/ber-ners/Margin"

  livecheck do
    url :url
    strategy :github_latest
  end

  app "Margin.app"

  caveats do
    <<~EOS
      This build is not notarized by Apple. On first launch, open Margin.app,
      dismiss the Gatekeeper warning, then approve it in System Settings >
      Privacy & Security > Open Anyway. Removing quarantine is optional and
      must be done by you, not by this cask.
    EOS
  end
end
RUBY
echo "generated Cask with SHA-256 $zip_sha256"
