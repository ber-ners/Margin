# Agent instructions

This repo splits agent guidance by concern:

- For Margin project-wide architecture, phase boundaries, Git workflow, and engineering constraints, follow this root `AGENTS.md`.
- For regular app development (architecture, coding conventions, file organisation), see [`Calendr/AGENTS.md`](Calendr/AGENTS.md).
- For writing or reviewing unit tests, see [`CalendrTests/AGENTS.md`](CalendrTests/AGENTS.md).
- Note on tool discovery: `CLAUDE.md` loads this file via `@AGENTS.md`, and Antigravity discovers `AGENTS.md` natively. Do not maintain duplicate or conflicting rule files.

## Product positioning & repository boundaries

- **Margin** is a native macOS screen-edge calendar, reminders, and quick-capture workbench (Edge Dock with `Peek`, `Rail`, and `Bubble` panels).
- **Base project**: [`Calendr`](.) is the primary Margin codebase. Preserve upstream Calendr licensing, copyright notices, and existing menu bar workflows.
- **Read-only reference**: `../references/token-monitor` is a **strictly read-only** UI and interaction reference. **Never modify** any file inside `../references/token-monitor`.
- **Planning & audit docs**: See `../docs/feasibility-report.md`, `../docs/implementation-phases.md`, and `../docs/private-api-audit.md`.

## Technology stack & architecture constraints

- **AppKit core**: AppKit owns windows, panels (`NSPanel`), multi-display coordinate placement (`NSScreen`), pointer tracking (`NSEvent`, `NSTrackingArea`, `ignoresMouseEvents`), and non-activating panel focus control.
- **SwiftUI on demand**: Use SwiftUI via `NSHostingView` only where declarative leaf views make sense. Do **not** rewrite existing Calendr AppKit components into SwiftUI.
- **MVVM + RxSwift single source of truth**: Preserve Calendr's existing **MVVM + RxSwift** architecture. Business state stays in RxSwift ViewModels/Providers; any SwiftUI view must consume read-only projected state from RxSwift and forward user intents back without maintaining duplicate caches or state stores.
- **EventKit**: System calendar events and reminders are managed via EventKit (`CalendarServiceProvider`). Keep Quick Capture / local Inbox completely separate from EventKit and Apple Notes.
- **Core Graphics & Core Animation on demand**: Use `CGPath` / `NSBezierPath`, `NSVisualEffectView.maskImage`, `CAShapeLayer`, and Core Animation / AppKit animation for custom concave-shoulder shapes, wide-neck bubbles, and damped spring transitions.
- **Strictly prohibited stack**: **Never** introduce Electron, `WKWebView` / WebView UI, or external backend services.
- **Public API boundary**: New Margin modules (`Calendr/EdgeDock/`, `Calendr/QuickCapture/`) must use **public macOS APIs only**. Do not introduce `SkyLight`, `ReminderKit` KVC, `_setPreventsActivation:`, `safeValue(forKey:)`, `dlopen`, `dlsym`, or private selectors. Existing Calendr private mechanisms are isolated per `../docs/private-api-audit.md` and must not spread.
- **Measured performance only**: Never fabricate or extrapolate CPU, memory, energy, or frame-rate metrics; record actual measurements via Instruments / Activity Monitor when evaluating performance.

## Development phases & scope boundaries

Do **not** implement business features ahead of their phase gate:

- **Phase 0.5 — Engineering Foundation**: Git workflow, Conventional Commits, lightweight Git hooks, `AGENTS.md`, SemVer policy, `CHANGELOG.md`, and deterministic baseline tests. No new business features.
- **Phase 1 — Native Edge Dock Prototype (Mock Data)**: Three-layer `NSPanel` (`Peek`, `Rail`, `Bubble`), `CGPath` concave-shoulder/bubble shapes, and early real-device verification of transparent mouse passthrough, edge wake, global pointer tracking, and non-activating keyboard focus.
- **Phase 2 — Interaction & Visual Polish**: Damped spring transitions, Reduce Motion support, left/right edge drag docking, vertical offset adjustment, multi-display hot-plug adaptation, and `Auto-Hide` / `Always` modes.
- **Phase 3 — Calendr RxSwift & EventKit Integration (MVP)**: Wire shared `CalendarServiceProvider`, `DateProvider`, `SettingsViewModel` into Date, Tasks, Events, Quick Add, and Settings; add public-API `updateEvent` / `updateReminder`.
- **Phase 4 — Quick Capture & Local Inbox**: Local sandboxed persistence (`Application Support/Margin/`), capture panel, inbox search/editing, and one-click conversion to reminders/events. Only start after core Edge Dock stabilizes.
- **Phase 5 — Branding, Accessibility, Instruments & Release**: Margin app identity/icon, localization (`Localizable.strings` + `swiftgen`), MIT license attribution for Calendr & Token Monitor, VoiceOver/Accessibility, real Instruments profiling, signing & notarization.

