---
name: margin
description: "Manage Margin tasks, calendar events, time blocks, quick captures, atomic daily/weekly plans, time analytics, and undoable operations via marginctl."
---

# Margin Skill

Use this skill to inspect and change a user's Margin data on macOS through `marginctl`, the local CLI for Margin.app. It works with Claude Code, Codex, Nuphos Local Runtime (`nuphos agent` / Nuphos Desktop), and any shell-capable agent. The mental model is MCP-compatible: `marginctl` exposes JSON-RPC methods over a loopback HTTP service; no direct database access and no external backend are involved.

Read [references/cli-reference.md](references/cli-reference.md) for the complete command, flag, envelope, error-code, and `plan.apply` schema reference before composing non-trivial mutations.

## Absolute rules

1. **Stateless shell execution.** Never assume environment variables, shell functions, or `cd` persist between agent shell calls. Prefer `scripts/marginctl-wrapper.sh` inside this skill directory (`skills/margin/scripts/marginctl-wrapper.sh` in the Margin repository, or `~/.claude/skills/margin/scripts/marginctl-wrapper.sh` / `~/.agents/skills/margin/scripts/marginctl-wrapper.sh` when installed), or call `marginctl` directly; auth is read from flags → `MARGIN_AGENT_TOKEN` → `~/.config/margin/agent.json`, not from your shell session.
2. **Never bypass `marginctl`.** NEVER read or write `~/Library/Containers/io.github.ber-ners.Margin/.../margin.sqlite` (or any other Margin container file) directly. All mutations must go through `marginctl` so transactions, conflict checks, the undo journal, and real-time GUI updates stay intact.
3. **Preflight every session.** Run `marginctl status` first. Confirm `running` is true, `enabled` is true, and inspect `accessMode` (`readOnly` vs `readWrite`) and `allowDelete`. If the command exits `6` with `APP_NOT_RUNNING`, tell the user to launch Margin and enable **Agent Integration** in Settings; use `marginctl --launch status` only when the user asks you to open the app.
4. **Preview before mutating schedules.** For multi-item scheduling (`plan`) or any potentially overlapping blocks/events, run `marginctl plan preview --conflict fail` (or `--dry-run --conflict fail` on single-item scheduling commands) first. Note that when `--conflict` / `conflictPolicy` is omitted, the server defaults to `warn`, so pass `--conflict fail` (or `"conflictPolicy": "fail"` in JSON) whenever overlaps should be rejected. Summarize the proposed changes and any `CONFLICT_SCHEDULE` overlaps/warnings, ask for confirmation when the change is ambiguous or destructive, then run `marginctl plan apply` and report the returned `operationId`.
5. **Optimistic concurrency and undo.** When updating an item you fetched earlier, pass `--if-match <revision>`. Always surface the returned `operationId` so the user can revert with `marginctl undo <operationId>`.
6. **Respect permissions.** On `PERMISSION_DENIED` or `DELETE_NOT_ALLOWED` (exit `3`), explain which toggle in Margin → Settings → Agent Integration must be authorized (Agent Integration enabled, `accessMode=readWrite`, or `allowDelete`). Do not attempt workarounds, direct file edits, or privilege escalation.
7. **Read-only means read-only.** If `status` reports `accessMode: readOnly`, do not attempt mutations; explain how the user can switch to `readWrite` in Settings.
8. **Attribution & timestamps.** Data stays on the user's Mac. Never exfiltrate captures, events, or tokens; never print the bearer token in logs or user-facing output. All output timestamps are UTC (`Z`); convert them to `status.timeZone` (e.g. `Asia/Shanghai` = UTC+8, where `2026-12-14T16:00:00.000Z` is `2026-12-15 00:00`) before reporting dates, and use `--from YYYY-MM-DD --to <next-day>` (never `--from D --to D`, and never literal `"today"`).

## Quick start

```bash
# Resolve the wrapper regardless of working directory (skill dir, repo root, or installed dir)
for candidate in \
  "scripts/marginctl-wrapper.sh" \
  "skills/margin/scripts/marginctl-wrapper.sh" \
  "$HOME/.claude/skills/margin/scripts/marginctl-wrapper.sh" \
  "$HOME/.agents/skills/margin/scripts/marginctl-wrapper.sh"; do
  [ -x "$candidate" ] && SKILL="$candidate" && break
done

# 1. Preflight
"$SKILL" status --json

# 2. Read context (date ranges are half-open [from, to) in app local time; use YYYY-MM-DD)
"$SKILL" tasks list --bucket today --json
"$SKILL" events list --json --from 2026-12-15 --to 2026-12-16
"$SKILL" blocks list --json --from 2026-12-15 --to 2026-12-16
"$SKILL" analytics summary --json --period week

# 3. Preview, confirm with the user, then apply a plan
"$SKILL" plan preview --input plan.json --conflict fail --json
"$SKILL" plan apply --input plan.json --conflict fail --json    # returns operationId

# 4. If needed, roll back
"$SKILL" undo <operationId> --json
```

