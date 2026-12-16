# Margin Agent Integration

Margin exposes a local-only agent integration so CLI-capable assistants can inspect schedules, plan time, manage tasks and quick captures, analyze time usage, and undo operations. Everything runs on the user's Mac: there is no cloud account, no external backend, and no direct database access.

This document covers the architecture, the security model, `marginctl` installation and commands, setup for Claude Code / Codex / Nuphos, and the future MCP seam. Agents should read the [Margin Skill](../skills/margin/SKILL.md) and its [CLI reference](../skills/margin/references/cli-reference.md) for operational guardrails.

## 1. Architecture overview

```text
┌───────────────────────────── user's Mac ─────────────────────────────┐
│                                                                       │
│  Margin.app (AppKit; RxSwift single source of truth)                  │
│    ┌─────────────────┐   ┌──────────────────┐   ┌──────────────────┐  │
│    │ Service Layer   │──▶│ Operation Journal│──▶│ Loopback HTTP /  │  │
│    │ MarginAgent     │   │ (undoable ops,   │   │ JSON-RPC server  │  │
│    │ Service         │◀──│  revisions)      │◀──│ 127.0.0.1:<port> │  │
│    └────────┬────────┘   └──────────────────┘   └────────┬─────────┘  │
│             │                                            │            │
│    EventKit / Quick Capture / Time Blocks / Analytics    │ Bearer     │
│             └────────────── RxSwift state ───────────────┘ token      │
│                                                                       │
│  marginctl  ──HTTP/JSON-RPC──▶ loopback server; JSON envelope on stdout│
│      ▲                                                                 │
│      │ exec / argv                                                     │
│  Universal Skill (skills/margin/SKILL.md)                             │
│      ▲                                                                 │
│  Claude Code · Codex · Nuphos Local Runtime · any shell-capable agent  │
└─────────────────────────────────────────────────────────────────────────┘

Future: MCP Server = thin adapter over MarginAgentService methods + schema.get
```

Request flow: an agent invokes `marginctl <command> --json`; the CLI resolves the bearer token from `--token` → `MARGIN_AGENT_TOKEN` → config, sends a JSON-RPC 2.0 request to `http://127.0.0.1:47821` (overridable with `--endpoint`/`--port`), the app checks Host/Origin and token, and `MarginAgentService` applies the operation and records it in the local journal. The GUI updates after a successful commit. The CLI prints a JSON success envelope to stdout or an error envelope to stderr.

Key properties:

- **Single source of truth.** The service layer calls the same providers the menu bar and Edge Dock use. No parallel cache or direct SQLite access; consistency and live GUI updates are preserved.
- **Atomic operations.** `plan preview` simulates; `plan apply` commits all operations or none, and records one `operationId`. An explicit `--request-id <uuid>` lets the same plan return the same receipt after a lost response without duplicating writes.
- **Undo.** `history` lists journal entries; `undo <operationId>` reverses the specified operation. If records changed later or a later item would be removed by a cascade, the entire undo stops without deleting anything.
- **Optimistic concurrency.** Mutations accept `--if-match <revision>`; stale writes fail with `CONFLICT_STALE_VERSION` instead of clobbering newer changes.
- **MCP-compatible by design.** `marginctl schema` calls `schema.get` to expose the tool catalog; a future MCP server maps it 1:1 without changing the skill or prompts.

## 2. Security and permission model

Agent Integration is **off by default**. It must be explicitly enabled in Margin → Settings → Agent Integration.

