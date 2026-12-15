#!/usr/bin/env bash
# Self-contained verification suite for Margin release automation.
# Creates isolated temporary Git repositories.
set -uo pipefail

ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || {
    printf 'automation-tests: error: not inside a Git repository\n' >&2
    exit 1
}
cd "$ROOT"
SCRIPTS="$ROOT/utils"

TMP_ROOT=$(mktemp -d)
trap 'rm -rf "$TMP_ROOT"' EXIT

PASSED=0
FAILED=0
COMMIT_SEQ=0

ok() {
    printf '  ok   - %s\n' "$*"
    PASSED=$((PASSED + 1))
}

bad() {
    printf '  FAIL - %s\n' "$*" >&2
    FAILED=$((FAILED + 1))
}

section() {
    printf '\n== %s ==\n' "$*"
}

assert_eq() {
    local label="$1" expected="$2" actual="$3"
    if [[ "$actual" == "$expected" ]]; then
        ok "$label"
    else
        bad "$label (expected '$expected', got '$actual')"
    fi
}

assert_contains() {
    local label="$1" haystack="$2" needle="$3"
    if printf '%s' "$haystack" | grep -Fq -- "$needle"; then
        ok "$label"
    else
        bad "$label (missing '$needle')"
    fi
}

assert_not_contains() {
    local label="$1" haystack="$2" needle="$3"
    if printf '%s' "$haystack" | grep -Fq -- "$needle"; then
        bad "$label (unexpected '$needle')"
    else
        ok "$label"
    fi
}

assert_exit_zero() {
    local label="$1" rc="$2" output="$3"
    if [[ "$rc" -eq 0 ]]; then
        ok "$label"
    else
        bad "$label (exit $rc)"
        printf '%s\n' "$output" >&2
    fi
}

assert_exit_nonzero() {
    local label="$1" rc="$2" output="$3"
    if [[ "$rc" -ne 0 ]]; then
        ok "$label"
    else
        bad "$label (expected non-zero exit)"
        printf '%s\n' "$output" >&2
    fi
}

new_repo() {
    local dir
    dir=$(mktemp -d "$TMP_ROOT/repo-XXXXXX")
    mkdir -p "$dir/.githooks" "$dir/utils"
    git -C "$dir" init -q >/dev/null
    git -C "$dir" config user.email "automation@example.com" >/dev/null
    git -C "$dir" config user.name "Automation Test" >/dev/null
    git -C "$dir" config core.hooksPath "$dir/.disabled-hooks" >/dev/null
    cp "$ROOT/.githooks/commit-msg" "$dir/.githooks/commit-msg"
    chmod +x "$dir/.githooks/commit-msg"
    printf '# automation fixture\n' > "$dir/README.md"
    git -C "$dir" add README.md >/dev/null
    git -C "$dir" commit -q -m 'chore(repo): initialize Margin from Calendr 1.26.4 baseline' >/dev/null
    printf '%s' "$dir"
}

bump_readme() {
    local dir="$1"
    COMMIT_SEQ=$((COMMIT_SEQ + 1))
    printf 'fixture change %s\n' "$COMMIT_SEQ" >> "$dir/README.md"
    git -C "$dir" add README.md
}

commit_msg() {
    git -C "$1" commit -q -m "$2"
}

add_file() {
    local dir="$1" path="$2" content="$3"
    mkdir -p "$dir/$(dirname "$path")"
    printf '%b' "$content" > "$dir/$path"
    git -C "$dir" add -f -- "$path"
}

semver_field() {
    local dir="$1" key="$2"
    shift 2
    local output
    output=$(cd "$dir" && python3 "$SCRIPTS/release.py" "$@" 2>/dev/null) || return 1
    printf '%s\n' "$output" | awk -F= -v k="$key" '$1 == k { print substr($0, index($0, "=") + 1); exit }'
}

# ---------------------------------------------------------------------------
section "Environment configuration"