All commands emit a JSON envelope on stdout (`{"ok": true, "apiVersion": "1", "method": ..., "operationId": ..., "data": ..., "warnings": [...]}` or `{"ok": false, "error": {...}}`). Use `--json` (the default) to make output explicit; `--human` gives concise tables, `--pretty` pretty-prints. Exit code `0` is success; `1`–`6` are defined in [the reference](references/cli-reference.md#exit-codes).

## Core workflows

### 1. Daily / weekly planning

Goal: turn tasks and free time into an atomic, undoable schedule. `analytics report` includes `freeSlots`.

```bash
# Use the resolved $SKILL wrapper path (see Quick start)

# Gather inputs
"$SKILL" tasks list --json
"$SKILL" events list --json --from 2026-12-16 --to 2026-12-22
"$SKILL" blocks list --json --from 2026-12-16 --to 2026-12-22
"$SKILL" analytics report --json --period week

# Preview first; review overlap/CONFLICT_SCHEDULE warnings with the user
"$SKILL" plan preview --input plan.json --json

# Apply after confirmation; keep the operationId
"$SKILL" plan apply --input plan.json --json
```

Plan input shape (see [full schema](references/cli-reference.md#planapply-payload)):

```json
{
  "summary": "Release prep schedule",
  "conflictPolicy": "fail",
  "operations": [
    { "type": "createTask", "ref": "task-draft", "title": "Draft release notes" },
    {
      "type": "createTimeBlock",
      "taskRef": "task-draft",
      "startDate": "2026-12-16T09:00:00+08:00",
      "endDate": "2026-12-16T10:30:00+08:00"
    }
  ]
}
```

`taskRef` links a newly created task (`ref`) to new time blocks inside one atomic transaction: all operations commit together or none do. Report the `operationId` returned by `plan apply`.

### 2. Rescheduling & conflict negotiation

Goal: move a single event or time block without silently overriding conflicts.

```bash
# Fetch current revision first (use [from, next-day) for a full day; returned timestamps are UTC)
"$SKILL" events list --json --from 2026-12-16 --to 2026-12-17
"$SKILL" blocks list --json --from 2026-12-16 --to 2026-12-17

# Update with optimistic concurrency; fail or warn on overlap
"$SKILL" events update <eventId> \
  --if-match <revision> \
  --start 2026-12-16T14:00:00+08:00 --end 2026-12-16T15:00:00+08:00 \
  --conflict fail --json

"$SKILL" blocks move <blockId> \
  --if-match <revision> \
  --start 2026-12-16T16:00:00+08:00 --end 2026-12-16T17:00:00+08:00 \
  --conflict warn --json
```

Add `--dry-run` to either command to preview it without writing. If `CONFLICT_SCHEDULE` is returned, present the conflicting items and propose alternative `freeSlots` from `analytics report` rather than forcing the change. On `CONFLICT_STALE_VERSION`, re-fetch the item and ask before retrying with the latest `--if-match`.

### 3. Capture inbox triage

Goal: convert quick captures into tasks or events without losing the original note.

```bash
"$SKILL" captures list --json
"$SKILL" captures add --text 'Book dentist' --json
"$SKILL" captures convert <captureId> --kind task --json
# or
"$SKILL" captures convert <captureId> --kind event \
  --start 2026-12-17T10:00:00+08:00 --end 2026-12-17T10:30:00+08:00 --json
```

Conversions return a new item plus an `operationId`; mention it so the conversion can be undone. `captures archive` / `restore` / `update` / `delete` are also available (deletes require `allowDelete`).

### 4. Time usage analysis

Goal: answer "where did my time go?" using Margin's local analytics.

```bash
"$SKILL" analytics summary --json --period day
"$SKILL" analytics report --json --period week
"$SKILL" analytics report --json --period month
```

Summarize totals, per-category breakdown, and `freeSlots` in plain language. Analysis is read-only; no permission beyond `readOnly` is required. You can also scope with `--date <date>` or `--list <id>`.

### 5. Safe rollback

Goal: inspect what changed and reverse a mistake.

```bash
"$SKILL" history --json --limit 10
"$SKILL" undo <operationId> --json
# or simply undo the last operation
"$SKILL" undo --json
```

`undo` requires `readWrite`; delete-style rollbacks additionally require `allowDelete`. Always confirm the target operation with the user when the description is ambiguous.

## Error handling playbook

| Signal | Agent action |
| :--- | :--- |
| `APP_NOT_RUNNING` (exit `6`) | Ask user to launch Margin and enable Agent Integration in Settings. Use `--launch` only if explicitly requested. |
| `CLI_NOT_FOUND` (exit `6`, wrapper JSON) | Verify the install path; `marginctl install` creates `~/.local/bin/marginctl`, or set `MARGINCTL_BIN`. |
| `UNAUTHORIZED` (exit `3`) | Guide `marginctl auth set --token-stdin` with the token shown in Margin Settings; never fabricate a token. |
| `PERMISSION_DENIED` / `DELETE_NOT_ALLOWED` (exit `3`) | Explain the relevant Settings → Agent Integration toggle; stop. |
| `CONFLICT_STALE_VERSION` (exit `4`) | Re-fetch the item, show the new revision, and ask before retrying with `--if-match`. |
| `CONFLICT_SCHEDULE` (exit `4`) | Show overlaps, propose `freeSlots`, ask before re-running with `plan apply` or `--conflict warn`. |
| `INVALID_PARAMS` / `METHOD_NOT_FOUND` (exit `2`) | Fix arguments from [the reference](references/cli-reference.md); do not guess alternate flags. |
| `NOT_FOUND` / `INVALID_STATE` (exit `5`) | Verify IDs and preflight state with `status`. |
| Timeouts / transport errors (exit `1`) | Recheck `status`; ask user to keep Margin running. |

## MCP-compatible mental model

Treat each JSON-RPC method as a tool name, its `params` as the tool input schema, and the CLI envelope as the tool result. `marginctl schema --method <name>` exposes the machine-readable catalog; a future MCP server can map `MarginAgentService` methods one-to-one onto these tools and keep the skill, prompts, and safety guardrails unchanged. See `docs/agent-integration.md` in the Margin source repository for architecture and deployment notes, including the Nuphos Local Runtime requirement.
