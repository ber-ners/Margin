# `marginctl` CLI reference

`marginctl` is the bundled, local-only CLI for Margin.app on macOS. It calls a loopback HTTP/JSON-RPC 2.0 service inside the running app; it never touches the SQLite container file directly. This reference is the contract used by the [Margin Skill](../SKILL.md), Claude Code, Codex, Nuphos Local Runtime bots, and any other shell-capable agent. It reflects the shipped CLI parser and error model.

- Binary shipped inside `Margin.app/Contents/MacOS/marginctl`; `marginctl install` (or `install-skill.sh`) can place a symlink in `~/.local/bin`. No Homebrew, no external backend.
- Config: `~/.config/margin/agent.json` (mode `0600`, written by `marginctl auth set`). Token resolution order: `--token` flag → `MARGIN_AGENT_TOKEN` → config file → default.
- Endpoint: `http://127.0.0.1:47821` by default; only `http://127.0.0.1`, `http://localhost`, and `http://[::1]` are accepted. `--url` / `--port` override; Host/Origin are validated by the app.
- Every command prints one JSON object to stdout. Errors go to stderr. Exit codes are stable.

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
| `--url <url>` | Loopback agent URL (must be a loopback HTTP URL). |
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
  "operationId": "op-01J9Z4K8WQ",
  "data": { "item": { "id": "task-123", "title": "Draft release notes", "revision": 7 } },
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
    "retryable": true,
    "hint": "Use --conflict allow or choose a different time range.",
    "details": { "conflicts": [{ "id": "event-42" }] }
  }
}
```

Agents must branch on `error.code`, not on message text or the numeric `rpcCode` (which is a JSON-RPC 2.0 transport detail; the CLI also understands legacy numeric aliases).

## Exit codes

| Code | CLI error classes | Meaning / agent action |
| :--- | :--- | :--- |
| `0` | — | Success. |
| `1` | `INTERNAL_ERROR`, transport failures | Unexpected app/transport failure. Recheck `status`; keep Margin running. |
| `2` | `INVALID_PARAMS`, `METHOD_NOT_FOUND` | Bad flags, malformed `--input`, unknown command. Fix arguments from help. |
| `3` | `UNAUTHORIZED`, `PERMISSION_DENIED`, `DELETE_NOT_ALLOWED` | Auth or Settings permission missing. Run `auth set`, or enable the matching Agent Integration toggle. |
| `4` | `CONFLICT_SCHEDULE`, `CONFLICT_STALE_VERSION` | Show overlaps or refetch with latest `--if-match`; ask before retrying. |
| `5` | `NOT_FOUND`, `INVALID_STATE` | Wrong ID or app state. Verify IDs; preflight with `status`. |
| `6` | `APP_NOT_RUNNING` | Margin is not running or the endpoint is unreachable. Launch/enable Agent Integration, or fix the path with the wrapper. |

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
| `NOT_FOUND` | `-32005` | 5 | Unknown item or `operationId`. |
| `INVALID_STATE` | `-32006` | 5 | Operation not valid in current app state. |
| `APP_NOT_RUNNING` | transport failure | 6 | Endpoint unreachable; Margin not running. |
| `INTERNAL_ERROR` | `-32603` | 1 | Unexpected app-side failure. |

## Diagnostics, auth, schema

| Command | Flags | Notes |
| :--- | :--- | :--- |
| `version` | — | CLI/API version and executable path; no app needed. |
| `status` | `--json` | Calls `/health` and `system.status` when authenticated. Returns `running`, `enabled`, `port`, `apiVersion`, `accessMode`, `allowDelete`, `counts`. |
| `schema` | `--method <name>` | Calls `schema.get`; lists or filters the JSON-RPC catalog (MCP discovery seam). |
| `auth set` | `--token <token>` \| `--token-stdin`, `--url`, `--port` | Writes config `0600`; `--token-stdin` is preferred. |
| `auth show` | — | Shows resolved URL, source, and whether a token is configured (never the token). |
| `auth clear` | — | Removes `~/.config/margin/agent.json`. |
| `install` | `--dir <path>` | Creates/updates a `marginctl` symlink in `<dir>` (default `~/.local/bin`). |

## Read commands

| Command | Exact flags | JSON-RPC method |
| :--- | :--- | :--- |
| `lists list` | `--kind taskList\|calendar\|all` | `lists.list` |
| `lists get <id>` | — | `lists.get` |
| `tasks list` | `--bucket inbox\|today\|scheduled\|completed\|all`, `--list <id>`, `--include-completed`, `--query <text>`, `--due-before <date>`, `--due-after <date>`, `--limit <n>` | `tasks.list` |
| `tasks get <id>` | — | `tasks.get` |
| `events list` | `--from <date>`, `--to <date>`, `--list <id>`, `--query <text>`, `--limit <n>` | `events.list` |
| `events get <id>` | — | `events.get` |
| `blocks list` | `--from <date>`, `--to <date>`, `--task <id>`, `--list <id>`, `--include-completed true\|false` | `blocks.list` |
| `blocks get <id>` | — | `blocks.get` |
| `captures list` | `--status pending\|converted\|archived\|all`, `--query <text>`, `--limit <n>` | `captures.list` |
| `analytics summary` | `--period day\|week\|month`, `--date <date>`, `--list <id>` | `analytics.summary` |
| `analytics report` | same as summary; includes `freeSlots` | `analytics.report` |
| `history` | `--limit <n>`, `--include-undone` | `history.list` |

## Mutating commands

Mutating commands require `accessMode=readWrite`; deletes and delete-style undo also require `allowDelete`. Successful mutations return `operationId` and a new `revision` in `data`. `--if-match <rev>` enables optimistic concurrency; stale values return `CONFLICT_STALE_VERSION`.

| Command | Exact flags | JSON-RPC method |
| :--- | :--- | :--- |
| `lists create` | `--title <title>`, `--kind taskList\|calendar`, `--color #RRGGBB` | `lists.create` |
| `lists update <id>` | `--title`, `--color`, `--pinned true\|false`, `--if-match <rev>` | `lists.update` |
| `lists delete <id>` | `--reassign-to <id>`, `--if-match <rev>` | `lists.delete` |
| `tasks create` | `--title <title>`, `--list <id>`, `--notes <text>`, `--due <date>`, `--all-day` | `tasks.create` |
| `tasks update <id>` | `--title`, `--notes`, `--clear-notes`, `--list`, `--due`, `--clear-due`, `--if-match <rev>` | `tasks.update` |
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
| `captures convert <id>` | `--kind task\|event`, `--list <id>`, `--due <date>`, `--start <date>`, `--end <date>`, `--all-day`, `--archive true\|false`, `--if-match <rev>` | `captures.convert` |
| `captures delete <id>` | `--if-match <rev>` | `captures.delete` |
| `plan preview` | `--input <file\|->`, `--conflict`, `--dry-run` (no-op for preview) | `plan.preview` |
| `plan apply` | `--input <file\|->`, `--conflict`, `--dry-run` → routes to `plan.preview` | `plan.apply` |
| `undo [<operationId>]` | — (omitting ID undoes the last operation) | `undo.apply` |

