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

Request flow: an agent invokes `marginctl <command> --json`; the CLI resolves the bearer token from `--token` → `MARGIN_AGENT_TOKEN` → config, sends a JSON-RPC 2.0 request to `http://127.0.0.1:47821` (overridable with `--url`/`--port`), the app checks Host/Origin and token, `MarginAgentService` performs the operation through the same RxSwift service layer used by the GUI, the operation is journaled with a revision, and the app's UI updates in real time. The CLI prints one JSON envelope (`ok`, `apiVersion`, `method`, `operationId`, `data`, `warnings`) and exits with a stable code `0`–`6`.

Key properties:

- **Single source of truth.** The service layer calls the same providers the menu bar and Edge Dock use. No parallel cache or direct SQLite access; consistency and live GUI updates are preserved.
- **Atomic operations.** `plan preview` simulates; `plan apply` commits all operations or none, and records one `operationId`.
- **Undo.** `history` lists journal entries; `undo <operationId>` reverses them, subject to the same permission model.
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
| `accessMode` | `readOnly` (default) / `readWrite` | `readOnly` permits status/list/get/analytics/history only. Mutations require `readWrite`. |
| `allowDelete` | Independent toggle (default off) | Delete operations and delete-style undo require it even with `readWrite`. |
| `ifMatch` revision | Per-item integer | Update/move fails with `CONFLICT_STALE_VERSION` if the item changed after it was read. |
| Atomic plan | `plan apply` | All-or-nothing transaction with a single undo record; `conflictPolicy` defaults to `warn` on the server (pass `--conflict fail` or `"conflictPolicy": "fail"` for strict rejection). |
| Journal window | Operation history | `undo` is only possible for reversible entries still inside the journal window. |

Agents must branch on the JSON `error.code`, not on prose. On `UNAUTHORIZED`, `PERMISSION_DENIED`, or `DELETE_NOT_ALLOWED` (exit `3`), explain which Settings toggle needs authorization (or run `auth set`) and stop — no workarounds, no direct file edits. On `CONFLICT_SCHEDULE` / `CONFLICT_STALE_VERSION` (exit `4`), preview and refetch rather than forcing. On `APP_NOT_RUNNING` (exit `6`), ask the user to launch Margin. Data never leaves the Mac: the skill forbids reading `~/Library/Containers/io.github.ber-ners.Margin/.../margin.sqlite` directly.

## 3. `marginctl` installation and auth

`marginctl` ships inside the app bundle; there is no Homebrew formula or separate download:

```bash
# Preferred: put the bundled CLI on PATH
mkdir -p ~/.local/bin
ln -sf /Applications/Margin.app/Contents/MacOS/marginctl ~/.local/bin/marginctl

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
| Plan / undo | `plan preview`, `plan apply`, `undo [<operationId>]` |

Global flags: `--json`, `--pretty`, `--human`, `--input <path|->`, `--launch` (only when the user wants Margin opened), `--url <url>`, `--port <port>`, `--token <token>`, `--help`, `--version`. All commands emit the JSON envelope described in the [CLI reference](../skills/margin/references/cli-reference.md), which also lists exact flags, exit codes `0`–`6`, error codes, JSON-RPC method names, and the full `plan.apply` payload schema.

## 4. Using with Claude Code and Codex

Install the universal skill into the directories those agents discover:

```bash
# From a local checkout: symlinks (source stays authoritative)
skills/margin/scripts/install-skill.sh --target all

# Portable copy instead of symlink; preview first
skills/margin/scripts/install-skill.sh --target codex --copy --dry-run
skills/margin/scripts/install-skill.sh --target codex --copy
```

- `--target claude` → `~/.claude/skills/margin` (Claude Code).
- `--target codex` → `~/.agents/skills/margin` (Codex; Nuphos Desktop also discovers this via `listLocalSkills`).
- `--target all` (default) installs both.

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
   enabled, accessMode and allowDelete. If exit 6 (APP_NOT_RUNNING), ask the
   user to launch Margin and enable Agent Integration in Settings.
2. Never read or write Margin's SQLite container directly; only use marginctl.
3. Before any plan apply or rescheduling, run plan preview (or --dry-run),
   summarize proposed changes and CONFLICT_SCHEDULE overlaps, and get approval.
4. Pass --if-match <revision> when updating items fetched earlier; on
   CONFLICT_STALE_VERSION, refetch and ask before retrying.
5. Respect readOnly / allowDelete; explain the Settings toggle on exit 3
   (UNAUTHORIZED / PERMISSION_DENIED / DELETE_NOT_ALLOWED).
6. Always report the operationId and remind the user that `undo <operationId>`
   is available.
```

### 5.4 End-to-end conversation walkthrough

> **User:** “Can you finish my Thursday plan? I have a draft due Friday and a dentist appointment I need to move.”
>
> **Bot:** *(runs `status --json`)* “Margin is running, IPC is enabled, access is `readWrite`, and deletes are off. I'll plan with deletes disabled.”
>
> **Bot:** *(runs `tasks list`, `events list --from 2026-12-17 --to 2026-12-19`, `blocks list --from 2026-12-17 --to 2026-12-19`, `analytics report --period week`)* “You have 2 free slots Thursday: 09:00–11:00 and 16:00–17:30. Your dentist event is at 14:00 with revision 3.”
>
> **Bot:** *(runs `plan preview` with a chained `createTask` + two `createTimeBlock` operations, and `--conflict fail`)* “Preview proposes a new task ‘Draft release notes’ with two blocks on Thursday. No overlaps. Shall I apply?”
>
> **User:** “Yes, and move the dentist to 16:00.”
>
> **Bot:** *(runs `plan apply`; then `events update dentist --if-match 3 --start 16:00 --end 16:30 --conflict fail`)* “Applied. Plan operation `op-01J9Z4K8WQ`; dentist moved, operation `op-01J9Z4K8XR`.”
>
> **User:** “Actually, undo the dentist move.”
>
> **Bot:** *(runs `undo op-01J9Z4K8XR --json`)* “Done — the dentist event is back at 14:00. I can also undo the plan with `op-01J9Z4K8WQ` if you want.”

## 6. Future MCP Server integration

The integration is designed so a thin MCP server can replace the CLI transport without changing agent behavior:

- Map each `MarginAgentService` method to one MCP tool: `system.status`, `schema.get`, `lists.list/get/create/update/delete`, `tasks.list/get/create/update/setCompleted/delete`, `events.list/get/create/update/delete`, `blocks.list/get/create/move/setCompleted/delete`, `captures.list/add/update/archive/restore/convert/delete`, `analytics.summary/report`, `plan.preview`, `plan.apply`, `history.list`, `undo.apply`.
- `marginctl schema` calls `schema.get`, which already provides the machine-readable tool/type catalog for MCP discovery; tool input schemas mirror the CLI flags and the `plan.apply` payload.
- Tool results keep the same JSON envelope (`ok`, `apiVersion`, `method`, `operationId`, `data`, `warnings`) and `error.code` vocabulary, so guardrails (preview, `ifMatch`, permissions, `operationId` surfacing) remain valid.
- The MCP server should run only on the user's Mac, reuse the same loopback service and bearer token, and never open a cloud tunnel to the local database.
