# Margin Changelog

All notable changes to **Margin** are documented in this file.

Margin follows [Semantic Versioning 2.0.0](https://semver.org/) and derives changelog entries from [Conventional Commits 1.0.0](https://www.conventionalcommits.org/en/v1.0.0/).

## Versioning & Tagging Policy

Margin uses independent `margin-vX.Y.Z` tags. The original Calendr snapshot was 1.26.4.
See [the release guide](CONTRIBUTING.md#release) for version selection and signing.

## [Unreleased]

### Added

- Add built-in `/summary` slash command in Margin AI (`qa` / `note` / `memo` / `save-qa` aliases): selectable as a removable composer chip or typed directly with optional target/scope instructions (e.g. `/summary <task or event>`), distills the prior conversation into concise Q&A notes (never copying long replies verbatim), always previews the Q&A and matched task/event before saving, and appends to existing notes via `marginctl` only after confirmation.
- Add **CodeBuddy CLI** (`codebuddy` / `cbc`) as a first-class local AI provider in the built-in AI Assistant alongside Claude Code, Codex, and Antigravity: automatic PATH discovery & health/version/auth inspection in Settings -> Agent, ACP live model & per-model reasoning-effort probing with local caching, live `session/set_config_option` model/effort retuning, `session/load` resume, `default`/`bypassPermissions` permission-mode switching, permission & tool-step payload parsing, rate-limit fallback integration, and `~/.codebuddy/skills` discovery.
- Add native SwiftUI GenUI cards and a frameless editorial AI response stream (`AgentGenUIModels`, `AgentGenUICardsView`, `AgentMarginActionCard`, `AgentRichCardsView`): Apple-style Liquid Glass Bento KPI & list-distribution sparkline widgets auto-rendered from real `analytics.summary` / `analytics.report` data (with localized weekday labels, focus/plan legends, empty-period handling, future free-slot probe suppression, and one-click Analytics navigation), interactive mini day-timeline preview cards hydrated with real task/block titles and list colors (merging paired `createTask` + `createTimeBlock` ops, duration-proportional heights, vertical guide rails, multi-day headers, same-turn preview deduplication, and auto-dismissal after `plan.apply`), unified per-turn collapsible thinking/tool trace pills, actionable task triage & ownership cards with live completion toggles and one-click `+ Inbox` task creation, side-by-side responsive A/B plan comparison cards, native `diff` revision-comparison cards, quick-action pills, persisted per-message GenUI interaction state, and streaming shimmer skeletons for declarative ```` ```margin-ui ```` blocks (zero WebView).
- Add a native full-pane AI Assistant workspace (`Calendr/AgentChat`, toggled via the Workspace toolbar button or `⌘⇧A` alongside Calendar and Time Analytics, with a default-collapsed in-pane conversation history sidebar toggled via `⌘⇧L`, responsive starter cards, centered reading column, and spacious composer) powered directly by locally logged-in CLIs (**Claude Code**, **Codex**, and **Antigravity / ACP**) with zero WebView, zero extra sign-in, and zero idle wakeups: Liquid Glass & `MarginTheme`-aligned surfaces, a 3-column Agent / Model / Reasoning popover with live 5h & weekly quota rings, auto-sizing native `NSTextView` composer with permission-mode toggle, message queue, screenshot paste & drag-drop attachments, `/` slash commands, local skill discovery, and `@today`/`@inbox`/`@focus`/`@lists` live Margin context injection, native block Markdown renderer (fenced code blocks, GFM tables, lists, blockquotes), collapsible thinking & expandable tool-step cards with live timer and quick replies, searchable/pinnable conversation list popover & sidebar, TTL quota monitor & persisted rate-limit orchestrator (`wait` / `switch` / `stop`), native Margin schedule preview / one-click apply / one-click undo action cards with Workspace reveal, built-in CLI health & policy management in Settings -> Agent, and one-time non-destructive legacy sandbox data migration (`SandboxDataMigrator`).
- Add a native AppKit **What's New** window (`Calendr/WhatsNew`) that automatically surfaces release highlights once after in-app or manual upgrades (without competing with First-Run Onboarding), supports curated bilingual highlight cards with one-click deep links, switches between recent versions, automatically renders cached GitHub Release Markdown notes for future releases via `UpdateReleaseNotesFormatter`, and remains accessible anytime from Settings -> About, the menu bar right-click menu, or by tapping the post-update notification.
- Add recurring tasks and routine time blocks (`LocalRecurrenceRule` / `RecurrenceEngine`): repeat tasks Daily, Weekdays, Weekly, or Monthly (automatically spawning the next occurrence on completion without duplicates), expand routine time-block series with Only This / This & Future edit and delete scopes, configure recurrence from the sidebar menu or time-block inspector, and display subtle repeat indicators.
- Add native Chinese natural-language parsing (`ChineseEventTitleParser`) for Simplified/Traditional dates, weekdays, time ranges, durations, and all-day phrases, and connect `QuickCaptureParser` to Quick Capture (with live schedule and `/list` preview chips) and Workspace rapid entry so captured tasks automatically match lists and schedule time blocks.
- Add opt-in bidirectional Apple Calendar / iCloud sync (`CalendarMirrorService` + Settings -> Calendars controls): import events from selected Apple Calendars (iCloud, subscribed, CalDAV) directly into Margin with live `EKEventStoreChanged` refresh, and optionally mirror Margin time blocks and native events back to a dedicated `Margin` Apple Calendar with strict loop prevention.
- Add long-term product roadmap and TODO tracker in `docs/roadmap-todo.md`.
- Upgrade Pomodoro into a Flow Focus Engine (`PomodoroTimer`, `FocusAutomationBridge`, `FocusStatusItemController`, `RetroactiveFocusSheetController`): short/long breaks strictly isolated from `FocusStore`, Overflow mode (counts up past `00:00` while preserving real pause-split segments), retroactive manual focus logging sheet, menu bar live countdown capsule, and optional Apple Shortcuts focus triggers.
- Add a native AppKit Desktop Sticky card (`Calendr/DesktopSticky`) with both Clear Liquid Glass (`NSGlassEffectView` on macOS 26+ with macOS 15 clear-vibrancy fallback) and Classic Frosted styles, plus Horizontal 4-Ring Strip, Compact, and Medium layouts pinned to the desktop wallpaper layer or floating above windows.
- Roll out native macOS 26 Liquid Glass (`NSGlassEffectView`) across the main Workspace window (`WorkspaceAppearance.liquidGlass`), Edge Dock Floating Island (capsule Rail + tail-free rounded Liquid Glass Bubbles), and Quick Capture (`EdgeDockStyle.liquidGlass` / `.frosted`), with adaptive opacity glaze and one-click switching in Settings -> Appearance and Settings -> Edge Dock.
- Add a native Margin-styled update download animation and live progress experience: stream real byte progress from `URLSession` through `AutoUpdater`, disclose an animated status banner in Settings -> About with a circular orbital/progress ring emblem, live byte and smooth percentage readouts, and a shimmering pill progress bar across checking, downloading, verifying, and installing phases, plus a compact status/progress indicator on the Settings About tab. Honors Reduce Motion and idles at zero CPU when inactive or hidden.
- Upgrade the in-app updater with two-stage download-then-restart updates (preserving active focus sessions), cancellable and resumable downloads with smoothed speed/ETA, inline retry and browser download fallback, collapsible native Markdown release notes (zero WebView), Skip This Version, GitHub ETag (`304 Not Modified`) caching with 12h background cadence, pre-install disk space checks, optional CryptoKit Ed25519 release metadata signature verification, and non-intrusive update badges on the Workspace settings toolbar button and status bar menu.
- Add a short first-run guide inside the actual Workspace: capture your own task, then schedule it on the timeline. The guide responds to scheduling the saved task, resizing its own block, starting a focus session with Pomodoro, and opening analytics. Revisit steps without repeating the work, or exit any time. It never starts a timer on its own. **Guide** in Settings always shows the full steps and capture entry points. No sample tasks or practice window are needed.
- Add Phase 1–3 Agent Integration: a unified local agent service with a SQLite `user_version = 5` undo journal and a loopback HTTP/JSON-RPC endpoint with bearer authentication, Settings controls, read-only/read-write permissions, and independent delete protection.
- Bundle the `marginctl` CLI inside `Margin.app/Contents/MacOS` for lists, tasks, events, time blocks, captures, plans, analytics, history, and undo operations.
- Add the universal `skills/margin` skill so agent-agnostic clients including Claude Code, Codex, and Nuphos can discover and drive the local CLI.
- Separate Debug and Release environments: `Margin Dev` uses its own identity, launcher agent, `margin-dev` URL scheme, DEV icon and `MarginDev` data root, and never checks the official update channel. Both builds can run side by side without sharing data or preferences.
- Add a native Time Analytics workspace with real focus-session recording: core totals, an interactive trend/distribution layer, a 7-day heatmap with a daily-line switch, and live Edge Dock focus stats that open the matching period.
- Replace the Edge Dock Pomodoro mock with a real timer that writes contiguous focus segments; pause/resume split segments so breaks never enter analytics. Upgrade the local SQLite store to `user_version = 2` with an incremental `focus_sessions` migration that preserves existing data.
- Show event and task notes inside Workspace timeline cards; overflow is clipped automatically when a card is short.
- Add Margin branding (`CFBundleDisplayName = Margin`), native `AppIcon.appiconset` / `AppIcon.icns`, Calendr & Token Monitor MIT credits in `AboutViewController` and `THIRD_PARTY_NOTICES.md`, and VoiceOver accessibility + `nextKeyView` keyboard order across Edge Dock and Quick Capture.
- Add Quick Capture (`CapturePanel` / `CaptureView` / `CaptureStore` / `CaptureConverter`) from the Edge Dock or a configurable global shortcut (`.quickCapture`), with a searchable local Inbox that can convert captures into reminders or events.
- Connect the Edge Dock's Date, Tasks, Events, and Quick Add views to live EventKit data, with an Edge Dock settings tab and global shortcuts.
- Add public EventKit `updateEvent` / `updateReminder` / undated reminder APIs and edit mode for existing events and reminders.
- Add the Phase 3 Edge Dock dashboard ViewModel, task grouping, countdowns, preferences, and shortcut names.
- Add Phase 2 Edge Dock spring motion (`EdgeDockSpring`), Reduce Motion support, drag placement per display, and Always and Always Except Full-Screen modes.
- Wire the Phase 1 Edge Dock prototype into Calendr with mock modules, edge wake, click-through hit testing, panel fades, and non-activating text input.
- Align hover, selection and reversal timing across the workspace and Edge Dock. Finish repeated dock dismissals reliably and respect Reduce Motion when scrolling the menu bar agenda or revealing a map.
- Keep the analytics switch, chart and title in sync during rapid switches between the heatmap and daily line.
- Switch between Plan and Focus for totals, list breakdowns, the seven-day heatmap and daily line. Inspect scheduled tasks even before they start.
- Compare scheduled time and focus side by side, see planned shares when focus is empty, and select an hour to inspect its daily detail. Keep list totals consistent across periods and include uncategorized sessions in filters.
- Page through five consecutive days in the workspace calendar without skipping weekends.
- Use icon buttons to start, pause, resume or end focus early, reset a paused timer, or restore the default duration before starting.
- Remove the center seam on the Edge Dock Pomodoro flip clock, switch its flip and progress animations to hardware-composited Core Animation, and balance the duration step buttons.
- Soften hourly grid lines and use lighter day dividers in the timeline.
- Choose from 12 list colors, pin lists and drag to reorder them. The sidebar shows up to four lists at a time. Additional lists scroll independently below the fixed header.
- Show pasted images inline in notes and preview them on day and week calendar cards.
- Replace the workspace sidebar mini calendar with more task space and a Completed section for reviewing and reopening tasks.
- Show overlapping live Pomodoro sessions as a green rail beside their scheduled task and repaint the full selection glow during calendar reflow.
- Paste screenshots, files and clickable web links into calendar notes. Scheduled blocks share attachments with their linked task.
- Color Time Analytics trend plan bars with each list's own color and render actual focus as one green bar, so scheduled work and real focus are visually distinct.
- Crossfade between Calendar and Time Analytics and reverse smoothly on rapid clicks.
- Count completed scheduled tasks as effective time in Time Analytics, not only Pomodoro sessions.
- Prevent the sidebar list scrollbar from flashing during Quick Capture transitions.
- Expand lists downward during Quick Capture, sliding the full-size month below the divider and scrolling once the list reaches the bottom.
- Keep date flips, calendar columns and task disclosures continuous when navigation reverses. Preserve search focus, align overnight blocks with their hit areas, and show live timing during scheduling.
- Add native Workspace motion: 3D digit flip on the date heading, animated day/week and 7D/5D column reflow, overlapping time-block reflow, sliding selections, task disclosure, an expanding search capsule, and a one-shot current-time highlight after Today. All animations are interruptible and honor Reduce Motion.
- Expand a task directly in Scheduled to see all its sessions and jump to a time on the calendar. Remove the separate task panel.
- Plan one task across multiple dates with individual durations or Option-drag its calendar block to add another session.
- Schedule multiple tasks together or back to back, customize their duration, preview overlaps and undo a drop in one step.
- Ship Margin.app with its own sandbox, launcher, version and GitHub update channel.
- Check incoming signatures and versions in a staging directory before installation.
- Remove Docker development sandboxes and duplicate build and release tooling.
- Build, test and archive exclusively through Calendr.xcodeproj. Package the signed Xcode product and regenerate the distribution ZIP after stapling.
- Localize the remaining Workspace, Edge Dock, color palette and menu text through `Strings.*`, with English, Simplified Chinese and Traditional Chinese translations and synchronized locale catalogs.
- Add an opt-in fixed self-signed `Margin Code Signing` release mode using GitHub Actions Secrets, a temporary Keychain, nested-launcher-first signing order and fail-closed identity checks. Ad-hoc stays the default and Developer ID notarization remains available.

### Changed

- Reduce idle memory footprint and background CPU wakeups: automatically reap idle built-in AI assistant CLI subprocesses and their ephemeral loopback bridge after inactivity (10m open / 3m collapsed, resuming transparently via saved session IDs), lazily mount and unmount the AI Assistant SwiftUI sidebar when collapsed or closed, release closed Settings / What's New windows and inactive Settings tabs, eliminate per-control RxSwift `BehaviorSubject` + `combineLatest` font-scaling chains across `Label`/`Checkbox`/`Radio`/`Dropdown`/`TitleButton`, and gate Workspace timeline and analytics timers on window visibility/occlusion while narrowing intermediate-second timeline redraws to the ruler timestamp.
- Upgrade Workspace and Edge Dock motion drivers to a shared VSync-aligned `CADisplayLink` clock (up to 120Hz on ProMotion displays, zero idle wakeups), fix `softSpring` start continuity, circular reveal mask path topology, and per-pixel hover tilt animation spam.
- Reduce Edge Dock interaction and rendering latency: cache `NSVisualEffectView` masks and gradients, lower transient drag/spring mask rasterization to 1× with full Retina settle, move full-screen WindowServer probing off the main thread, coalesce pointer move events, reuse the 42-slot calendar grid, and gate hidden rail/progress animations.
- Accelerate Workspace timeline, month grid, and Time Analytics rendering: batch grid strokes with `dirtyRect` culling, target hover/selection/current-time invalidations, decode card note thumbnails asynchronously, move month slide and selector pills to GPU `CALayer` transforms, precompute planned distributions, and gate hidden analytics aggregation.
- Optimize local SQLite WAL throughput, RxSwift streams, sidebar, and Quick Capture: add a dedicated file-backed WAL read connection, `synchronous = NORMAL`, and additive `v5`-compatible indexes; eliminate redundant collection/task scans and N+1 reorders; pool sidebar session controls; and debounce single-pass Quick Capture link/tag parsing while keeping IME composition smooth.
- Trim launch and idle overhead across the Menu Bar, Calendar, Popover, Event Details, and Settings: keep the Workspace window lazy at launch, cache `LocalCalendarServiceProvider` collections and `DateFormatRenderer` / browser discovery results, switch status item and agenda interval tickers to adaptive minute/event cadences, cache popover masks and avoid hover-triggered month outline recalculation, and lazily instantiate Settings tabs.
- Add native circular-reveal transitions when switching Appearance mode or Workspace background style (Glass / Solid), expanding from the clicked control in Settings and from center in the visible Workspace window while honoring Reduce Motion.
- Add a restrained hover spotlight and subtle 3D tilt to Workspace timeline cards (up to 3.2°) and the Edge Dock's featured Up Next event card (up to 2.8°), disabled under Reduce Motion.
- Enhance dark glass Edge Dock panel silhouettes and Settings cards with a delicate 1px top-edge specular rim highlight while keeping light mode clean and adding no extra blur layers.
- Stagger task session rows with a bounded delay (30ms step, 120ms max) and subtle 4pt vertical settle during sidebar disclosure, preserving interruptible reversals and Reduce Motion.
- Unify onboarding onto the single 5-step real-action Workspace guide (removing the unused legacy 9-step overlay tour and timers), refresh the Settings Guide page with numbered step badges, hairline dividers, a 2×2 recording-entry grid and system accent styling, and align the inline Workspace cue card with 5-dot progress and top-edge rim highlights.
- Package DMGs with a standard drag-to-install layout (Margin.app beside an Applications shortcut) and document that every public build is not notarized, with explicit System Settings first-launch instructions.
- Replace the Margin app icon (`AppIcon.appiconset`, `AppIcon.icns`, and `resources/app-icon.png`) with the translucent folded-ribbon M icon.
- Split Workspace and Edge Dock translucency into independent frosted glass blur (`workspace_glass_blur`, `edge_dock_glass_blur`) and tint opacity (`workspace_glass_opacity`, `edge_dock_glass_opacity`) sliders in Appearance and Edge Dock preferences.
- Unify the Workspace window surface so the sidebar and calendar share one continuous translucent or solid background instead of appearing as separate panels.
- Show up to three list-color dots under Edge Dock date-bubble days, mirroring the Workspace sidebar mini calendar.
- Animate Edge Dock task and event progress lines with the shared rail-ring stroke motion, reveal events from a unified hoverable row in the Workspace week view, and use a text toggle for the Workspace weekend control.
- Reveal Edge Dock events in Workspace with a highlighted timeline card and smooth scroll, and refresh the date bubble's sliding calendar selection.
- Remove the Edge Dock task row's reschedule and delete icons and retire the Workspace toolbar's scheduling menu; the toolbar now shows a chart icon and uses a calendar icon in place of the 7D/5D label.
- Show three lists in the Workspace sidebar by default; additional lists scroll vertically with the shared reveal timing.
- Make the Workspace window translucent: both columns now use a frosted `NSVisualEffectView` with a thin color cast so the desktop wallpaper shows through, in light and dark appearances. Add a Window Background setting (Translucent / Solid) to switch back to the previous opaque colors.
- Gate disabled Edge Dock queries, coalesce EventKit change bursts (`150ms`), eliminate idle/hidden timers, cache shape masks, and check authorization before querying.
- Remove the dead hand-pasted `Strings.Formatter.EdgeDock` block and render Simplified/Traditional locale names distinctly in `MISSING_TRANSLATIONS.md`.
- Prune 5 unused SwiftPM dependencies (`sentry-cocoa`, `swift-collections`, `swift-clocks`, `swift-concurrency-extras`, `swift-issue-reporting`), 12 dead source files, unused `resources/` assets, and 113 unused localization keys; complete all missing Simplified Chinese translations (`zh-Hans` 0 missing) and sync all 21 localization catalogs.
- Organize release-note groups deterministically, clean repository ignore/editor settings (consolidating promotional projects under gitignored `promos/`), remove notarization submission artifacts, and refresh the private API audit and phase documentation.

### Fixed

- Fix a 100% CPU main-thread UI freeze in the built-in AI Assistant caused by a SwiftUI `LazyVStack` / `SelectionOverlay` layout feedback loop on macOS: disable redundant intrinsic/min/max `sizingOptions` on the full-pane `NSHostingView`, replace `LazyVStack` with `VStack` in the paginated message stream and conversation history list, scope `.textSelection(.enabled)` to readable Markdown blocks instead of wrapping embedded GenUI cards and list markers, replace `.firstTextBaseline` stacks with top-aligned rows, and make message/markdown/trace rows `Equatable` to skip redundant re-renders.
- Harden built-in AI Assistant and local CLI subprocess reliability and security: ignore `SIGPIPE` (`F_SETNOSIGPIPE` + process-wide `SIG_IGN`) so writes to exited child CLIs never terminate the app, eliminate Swift `TaskGroup` timeout deadlocks and leaked continuations in `JsonRpcClient` / `ClaudeDriver` / `CodexDriver` / `AcpDriver`, switch Claude CLI permission mode to `default` and Codex ask-before-act approval policy to `untrusted`, enforce `http`/`https`/`mailto` URL allowlisting in Markdown links and reveal attachments safely inside the conversation sandbox, sanitize conversation IDs and clean up orphan attachment/handoff files, fix rate-limit exponential backoff and fallback ping-pong loops, and flush streamed deltas before tool/card insertions.
- Fix bidirectional Apple Calendar sync (`CalendarMirrorService`): convert all-day exclusive/inclusive end dates properly to eliminate perpetual mirror edit loops, preserve >7-day historical mirrored events in Apple Calendar instead of deleting them on rollover, serialize `EKEventStore` mutations, coalesce concurrent sync bursts, and suppress self-write notification echoes.
- Harden local storage, sandbox migration, IPC, and CLI: eliminate AB-BA lock-order inversions and empty-BLOB binding bugs in `LocalDatabase`, add atomic WAL-aware recovery and rollback in `SandboxDataMigrator`, enforce strict HTTP header parsing and connection limits in `AgentIPCServer`, allow UI one-click undo via the internal `system` actor even in read-only mode, normalize `marginctl --alert` lead-time signs and negative numeric arguments, and make `MarginCLI` compile cleanly under Swift 6 strict concurrency.
- Fix in-app `AutoUpdater` HTTP `206 Partial Content` resume handling, `429 Retry-After` reporting, staged-archive preservation across background checks, and pre-install SHA-256 re-verification; wire `MARGIN_ED25519_PRIVATE_KEY_BASE64` and `MARGINUpdateEd25519PublicKey` for release metadata signing, fix inside-out code signing in `utils/package-release.sh`, and fix mid-file block-comment parsing in `Calendr/Tools/SyncLocalizations.swift`.
- Fix recurring series date-drift and DST boundary anchoring in `RecurrenceEngine`, cross-midnight live focus clamping in `DesktopStickyViewModel`, Overflow-mode live focus card visibility in `WorkspaceViewModel`, Inspector list reassignment for time blocks, `AgentChat` card reveal in `WorkspaceSplitViewController`, and idle polling during screen sleep in `FullScreenMonitor`.
- Fix AI Assistant composer keyboard input failing inside WorkspaceWindow by isolating `AutoSizingComposerNSTextView` (and `WorkspaceNotesTextView`) onto a dedicated event-grouped `UndoManager` instead of inheriting `WorkspaceViewModel.undoManager` (`groupsByEvent = false`), and prevent stale SwiftUI animation frames from overwriting active typing or clearing composer undo history.
- Fix Antigravity default-model sessions failing with `plan model not specified` by resolving a concrete fallback model/effort before prompting, strip raw Markdown syntax from chat history previews, support escaped pipes (`\|`) in Markdown tables and GFM task checkboxes (`- [x]` / `- [ ]`), and add curated bilingual `0.7.1` What's New highlights with a direct Settings -> Agent deep link.
- Fix AI Assistant Markdown formatting and narrow-sidebar layout: render inline formatting inside GFM table cells and blockquotes without ellipsis clipping, replace `AttributedString(markdown:)` with a CJK-safe native inline Markdown renderer (fixing bold text adjacent to Chinese punctuation like `**「…」**`), and compact the composer permission toggle so the model pill and send button never clip at 340pt width.
- Fix `SandboxDataMigrator` skipping legacy sandbox database and preference migration when a stale empty `margin.sqlite` seed file already existed in `~/Library/Application Support/Margin`, and automatically recover affected `0.7.0` installations after backing up the empty file.
- Fix a delayed-presentation ARC deallocation regression in `Popover` (`schedulePresent`) that prevented clicking the menu bar calendar icon from expanding its popover.
- Anchor the menu bar focus countdown capsule adjacent to the main Margin menu bar item so it never hides off to the edge or behind the notch.
- Require matching release metadata and a valid archive checksum before installation. Clean up only the downloaded archive.
- Embed the matching launch agent for each build and coordinate clean exits with update relaunches.
- Save the active focus segment and stop the local Agent listener before relaunching. Resume them if the replacement cannot open.
- Keep Agent credentials in the selected workspace directory, close incomplete local requests and repair broken `marginctl` links.
- Validate CLI write receipts, prevent redirects and reject unsupported dry runs before sending changes.
- Preserve attachments on Agent undo and check plan conflicts against the resulting schedule.
- Check that Settings still shows the latest operation before undoing it. Keep undo and credential controls in sync with Agent access.
- Include due-only tasks in the Agent scheduled bucket and use local day boundaries across Workspace, Edge Dock and Agent queries.
- Keep large schedules readable without exceeding SQLite parameter limits. Roll back the entire edit if a nested write fails.
- Save a new task and its scheduled block together. Preserve newer edits in the inspector and restore the latest block state on undo.
- Ignore hidden calendar selections when pressing Delete. Keep columns, note thumbnails and today's highlight in sync when changing views.
- Stop searching once the command palette has 30 results and skip unchanged inspector writes.
- Recover only interrupted Pomodoro segments at launch. Keep focus and planned totals aligned across partial-hour and midnight clock changes.
- Preserve document order in notes, place inline images on character boundaries and keep opened previews available until Margin quits.
- Show event calendar colors on the Edge Dock date grid and avoid recalculating markers when only notes or titles change.
- Check Agent revisions and schedule conflicts in the same transaction as the write, and publish history and Inbox changes only after commit.
- Keep rescheduled tasks and their blocks in sync, refresh observers after cascading deletes and keep scheduling later alerts if one request fails.
- Keep saved captures visible if a legacy Inbox import fails, surface startup errors and serialize overlapping Inbox refreshes.
- Protect the previous backup during replacement and validate migrated snapshots before restoring workspace data.
- Publish compound workspace edits once after SQLite commits, so a failed save cannot leave temporary tasks, blocks or focus sessions on screen.
- Keep nonstandard reminder times when saving card details and show calendar destinations for events and task lists for tasks.
- Restore the latest title, notes, attachments, timezone and reminder when undoing or redoing a calendar event deletion.
- Include the last selected day in multi-day events and keep timeline drops, resizing and selection aligned with local clocks across daylight-saving changes.
- Let the Workspace sidebar, calendar and analytics fill a resized or full-screen window and return to the saved window size.
- Convert imported inbox items into reminders without duplicating the linked task or losing its edits.
- Require an explicit completion state for agent task and block updates, including task completion in a plan.
- Reuse sidebar session controls and update only the affected task and time blocks when checking off a task in Workspace or Edge Dock.
- Update the timeline completion circle and title immediately after a successful save, including rapid clicks and overnight blocks.
- Show a right-aligned note thumbnail on short calendar cards while keeping larger previews below the time on tall cards.

- Open calendar card details in a native child panel so keyboard input and paste stay in the notes editor.
- Let Return confirm input method composition or insert a new line in calendar notes. Use Command-Return to save.
- Restore keyboard focus when clicking calendar card notes and keep the selected reminder when saving edits.
- Return a non-retryable `NOT_FOUND` for deleted or unknown workspace records, and stop undo when it would remove data added after the original operation.
- Make Margin's agent planning safe to retry with an explicit request UUID, return the saved time-block state after task completion, and require a specific receipt for CLI undo.
- Fix piped plan input and separate the agent endpoint from event links. Keep existing Skill installs intact by default and preserve replacements as backups.
- Track calendar cards through mouse release over the visible sidebar so returning a task to the inbox no longer depends on a second drag session.
- Keep overnight calendar drags anchored to the grabbed segment, allow resizing to midnight, and cancel out-of-column drops. Reuse time formatters during redraws and keep Option copies separate from their source.
- Preserve the insertion position when dragging sidebar tasks onto their own selection.
- Keep completion circles clear of narrow timeline labels and align the list and reminder pickers in the quick-create popover.
- Keep a titled drag preview under the pointer when returning a scheduled task to the sidebar and prevent the card from animating back across the calendar.
- Keep unsaved focus time retryable after a write failure, protect active and paused timer records from changes, and preserve a recording's group when undoing a deletion.
- Count only recorded focus in Workspace and the Edge Dock, count overlapping minutes once, and show completed planned time separately.
- Record new Pomodoro focus segments only if they last at least three continuous minutes. Pausing starts a new segment upon resuming; existing history is unchanged.
- Keep all focus cards in one time-ordered green column, without shrinking saved labels when a timer starts. Extra cards scroll below the last time tick without changing their timestamps.
- Show only elapsed duration on saved focus cards and leave visible space between neighboring cards.
- Open today's unfiltered focus from the Edge Dock's day, week, and month statistics. Immediately redraw the latest data when switching back to Time Analytics.
- Keep the calendar popover transient when Settings is opened: opening the Settings window no longer pins the calendar popover, and a transient calendar popover is closed first. Clicking outside or pressing Escape closes it normally, while the explicit pin button and Cmd+P still keep it open.
- Support credential-free ad-hoc GitHub Releases and in-app auto-updates: preserve App Sandbox security-scoped bookmark entitlements in `AdHoc.xcconfig`, embed `ARCHIVE_SHA256` in `update.txt` for pre-install download verification, validate ad-hoc update bundles without `cdhash` lock-in, and stabilize `WorkspaceMotionTests` when host Reduce Motion is enabled.
- Harden the local SQLite store with transactional writes, narrow change notifications and last-known-good read fallbacks, so a transient read failure never blanks the Workspace timeline or its alerts.
- Surface workspace, focus-recording, Pomodoro and Quick Capture persistence failures as non-blocking alerts instead of silently dropping them; failed writes no longer register Undo steps or select fabricated items.
- Commit multi-block scheduling and capture conversions as single atomic transactions, so a failed slot rolls back the whole batch and a capture is never marked converted without its task or event.
- Unify Quick Capture on the shared SQLite workspace database with one-time legacy inbox migration, keeping captures, conversions and their target records consistent across relaunches.
- Recover interrupted Pomodoro sessions after sleep, wake or a force quit by discarding unclosed zero-duration segments and reconciling focus state on launch.
- Keep upcoming alerts accurate by filtering completed tasks and blocks in SQL before the limit and rounding sub-second triggers up to the next whole second, so active alerts are never crowded out or scheduled in the past.
- Open Edge Dock events in the Workspace timeline through a single reveal path, showing a highlighted card with a smooth scroll.
- Label untitled focus sessions on the timeline with their chronological Pomodoro order instead of a generic focus title, while keeping task-linked sessions named after their task.
- Show a running Pomodoro as one live timeline card instead of duplicating its already-persisted focus segment beside the planned task.
- Resolve Time Analytics distribution bar hover and click by category id, so transitions between data sets never select the wrong category.
- Count Calendar Occupied Time as the union of overlapping scheduled blocks, so overlapping time blocks are no longer double counted in planned totals or trend buckets.
- Clip Time Analytics period totals and distribution to the selected range, so the headline number equals the sum of trend buckets even when a focus segment crosses a period boundary.
- Fix Time Analytics heatmap hit testing and scope its 7-day cells to the selected week window, so focus records outside the trend period still render.
- Restore the Calendar pane on Edge Dock, toolbar, session-reveal and event-reveal navigation, so opening a date never leaves the Analytics pane in front.
- Select sidebar mini-calendar days with a single click while keeping drag-to-change-month.
- Keep Edge Dock month formatting available in Release builds without Debug-only calendar helpers.
- `test(settings): pin en_US locale in SettingsViewModelTests` — Inject explicit `en_US` locale into `MockDateProvider` so `DateComponentsFormatter` tests pass deterministically regardless of host system locale.
- Make focus sessions a single shared observable stream so Edge Dock stats and Pomodoro store subscribers see current sessions without a stale initial value.
- Restore the 500 ms reminder-completion debounce and align event-list, context-menu and updater test expectations with actual production behavior.
- Keep sequential Pomodoro focus sessions in a single timeline column without splitting unrelated events, display adaptive time/duration labels on 20m and 30m cards, hide sub-minute mis-taps from the timeline, and support undo when deleting saved focus sessions.
- Preview the active focus target in the Edge Dock Pomodoro bubble before starting, prioritize uncompleted/shorter overlapping plans, and show a compact target picker (including Free focus) when multiple plans run concurrently.

### Engineering

- Verify the archive build number in Margin Release and check during dry runs that public packaging rejects an ad-hoc signature.
- `ci(release): add Margin CI lint, SemVer calculator, and release packaging` — Add `.github/workflows/margin-ci.yml`, `.github/workflows/margin-release.yml`, `utils/ci-lint.sh`, `utils/semver-next.sh`, `utils/generate-changelog.sh`, `utils/package-release.sh`, and `utils/test-release-automation.sh`.
- `test(repo): pin Xcode Test Plan to en_US locale` — Configure deterministic `en_US` language/region in `CalendrTests/UnitTests.xctestplan`.
- `docs(repo): define Margin engineering rules and workflow in AGENTS.md` — Establish Margin architecture constraints, AppKit/RxSwift/EventKit boundaries, phase gates, Conventional Commits, Atomic Commits, and SemVer rules.
- `chore(repo): add git hooks for conventional commits and pre-commit checks` — Add `.githooks/commit-msg`, `.githooks/pre-commit`, and `utils/install-git-hooks.sh` using native Git hooks and shell scripts.
- `chore(repo): initialize Margin from Calendr 1.26.4 baseline` — Establish clean Margin repository root from Calendr 1.26.4 source snapshot without upstream commit history.
- Verify the full Debug `UnitTests` plan (1,055 tests / 69 suites), `utils/ci-lint.sh` and `utils/test-release-automation.sh` with zero project compiler warnings.
- Fail `SyncLocalizations.swift` on errors, guard missing translation cleanup, and expand `ci-lint.sh` private-API scanning across `Calendr/` with a Debug-only `Inspect.swift` exception.