ENV_CHECKS=$(python3 - <<'PY'
import plistlib

release = plistlib.load(open("Calendr/Config/Info.plist", "rb"))
debug = plistlib.load(open("Calendr/Config/Info.Debug.plist", "rb"))

def schemes(info):
    return [s for t in info.get("CFBundleURLTypes", []) for s in t.get("CFBundleURLSchemes", [])]

checks = [
    ("Release keeps the production app name", release.get("MARGINAppName"), "Margin"),
    ("Release keeps the production data root", release.get("MARGINDataDirectory"), "Margin"),
    ("Release keeps the production updater", release.get("MARGINAutoUpdatesEnabled"), True),
    ("Release keeps the launcher plist", release.get("MARGINLauncherPlistName"),
     "io.github.ber-ners.Margin.launcher.plist"),
    ("Debug uses its own app name", debug.get("MARGINAppName"), "Margin Dev"),
    ("Debug uses its own data root", debug.get("MARGINDataDirectory"), "MarginDev"),
    ("Debug disables official updates", debug.get("MARGINAutoUpdatesEnabled"), False),
    ("Debug uses its own launcher plist", debug.get("MARGINLauncherPlistName"),
     "io.github.ber-ners.Margin.debug.launcher.plist"),
    ("Release keeps original URL schemes",
     {"calendr", "margin"}.issubset(set(schemes(release))), True),
    ("Debug registers only margin-dev", set(schemes(debug)) == {"margin-dev"}, True),
    ("Unused login-launch default is removed from Release", "MARGINLoginLaunchDefaultEnabled" in release, False),
    ("Unused login-launch default is removed from Debug", "MARGINLoginLaunchDefaultEnabled" in debug, False),
]
for label, actual, expected in checks:
    print(f"{'OK' if actual == expected else 'FAIL'}\t{label}")
PY
) || exit 1
while IFS=$'\t' read -r status label; do
    if [[ "$status" == OK ]]; then ok "$label"; else bad "$label"; fi
done <<< "$ENV_CHECKS"

# ---------------------------------------------------------------------------
section "SemVer"

REPO=$(new_repo)
bump_readme "$REPO"
commit_msg "$REPO" 'fix(window): correct panel fade timing'
assert_eq "fix from 0.0.0 yields 0.0.1" "0.0.1" "$(semver_field "$REPO" NEXT_VERSION)"
assert_eq "fix bump is patch" "patch" "$(semver_field "$REPO" BUMP)"
assert_eq "fix tag is margin-v0.0.1" "margin-v0.0.1" "$(semver_field "$REPO" NEXT_TAG)"

REPO=$(new_repo)
bump_readme "$REPO"
commit_msg "$REPO" 'feat(edge-dock): add concave shoulder geometry'
assert_eq "feat from 0.0.0 yields 0.1.0" "0.1.0" "$(semver_field "$REPO" NEXT_VERSION)"
assert_eq "feat bump is minor" "minor" "$(semver_field "$REPO" BUMP)"

REPO=$(new_repo)
bump_readme "$REPO"
commit_msg "$REPO" 'feat(edge-dock)!: replace panel layout API'
assert_eq "bang breaking yields 1.0.0" "1.0.0" "$(semver_field "$REPO" NEXT_VERSION)"
assert_eq "bang breaking bump is major" "major" "$(semver_field "$REPO" BUMP)"
assert_eq "pre-1.0 bang yields 0.1.0" "0.1.0" "$(semver_field "$REPO" NEXT_VERSION --pre-1.0)"

REPO=$(new_repo)
bump_readme "$REPO"
commit_msg "$REPO" 'fix(calendar): migrate event store

BREAKING CHANGE: the legacy calendar store API has been removed'
assert_eq "footer breaking yields 1.0.0" "1.0.0" "$(semver_field "$REPO" NEXT_VERSION)"
assert_eq "footer breaking bump is major" "major" "$(semver_field "$REPO" BUMP)"
assert_eq "pre-1.0 footer yields 0.1.0" "0.1.0" "$(semver_field "$REPO" NEXT_VERSION --pre-1.0)"

REPO=$(new_repo)
bump_readme "$REPO"
commit_msg "$REPO" 'feat(edge-dock): add spring panel motion'
git -C "$REPO" tag margin-v0.1.0
bump_readme "$REPO"
commit_msg "$REPO" 'fix(window): correct compact view sizing'
assert_eq "tag sets current version" "0.1.0" "$(semver_field "$REPO" CURRENT_VERSION)"
assert_eq "fix after tag yields 0.1.1" "0.1.1" "$(semver_field "$REPO" NEXT_VERSION)"
assert_eq "tagged fix bump is patch" "patch" "$(semver_field "$REPO" BUMP)"

