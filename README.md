<div align="center">
  <img src="resources/app-icon.png" alt="Margin app icon" width="128" height="128">
  <h1>Margin</h1>
  <p><strong>A macOS planner for tasks, schedules, and focus sessions.</strong></p>
  <p><strong>English</strong> | <a href="README.zh-CN.md">简体中文</a></p>
</div>

<p align="center">
  <a href="https://github.com/ber-ners/Margin/releases/latest"><img src="resources/readme-badges/download-macos-en.svg" alt="Download for macOS" height="36"></a>
</p>

<p align="center">
  <a href="https://github.com/ber-ners/Margin/releases/latest"><img src="https://img.shields.io/github/v/release/ber-ners/Margin?style=flat&amp;label=Release&amp;labelColor=191F2A&amp;color=191F2A&amp;logo=data%3Aimage%2Fsvg%2Bxml%3Bbase64%2CPHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAxNCAxNCI%2BPGcgZmlsbD0ibm9uZSIgc3Ryb2tlPSIjOThCN0YwIiBzdHJva2Utd2lkdGg9IjEuMiIgc3Ryb2tlLWxpbmVjYXA9InJvdW5kIiBzdHJva2UtbGluZWpvaW49InJvdW5kIj48cGF0aCBkPSJNMSAxLjRoNmw2IDUuOC01LjQgNS42TDEgNi45VjEuNHoiLz48Y2lyY2xlIGN4PSI0LjYiIGN5PSI0LjciIHI9Ii42NSIvPjwvZz48L3N2Zz4%3D" alt="Latest release" height="23"></a>
  <a href="#installation"><img src="resources/readme-badges/macos.svg" alt="macOS 15+" height="23"></a>
  <a href="https://github.com/ber-ners/Margin/stargazers"><img src="https://img.shields.io/github/stars/ber-ners/Margin?style=flat&amp;label=Stars&amp;labelColor=191F2A&amp;color=191F2A&amp;logo=data%3Aimage%2Fsvg%2Bxml%3Bbase64%2CPHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAxNCAxNCI%2BPGcgZmlsbD0ibm9uZSIgc3Ryb2tlPSIjRDRBM0JFIiBzdHJva2Utd2lkdGg9IjEuMiIgc3Ryb2tlLWxpbmVjYXA9InJvdW5kIiBzdHJva2UtbGluZWpvaW49InJvdW5kIj48cGF0aCBkPSJtNyAxIDEuOCAzLjkgNC4yLjUtMy4xIDMgMC44IDQuM0w3IDEwLjVsLTMuNyAyLjIuOC00LjMtMy4xLTMgNC4yLS41eiIvPjwvZz48L3N2Zz4%3D" alt="GitHub Stars" height="23"></a><br />
  <a href="docs/agent-integration.md"><img src="resources/readme-badges/agent-cli.svg" alt="Agent CLI" height="23"></a>
  <a href="https://www.swift.org/"><img src="resources/readme-badges/swift.svg" alt="Swift" height="23"></a>
  <a href="https://sqlite.org/"><img src="resources/readme-badges/sqlite.svg" alt="SQLite" height="23"></a>
</p>

<p align="center">
  <a href="#core-features">Features</a> ·
  <a href="#screenshots">Screenshots</a> ·
  <a href="#installation">Installation</a> ·
  <a href="#first-launch">First launch</a> ·
  <a href="#agent-integration--cli">Agent Integration</a> ·
  <a href="docs/agent-integration.md">Docs</a> ·
  <a href="CHANGELOG.md">Changelog</a>
</p>

---

Jot down a task when it comes to mind. Once you know when to do it, drag it from the sidebar onto your calendar. You can schedule the same task across several days. Time Analytics keeps the time you planned separate from the time you actually spent focusing.

Requires **macOS 15 or later**.

## Screenshots

<p align="center">
  <img src="resources/readme-hero.png" alt="Six Margin views: workspace, date panel, menu-bar calendar, tasks, Pomodoro timer, and time analytics" width="880" />
</p>

<p align="center">
  <img src="resources/edge-dock.png" alt="Margin Edge Dock with Pomodoro module and focus stats" height="310" />
  &nbsp;&nbsp;&nbsp;&nbsp;
  <img src="resources/menubar.png" alt="Margin menu bar calendar popover" height="310" />
