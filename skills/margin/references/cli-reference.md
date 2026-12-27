# `marginctl` CLI reference

`marginctl` is the bundled, local-only CLI for Margin.app on macOS. It calls a loopback HTTP/JSON-RPC 2.0 service inside the running app; it never touches the SQLite container file directly. This reference is the contract used by the [Margin Skill](../SKILL.md), Claude Code, Codex, Nuphos Local Runtime bots, and any other shell-capable agent. It reflects the shipped CLI parser and error model.

- Binary shipped inside `Margin.app/Contents/MacOS/marginctl`; `marginctl install` can place a symlink in `~/.local/bin`. `install-skill.sh` installs only the agent instructions, not the binary. No Homebrew or external backend.
- Config: `~/.config/margin/agent.json` (mode `0600`, written by `marginctl auth set`). Token resolution order: `--token` flag → `MARGIN_AGENT_TOKEN` → config file (no default token).
- CLI endpoint: `http://127.0.0.1:47821` by default. Use `--endpoint` or `--port` to override. Debug defaults to port 47822; do not assume CLI credentials for one app apply to the other. Only loopback HTTP hosts are accepted.
- In JSON mode, commands produce a success object on stdout or an error object on stderr. Standalone help and `--version` print plain text.

## Global invocation

```text
marginctl [GLOBAL OPTIONS] <command> [subcommand] [ARGS]
```

| Global flag | Meaning |
| :--- | :--- |
| `--json` | Structured JSON output (default). |
| `--pretty` | Pretty-printed JSON output. |
| `--human` | Concise human-readable output (tables and plain errors). |
| `--input <path\|->` | Read a JSON object of parameters from a file or stdin; CLI flags win on conflict. |
| `--launch` | Launch Margin.app if the agent endpoint is not running (only when the user asked). |
| `--endpoint <url>` | Loopback agent URL. The legacy `--url` alias remains outside `events create/update` arguments; within those arguments, use `--url` for the event link. A loopback HTTP link requires an explicit `--endpoint` to avoid sending a legacy write to the default workspace. |
| `--port <port>` | Rewrite the loopback URL port (`1`–`65535`). |
| `--token <token>` | Bearer token (prefer `--token-stdin` in `auth set` to avoid shell history). |
| `--help`, `-h` | Show help; `marginctl <command> --help` shows command-specific usage. |
| `--version`, `-V` | Show CLI / API version. |

Dashed flag names are converted to camelCase wire parameters (`--if-match` → `ifMatch`, `--list` → `listId`).

## JSON envelope

Success:

```json
{
  "ok": true,
  "apiVersion": "1",
  "method": "plan.apply",
  "operationId": "019F40E7-CE8B-7041-AA06-28C01D67C3A4",
  "data": { "applied": true, "operationsPlanned": 1 },
  "warnings": []
}
```

`operationId` may be `null` for read calls. `warnings` carries non-fatal notices (e.g. conflict warnings). `data` is the JSON-RPC result payload (often an object containing `items`, `tasks`, `events`, `blocks`, `captures`, `freeSlots`, `status`, etc.).

Failure (stderr):

```json
{
  "ok": false,
  "error": {
    "code": "CONFLICT_SCHEDULE",
    "rpcCode": -32009,
    "message": "Block overlaps an existing event",
    "retryable": false,
    "hint": "Choose a different time, set conflictPolicy to warn, or delete the conflicting item.",
    "details": { "conflicts": [{ "itemId": "0354D5F1-4FCB-400A-90C9-FC376FA3C744" }] }
  }
}
```

Agents must branch on `error.code`, not on message text or the numeric `rpcCode` (which is a JSON-RPC 2.0 transport detail; the CLI also understands legacy numeric aliases).

## Exit codes

| Code | CLI error classes | Meaning / agent action |
| :--- | :--- | :--- |
| `0` | — | Success. |
| `1` | `INTERNAL_ERROR`, `WRITE_OUTCOME_UNKNOWN` | Check status. For a missing write receipt, inspect history and actual records before retrying. |
| `2` | `INVALID_PARAMS`, `METHOD_NOT_FOUND` | Bad flags, malformed `--input`, unknown command. Fix arguments from help. |
| `3` | `UNAUTHORIZED`, `PERMISSION_DENIED`, `DELETE_NOT_ALLOWED` | Auth or Settings permission missing. Run `auth set`, or enable the matching Agent Integration toggle. |
| `4` | `CONFLICT_SCHEDULE`, `CONFLICT_STALE_VERSION` | Show overlaps or refetch with latest `--if-match`; ask before retrying. |
| `5` | `NOT_FOUND`, `INVALID_STATE` | Wrong ID or app state. Verify IDs; preflight with `status`. |
| `6` | `APP_NOT_RUNNING`, `CLI_NOT_FOUND` (wrapper only) | Branch on `error.code`: launch/enable Margin for `APP_NOT_RUNNING`; locate the executable or set `MARGINCTL_BIN` for `CLI_NOT_FOUND`. |