REPO=$(new_repo)
bump_readme "$REPO"
commit_msg "$REPO" 'docs(repo): clarify phase policy'
assert_eq "docs-only bump is none" "none" "$(semver_field "$REPO" BUMP)"
assert_eq "docs-only keeps version" "0.0.0" "$(semver_field "$REPO" NEXT_VERSION)"
assert_eq "bump-any makes docs a patch" "patch" "$(semver_field "$REPO" BUMP --bump-any)"
assert_eq "bump-any yields 0.0.1" "0.0.1" "$(semver_field "$REPO" NEXT_VERSION --bump-any)"
assert_eq "prerelease is appended" "0.0.1-rc.1" "$(semver_field "$REPO" NEXT_VERSION --bump-any --prerelease rc.1)"

OUTPUT=$(cd "$REPO" && python3 "$SCRIPTS/release.py" --base-version 01.0.0 2>&1)
RC=$?
assert_exit_nonzero "leading-zero base version is rejected" "$RC" "$OUTPUT"
assert_contains "leading-zero version is reported" "$OUTPUT" "invalid --base-version"

OUTPUT=$(cd "$REPO" && python3 "$SCRIPTS/release.py" --base-version 1.0.0- 2>&1)
RC=$?
assert_exit_nonzero "empty prerelease is rejected" "$RC" "$OUTPUT"

OUTPUT=$(cd "$REPO" && python3 "$SCRIPTS/release.py" --base-version 1.0.0-a..b 2>&1)
RC=$?
assert_exit_nonzero "empty prerelease identifier is rejected" "$RC" "$OUTPUT"

JSON_OUT=$(cd "$REPO" && python3 "$SCRIPTS/release.py" --format json 2>/dev/null)
assert_contains "json includes next_version" "$JSON_OUT" '"next_version"'
assert_contains "json includes commit_count" "$JSON_OUT" '"commit_count"'
ENV_OUT=$(cd "$REPO" && python3 "$SCRIPTS/release.py" --format env 2>/dev/null)
assert_not_contains "env has no prose header" "$ENV_OUT" "SemVer plan"

# ---------------------------------------------------------------------------
section "ci-lint.sh"

REPO=$(new_repo)
bump_readme "$REPO"
commit_msg "$REPO" 'feat(edge-dock): add panel geometry geometry'
OUTPUT=$(cd "$REPO" && bash "$SCRIPTS/ci-lint.sh" --commit-range HEAD~1..HEAD 2>&1)
RC=$?
assert_exit_zero "clean conventional commits pass" "$RC" "$OUTPUT"
assert_contains "clean lint reports PASSED" "$OUTPUT" "ci-lint: PASSED"

REPO=$(new_repo)
bump_readme "$REPO"
commit_msg "$REPO" 'this is not a conventional commit'
OUTPUT=$(cd "$REPO" && bash "$SCRIPTS/ci-lint.sh" --commit-range HEAD~1..HEAD 2>&1)
RC=$?
assert_exit_nonzero "invalid commit is rejected" "$RC" "$OUTPUT"
assert_contains "invalid commit is reported" "$OUTPUT" "invalid conventional commit"

REPO=$(new_repo)
add_file "$REPO" Calendr/EdgeDock/Bad.swift 'import WebKit\nclass Bad {\n  let view = WKWebView()\n}\n'
bump_readme "$REPO"
commit_msg "$REPO" 'feat(edge-dock): add prototype web view'
OUTPUT=$(cd "$REPO" && bash "$SCRIPTS/ci-lint.sh" --commit-range HEAD~1..HEAD 2>&1)
RC=$?
assert_exit_nonzero "forbidden WKWebView is rejected" "$RC" "$OUTPUT"
assert_contains "forbidden API is reported" "$OUTPUT" "forbidden private API"