</p>
<p align="center">
  <sub>Edge Dock with the Pomodoro module (left) · menu bar calendar popover (right)</sub>
</p>

## Core Features

### Workspace

A two-column planner with **Day**, **Week** (5-day or 7-day) and **Month** views.

- Task buckets for **Unscheduled**, **Today**, **Scheduled** and **Completed**, plus **recurring tasks and routine time-block series** (Daily, Weekdays, Weekly, Monthly with *Only This* / *This & Future* edit scopes).
- **12-colour custom lists** — pin and drag to reorder.
- Drag-and-drop **time blocking**; multi-day and batch scheduling with `⌘Z` undo and redo.
- **Bidirectional Apple Calendar / iCloud sync** (opt-in): import events from selected Apple Calendars and optionally mirror Margin time blocks and events back to a dedicated `Margin` calendar.
- **Built-in Local AI Assistant** (`⌘⇧A`): collapsible native sidebar that drives your locally installed **Claude Code**, **Codex**, or **Antigravity** CLI directly — zero WebView, zero cloud proxy, with live `@today`/`@inbox`/`@focus`/`@lists` context injection, quota rings, and one-click apply/undo schedule cards.
- Inline **image, file and link notes** (up to 20 MB each).
- **Quick Command** palette (`⌘K`) with instant search.
- **Time Analytics** — compare planned hours with recorded Pomodoro focus and completed scheduled tasks across Day, Week and Month, break the result down by list, and switch between a 7-day heatmap and a daily trend line.

### Edge Dock

A non-activating panel that sits on the screen edge, with four modules:

| Module | What it does |
|---|---|
| **Date** | Shows the date, with an optional lunar calendar and list-colour dots. |
| **Tasks & Ideas** | Today and Unscheduled sections with inline quick add. |
| **Events** | Live countdowns for upcoming events; click to reveal the card in Workspace. |
| **Pomodoro & Flow Focus** | Flip clock, focus target picker (planned or free focus), short/long breaks, Overflow mode (counts up past `00:00`), retroactive focus logging, and today / week / month stats that open the matching Time Analytics period. |

The dock can auto-hide or stay visible, hide in full screen, and be dragged to either the left or right edge; each display remembers its own position.

### Menu Bar, Desktop Sticky & Quick Capture

- Menu-bar date and agenda popover, plus a live **Focus countdown capsule** while a Pomodoro or break is running.
- Upcoming event and reminder status items, optional full-screen meeting alerts, and multi-timezone status-bar formatting.
- **Desktop Sticky** card pinned to the desktop wallpaper layer or floating above windows, with Horizontal 4-Ring Strip, Compact, and Medium layouts.
- A global **Quick Capture** panel with live natural-language preview chips (Chinese, English, and Czech) that matches `/list` and schedules tasks directly onto your timeline.

### Appearance

Light, Dark and System themes, macOS 26 **Liquid Glass** (`NSGlassEffectView` with macOS 15 frosted fallback) or Solid Workspace backgrounds, Floating Island Edge Dock, and independent blur and tint-opacity sliders for Workspace and Edge Dock.

Everything — modules, appearance sliders, shortcuts and behaviour — is configured in **Preferences** (`⌘,`).

## Installation

