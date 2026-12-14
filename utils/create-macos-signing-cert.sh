#!/usr/bin/env bash
# Generate one long-lived, password-protected self-signed code-signing identity
# for Margin release builds ("Margin Code Signing").
#
# The .p12 is a CI secret, not a build product: keep it out of Git, out of
# archives and out of logs. Existing Ad-hoc and Developer ID signing are
# unaffected. The certificate is intentionally not Apple-issued, so releases
# signed with it are not notarized and need the documented first-launch step.
set -euo pipefail

CERT_NAME="Margin Code Signing"
OUTPUT="${1:-margin-code-signing.p12}"
PASSWORD="${2:-}"
DAYS="${MARGIN_CERT_DAYS:-3650}"

if [[ -z "$PASSWORD" ]]; then
    if [[ ! -t 0 ]]; then
        echo "usage: $0 [output.p12] [password]" >&2
        exit 2
    fi
    read -r -s -p "Password for $OUTPUT: " PASSWORD
    printf '\n'
fi
[[ -n "$PASSWORD" ]] || { echo "error: empty password" >&2; exit 1; }

# Refuse to write a private key where Git would pick it up.
repo=$(git rev-parse --show-toplevel 2>/dev/null || true)
if [[ -n "$repo" ]]; then
    inside=$(python3 - "$repo" "$OUTPUT" <<'PY'
import os, sys
root, target = sys.argv[1], os.path.abspath(sys.argv[2])
print(1 if os.path.commonpath([root, target]) == root else 0)
PY
)
    if [[ "$inside" == 1 ]] && ! git check-ignore -q "$OUTPUT"; then
        echo "error: $OUTPUT is not git-ignored; add a *.p12 rule first" >&2
        exit 1
    fi
fi

# Use the system OpenSSL deliberately: macOS `security import` accepts the
# LibreSSL/PKCS#12 layout it produces. OpenSSL 3's defaults do not, so when a
# Homebrew/other OpenSSL 3 is first in PATH, generate with `-legacy` (the
# OpenSSL 3 provider that restores the compatible RC2/3DES/SHA-1 encodings).
if [[ "$(uname -s)" == Darwin ]]; then
    OPENSSL=/usr/bin/openssl
else
    OPENSSL=openssl
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

"$OPENSSL" req -x509 -newkey rsa:2048 -sha256 -nodes \
    -keyout "$tmp/key.pem" -out "$tmp/cert.pem" -days "$DAYS" \
    -subj "/CN=$CERT_NAME/O=Margin" \
    -addext "basicConstraints=critical,CA:FALSE" \
    -addext "keyUsage=critical,digitalSignature" \
    -addext "extendedKeyUsage=critical,codeSigning"

legacy_args=()
if "$OPENSSL" version | grep -q '^OpenSSL 3'; then
    legacy_args=(-legacy)
fi
"$OPENSSL" pkcs12 -export ${legacy_args[@]+"${legacy_args[@]}"} -inkey "$tmp/key.pem" \
    -in "$tmp/cert.pem" -out "$OUTPUT" -name "$CERT_NAME" \
    -passout "pass:$PASSWORD"

printf 'Created %s (valid %s days, password protected).\n' "$OUTPUT" "$DAYS"
printf 'Certificate SHA-256 fingerprint (safe to log):\n'
openssl x509 -in "$tmp/cert.pem" -noout -fingerprint -sha256
printf '\nStore the .p12 and password as MACOS_SIGN_P12_BASE64 and\n'
printf 'MACOS_SIGN_P12_PASSWORD GitHub Actions secrets. Never commit or upload them.\n'