REPO=$(new_repo)
OUTPUT=$(cd "$REPO" && bash "$SCRIPTS/ci-lint.sh" --commit-range HEAD 2>&1)
RC=$?
assert_exit_zero "legacy init commit is skipped" "$RC" "$OUTPUT"
assert_contains "skip is announced" "$OUTPUT" "skipping legacy init commit"

REPO=$(new_repo)
add_file "$REPO" .DS_Store 'metadata'
bump_readme "$REPO"
commit_msg "$REPO" 'chore(repo): add metadata fixture'
OUTPUT=$(cd "$REPO" && bash "$SCRIPTS/ci-lint.sh" --commit-range HEAD~1..HEAD 2>&1)
RC=$?
assert_exit_nonzero "tracked .DS_Store is rejected" "$RC" "$OUTPUT"
assert_contains "artifact is reported" "$OUTPUT" "forbidden local artifact"

REPO=$(new_repo)
add_file "$REPO" CONFLICT.txt '<<<<<<< HEAD\nours\n=======\ntheirs\n>>>>>>> other\n'
bump_readme "$REPO"
commit_msg "$REPO" 'chore(repo): add conflict fixture'
OUTPUT=$(cd "$REPO" && bash "$SCRIPTS/ci-lint.sh" --commit-range HEAD~1..HEAD 2>&1)
RC=$?
assert_exit_nonzero "conflict markers are rejected" "$RC" "$OUTPUT"
assert_contains "conflict markers are reported" "$OUTPUT" "merge conflict markers"

REPO=$(new_repo)
printf 'if then fi\n' > "$REPO/utils/broken.sh"
OUTPUT=$(cd "$REPO" && bash "$SCRIPTS/ci-lint.sh" --commit-range HEAD 2>&1)
RC=$?
assert_exit_nonzero "broken shell script is rejected" "$RC" "$OUTPUT"
assert_contains "syntax error is reported" "$OUTPUT" "bash syntax error"

# Short history and push range fallbacks must never fail or truncate.
REPO=$(new_repo)
bump_readme "$REPO"
commit_msg "$REPO" 'feat(edge-dock): validate a one-commit history'
OUTPUT=$(cd "$REPO" && bash "$SCRIPTS/ci-lint.sh" --commit-range HEAD~1..HEAD 2>&1)
RC=$?
assert_exit_zero "one-commit explicit range passes" "$RC" "$OUTPUT"
assert_contains "one-commit range validated" "$OUTPUT" "validated 1 commit"

OUTPUT=$(cd "$REPO" && bash "$SCRIPTS/ci-lint.sh" --push-before 0000000000000000000000000000000000000000 2>&1)
RC=$?
assert_exit_zero "all-zero before SHA falls back cleanly" "$RC" "$OUTPUT"
assert_contains "all-zero fallback validates all commits" "$OUTPUT" "validated 2 commit"

OUTPUT=$(cd "$REPO" && bash "$SCRIPTS/ci-lint.sh" 2>&1)
RC=$?
assert_exit_zero "short history auto range passes" "$RC" "$OUTPUT"
assert_contains "auto range validates full history" "$OUTPUT" "validated 2 commit"

BEFORE=$(git -C "$REPO" rev-parse HEAD~1)
OUTPUT=$(cd "$REPO" && bash "$SCRIPTS/ci-lint.sh" --push-before "$BEFORE" 2>&1)
RC=$?
assert_exit_zero "real before SHA range passes" "$RC" "$OUTPUT"
assert_contains "real before SHA range is used" "$OUTPUT" "$BEFORE..HEAD"

OUTPUT=$(cd "$REPO" && bash "$SCRIPTS/ci-lint.sh" --push-before deadbeefdeadbeefdeadbeefdeadbeefdeadbeef 2>&1)
RC=$?
assert_exit_zero "unavailable before SHA falls back cleanly" "$RC" "$OUTPUT"
assert_contains "force-push fallback validates commits" "$OUTPUT" "validated 2 commit"

# ---------------------------------------------------------------------------
section "Release notes"

