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
    : "${MARGIN_SIGN_IDENTITY:?missing signing identity for DMG}"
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
launcher="$app/Contents/MacOS/MarginLauncher.app"

sign_tmp=''
stage=''
cleanup_packaging() {
    [[ -n "$sign_tmp" ]] && rm -rf "$sign_tmp"
    [[ -n "$stage" ]] && rm -rf "$stage"
}
trap cleanup_packaging EXIT

# Fixed self-signed mode: sign inside-out (embedded dylibs/frameworks -> marginctl ->
# nested launcher -> outer Margin.app) so every nested Mach-O matches the outer identity
# under Hardened Runtime. The identity is supplied by the caller from CI; no ad-hoc fallback.
if [[ -n "$identity" ]]; then
    [[ $public == 0 ]] || die "--fixed-identity and --require-notarized are mutually exclusive"
    # Use a private temporary directory: the output directory may not exist yet,
    # and entitlements must never leak into release artifacts.
    sign_tmp=$(mktemp -d "${TMPDIR:-/tmp}/margin-sign.XXXXXX")
    script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    repo_entitlements="$script_dir/../Calendr/Config/Calendr.AdHoc.entitlements"
    if [[ -f "$repo_entitlements" ]]; then
        app_entitlements="$repo_entitlements"
    else
        app_entitlements="$sign_tmp/Margin.entitlements.xml"
        cat > "$app_entitlements" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.network.server</key>
    <true/>
    <key>com.apple.security.files.bookmarks.app-scope</key>
    <true/>
    <key>com.apple.security.files.user-selected.executable</key>
    <true/>
    <key>com.apple.security.personal-information.calendars</key>
    <true/>
</dict>
</plist>
PLIST
    fi
    launcher_entitlements="$sign_tmp/MarginLauncher.entitlements.xml"
    cat > "$launcher_entitlements" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>com.apple.security.app-sandbox</key><true/></dict></plist>
PLIST
    sign_with_identity() {
        local target=$1
        local entitlements=${2:-}
        if [[ -n "$entitlements" ]]; then
            codesign --force --sign "$identity" --options runtime \
                --entitlements "$entitlements" "$target"
        else
            codesign --force --sign "$identity" --options runtime "$target"
        fi
    }
    if [[ -d "$app/Contents/Frameworks" ]]; then
        while IFS= read -r -d '' fw_bin; do
            sign_with_identity "$fw_bin"
        done < <(find "$app/Contents/Frameworks" -maxdepth 2 \( -name '*.dylib' -o -name '*.framework' \) -print0)
    fi
    cli="$app/Contents/MacOS/marginctl"
    sign_with_identity "$cli"
    sign_with_identity "$launcher" "$launcher_entitlements"
    sign_with_identity "$app" "$app_entitlements"
    for binary in "$cli" "$launcher" "$app"; do
        signature=$(codesign -dv --verbose=4 "$binary" 2>&1)
        [[ "$signature" == *"Authority=$identity"* ]] || die "$binary is not signed by the fixed identity"
    done
    check="$sign_tmp/$(basename "$launcher").check.entitlements"
    codesign -d --entitlements "$check" "$launcher" >/dev/null 2>&1 || true
    grep -Fq 'com.apple.security.app-sandbox' "$check" ||
        die "$launcher is missing app-sandbox entitlement"
    app_check="$sign_tmp/$(basename "$app").check.entitlements"
    codesign -d --entitlements "$app_check" "$app" >/dev/null 2>&1 || true
    grep -Fq 'com.apple.security.personal-information.calendars' "$app_check" ||
        die "$app is missing calendars entitlement"
    codesign --verify --deep --strict "$app"
    echo "nested binaries, launcher, and app signed by fixed identity: $identity"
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
if [[ -n "${MARGIN_ED25519_PRIVATE_KEY_BASE64:-}" ]]; then
    ed25519_sig=$(MARGIN_SIG_PAYLOAD="margin-v${version}"$'\n'"${zip_sha256}" python3 - <<'PY'
import base64, os, subprocess, tempfile

key_bytes = base64.b64decode(os.environ["MARGIN_ED25519_PRIVATE_KEY_BASE64"].strip())
payload = os.environ["MARGIN_SIG_PAYLOAD"].encode("utf-8")
# Wrap a 32-byte raw Ed25519 seed into PKCS#8 DER for OpenSSL pkeyutl.
if len(key_bytes) == 32:
    pkcs8_der = bytes.fromhex("302e020100300506032b657004220420") + key_bytes
else:
    pkcs8_der = key_bytes

with tempfile.NamedTemporaryFile() as key_file, tempfile.NamedTemporaryFile() as msg_file, tempfile.NamedTemporaryFile() as sig_file:
    key_file.write(pkcs8_der)
    key_file.flush()
    msg_file.write(payload)
    msg_file.flush()
    subprocess.run(
        ["openssl", "pkeyutl", "-sign", "-inkey", key_file.name, "-keyform", "DER",
         "-rawin", "-in", msg_file.name, "-out", sig_file.name],
        check=True
    )
    print(base64.b64encode(open(sig_file.name, "rb").read()).decode("ascii"))
PY
    )
    printf 'ARCHIVE_SIGNATURE=%s\n' "$ed25519_sig" >> "update.txt"
fi
