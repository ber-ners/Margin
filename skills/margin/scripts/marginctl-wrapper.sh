#!/usr/bin/env bash
# Locate marginctl deterministically and pass all arguments through unchanged.
# Auth is read by marginctl itself from ~/.config/margin/agent.json or MARGIN_AGENT_TOKEN;
# no environment state is required between agent shell calls.
set -euo pipefail

emit_not_found() {
  cat >&2 <<'JSON'
{
  "ok": false,
  "error": {
    "code": "CLI_NOT_FOUND",
    "message": "marginctl was not found. Install Margin.app or set MARGINCTL_BIN to an executable.",
    "details": {
      "searchOrder": [
        "MARGINCTL_BIN",
        "PATH (command -v marginctl)",
        "~/.local/bin/marginctl",
        "/Applications/Margin.app/Contents/MacOS/marginctl",
        "~/Applications/Margin.app/Contents/MacOS/marginctl"
      ],
      "recovery": "Launch Margin.app with Agent Integration enabled, install the bundled CLI at ~/.local/bin/marginctl, or export MARGINCTL_BIN."
    }
  }
}
JSON
  exit 6
}

BIN=""

if [[ -n "${MARGINCTL_BIN:-}" ]]; then
  if [[ -f "$MARGINCTL_BIN" && -x "$MARGINCTL_BIN" ]]; then
    BIN="$MARGINCTL_BIN"
  fi
fi

if [[ -z "$BIN" ]]; then
  if FOUND="$(command -v marginctl 2>/dev/null)" && [[ -f "$FOUND" && -x "$FOUND" ]]; then
    BIN="$FOUND"
  fi
fi

if [[ -z "$BIN" && -f "$HOME/.local/bin/marginctl" && -x "$HOME/.local/bin/marginctl" ]]; then
  BIN="$HOME/.local/bin/marginctl"
fi

if [[ -z "$BIN" && -f "/Applications/Margin.app/Contents/MacOS/marginctl" && -x "/Applications/Margin.app/Contents/MacOS/marginctl" ]]; then
  BIN="/Applications/Margin.app/Contents/MacOS/marginctl"
fi

if [[ -z "$BIN" && -f "$HOME/Applications/Margin.app/Contents/MacOS/marginctl" && -x "$HOME/Applications/Margin.app/Contents/MacOS/marginctl" ]]; then
  BIN="$HOME/Applications/Margin.app/Contents/MacOS/marginctl"
fi

if [[ -z "$BIN" ]]; then
  emit_not_found
fi

exec "$BIN" "$@"