REPO=$(new_repo)
bump_readme "$REPO"
commit_msg "$REPO" 'feat(edge-dock): add spring panel motion'
bump_readme "$REPO"
commit_msg "$REPO" 'fix(window): correct compact view sizing'
bump_readme "$REPO"
commit_msg "$REPO" 'docs(repo): clarify phase policy'
bump_readme "$REPO"
commit_msg "$REPO" 'refactor(geometry): simplify shoulder path'
bump_readme "$REPO"
commit_msg "$REPO" 'revert(window): undo legacy fade'
bump_readme "$REPO"
commit_msg "$REPO" 'feat(settings)!: replace global shortcut API'
NOTES=$(cd "$REPO" && python3 "$SCRIPTS/release.py" --version 0.1.0 --date 2026-12-12 2>/dev/null)
assert_contains "version heading present" "$NOTES" '## [0.1.0] - 2026-12-12'
assert_contains "Added group present" "$NOTES" '### Added'
assert_contains "Fixed group present" "$NOTES" '### Fixed'
assert_contains "Changed group present" "$NOTES" '### Changed'
assert_contains "Reverted group present" "$NOTES" '### Reverted'
assert_contains "Engineering group present" "$NOTES" '### Engineering'
assert_contains "Breaking group present" "$NOTES" '### Breaking Changes'
assert_contains "feat entry grouped" "$NOTES" 'add spring panel motion'
assert_contains "engineering entry uses backticks" "$NOTES" '`docs(repo): clarify phase policy`'

REPO=$(new_repo)
bump_readme "$REPO"
commit_msg "$REPO" 'feat(edge-dock): add release notes fixture'
cp "$ROOT/CHANGELOG.md" "$REPO/CHANGELOG.md"
git -C "$REPO" add CHANGELOG.md
OUTPUT=$(cd "$REPO" && python3 "$SCRIPTS/release.py" --version 0.1.0 --date 2026-12-12 --update-changelog 2>&1)
RC=$?
assert_exit_zero "update-changelog succeeds" "$RC" "$OUTPUT"
UPDATED=$(cat "$REPO/CHANGELOG.md")
assert_contains "new version section inserted" "$UPDATED" '## [0.1.0] - 2026-12-12'
assert_contains "policy section preserved" "$UPDATED" 'Versioning & Tagging Policy'
assert_contains "Unreleased section preserved" "$UPDATED" '## [Unreleased]'
POLICY_LINE=$(grep -n 'Versioning & Tagging Policy' "$REPO/CHANGELOG.md" | head -n 1 | cut -d: -f1)
RELEASE_LINE=$(grep -n '## \[0.1.0\]' "$REPO/CHANGELOG.md" | head -n 1 | cut -d: -f1)
if [[ -n "$POLICY_LINE" && -n "$RELEASE_LINE" && "$POLICY_LINE" -lt "$RELEASE_LINE" ]]; then
    ok "policy stays above new release section"
else
    bad "policy stays above new release section (policy=$POLICY_LINE release=$RELEASE_LINE)"
fi
cp "$REPO/CHANGELOG.md" "$TMP_ROOT/changelog.snapshot"
OUTPUT=$(cd "$REPO" && python3 "$SCRIPTS/release.py" --version 0.1.0 --date 2026-12-12 --update-changelog 2>&1)
RC=$?
assert_exit_zero "second update succeeds" "$RC" "$OUTPUT"
if cmp -s "$TMP_ROOT/changelog.snapshot" "$REPO/CHANGELOG.md"; then
    ok "update-changelog is idempotent"
else
    bad "update-changelog is idempotent (file changed on second run)"
fi

# Tagged HEAD (a tag push) must use the previous reachable tag as the base.
REPO=$(new_repo)
bump_readme "$REPO"
commit_msg "$REPO" 'feat(edge-dock): add shoulder geometry'
git -C "$REPO" tag margin-v0.1.0
bump_readme "$REPO"
commit_msg "$REPO" 'fix(window): correct panel fade'
bump_readme "$REPO"
commit_msg "$REPO" 'perf(geometry): cache concave mask'
git -C "$REPO" tag margin-v0.2.0
NOTES=$(cd "$REPO" && python3 "$SCRIPTS/release.py" --version 0.2.0 --date 2026-12-12 2>/dev/null)
assert_contains "tagged HEAD has version heading" "$NOTES" '## [0.2.0] - 2026-12-12'
assert_contains "tagged HEAD includes fix between tags" "$NOTES" 'correct panel fade'
assert_contains "tagged HEAD includes perf between tags" "$NOTES" 'cache concave mask'
assert_not_contains "tagged HEAD excludes previous release commit" "$NOTES" 'add shoulder geometry'