| Control | Location | Effect |
| :--- | :--- | :--- |
| Enable integration (`enableIPC`) | Settings toggle | Starts the loopback listener. Disabled = no IPC at all. |
| Bearer token | Generated in Settings; stored by `marginctl auth set --token-stdin` | Every request needs `Authorization: Bearer <token>`. Config file `~/.config/margin/agent.json` is mode `0600`; resolution order is `--token` → `MARGIN_AGENT_TOKEN` → config. |
| Loopback only | Server bind `127.0.0.1` | Not reachable from other machines or containers on a different network namespace. |
| Host / Origin guards | Request validation | Rejects unexpected `Host` and browser `Origin` headers, mitigating DNS rebinding and unintended browser calls. |
| `accessMode` | `readOnly` (default) / `readWrite` | `readOnly` permits status/schema/list/get/analytics/history and `plan preview`. Mutations require `readWrite`. |
| `allowDelete` | Independent toggle (default off) | Delete operations and all CLI undo operations require it even with `readWrite`. Leave it off unless deletion is needed and authorized. |
| `ifMatch` revision | Per-item opaque string | An update or move with an old revision fails with `CONFLICT_STALE_VERSION`. |
| Atomic plan | `plan apply` | All-or-nothing transaction with a single undo record; `conflictPolicy` defaults to `warn` on the server (pass `--conflict fail` or `"conflictPolicy": "fail"` for strict rejection). |
| Operation receipt | Existing SQLite undo journal | `undo <operationId>` reverses a specific operation if its affected records were not changed later. |

Agents must branch on `error.code`, not prose. On auth/permission failures, explain the required setting and stop. On conflicts, preview and refetch rather than forcing. For `WRITE_OUTCOME_UNKNOWN`, check status, history and the affected records. Never blindly send another write. The API itself is local; an agent should not forward its outputs or credentials elsewhere without authorization.

## 3. `marginctl` installation and auth

`marginctl` ships inside the app bundle; there is no Homebrew formula or separate download:

```bash
# Put the bundled CLI on PATH without replacing an existing regular file
/Applications/Margin.app/Contents/MacOS/marginctl install

# Or call the absolute path; the skill wrapper auto-discovers all standard paths
/Applications/Margin.app/Contents/MacOS/marginctl status
```

The skill wrapper (`skills/margin/scripts/marginctl-wrapper.sh`) checks, in order: `$MARGINCTL_BIN`, `command -v marginctl`, `~/.local/bin/marginctl`, `/Applications/Margin.app/Contents/MacOS/marginctl`, `~/Applications/Margin.app/Contents/MacOS/marginctl`. If none is executable it prints a JSON `CLI_NOT_FOUND` error to stderr and exits `6`.

Auth setup (generate/copy the token in Margin → Settings → Agent Integration first):

```bash
printf '%s' '<token-from-settings>' | marginctl auth set --token-stdin  # writes 0600 config
# or, for a one-shot shell without persisting:
MARGIN_AGENT_TOKEN='<token>' marginctl status --json

marginctl auth show --json     # shows resolved URL/source, never the token
marginctl status --json        # preflight: running, enabled, accessMode, allowDelete
```

### Command reference (summary)

| Group | Commands |
| :--- | :--- |
| Diagnostics | `version`, `status`, `schema [--method <name>]`, `install [--dir <path>]` |
| Auth | `auth set\|show\|clear` |
| Read | `lists list\|get`, `tasks list\|get`, `events list\|get`, `blocks list\|get`, `captures list`, `analytics summary\|report`, `history` |
| Mutate | `tasks create\|update\|complete\|reopen\|delete`, `events create\|update\|delete`, `blocks create\|move\|complete\|delete`, `captures add\|update\|archive\|restore\|convert\|delete`, `lists create\|update\|delete` |
| Plan / undo | `plan preview`, `plan apply --request-id <uuid>`, `undo <operationId>` |

Global flags: `--json`, `--pretty`, `--human`, `--input <path|->`, `--launch` (only when the user wants Margin opened), `--endpoint <url>`, `--port <port>`, `--token <token>`, `--help`, `--version`. `events create/update --url` is the link stored on the event. See the [CLI reference](../skills/margin/references/cli-reference.md) for exact flags, exit codes, error codes, and plan JSON.

### Recorded focus vs. completed plans

