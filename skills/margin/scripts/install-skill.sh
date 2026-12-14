#!/usr/bin/env bash
# Install the Margin Skill into agent skill discovery directories.
#   --target claude | codex | all (default: all)
#   --copy     portable copy instead of the default symlink
#   --symlink  force symlink even when the source is not a local checkout
#   --dry-run  print actions without changing the filesystem
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: install-skill.sh [--target claude|codex|all] [--copy|--symlink] [--dry-run]

Installs skills/margin into:
  claude  ~/.claude/skills/margin        (Claude Code)
  codex   ~/.agents/skills/margin        (Codex, Nuphos Desktop listLocalSkills)
  all     both of the above (default)

By default a local repository checkout is symlinked; other sources and --copy
are installed as a portable copy. --dry-run prints the planned actions.
USAGE
}

TARGET="all"
MODE="auto"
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

if [[ ! -f "$SOURCE/SKILL.md" ]]; then
  echo "error: $SOURCE is not a Margin Skill directory (SKILL.md missing)" >&2
  exit 1
fi

# A local checkout can be symlinked safely; a downloaded/extracted bundle is
# copied by default so the installation survives deletion of the archive.
if [[ "$MODE" == "auto" ]]; then
  if git -C "$SOURCE" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    MODE="symlink"
  else
    MODE="copy"
  fi
fi

log() {
  if [[ $DRY_RUN -eq 1 ]]; then
    echo "[dry-run] $*"
  else
    echo "$*"
  fi
}

for DEST in "${DESTS[@]}"; do
  PARENT="$(dirname "$DEST")"

  if [[ -e "$DEST" || -L "$DEST" ]]; then
    if [[ -L "$DEST" ]]; then
      log "remove existing symlink: $DEST -> $(readlink "$DEST")"
    elif [[ -d "$DEST" && -f "$DEST/SKILL.md" ]]; then
      log "replace existing skill directory: $DEST"
    elif [[ -d "$DEST" && -z "$(ls -A "$DEST")" ]]; then
      log "remove empty directory: $DEST"
    else
      echo "error: refusing to replace unexpected path: $DEST" >&2
      exit 1
    fi
    if [[ $DRY_RUN -eq 0 ]]; then
      rm -rf -- "$DEST"
    fi
  fi

  log "create parent: $PARENT"
  if [[ $DRY_RUN -eq 0 ]]; then
    mkdir -p -- "$PARENT"
  fi

  if [[ "$MODE" == "symlink" ]]; then
    log "link: $DEST -> $SOURCE"
    if [[ $DRY_RUN -eq 0 ]]; then
      ln -s -- "$SOURCE" "$DEST"
    fi
  else
    log "copy: $SOURCE -> $DEST"
    if [[ $DRY_RUN -eq 0 ]]; then
      mkdir -p -- "$DEST"
      cp -R "$SOURCE/." "$DEST/"
    fi
  fi
done

if [[ $DRY_RUN -eq 1 ]]; then
  echo "Dry run complete; no files were changed."
else
  echo "Margin Skill installed ($MODE) to: ${DESTS[*]}"
fi