if [[ "$(uname -s)" == Darwin ]]; then
    section "package-release.sh"

    PKG_WORK=$(mktemp -d "$TMP_ROOT/pkg-XXXXXX")
    MOCK_APP="$PKG_WORK/Margin.app"
    mkdir -p "$MOCK_APP/Contents/MacOS/MarginLauncher.app/Contents/MacOS" \
             "$MOCK_APP/Contents/Library/LaunchAgents" \
             "$MOCK_APP/Contents/Resources"
    cat > "$MOCK_APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.ber-ners.Margin</string>
<key>CFBundleExecutable</key><string>Margin</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
</dict></plist>
PLIST
    cat > "$MOCK_APP/Contents/MacOS/MarginLauncher.app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.ber-ners.Margin.launcher</string>
<key>CFBundleExecutable</key><string>MarginLauncher</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleVersion</key><string>1</string>
</dict></plist>
PLIST
    printf '#!/bin/sh\nexit 0\n' > "$MOCK_APP/Contents/MacOS/Margin"
    printf '#!/bin/sh\nexit 0\n' > "$MOCK_APP/Contents/MacOS/MarginLauncher.app/Contents/MacOS/MarginLauncher"
    printf '#!/bin/sh\nexit 0\n' > "$MOCK_APP/Contents/MacOS/marginctl"
    chmod +x "$MOCK_APP/Contents/MacOS/Margin" "$MOCK_APP/Contents/MacOS/MarginLauncher.app/Contents/MacOS/MarginLauncher"
    chmod +x "$MOCK_APP/Contents/MacOS/marginctl"
    cp "$ROOT/Calendr/Config/io.github.ber-ners.Margin.launcher.plist" "$MOCK_APP/Contents/Library/LaunchAgents/"
    cp "$ROOT/LICENSE" "$ROOT/THIRD_PARTY_NOTICES.md" "$MOCK_APP/Contents/Resources/"
    codesign --force --sign - "$MOCK_APP/Contents/MacOS/MarginLauncher.app" >/dev/null 2>&1
    codesign --force --sign - "$MOCK_APP/Contents/MacOS/marginctl" >/dev/null 2>&1
    codesign --force --sign - "$MOCK_APP" >/dev/null 2>&1

    PKG_OUT="$PKG_WORK/out"
    OUTPUT=$(bash "$SCRIPTS/package-release.sh" --version 0.1.0 --app "$MOCK_APP" --output-dir "$PKG_OUT" 2>&1)
    RC=$?
    assert_exit_zero "ad-hoc packaging succeeds" "$RC" "$OUTPUT"
    assert_contains "update.txt includes version" "$(cat "$PKG_OUT/update.txt")" "MARKETING_VERSION=0.1.0"
    assert_contains "update.txt includes deployment target" "$(cat "$PKG_OUT/update.txt")" "MACOSX_DEPLOYMENT_TARGET=15.0"
    ZIP_SHA=$(awk '{print $1}' "$PKG_OUT/Margin-0.1.0.zip.sha256")
    assert_contains "update.txt includes matching archive sha256" "$(cat "$PKG_OUT/update.txt")" "ARCHIVE_SHA256=$ZIP_SHA"

    OUTPUT=$(bash "$SCRIPTS/package-release.sh" --version 0.1.0 --app "$MOCK_APP" --output-dir "$PKG_WORK/notary" --require-notarized 2>&1)
    RC=$?
    assert_exit_nonzero "notarized packaging rejects ad-hoc bundle" "$RC" "$OUTPUT"
    assert_contains "rejection explains ad-hoc signature" "$OUTPUT" "ad-hoc signature is not eligible"
fi

# ---------------------------------------------------------------------------
printf '\nAutomation test summary: %d passed, %d failed\n' "$PASSED" "$FAILED"
if (( FAILED > 0 )); then
    exit 1
fi
exit 0