1. Open the [latest Release](https://github.com/ber-ners/Margin/releases/latest) and download the **`Margin-x.y.z.dmg`** file.
2. Double-click the DMG to open it.
3. Drag **Margin.app** onto the **Applications** shortcut.
4. Open **Margin** from Applications.

> [!WARNING]
> Only download Margin from this repository's [Releases](https://github.com/ber-ners/Margin/releases). Don't run installers or binaries shared from other sources.

Margin ships as a DMG, with a ZIP and `.sha256` checksums also attached to each release.

## First Launch

> [!IMPORTANT]
> Margin is signed with the project's own fixed `Margin Code Signing` certificate, but it is **not notarized by Apple**. macOS Gatekeeper may therefore show a security warning the first time you open the app. Approval is needed once per installation.

### Option 1: System Settings (no Terminal)

1. Try to open **Margin**. macOS shows a warning that it can't verify the app; click **Done** to close it.
2. Open **System Settings → Privacy & Security** and scroll down to **Security**.
3. Click **Open Anyway** next to "Margin was blocked to protect your Mac", authenticate, then confirm **Open Anyway** in the dialog that appears.
4. Margin opens normally. You won't be asked again.

### Option 2: Terminal

If you prefer, clear the quarantine flag that macOS puts on downloaded apps:

```bash
xattr -dr com.apple.quarantine /Applications/Margin.app
```

Then open Margin normally. The in-app updater never runs this command for you.

> [!CAUTION]
> Only run the `xattr` command for software you downloaded from this official repository and trust. It removes macOS's download quarantine for the whole app bundle.

## Updating

Margin can update itself, so you don't need to download a new DMG every time a release is published.

- Open **Preferences → About** and click **Check for Updates**.
- If a newer release is available, click to download in the background (resumable, with live speed/ETA and release notes). Active focus sessions are preserved until you choose **Restart to Update**.
- Turn on **Automatically check for updates** to check in the background about every 12 hours (using GitHub ETag caching); when something new is found, Margin posts a notification and shows a **What's New** summary after upgrading.

Before replacing **Margin.app**, the updater verifies the release version, minimum macOS requirement, archive `ARCHIVE_SHA256` checksum, optional Ed25519 metadata signature, and bundle code signature. After installing, Margin relaunches itself. Auto-checks are off in Debug builds.

## Agent Integration & CLI

Margin includes an opt-in, local-only Agent Integration so command-line agents can read schedules, plan time, manage tasks and quick captures, and undo operations.

- **Transport:** a loopback-only HTTP / JSON-RPC endpoint (`127.0.0.1`) with bearer-token authentication.
- **Off by default:** enable it in **Preferences → Agent Integration**, then copy the token or the ready-made `marginctl auth set` command from the same panel.
- **Permissions:** read-only (default) or read-write, plus a separate "Allow delete operations" switch.
- **Clients:** the bundled `marginctl` CLI and the universal [`skills/margin`](skills/margin/SKILL.md) skill work with Claude Code, Codex, Nuphos and other agent-agnostic clients.

Full setup, commands and security model: **[Agent Integration Guide](docs/agent-integration.md)** · **[Margin Skill](skills/margin/SKILL.md)**

## Data & Privacy

- **Local-first.** Lists, tasks, time blocks, events, notes, attachments, focus segments and captures live in a single `margin.sqlite` file under `~/Library/Application Support/Margin/` — no WebView, no Electron, no external backend.
- **Hardened Runtime & explicit permissions.** Release builds run with Hardened Runtime (with a sandboxed nested login-item helper) so the optional built-in AI assistant can invoke your local CLIs. System calendar and reminder access is opt-in; local-first data stays available either way.
- **Works offline.** Planning does not need a network connection or an account. Features such as update checks, weather, and optional CLI assistants use the network only when invoked.
- **You are in control of agent access.** External Agent Integration stays off until you enable it, and only accepts loopback (`127.0.0.1`) connections with bearer authentication.

## Guides & Reference

- [Agent Integration Guide](docs/agent-integration.md) — architecture, security model, `marginctl` setup and client setup
- [Margin Skill](skills/margin/SKILL.md) — agent-facing operations and guardrails
- [Changelog](CHANGELOG.md) — what changed in each release
- [Third-party notices](THIRD_PARTY_NOTICES.md) — full attribution

<details>
<summary><b>Keyboard shortcuts</b></summary>

| Scope | Shortcut | Action |
|---|---|---|
| Global | `⌘⇧F` *(default, customizable)* | Toggle Workspace window |
| Global | *Customizable in Preferences → Shortcuts* | Open Quick Capture, Toggle Edge Dock, Edge Dock Quick Add, New Event, New Reminder, Next Event / Reminder actions |
| Workspace | `⌘N` | Focus sidebar Quick Capture input |
| Workspace | `⌘K` | Open Quick Command palette & instant search |
| Workspace | `⌘Z` / `⌘⇧Z` | Undo / Redo scheduling & timeline edits |
| Workspace | `⌘,` / `⌘W` | Open Preferences / Close Workspace window |
| Workspace | `Option`-drag | Duplicate a time block to another slot (or switch batch-drop mode while dragging tasks) |

</details>

<details>
<summary><b>Natural-language event entry</b></summary>

In the **Event** and **Reminder** editors, you can type a title together with optional date, time, duration, all-day and calendar instructions. Margin highlights recognised instructions as you type, updates the fields immediately and strips them from the saved title.

Example: `Pickleball with Tom next Friday from 10 to 12 /sport`

- **Dates:** `today`, `tomorrow`, `yesterday`, `in a week`, `in 3 days`, `on Friday`, `at Friday`, `next Friday`, `August 12`
- **Times:** `at 14`, `at 2pm`, `at noon`, `tomorrow morning`, `from 10 to 12`, `at 22 until 1`
- **Relative starts & durations:** `in 2 hours`, `for 30 minutes`, `for 2 hours`, `for 4 days`
- **All-day:** `all day` or `full day`
- **Calendars:** add `/` plus part of a calendar name (e.g. `/sport`) to fuzzy-match and select it

English, Chinese (Simplified & Traditional), and Czech parsers are built in. The parser follows Margin's preferred language automatically; other localizations can opt in to the English parser in **Preferences → General**. Numeric dates follow the active locale's date order, and the first word is always kept as title text.

</details>

<details>
<summary><b>Hidden features</b></summary>

**Display multiple timezones in the menu bar**

- Format: `HH:mm | HH:mm@GMT+2 'LT' | HH:mm@GMT-3 'BR'`
- Result: `15:00 | 17:00 LT | 12:00 BR`

**Open a date with a URL scheme**

| Input | URL |
|---|---|
| `december` | `margin://date/december` (defaults to current date and year) |
| `feb 10 2025` | `margin://date/feb%2010%202025` |
| `2nd of September 2025` | `margin://date/2nd%20of%20September%202025` |

Limited relative dates are supported (`today`, `yesterday`, `tomorrow`), but not `next week`, `last month`, etc. — that's `NSDataDetector` for you ¯\\\_(ツ)\_/¯ (`calendr://date/...` is also kept for compatibility).

</details>

<details>
<summary><b>Moving from an earlier sandboxed Margin build</b></summary>

Current Margin releases store data in `~/Library/Application Support/Margin/`. When upgrading from an earlier sandboxed `io.github.ber-ners.Margin` build, Margin's built-in one-time migrator automatically copies your existing `margin.sqlite` (including WAL), `inbox.json`, and preferences into `~/Library/Application Support/Margin/` while leaving the original container untouched as a backup.

If you are moving from a very old `br.paker.Calendr` build:

1. Quit both apps and disable the old login item.
2. In Finder, open `~/Library/Containers/br.paker.Calendr/Data/Library/Application Support/Margin/` and back up the entire folder (`margin.sqlite`, `-wal`, `-shm`, and `inbox.json`).
3. Copy the backed-up `Margin` folder to `~/Library/Application Support/Margin/` (back up any existing folder there first).
4. Reopen Margin and verify events, tasks, notes and focus records before retiring the old installation.

</details>

<details>
<summary><b>Building from source</b></summary>

Open `Calendr.xcodeproj` in Xcode 27 (Swift 6.4) and run the **Calendr** scheme. For a credential-free local build:

```sh
xcodebuild -project Calendr.xcodeproj -scheme Calendr -configuration Debug \
  -destination platform=macOS -xcconfig utils/AdHoc.xcconfig build
```

See [CONTRIBUTING.md](CONTRIBUTING.md) for signing, localization and release details.

</details>

## Development & Contributing

Contributions are welcome. Margin keeps a native AppKit menu bar and Edge Dock, RxSwift MVVM, and local data boundaries.

- Read [CONTRIBUTING.md](CONTRIBUTING.md) for setup, Xcode commands, signing and releases.
- Work on a topic branch from `master`; use English Conventional Commits and record user-visible changes in [CHANGELOG.md](CHANGELOG.md).
- CI runs commit checks, release automation tests, and the macOS `UnitTests` plan on every PR.

<p align="center"><a href="#margin">Back to top</a></p>

## Credits & License

Margin is built on [Calendr](https://github.com/pakerwreah/Calendr) by Carlos César Neves Enumo (MIT License). Edge Dock's interaction design takes inspiration from [Token Monitor](THIRD_PARTY_NOTICES.md#token-monitor) by Javis (MIT License). Full attribution is in [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Margin is released under the [MIT License](LICENSE).