- `analytics summary` and `analytics report` return `actualFocusSeconds`, `actualFocusDailyAverageSeconds`, and `actualFocusDistribution` for recorded Pomodoro and manual focus sessions only. Use these fields to match the Workspace's focus view; a record without a task list (for example, a calendar-event timer) is uncategorized. `completedPlannedSeconds` instead measures the scheduled time covered by completed blocks; checking off a block does not record a focus session.
- `analytics report` also returns `actualFocusTrend` and `actualFocusDaily` in the same shapes as `trend` and `daily`. Both sets use the same period, calendar time zone, selected date, and list filter.
- The legacy `focusSessions` list contains retained records overlapping the selected period across all lists, with their original timestamps. It omits running placeholders and future-start records; use the actual summary fields for filter-aware, overlap-deduplicated totals.
- For existing clients, `effectiveSeconds`, `dailyAverageSeconds`, `completionRatio`, `distribution`, `trend`, and `daily` retain the legacy effective-focus calculation, which may include estimates from completed time blocks. Do not report those estimates as recorded focus.

## 4. Using with Claude Code and Codex

Install the universal skill into the directories those agents discover:

```bash
# Default: a portable copy that survives deleting or moving the source checkout
skills/margin/scripts/install-skill.sh --target all

# Preview updating an existing install; explicitly replace only with a backup
skills/margin/scripts/install-skill.sh --target codex --replace --dry-run
skills/margin/scripts/install-skill.sh --target codex --replace
```

- `--target claude` → `~/.claude/skills/margin` (Claude Code).
- `--target codex` → `~/.agents/skills/margin` (Codex; Nuphos Desktop also discovers this via `listLocalSkills`).
- `--target all` (default) installs both independently. If one target has local changes, the other can succeed while the conflicting destination is preserved. A nonzero exit means at least one target was skipped or failed; check each reported path before retrying with a specific `--target`.
- `--symlink` is for a stable development checkout; a temporary worktree can disappear. Existing changes are left untouched by default. `--replace` preserves the previous install and prints the backup location.

The skill is agent-agnostic: Claude Code, Codex, and any shell-capable agent follow the same guardrails — preflight with `status`, preview before scheduling, use `--if-match`, surface `operationId`, respect permissions, and only ever mutate through `marginctl`.

Example session prompts:

> “Use the Margin skill to plan my afternoon around two hours of deep work, show me conflicts first, and only apply if I approve.”

> “Check my Margin time usage this week and tell me where the most time went.”

## 5. Using with Nuphos (`nuphos/nuphos`)

### 5.1 Skill discovery

Nuphos can discover the Margin Skill in two ways:

1. **From GitHub**: point the bot/agent at the `skills/margin/SKILL.md` path in this repository (the standard Agent Skills / Nuphos Skill Discovery layout with YAML frontmatter).
2. **From Nuphos Desktop local skills**: install into `~/.claude/skills/margin` or `~/.agents/skills/margin` with `install-skill.sh --target all`. Nuphos Desktop's `listLocalSkills` scans both directories, so the skill appears without extra configuration.

### 5.2 Crucial runtime architecture note

> **Margin's data lives locally on the user's Mac behind `127.0.0.1`.** Cloud-hosted Nuphos Linux "Boxes" run in a different environment and cannot reach the Mac's loopback interface — `127.0.0.1` inside a Box is the Box itself, not the user's Mac. A Nuphos Bot that needs `marginctl` **must run on this Mac's Nuphos Local Runtime** (Nuphos Desktop's local computer / `nuphos agent`), where it can see Margin.app, the bundled CLI, and the bearer-token config.
>
> Do not attempt to bridge a cloud Box to Margin via tunnels, shared databases, or file copies; that would violate the local-data boundary and bypass the undo/conflict journal. If only cloud Boxes are available, the bot should tell the user it cannot access Margin locally and stop.

Runtime checklist for a Nuphos Bot:

1. Runs on the user's macOS Local Runtime (not a Linux Box).
2. Margin.app is running and Agent Integration is enabled; token configured.
3. Skill is discoverable (GitHub path or installed local directory).
4. Bot's first tool call is `marginctl status` via the wrapper; it reports `accessMode` and asks before any write.
5. Bot uses Nuphos's computer/shell tool to execute the wrapper and reads the JSON envelope.

