---
name: margin
description: "Read or manage tasks, calendar events, time blocks, and quick captures in the local Mac app Margin through marginctl. Use for daily or weekly planning, rescheduling, time analytics, and undo."
---

# Margin Skill

Use `marginctl` on the Mac that runs Margin.app. The CLI is bundled with the app; this skill tells the agent how to use it. Do not open the workspace database directly or forward the local API to another computer. See [CLI reference](references/cli-reference.md) for exact flags, errors and plan JSON.

## Before you act

1. Run `marginctl status --json`. Check `running`, `enabled`, `authenticated`, `accessMode`, `allowDelete` and `timeZone`. Older CLIs omit `authenticated`; receiving `timeZone` still confirms authenticated status. If not authenticated, ask the user to set up auth in Margin → Settings → Agent Integration. Check `buildVariant` and port if both Debug and Release are in use. Never print or transfer credentials.
2. If the CLI is not on PATH, invoke the installed skill's `scripts/marginctl-wrapper.sh` by absolute path. It discovers the bundled CLI. Each tool invocation starts a new shell; don't rely on a variable or working directory from a previous call.
3. Read only the date range and lists relevant to the request. Never send records to an outside destination without the user's authorization. The API runs locally but that does not put restrictions on other tools or what an agent does with its output.
4. Stop if Margin is unavailable or access is denied. `readOnly` supports reading and `plan preview`, not applying a change. Don't bypass the app's permissions or turn on delete access by default. Use `--launch` only when the user asks to open Margin.

## Plan or reschedule

- **Task vs. event:** If the user wants a to-do that can be checked off, create a task and give it one or more time blocks. Use an event for an appointment that only occupies time. A task's scheduled blocks can be on different days; refer to the same task, not duplicate titles. If the user names a list, resolve it with `lists list --kind taskList` (or `calendar` for events) and use its ID; ask if several lists match.
- **Dates:** Resolve relative dates using the app's `now` and `timeZone`. Use real offsets for timed writes (e.g. `2026-12-16T09:00:00+08:00`); display returned UTC timestamps in that time zone. For a full day, pass `--from YYYY-MM-DD --to <next-day>`. The end is exclusive. `freeSlots` in an analytics report only covers gaps of at least 15 minutes between 08:00 and 22:00.
- **Preview:** Put the requested changes in one JSON plan. Use `marginctl plan preview --input plan.json --conflict fail --json`. For supported single-item changes with write access, `--dry-run --conflict fail` is also available. On overlap, show the conflicting items and suggest a different time. Always use the same strict setting for apply unless the user explicitly accepts a specific overlap.
- **Apply:** If the user's authorization covers the exact preview, apply it. Ask first when the change is ambiguous, destructive, materially changed after preview, or otherwise requires confirmation. Include `ifMatch` from the latest read for edits (CLI: `--if-match`). If an item's revision changed, re-read and review before trying another write.
- **Keep a receipt:** Where the installed app supports `requestId` (check `marginctl schema --method plan.apply --json`), generate one UUID (e.g. `uuidgen`) per intended plan, save it with the payload, and pass `--request-id <uuid>` on apply. It safely replays only the exact same plan. It does not cover other write commands. After success, report the local times and returned `operationId`.

```sh
marginctl tasks list --bucket today --limit 30 --json
marginctl events list --from 2026-12-16 --to 2026-12-17 --json
marginctl blocks list --from 2026-12-16 --to 2026-12-17 --json
marginctl plan preview --input plan.json --conflict fail --json
marginctl plan apply --input plan.json --conflict fail --request-id <uuid> --json
```

For a new task plus two time blocks, give `createTask` a `ref` and use that value as `taskRef` on both `createTimeBlock` operations. See the [plan examples](references/cli-reference.md#planapply-payload).

## If something goes wrong

- **Write receipt missing** (timeout, lost connection, `WRITE_OUTCOME_UNKNOWN`, or an unclear `APP_NOT_RUNNING` from an older CLI): don't resend as a new write. Check `status`, `history --include-undone --json` and the actual tasks/events/blocks. If the plan used a supported request ID, you may reissue the exact same payload and ID after confirming the same app endpoint. Otherwise, report any uncertainty before trying again.
- **`CONFLICT_STALE_VERSION` / `CONFLICT_SCHEDULE`:** Re-read or propose another time. Never silently force the change.
- **`UNAUTHORIZED`, `PERMISSION_DENIED`, `DELETE_NOT_ALLOWED`:** Explain the relevant setting; don't work around it.
- **Undo:** Find the exact `operationId` and use `marginctl undo <operationId> --json` only when the user authorizes that rollback. This command requires delete access, even for a move. If delete access is off, leave it off; the user can use the in-app Undo Last Operation when it is the relevant last entry, or ask for a new, verified corrective edit.

Machine-readable success goes to stdout, errors to stderr, with a nonzero exit status. Branch on `error.code` rather than wording. To learn other commands (captures, analytics, etc.), read the matching section in the [CLI reference](references/cli-reference.md).
