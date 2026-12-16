#!/usr/bin/env bash
# Install the Margin Skill into agent skill discovery directories.
#   --target claude | codex | all (default: all)
#   --copy     portable copy (default)
#   --symlink  link the source for development
#   --replace  keep the existing installation as a backup before replacing it
#   --dry-run  print actions without changing the filesystem
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: install-skill.sh [--target claude|codex|all] [--copy|--symlink] [--replace] [--dry-run]

Installs skills/margin into:
  claude  ~/.claude/skills/margin        (Claude Code)
  codex   ~/.agents/skills/margin        (Codex, Nuphos Desktop listLocalSkills)
  all     both of the above (default)

The default is a portable copy. Choose --symlink only for a stable development
checkout. Existing customizations are never overwritten unless --replace is
given; it keeps the old installation as a backup and prints its location.
--dry-run prints planned actions without changing files.
USAGE
}

TARGET="all"
MODE="copy"
REPLACE=0
DRY_RUN=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --target)
      [[ $# -ge 2 ]] || { echo "error: --target needs a value" >&2; usage >&2; exit 1; }
      TARGET="$2"
      shift 2
      ;;
    --target=*) TARGET="${1#--target=}"; shift ;;
    --copy) MODE="copy"; shift ;;
    --symlink) MODE="symlink"; shift ;;
    --replace) REPLACE=1; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "error: unknown argument: $1" >&2; usage >&2; exit 1 ;;
  esac
done

case "$TARGET" in
  claude) DESTS=("$HOME/.claude/skills/margin") ;;
  codex)  DESTS=("$HOME/.agents/skills/margin") ;;
  all)    DESTS=("$HOME/.claude/skills/margin" "$HOME/.agents/skills/margin") ;;
  *) echo "error: --target must be claude, codex, or all" >&2; exit 1 ;;
esac

SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SOURCE="$(cd -P "$SCRIPT_DIR/.." && pwd)"

validate_skill() {
  [[ -f "$1/SKILL.md" && -f "$1/references/cli-reference.md" && -x "$1/scripts/marginctl-wrapper.sh" ]]
}

if ! validate_skill "$SOURCE"; then
  echo "error: $SOURCE is not a complete Margin Skill directory" >&2
  exit 1
fi

log() {
  if [[ $DRY_RUN -eq 1 ]]; then
    echo "[dry-run] $*"
  else
    echo "$*"
  fi
}

inspect_destination() {
  if [[ -d "$DEST" ]]; then
    local resolved
    resolved="$(cd -P "$DEST" && pwd)" || return 1
    if [[ "$SOURCE" == "$resolved" && ( ! -L "$DEST" || "$MODE" == "symlink" || $REPLACE -eq 0 ) ]]; then
      log "already installed at source: $DEST"
      return 0
    fi
    if [[ "$MODE" == "copy" && ! -L "$DEST" ]] && validate_skill "$DEST" && diff -qr "$SOURCE" "$DEST" >/dev/null 2>&1; then
      log "already installed: $DEST"
      return 0
    fi
  fi
  if [[ -e "$DEST" || -L "$DEST" ]]; then
    if [[ ! -L "$DEST" && ! -d "$DEST" ]]; then
      echo "error: refusing to replace a non-directory at $DEST" >&2
      return 1
    fi
    if [[ $REPLACE -ne 1 ]]; then
      echo "error: existing installation left untouched: $DEST (use --replace to keep a backup)" >&2
      return 1
    fi
    log "back up existing installation: $DEST"
  fi
  log "$MODE: $SOURCE -> $DEST"
  return 2
}

install_destination() (
  DEST="$1"
  PARENT="$(dirname "$DEST")"
  LOCK="$PARENT/.margin-install-lock"
  STAGE=""
  BACKUP=""
  if [[ $DRY_RUN -eq 0 ]]; then
    mkdir -p -- "$PARENT"
    if ! mkdir -- "$LOCK"; then
      echo "error: another installation may be using $DEST" >&2
      exit 1
    fi
    cleanup() {
      local result=$?
      if [[ -n "$BACKUP" && ! -e "$DEST" && ! -L "$DEST" ]]; then
        mv -- "$BACKUP" "$DEST" || echo "error: restore required from $BACKUP" >&2
        [[ -e "$BACKUP" || -L "$BACKUP" ]] || rmdir -- "$(dirname "$BACKUP")" || true
      fi
      [[ -z "$STAGE" ]] || rm -rf -- "$STAGE" || true
      rmdir -- "$LOCK" || true
      return "$result"
    }
    trap cleanup EXIT
  fi

  local state=0
  inspect_destination || state=$?
  case "$state" in
    0) exit 0 ;;
    1) exit 1 ;;
    2) [[ $DRY_RUN -eq 0 ]] || exit 0 ;;
  esac

  STAGE="$(mktemp -d "$PARENT/.margin-stage.XXXXXX")"
  if [[ "$MODE" == "symlink" ]]; then
    ln -s -- "$SOURCE" "$STAGE/margin"
  else
    mkdir -- "$STAGE/margin"
    cp -R "$SOURCE/." "$STAGE/margin/"
  fi
  validate_skill "$STAGE/margin" || { echo "error: staged installation is incomplete" >&2; exit 1; }

  if [[ -e "$DEST" || -L "$DEST" ]]; then
    [[ $REPLACE -eq 1 ]] || { echo "error: installation appeared at $DEST; left untouched" >&2; exit 1; }
    backup_dir="$(mktemp -d "$PARENT/.margin-backup.XXXXXX")"
    mv -- "$DEST" "$backup_dir/margin" || { rmdir -- "$backup_dir"; exit 1; }
    BACKUP="$backup_dir/margin"
  fi
  mv -- "$STAGE/margin" "$DEST"
  if [[ -n "$BACKUP" ]]; then log "backup kept at: $BACKUP"; fi
)

for DEST in "${DESTS[@]}"; do
  install_destination "$DEST"
done

if [[ $DRY_RUN -eq 1 ]]; then
  echo "Dry run complete; no files were changed."
else
  echo "Margin Skill installed ($MODE) to: ${DESTS[*]}"
fi
