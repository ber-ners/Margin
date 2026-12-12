#!/usr/bin/env bash
# Package an assembled Margin .app into verified zip + dmg artifacts
# with SHA-256 checksums. Native bash + macOS tooling only.
set -euo pipefail

die() {
    printf 'package-release: error: %s\n' "$*" >&2
    exit 1
}

info() {
    printf 'package-release: %s\n' "$*"
}

usage() {
    cat <<'EOF'
Usage: utils/package-release.sh [options]

Options:
  --version X.Y.Z        Release version (default: MARKETING_VERSION from assemble.env,
                         otherwise the version computed by utils/semver-next.sh)
  --skip-build           Use an existing .build/*.app instead of running assemble.sh release
  --output-dir <dir>     Artifact directory (default: .build/artifacts, a clean directory
                         that cannot collide with the SwiftPM .build/release symlink)
  --require-notarized    Require Developer ID signing and a passing Gatekeeper assessment
                         (also enabled by MARGIN_REQUIRE_NOTARIZED=1)
  -h, --help             Show this help

Signing/notarization inputs (environment):
  MARGIN_SIGN_IDENTITY            Developer ID identity passed to assemble.sh (default: ad-hoc)
  MARGIN_NOTARY_KEYCHAIN_PROFILE  notarytool keychain profile for submit + staple
  MARGIN_NOTARY_APPLE_ID / MARGIN_NOTARY_TEAM_ID / MARGIN_NOTARY_PASSWORD
                                  alternative notarytool credentials
EOF
}

REPO_ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || die "not inside a Git repository"
cd "$REPO_ROOT"

VERSION=""
SKIP_BUILD=false
OUTPUT_DIR=".build/artifacts"
REQUIRE_NOTARIZED=false
[[ "${MARGIN_REQUIRE_NOTARIZED:-0}" == "1" ]] && REQUIRE_NOTARIZED=true

while [[ $# -gt 0 ]]; do
    case "$1" in
        --version)
            shift
            VERSION="${1:-}"
            [[ -n "$VERSION" ]] || die "--version requires a value"
            ;;
        --version=*)
            VERSION="${1#*=}"
            [[ -n "$VERSION" ]] || die "--version requires a value"
            ;;
        --skip-build)
            SKIP_BUILD=true
            ;;
        --output-dir)
            shift
            OUTPUT_DIR="${1:-}"
            [[ -n "$OUTPUT_DIR" ]] || die "--output-dir requires a value"
            ;;
        --output-dir=*)
            OUTPUT_DIR="${1#*=}"
            [[ -n "$OUTPUT_DIR" ]] || die "--output-dir requires a value"
            ;;
        --require-notarized)
            REQUIRE_NOTARIZED=true
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            die "unknown option: $1"
            ;;
    esac
    shift
done

if [[ -z "$VERSION" ]]; then
    if [[ -f assemble.env ]]; then
        VERSION=$(awk -F= '/^MARKETING_VERSION=/ { print $2; exit }' assemble.env)
    fi
    if [[ -z "$VERSION" ]]; then
        VERSION=$(bash utils/semver-next.sh --format env | awk -F= '$1 == "NEXT_VERSION" { print $2; exit }')
    fi
fi
[[ -n "$VERSION" ]] || die "unable to determine a release version"

# The artifact name and the packaged bundle identity must both match the
# release version, otherwise the payload silently reports the baseline 1.26.4.
if [[ "$SKIP_BUILD" != true ]]; then
    info "assembling release build with version $VERSION"
    MARGIN_VERSION_OVERRIDE="$VERSION" ./assemble.sh release
fi

APP_PATH=""
for candidate in .build/Margin.app .build/Calendr.app; do
    if [[ -d "$candidate" ]]; then
        APP_PATH="$candidate"
        break
    fi
done
if [[ -z "$APP_PATH" ]]; then
    APP_PATH=$(find .build -maxdepth 1 -type d -name '*.app' -print 2>/dev/null | head -n 1)
fi
[[ -n "$APP_PATH" ]] || die "no assembled .app found under .build/ (run without --skip-build first)"
[[ -d "$APP_PATH" ]] || die "app bundle is not a directory: $APP_PATH"

info "verifying code signature of $APP_PATH"
if ! codesign --verify --deep --strict "$APP_PATH"; then
    die "codesign verification failed for $APP_PATH"
fi

# A public release must never be an ad-hoc build. Reject it before producing
# any publishable artifacts.
if [[ "$REQUIRE_NOTARIZED" == true ]]; then
    info "Developer ID signing and Gatekeeper assessment are required"
    CS_INFO=$(codesign --display --verbose=4 "$APP_PATH" 2>&1) || die "unable to read code signature of $APP_PATH"
    if printf '%s\n' "$CS_INFO" | grep -q 'Signature=adhoc'; then
        die "ad-hoc signature is not eligible for public release; sign with a Developer ID Application certificate"
    fi
    TEAM_ID=$(printf '%s\n' "$CS_INFO" | awk -F= '/TeamIdentifier=/ { print $2; exit }')
    if [[ -z "$TEAM_ID" || "$TEAM_ID" == "not set" ]]; then
        die "missing TeamIdentifier; public releases require Developer ID signing"
    fi
    info "Developer ID team identifier: $TEAM_ID"
fi

# Verify the packaged payload, not just the requested version. Without this,
# a stale assembly reports 1.26.4 inside a versioned release archive.
PLIST="$APP_PATH/Contents/Info.plist"
[[ -f "$PLIST" ]] || die "missing Info.plist at $PLIST"
PACKAGED_VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST" 2>/dev/null || true)
if [[ -z "$PACKAGED_VERSION" ]]; then
    PACKAGED_VERSION=$(plutil -extract CFBundleShortVersionString raw -o - "$PLIST" 2>/dev/null || true)
fi
if [[ "$PACKAGED_VERSION" != "$VERSION" ]]; then
    die "packaged bundle version '$PACKAGED_VERSION' does not match release version '$VERSION'"
fi
info "packaged bundle version verified: $PACKAGED_VERSION"

# Canonical notices must ship inside the signed bundle (copied by assemble.sh).
for notice in LICENSE THIRD_PARTY_NOTICES.md; do
    [[ -f "$APP_PATH/Contents/Resources/$notice" ]] || die "missing $notice inside $APP_PATH/Contents/Resources/"
done

mkdir -p "$OUTPUT_DIR"
ZIP_NAME="Margin-${VERSION}.zip"
DMG_NAME="Margin-${VERSION}.dmg"
ZIP_PATH="$OUTPUT_DIR/$ZIP_NAME"
DMG_PATH="$OUTPUT_DIR/$DMG_NAME"

info "creating $ZIP_PATH"
ditto -c -k --sequesterRsrc --keepParent "$APP_PATH" "$ZIP_PATH"

# Optional notarization: submit the archive and staple the ticket back onto
# the app (before the DMG is created) when credentials are provided.
NOTARY_ARGS=()
if [[ -n "${MARGIN_NOTARY_KEYCHAIN_PROFILE:-}" ]]; then
    NOTARY_ARGS=(--keychain-profile "$MARGIN_NOTARY_KEYCHAIN_PROFILE")
elif [[ -n "${MARGIN_NOTARY_APPLE_ID:-}" && -n "${MARGIN_NOTARY_TEAM_ID:-}" && -n "${MARGIN_NOTARY_PASSWORD:-}" ]]; then
    NOTARY_ARGS=(--apple-id "$MARGIN_NOTARY_APPLE_ID" --team-id "$MARGIN_NOTARY_TEAM_ID" --password "$MARGIN_NOTARY_PASSWORD")
fi
if (( ${#NOTARY_ARGS[@]} > 0 )); then
    info "submitting $ZIP_NAME to notarytool"
    xcrun notarytool submit "$ZIP_PATH" "${NOTARY_ARGS[@]}" --wait || die "notarytool submission failed"
    info "stapling notarization ticket to $APP_PATH"
    xcrun notarytool staple "$APP_PATH" "${NOTARY_ARGS[@]}" || die "notarytool staple failed"
fi

info "creating $DMG_PATH"
hdiutil create -volname "Margin-${VERSION}" -srcfolder "$APP_PATH" -ov -format UDZO "$DMG_PATH" >/dev/null

# Ship the canonical notices alongside the archives as well.
for notice in LICENSE THIRD_PARTY_NOTICES.md; do
    [[ -f "$notice" ]] || die "missing required notice file: $notice"
    cp "$notice" "$OUTPUT_DIR/"
done

(
    cd "$OUTPUT_DIR"
    shasum -a 256 "$ZIP_NAME" > "$ZIP_NAME.sha256"
    shasum -a 256 "$DMG_NAME" > "$DMG_NAME.sha256"
)

# Gatekeeper distribution assessment runs last so it sees a stapled ticket.
if [[ "$REQUIRE_NOTARIZED" == true ]]; then
    info "assessing Gatekeeper with spctl"
    if ! spctl --assess --type execute --verbose=4 "$APP_PATH"; then
        die "Gatekeeper assessment failed; the build is not notarized or its signature is invalid"
    fi
fi

info "release artifacts for Margin $VERSION:"
printf '  %s\n' "$ZIP_PATH"
printf '  %s\n' "$ZIP_PATH.sha256"
printf '  %s\n' "$DMG_PATH"
printf '  %s\n' "$DMG_PATH.sha256"
echo "checksums:"
cat "$ZIP_PATH.sha256" "$DMG_PATH.sha256"
