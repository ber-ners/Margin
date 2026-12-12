#!/usr/bin/env bash
# Margin engineering lint: Conventional Commits, public-API boundary, tracked
# artifacts, conflict markers, shell syntax and optional assemble.env drift.
# Native bash + Python 3 only; no Node.js/npm/Husky dependencies.
set -uo pipefail

ERRORS=0

error() {
    printf 'ci-lint: error: %s\n' "$*" >&2
    ERRORS=$((ERRORS + 1))
}

info() {
    printf 'ci-lint: %s\n' "$*"
}

usage() {
    cat <<'EOF'
Usage: utils/ci-lint.sh [options]

Options:
  --commit-range <range>  Git range whose commits are validated with .githooks/commit-msg.
                          An empty value selects the automatic range below.
  --push-before <sha>     Push event's 'before' SHA. All-zero, missing or unavailable
                          (force-push) values fall back to commits not on any remote ref,
                          then to full history. No fixed HEAD~5 window.
  --check-env             When Xcode is available, verify ./assemble.sh env causes no diff
  -h, --help              Show this help
EOF
}

REPO_ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || {
    printf 'ci-lint: error: not inside a Git repository\n' >&2
    exit 1
}
cd "$REPO_ROOT"

COMMIT_RANGE=""
PUSH_BEFORE=""
CHECK_ENV=false

while [[ $# -gt 0 ]]; do
    case "$1" in
        --commit-range)
            shift
            COMMIT_RANGE="${1:-}"
            ;;
        --commit-range=*)
            COMMIT_RANGE="${1#*=}"
            ;;
        --push-before)
            shift
            PUSH_BEFORE="${1:-}"
            ;;
        --push-before=*)
            PUSH_BEFORE="${1#*=}"
            ;;
        --check-env)
            CHECK_ENV=true
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            printf 'ci-lint: error: unknown option: %s\n' "$1" >&2
            usage >&2
            exit 1
            ;;
    esac
    shift
done

# 1. Resolve and validate commits with the repository commit-msg hook.
# An explicit range always wins. Otherwise derive from the push before-SHA when
# it is a real commit. All-zero, missing or force-pushed before SHAs (new branch
# pushes) fall back to commits not reachable from another ref, and finally to
# full history. This never fails on short histories and never silently limits
# a long initial push to five commits.
ZERO_SHA="0000000000000000000000000000000000000000"
RANGE_LABEL=""
COMMITS=""
if [[ -n "$COMMIT_RANGE" ]]; then
    if COMMITS=$(git rev-list "$COMMIT_RANGE" 2>/dev/null); then
        RANGE_LABEL="$COMMIT_RANGE"
    else
        error "invalid or empty commit range: $COMMIT_RANGE"
    fi
elif [[ -n "$PUSH_BEFORE" && "$PUSH_BEFORE" != "$ZERO_SHA" ]] \
     && git cat-file -e "$PUSH_BEFORE^{commit}" 2>/dev/null; then
    COMMITS=$(git rev-list "$PUSH_BEFORE..HEAD" 2>/dev/null || true)
    RANGE_LABEL="$PUSH_BEFORE..HEAD"
else
    COMMITS=$(git rev-list HEAD --not --remotes 2>/dev/null || true)
    RANGE_LABEL="HEAD (not on any remote)"
    if [[ -z "$COMMITS" ]]; then
        COMMITS=$(git rev-list HEAD 2>/dev/null || true)
        RANGE_LABEL="HEAD (full history)"
    fi
fi
[[ -n "$COMMITS" ]] || error "no commits resolved for validation"

HOOK=".githooks/commit-msg"
if [[ ! -f "$HOOK" ]]; then
    error "missing commit-msg hook: $HOOK"