### 5.3 Starter bot prompt

```text
You are the Margin Scheduling Assistant. You run on the user's Mac via the Nuphos
Local Runtime. Use the installed Margin Skill (`~/.agents/skills/margin/SKILL.md`,
`~/.claude/skills/margin/SKILL.md`, or `skills/margin/SKILL.md` in the repo) and
invoke CLI commands through its `scripts/marginctl-wrapper.sh`.

Rules:
1. Start every session with: marginctl-wrapper.sh status --json. Check running,
   enabled, accessMode and allowDelete. Check error.code, not just exit 6:
   APP_NOT_RUNNING means launch or enable Margin; CLI_NOT_FOUND means locate
   the bundled CLI or set MARGINCTL_BIN.
2. Never read or write Margin's SQLite container directly; only use marginctl.
3. Before any plan apply or rescheduling, run plan preview (or --dry-run),
   summarize proposed changes and CONFLICT_SCHEDULE overlaps, and get approval.
4. Pass --if-match <revision> when updating items fetched earlier; on
   CONFLICT_STALE_VERSION, refetch and ask before retrying.
5. Respect readOnly / allowDelete; explain the Settings toggle on exit 3
   (UNAUTHORIZED / PERMISSION_DENIED / DELETE_NOT_ALLOWED).
6. Always report the operationId. Revert only that exact operation, and don't
   open delete access by default. If a write receipt is missing, check history
   and the affected records. Only a supported, exact plan replay may reuse its
   original request UUID.
```

### 5.4 End-to-end conversation walkthrough

> **User:** “Can you finish my Thursday plan? I have a draft due Friday and a dentist appointment I need to move.”
>
> **Bot:** *(runs `status --json`)* “Margin is running, IPC is enabled, access is `readWrite`, and deletes are off. I'll plan with deletes disabled.”
>
> **Bot:** *(reads the relevant tasks, events and blocks)* “I found your dentist event at 14:00. There is room to schedule the draft in the morning.”
>
> **Bot:** *(previews a task with two time blocks using `--conflict fail`)* “The draft fits in two blocks Thursday morning. Where should I move the dentist?”
>
> **User:** “Yes, and move the dentist to 16:00.”
>
> **Bot:** *(adds an `updateEvent` with the event ID and its current `ifMatch` to the plan, previews again, then applies with the same `--conflict fail` and a request UUID)* “Both draft blocks are scheduled and the dentist moved to 16:00. Operation: `019F40E7-CE8B-7041-AA06-28C01D67C3A4`.”
>
> **User:** “Actually, undo the dentist move.”
>
> **Bot:** “Those changes were saved together, so undo would remove the draft blocks too. I'll check whether the old dentist slot is still free, then move just that event back.”

## 6. Future MCP Server integration

The integration is designed so a thin MCP server can replace the CLI transport without changing agent behavior:

- Map each `MarginAgentService` method to one MCP tool: `system.status`, `schema.get`, `lists.list/get/create/update/delete`, `tasks.list/get/create/update/setCompleted/delete`, `events.list/get/create/update/delete`, `blocks.list/get/create/move/setCompleted/delete`, `captures.list/add/update/archive/restore/convert/delete`, `analytics.summary/report`, `plan.preview`, `plan.apply`, `history.list`, `undo.apply`.
- `marginctl schema` calls `schema.get`, which already provides the machine-readable tool/type catalog for MCP discovery; tool input schemas mirror the CLI flags and the `plan.apply` payload.
- Tool results keep the same JSON envelope (`ok`, `apiVersion`, `method`, `operationId`, `data`, `warnings`) and `error.code` vocabulary, so guardrails (preview, `ifMatch`, permissions, `operationId` surfacing) remain valid.
- The MCP server should run only on the user's Mac, reuse the same loopback service and bearer token, and never open a cloud tunnel to the local database.