`--conflict fail` is the default for scheduling commands; agents should prefer `fail`, summarize warnings from `preview`, and only use `warn`/`allow` after user confirmation.

## `plan.apply` payload

Send parameters via `--input <file|->`. A plan is one atomic transaction: either all operations commit under a single `operationId`, or none do. `preview` validates and simulates without writing; `apply` commits. CLI flags (e.g. `--conflict`) are merged over values from `--input`.

| Field | Type | Required | Description |
| :--- | :--- | :--- | :--- |
| `operations` | array | yes | Ordered operations; 1–100 recommended. |
| `operations[].op` | string | yes | JSON-RPC operation name (e.g. `tasks.create`, `blocks.create`, `events.move`). |
| `operations[].tempId` | string | no | Session-local handle for later `taskRef`/`blockRef`. |
| `operations[].taskRef` | string | no | Reference to a `tempId` task (or existing task ID); chains new tasks to new blocks atomically. |
| `operations[].params` | object | no | Per-operation parameters (title, start/end, listId, ifMatch, etc.) when not flattened. |
| `conflict` | `fail\|warn\|allow` | no | Overlap policy; default `fail`. |
| `timeZone` | string (IANA) | no | Time zone for naive timestamps; defaults to app setting. |

The app's `MarginAgentService` owns the authoritative per-operation field list; `marginctl schema --method plan.apply` returns the live schema. The examples below follow the documented `tempId`/`taskRef` chaining contract.

### Example A — chained new task + two time blocks

```json
{
  "operations": [
    { "op": "tasks.create", "tempId": "task-draft", "params": { "title": "Draft release notes" } },
    {
      "op": "blocks.create",
      "taskRef": "task-draft",
      "params": {
        "start": "2026-12-16T09:00:00+08:00",
        "end": "2026-12-16T10:30:00+08:00"
      }
    },
    {
      "op": "blocks.create",
      "taskRef": "task-draft",
      "params": {
        "start": "2026-12-17T09:00:00+08:00",
        "end": "2026-12-17T10:00:00+08:00"
      }
    }
  ],
  "conflict": "fail"
}
```

`plan preview` on this input shows both blocks linked to the same task; `plan apply` either creates the task and both blocks or nothing.

### Example B — capture triage inside a plan

```json
{
  "operations": [
    { "op": "captures.add", "tempId": "cap-1", "params": { "text": "Book dentist" } },
    {
      "op": "captures.convert",
      "params": {
        "id": "cap-1",
        "kind": "event",
        "start": "2026-12-18T11:00:00+08:00",
        "end": "2026-12-18T11:30:00+08:00"
      }
    }
  ],
  "conflict": "fail"
}
```

## Wrapper error (structured, exit 6)

If no binary is found, `skills/margin/scripts/marginctl-wrapper.sh` writes this to stderr and exits `6`:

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