else
    [[ -x "$HOOK" ]] || error "commit-msg hook is not executable: $HOOK"
    VALIDATED=0
    SKIPPED=0
    while IFS= read -r sha; do
        [[ -z "$sha" ]] && continue
        VALIDATED=$((VALIDATED + 1))
        SUBJECT=$(git show -s --format=%s "$sha")
        if [[ "$SUBJECT" == 'chore(repo): initialize Margin'* ]]; then
            info "skipping legacy init commit ${sha:0:8}: $SUBJECT"
            SKIPPED=$((SKIPPED + 1))
            continue
        fi
        MSG_FILE=$(mktemp)
        git show -s --format=%B "$sha" > "$MSG_FILE"
        if HOOK_OUTPUT=$(bash "$HOOK" "$MSG_FILE" 2>&1); then
            :
        else
            error "invalid conventional commit ${sha:0:8}: $SUBJECT"
            printf '%s\n' "$HOOK_OUTPUT" >&2
        fi
        rm -f "$MSG_FILE"
    done <<< "$COMMITS"
    info "validated $VALIDATED commit(s) in range '$RANGE_LABEL' ($SKIPPED legacy skipped)"
fi

# 2. Guard the new Margin modules against private APIs and WebView/Electron stack.
FORBIDDEN_PATTERN='safeValue\(forKey:|SkyLight|ReminderKit|WKWebView|SLSSpace|SLSCopyManagedDisplaySpaces|CGSCopyManagedDisplaySpaces|_setPreventsActivation|dlopen|dlsym|NSClassFromString'
SCANNED=0
for MARGIN_DIR in Calendr/EdgeDock Calendr/QuickCapture Calendr/LocalStore Calendr/Workspace Calendr/Theme; do
    [[ -d "$MARGIN_DIR" ]] || continue
    while IFS= read -r -d '' source_file; do
        SCANNED=$((SCANNED + 1))
        if MATCHES=$(grep -nE "$FORBIDDEN_PATTERN" "$source_file" 2>/dev/null); then
            error "forbidden private API or WebView reference in $source_file"
            printf '%s\n' "$MATCHES" >&2
        fi
    done < <(find "$MARGIN_DIR" -type f -print0 2>/dev/null)
done
info "scanned $SCANNED Margin module file(s) for forbidden APIs"

# 3. Reject tracked local/build artifacts and merge conflict markers.
while IFS= read -r -d '' tracked_file; do
    BASE_NAME=$(basename "$tracked_file")
    case "$BASE_NAME" in
        .DS_Store|Config.local.xcconfig|sbxenv.local.yaml)
            error "forbidden local artifact is tracked: $tracked_file"
            ;;
    esac
    case "$tracked_file" in
        .build/*|.swiftpm/*|*/xcuserdata/*|xcuserdata/*)
            error "build artifact or Xcode user state is tracked: $tracked_file"
            ;;
    esac
done < <(git ls-files -z)

if MATCHES=$(git grep -n -I -E '^(<<<<<<< |=======$|>>>>>>> )' 2>/dev/null); then
    error "merge conflict markers found in tracked files"
    printf '%s\n' "$MATCHES" >&2
fi

# 4. Bash syntax validation for all hooks and shell utilities.
SYNTAX_CHECKED=0
for script in .githooks/* utils/*.sh; do
    [[ -f "$script" ]] || continue
    SYNTAX_CHECKED=$((SYNTAX_CHECKED + 1))
    if SYNTAX_OUTPUT=$(bash -n "$script" 2>&1); then
        :
    else
        error "bash syntax error in $script"
        printf '%s\n' "$SYNTAX_OUTPUT" >&2
    fi
done
info "bash -n syntax check passed for $SYNTAX_CHECKED script(s)"

# 5. Optional Xcode-backed assemble.env drift check.
if [[ "$CHECK_ENV" == true ]]; then
    if xcrun actool --version >/dev/null 2>&1; then
        if [[ ! -f assemble.env ]]; then
            error "assemble.env is missing"
        else
            BACKUP=$(mktemp)
            cp assemble.env "$BACKUP"
            if ! ./assemble.sh env >/dev/null 2>&1; then
                error "assemble.sh env failed"
            elif ! git diff --quiet -- assemble.env; then
                error "assemble.env is out of sync with Calendr.xcodeproj"
                git diff -- assemble.env >&2 || true
            fi
            cp "$BACKUP" assemble.env
            rm -f "$BACKUP"
        fi
    else
        info "Xcode unavailable; skipping assemble.env diff check"
    fi
fi

if (( ERRORS > 0 )); then
    printf 'ci-lint: FAILED with %d error(s)\n' "$ERRORS" >&2
    exit 1
fi
printf 'ci-lint: PASSED\n'
