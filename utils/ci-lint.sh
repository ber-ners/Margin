#!/usr/bin/env bash
# Margin engineering lint: Conventional Commits, public-API boundary, tracked
# artifacts, conflict markers, and shell syntax.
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

cd "$(git rev-parse --show-toplevel)"
COMMIT_RANGE=""
PUSH_BEFORE=""
case "${1:-}" in
    --commit-range) COMMIT_RANGE=$2 ;;
    --push-before) PUSH_BEFORE=$2 ;;
    '') ;;
    *) error "expected --commit-range RANGE or --push-before SHA"; exit 1 ;;
esac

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
        if [[ "$sha" == 'f910b06e40c202d595ba7cb3bc7f7d6fa8578729' ]]; then
            info "skipping legacy merge commit ${sha:0:8}: $SUBJECT"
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

# 2. Guard Margin source targets against private APIs and WebView/Electron stack.
FORBIDDEN_PATTERN='safeValue\(forKey:|setValue\([^)]*forKey:|SkyLight|ReminderKit|WKWebView|SLSSpace|SLSCopyManagedDisplaySpaces|CGSCopyManagedDisplaySpaces|_setPreventsActivation|Selector\("_|NSSelectorFromString|objc_getClass|objc_lookUpClass|dlopen|dlsym|NSClassFromString'
while IFS= read -r file; do
    if grep -nE "$FORBIDDEN_PATTERN" "$file"; then
        error "forbidden private API or WebView reference in $file"
    fi
done < <(find Calendr MarginCLI CalendrLauncher -type f \( -name '*.swift' -o -name '*.m' -o -name '*.h' \) ! -path 'Calendr/Mocks/*' 2>/dev/null)
if git ls-files | grep -E '(^|/)(\.DS_Store|Config\.local\.xcconfig|sbxenv\.local\.yaml|\.env(\..*)?)$|\.(p12|key|pem|cer|mobileprovision|provisionprofile|xcuserstate)$|(^|/)xcuserdata/|^(\.build|\.swiftpm|dist)/'; then
    error "forbidden local artifact"
fi
if git grep -n -I -E '^(<<<<<<< |=======$|>>>>>>> )'; then
    error "merge conflict markers"
fi
for script in .githooks/* utils/*.sh skills/margin/scripts/*.sh; do
    [[ -f "$script" ]] || continue
    bash -n "$script" || error "bash syntax error in $script"
done
if command -v python3 >/dev/null 2>&1; then
    for pyscript in utils/*.py; do
        [[ -f "$pyscript" ]] || continue
        python3 -m py_compile "$pyscript" || error "python syntax error in $pyscript"
    done
fi
if command -v ruby >/dev/null 2>&1; then
    for wf in .github/workflows/*.yml .github/workflows/*.yaml; do
        [[ -f "$wf" ]] || continue
        ruby -ryaml -e 'YAML.safe_load(File.read(ARGV[0]))' "$wf" || error "YAML syntax error in $wf"
    done
fi
if (( ERRORS > 0 )); then
    printf 'ci-lint: FAILED with %d error(s)\n' "$ERRORS" >&2
    exit 1
fi
printf 'ci-lint: PASSED\n'