## Build and test requirements

- **Unit tests (SPM)**: `swift test --disable-xctest` (all suites must pass).
- **Xcode Test Plan**: `CalendrTests/UnitTests.xctestplan` when validating Xcode target integration.
- **App bundle build**: `./assemble.sh debug` or `./assemble.sh release` (keep `assemble.env` in sync via `./assemble.sh env` when Xcode build settings change).
- **Test integrity**: Never fix failing tests by deleting assertions, skipping tests, or hardcoding expected outputs. Always inject deterministic `Locale`, `TimeZone`, `Date`, and `Scheduler` dependencies in tests.

## Git workflow, Conventional Commits & Atomic Commits

- **Branch-first development**: Do **not** develop or commit new tasks directly on `master`. Create a short-lived topic branch (`feat/<topic>`, `fix/<topic>`, `refactor/<topic>`, `ci/<topic>`, `docs/<topic>`) from `master` before committing.
- **Protect Margin repository history**: Never re-initialize the Git repository, and never amend, squash, rebase, or rewrite established commits on `master` without explicit user authorization.
- **No unauthorized large refactors or destructive Git operations**: Avoid sweeping unrequested rewrites across unrelated Calendr modules. Never run destructive Git commands (`git reset --hard`, `git clean -fdx`, `git push --force`, etc.) without explicit user authorization.
- **Never push directly to `master` or push tags without authorization**: Pushing directly to `master` or pushing release tags (`margin-v*`) requires explicit user confirmation.
- **Git hooks**: Install repository-managed hooks after cloning via:
  ```bash
  ./utils/install-git-hooks.sh
  ```
  (Configures `git config --local core.hooksPath .githooks` with zero external runtime dependencies.)

### Conventional Commits 1.0.0

All new commits must follow [Conventional Commits 1.0.0](https://www.conventionalcommits.org/en/v1.0.0/) in concise, accurate English:

```text
type(scope): description
type(scope)!: description
```

- **Allowed types**: `feat`, `fix`, `refactor`, `perf`, `test`, `docs`, `style`, `build`, `ci`, `chore`, `revert`
- **Recommended scopes**: `edge-dock`, `window`, `geometry`, `animation`, `interaction`, `calendar`, `reminders`, `eventkit`, `inbox`, `settings`, `storage`, `repo`, `release`
- **Breaking changes**: Append `!` before `: ` and/or include a `BREAKING CHANGE: <description>` footer after a blank line.
- **Forbidden vague subjects**: Never use `update`, `fix bug`, `change code`, `optimization`, `wip`, etc.

### Atomic Commits workflow

Each commit must represent one independent, logically complete, verifiable change. Before every commit:

1. Inspect `git diff` and verify the exact change scope.
2. Run relevant builds and tests (`swift test --disable-xctest`) to ensure zero regressions.
3. Never stage secrets, keys, certificates, `.DS_Store`, local overrides (`Config.local.xcconfig`, `sbxenv.local.yaml`), or build artifacts (`.build/`, `xcuserdata/`).
4. Write a concise Conventional Commit message and create an atomic commit.

## Versioning & Changelog

- Margin follows **Semantic Versioning 2.0.0** (`MAJOR.MINOR.PATCH`, optional pre-release suffix).
- The repository was initialized from the Calendr `1.26.4` baseline snapshot (`MARKETING_VERSION=1.26.4` in `Calendr.xcodeproj` and `assemble.env`) without carrying upstream Calendr Git history or tags. Margin starts its own independent `0.x.y` -> `1.0.0` version line using `margin-vX.Y.Z` release tags (do not create release tags prematurely).
- Record Margin changes in [`CHANGELOG.md`](CHANGELOG.md) based on Conventional Commits.

## Git and pull requests

- **Standard PR + CI/CD delivery**: When delivering a change through PR/CI (or when the user asks to submit/PR), follow:
  1. Ensure changes are on a topic branch (not `master`) with atomic Conventional Commits.
  2. Run local verification (`swift test --disable-xctest`, and `./assemble.sh env` if build settings changed).
  3. Push the topic branch (`git push -u origin <branch>`) and open a PR targeting `master` via `gh pr create` (using `.github/pull_request_template.md`).
  4. Wait for / verify `Margin CI` (`lint-and-automation` and `build-and-test`) passes before merging.
- Never push commits directly to `master` or reply to review threads before the user reviews changes.
- Never resolve review threads on pull requests. Reply if asked, but leave threads unresolved.