## Error codes and JSON-RPC codes

| `error.code` | App wire `rpcCode` | Exit | Description |
| :--- | :--- | :--- | :--- |
| `INVALID_PARAMS` / `PARSE_ERROR` | `-32602` | 2 | Malformed JSON, unknown flag, invalid date/ID. |
| `METHOD_NOT_FOUND` | `-32601` | 2 | Unknown command/subcommand. |
| `UNAUTHORIZED` | `-32001` | 3 | Missing/revoked bearer token; use `marginctl auth set --token-stdin`. |
| `PERMISSION_DENIED` | `-32003` | 3 | Agent Integration disabled or `accessMode=readOnly`. |
| `DELETE_NOT_ALLOWED` | `-32004` | 3 | Destructive operation while `allowDelete=false`. |
| `CONFLICT_SCHEDULE` | `-32009` | 4 | Proposed block/event overlaps an existing schedule. |
| `CONFLICT_STALE_VERSION` | `-32010` | 4 | `--if-match` stale; item changed since read. Refetch and retry. |
| `NOT_FOUND` | `-32005` | 5 | Record or operation ID does not exist (including an already deleted task, event, or time block); refetch or correct the ID rather than retrying. |
| `INVALID_STATE` | `-32006` | 5 | Operation not valid in current app state. |
| `APP_NOT_RUNNING` | transport failure | 6 | Endpoint unreachable; Margin not running. |
| `WRITE_OUTCOME_UNKNOWN` | CLI transport outcome | 1 | No reliable receipt of a write; the operation may already have committed. Do not send a new write blindly. |
| `INTERNAL_ERROR` | `-32603` | 1 | Unexpected app-side failure, not evidence of a missing record. Do not retry unless the response explicitly marks this read as retryable. |

## Diagnostics, auth, schema

| Command | Flags | Notes |
| :--- | :--- | :--- |
| `version` | — | CLI/API version and executable path; no app needed. |
| `status` | `--json` | Reports service health, port, and `buildVariant`. Successful authenticated status sets `authenticated: true` and adds `now`, `timeZone`, and record counts. |
| `schema` | `--method <name>` | Calls `schema.get`; lists or filters the JSON-RPC catalog (MCP discovery seam). |
| `auth set` | `--token <token>` \| `--token-stdin`, `--endpoint`, `--port` | Writes config `0600`; `--token-stdin` is preferred. |
| `auth show` | — | Shows resolved URL, source, and whether a token is configured (never the token). |
| `auth clear` | — | Removes `~/.config/margin/agent.json`. |
| `install` | `--dir <path>` | Creates/updates a `marginctl` symlink in `<dir>` (default `~/.local/bin`). |

## Read commands

| Command | Exact flags | JSON-RPC method |
| :--- | :--- | :--- |
| `lists list` | `--kind taskList\|calendar\|all` | `lists.list` |
| `lists get <id>` | — | `lists.get` |
| `tasks list` | `--bucket inbox\|today\|scheduled\|completed\|all`, `--list <id>`, `--include-completed`, `--query <text>`, `--due-before <date>`, `--due-after <date>`, `--limit <n>` | `tasks.list` |
| `tasks get <id>` | `--include-blocks` | `tasks.get` |
| `events list` | `--from <date>`, `--to <date>`, `--list <id>`, `--query <text>`, `--limit <n>` | `events.list` |
| `events get <id>` | — | `events.get` |
| `blocks list` | `--from <date>`, `--to <date>`, `--task <id>`, `--list <id>`, `--include-completed true\|false` | `blocks.list` |
| `blocks get <id>` | — | `blocks.get` |
| `captures list` | `--status pending\|converted\|archived\|all`, `--query <text>`, `--limit <n>` | `captures.list` |
| `analytics summary` | `--period day\|week\|month`, `--date <date>`, `--list <id>` | `analytics.summary` |
| `analytics report` | same as summary; includes `freeSlots` | `analytics.report` |
| `history` | `--limit <n>`, `--include-undone` | `history.list` |

`<date>` accepts ISO-8601 (`2026-12-15T09:00:00+08:00` or `Z`) or bare `YYYY-MM-DD` (interpreted as `00:00:00` in the app's local `timeZone`; keywords like `today` are not accepted). `--from` / `--to` use half-open interval matching (`endDate > from && startDate < to`), so query a full day with `--from YYYY-MM-DD --to <next-day>`. All output timestamps are UTC (`Z`); convert to `status.timeZone` before presenting local times.

## Mutating commands

Mutating commands require `accessMode=readWrite`; deletes and all CLI undo operations also require `allowDelete`. Successful changes usually return an `operationId` and mutable records include a string `revision`. Treat revisions as opaque strings and pass the exact returned value to `--if-match <rev>`; stale values return `CONFLICT_STALE_VERSION`. In read-only mode, use `plan preview` instead of a single-item mutation with `--dry-run`.

| Command | Exact flags | JSON-RPC method |
| :--- | :--- | :--- |
| `lists create` | `--title <title>`, `--kind taskList\|calendar`, `--color #RRGGBB` | `lists.create` |
| `lists update <id>` | `--title`, `--color`, `--pinned true\|false`, `--visible true\|false`, `--if-match <rev>` | `lists.update` |
| `lists delete <id>` | `--reassign-to <id>`, `--if-match <rev>` | `lists.delete` |
| `tasks create` | `--title <title>`, `--list <id>`, `--notes <text>`, `--due <date>`, `--all-day` | `tasks.create` |
| `tasks update <id>` | `--title`, `--notes`, `--clear-notes`, `--list`, `--due`, `--clear-due`, `--all-day true\|false`, `--if-match <rev>` | `tasks.update` |
| `tasks complete <id>` / `tasks reopen <id>` | `--if-match <rev>` | `tasks.setCompleted` |
| `tasks delete <id>` | `--if-match <rev>` | `tasks.delete` |
| `events create` | `--title`, `--start`, `--end`, `--list`, `--all-day`, `--location`, `--url`, `--notes`, `--alert <seconds>`, `--conflict fail\|warn\|allow`, `--dry-run` | `events.create` |
| `events update <id>` | `--title`, `--list`, `--start`, `--end`, `--all-day true\|false`, `--location`, `--clear-location`, `--url`, `--clear-url`, `--notes`, `--clear-notes`, `--alert`, `--clear-alert`, `--conflict`, `--dry-run`, `--if-match <rev>` | `events.update` |
| `events delete <id>` | `--if-match <rev>` | `events.delete` |
| `blocks create` | `--task <id>`, `--start`, `--end`, `--alert <seconds>`, `--conflict`, `--dry-run` | `blocks.create` |
| `blocks move <id>` | `--start`, `--end`, `--conflict`, `--dry-run`, `--if-match <rev>` | `blocks.move` |
| `blocks complete <id>` | `--incomplete`, `--if-match <rev>` | `blocks.setCompleted` |
| `blocks delete <id>` | `--if-match <rev>` | `blocks.delete` |
| `captures add` | `--text <text>` (or trailing positional text) | `captures.add` |
| `captures update <id>` | `--text <text>`, `--if-match <rev>` | `captures.update` |
| `captures archive <id>` / `captures restore <id>` | `--if-match <rev>` | `captures.archive` / `captures.restore` |
| `captures convert <id>` | `--kind task\|event`, `--list <id>`, `--due <date>`, `--start <date>`, `--end <date>`, `--all-day`, `--archive true\|false`, `--if-match <rev>`, `--conflict fail\|warn\|allow` | `captures.convert` |
| `captures delete <id>` | `--if-match <rev>` | `captures.delete` |
| `plan preview` | `--input <file\|->`, `--conflict`, `--dry-run` (no-op for preview) | `plan.preview` |
| `plan apply` | `--input <file\|->`, `--conflict`, `--request-id <uuid>`, `--dry-run` → routes to `plan.preview` | `plan.apply` |
| `undo <operationId>` | Requires the exact UUID from a write receipt or history | `undo.apply` |

When `--conflict` / `conflictPolicy` is omitted, the app server defaults to `warn`. Agents should explicitly pass `--conflict fail` (or set `"conflictPolicy": "fail"` in JSON) for scheduling commands, inspect overlaps with `preview` or `--dry-run`, and only use `warn`/`allow` after user confirmation.

`--alert <seconds>` accepts either a positive lead duration (e.g. `300` for 5 minutes before start) or an already-negative relative offset (`-300`); `marginctl` normalizes positive values to negative `alertOffset` seconds before sending (`0` means at start time).

## `plan.apply` payload

Send parameters via `--input <file|->`. A plan is one atomic transaction: either all operations commit under a single `operationId`, or none do. `preview` validates and simulates without writing; `apply` commits. CLI flags (e.g. `--conflict`) are merged over values from `--input`.

| Field | Type | Required | Description |
| :--- | :--- | :--- | :--- |
| `operations` | array | yes | Ordered list of flat operation objects. |
| `operations[].type` | string | yes | Operation type (see supported types below). |
| `operations[].ref` | string | no | Session-local handle set on `createTask`, `createTimeBlock`, or `createEvent` for later `taskRef`. |
| `operations[].taskRef` | string | no | Used by `createTimeBlock` to reference a prior `createTask`'s `ref`. |
| `conflictPolicy` | `fail\|warn\|allow` | no | Overlap policy; server default is `warn` when omitted (use `--conflict fail` or `"conflictPolicy": "fail"` for strict checks). |
| `summary` | string | no | Human-readable plan label stored in operation history (default `"Agent plan"`). |
| `requestId` | UUID | no | Applies only to `plan.apply`. Generate once for one intended plan, before the first write. It becomes the operation ID and is stored with the original receipt. |

A retry with the same request ID and the same JSON parameters returns the original receipt without adding or editing records again. Different content with the same ID is rejected. Replaying an already-undone plan never reapplies it. This does not apply to other write commands; after a lost receipt, check the actual records and history. If `schema --method plan.apply` does not list `requestId`, the running app does not support this guarantee.

Supported `operations[].type` values (all parameters sit directly on the operation object, flat, not nested under `params`):

- `createTask`: `title` (required), `ref`, `listId`, `notes`, `dueDate`, `isAllDayDue`
- `updateTask`: `id` (required), `ifMatch`, `title`, `notes`, `clearNotes`, `listId`, `dueDate`, `clearDueDate`, `isAllDayDue`
- `setTaskCompleted`: `id` (required), `ifMatch`, `isCompleted`
- `createTimeBlock`: `taskId` or `taskRef` (required), `startDate` (required), `endDate` (required, ≥ 5 min), `ref`, `alertOffset`
- `moveTimeBlock`: `id` (required), `ifMatch`, `startDate` (required), `endDate` (required, ≥ 5 min)
- `deleteTimeBlock`: `id` (required), `ifMatch` (requires `allowDelete=true`)
- `createEvent`: `title` (required), `startDate` (required), `endDate` (required), `ref`, `listId`, `isAllDay`, `location`, `url`, `notes`, `alertOffset`
- `updateEvent`: `id` (required), `ifMatch`, `title`, `listId`, `startDate`, `endDate`, `isAllDay`, `location`, `clearLocation`, `url`, `clearUrl`, `notes`, `clearNotes`, `alertOffset`, `clearAlert`
- `deleteEvent`: `id` (required), `ifMatch` (requires `allowDelete=true`)

Note: Capture operations (`captures.add`, `captures.convert`) are standalone RPC methods and are not part of `plan.apply`. `marginctl schema --method plan.apply` returns the live top-level schema.

### Example A — chained new task + two time blocks

```json
{
  "summary": "Draft release notes blocks",
  "conflictPolicy": "fail",
  "operations": [
    { "type": "createTask", "ref": "task-draft", "title": "Draft release notes" },
    {
      "type": "createTimeBlock",
      "taskRef": "task-draft",
      "startDate": "2026-12-16T09:00:00+08:00",
      "endDate": "2026-12-16T10:30:00+08:00"
    },
    {
      "type": "createTimeBlock",
      "taskRef": "task-draft",
      "startDate": "2026-12-17T09:00:00+08:00",
      "endDate": "2026-12-17T10:00:00+08:00"
    }
  ]
}
```

`plan preview` (without `--conflict fail`, or with `"conflictPolicy": "warn"`) returns `valid`, `operationsPlanned`, `resolvedRefs`, `conflicts`, and `warnings` without writing; with `"conflictPolicy": "fail"` (or `--conflict fail`), overlaps fail with `CONFLICT_SCHEDULE` (exit `4`). `plan apply` either creates the task and both blocks under one `operationId` or commits nothing.

### Example B — update an existing event and create a follow-up block

```json
{
  "summary": "Reschedule sync and add prep block",
  "conflictPolicy": "fail",
  "operations": [
    {
      "type": "updateEvent",
      "id": "11111111-2222-3333-4444-555555555555",
      "ifMatch": "1734230400000",
      "startDate": "2026-12-18T11:00:00+08:00",
      "endDate": "2026-12-18T11:30:00+08:00"
    },
    {
      "type": "createTimeBlock",
      "taskId": "66666666-7777-8888-9999-000000000000",
      "startDate": "2026-12-18T10:00:00+08:00",
      "endDate": "2026-12-18T10:45:00+08:00"
    }
  ]
}
```

## Wrapper error (structured, exit 6)

If no binary is found, `scripts/marginctl-wrapper.sh` (`skills/margin/scripts/marginctl-wrapper.sh` in the repository) writes this to stderr and exits `6`:

```json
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
      ]
    }
  }
}
```

## MCP mapping notes

`marginctl schema` calls `schema.get`, which returns the tool/type catalog that a future MCP server can expose 1:1 from `MarginAgentService` methods (`system.status`, `schema.get`, `lists.*`, `tasks.*`, `events.*`, `blocks.*`, `captures.*`, `analytics.*`, `plan.preview`, `plan.apply`, `history.list`, `undo.apply`). Tool input schemas mirror the CLI flags / JSON params; tool output is the envelope above. No skill or prompt changes are needed when the transport changes.
