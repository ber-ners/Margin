<div align="center">
  <img src="resources/app-icon.png" alt="Margin app icon" width="128" height="128">
  <h1>Margin</h1>
  <p><strong>Native macOS calendar, Edge Dock and local-first planning workspace.</strong></p>
  <p><strong>English</strong> | <a href="README.zh-CN.md">简体中文</a></p>
</div>

<p align="center">
  <a href="https://github.com/ber-ners/Margin/releases/latest"><img src="https://img.shields.io/badge/%E2%AC%87%20Download%20for%20macOS-%234285F4?style=for-the-badge&logo=apple&logoColor=white" alt="Download for macOS"></a>
</p>

<p align="center">
  <a href="https://github.com/ber-ners/Margin/releases/latest"><img src="https://img.shields.io/github/v/release/ber-ners/Margin?style=flat-square&label=release&color=4285f4" alt="Latest release"></a>
  <a href="https://github.com/ber-ners/Margin/releases"><img src="https://img.shields.io/github/downloads/ber-ners/Margin/total?style=flat-square&label=downloads&color=4285f4" alt="Total downloads"></a>
  <a href="https://github.com/ber-ners/Margin"><img src="https://img.shields.io/github/stars/ber-ners/Margin?style=flat-square&label=stars&color=4285f4" alt="GitHub stars"></a>
  <img src="https://img.shields.io/badge/macOS-15%2B-4285f4?style=flat-square&logo=apple&logoColor=white" alt="macOS 15 or later">
  <a href="https://github.com/ber-ners/Margin/actions/workflows/margin-ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/ber-ners/Margin/margin-ci.yml?style=flat-square&label=CI&color=4285f4" alt="CI status"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/ber-ners/Margin?style=flat-square&label=license&color=4285f4" alt="MIT license"></a>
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

**Margin** is a native macOS menu-bar calendar, screen-edge dock and local-first planning workspace. The menu-bar popover, **Edge Dock** and **Workspace** window share one local SQLite database and RxSwift state model, so Margin works fully offline — no account, no WebView, no Electron and no external backend.

- 🗂️ **Plan in a real workspace** — Day, Week and Month views; time blocking by drag and drop; 12-colour lists; notes with attachments.
- 🧭 **Keep today in view** — a non-activating Edge Dock with date, tasks, events and a Pomodoro timer.
- 🍅 **See where the time went** — Time Analytics compares planned hours with recorded focus and completed scheduled tasks.
- 🔒 **Your data stays on your Mac** — everything is stored in a single local `margin.sqlite`, with no external accounts or backend.
- 🤖 **Built for agents too** — an opt-in, local-only Agent Integration with the bundled `marginctl` CLI.

Requires **macOS 15 or later**.

## Core Features

### Workspace

A two-column planner with **Day**, **Week** (5-day or 7-day) and **Month** views.

- Task buckets for **Unscheduled**, **Today**, **Scheduled** and **Completed**.
- **12-colour custom lists** — pin and drag to reorder.
- Drag-and-drop **time blocking**; multi-day and batch scheduling with `⌘Z` undo and redo.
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
| **Pomodoro** | Flip clock, a focus target picker (planned or free focus) and today / week / month stats that open the matching Time Analytics period. |

The dock can auto-hide or stay visible, hide in full screen, and be dragged to either the left or right edge; each display remembers its own position.

### Menu Bar & Quick Capture

- Menu-bar date and agenda popover.
- Upcoming event and reminder status items.
- Optional full-screen meeting alerts.
- Multi-timezone status-bar formatting.
- A global **Quick Capture** panel that sends a thought straight to Workspace's Unscheduled tasks.

### Appearance

Light, Dark and System themes, Translucent or Solid Workspace backgrounds, and independent blur and tint-opacity sliders for Workspace and Edge Dock.

Everything — modules, appearance sliders, shortcuts and behaviour — is configured in **Preferences** (`⌘,`).

## Screenshots

<p align="center">
  <img src="resources/workspace.jpg" alt="Margin Workspace window with frosted glass background" width="880" />
</p>

<p align="center">
  <img src="resources/edge-dock.png" alt="Margin Edge Dock with Pomodoro module and focus stats" height="310" />
  &nbsp;&nbsp;&nbsp;&nbsp;
  <img src="resources/menubar.png" alt="Margin menu bar calendar popover" height="310" />
</p>
<p align="center">
  <sub>Edge Dock with the Pomodoro module (left) · menu bar calendar popover (right)</sub>
</p>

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

### Screenshots

1. **Gatekeeper warning** — the dialog shown when you first try to open Margin (_placeholder: `docs/images/first-launch/gatekeeper-warning.png`_).
2. **Open Anyway** — System Settings → Privacy & Security after the warning (_placeholder: `docs/images/first-launch/open-anyway.png`_).

> [!NOTE]
> Real macOS screenshots still need to be added at the paths above. Placeholders are used for now — no mockups.

## Updating

Margin can update itself, so you don't need to download a new DMG every time a release is published.

- Open **Preferences → About** and click **Check for Updates**.
- If a newer release is available, the button changes to show the new version — click it to download and install.
- The first time you install an update, macOS asks you to confirm Margin's folder so the app is allowed to replace itself. Keep the location unchanged and confirm.
- Turn on **Automatically check for updates** to check in the background about every three hours; when something new is found, Margin posts a notification.

Before replacing **Margin.app**, the updater checks the release version, the minimum macOS requirement and the archive's `ARCHIVE_SHA256` checksum. After installing, Margin relaunches itself. Auto-checks are off in Debug builds.

## Agent Integration & CLI

Margin includes an opt-in, local-only Agent Integration so command-line agents can read schedules, plan time, manage tasks and quick captures, and undo operations.

- **Transport:** a loopback-only HTTP / JSON-RPC endpoint (`127.0.0.1`) with bearer-token authentication.
- **Off by default:** enable it in **Preferences → Agent Integration**, then copy the token or the ready-made `marginctl auth set` command from the same panel.
- **Permissions:** read-only (default) or read-write, plus a separate "Allow delete operations" switch.
- **Clients:** the bundled `marginctl` CLI and the universal [`skills/margin`](skills/margin/SKILL.md) skill work with Claude Code, Codex, Nuphos and other agent-agnostic clients.

Full setup, commands and security model: **[Agent Integration Guide](docs/agent-integration.md)** · **[Margin Skill](skills/margin/SKILL.md)**

## Data & Privacy

- **Local-first.** Lists, tasks, time blocks, events, notes, attachments, focus segments and captures live in a single `margin.sqlite` file inside Margin's container — no WebView, no Electron, no external backend.
- **Sandboxed.** Release builds run in the App Sandbox. System calendar and reminder access is optional; local-first data stays available either way.
- **No cloud.** There is no external backend or account; network access is used for update checks and WeatherKit when available.
- **You are in control of agent access.** Agent Integration stays off until you enable it, and then only accepts connections from this Mac.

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

English and Czech parsers are built in. The parser follows Margin's preferred language automatically; other localizations can opt in to the English parser in **Preferences → General**. Numeric dates follow the active locale's date order, and the first word is always kept as title text.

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
<summary><b>Moving from an earlier Margin build</b></summary>

Older builds shared the Calendr bundle identity. Install the first independent release manually — the new sandbox cannot silently read the old one. Quit both apps and disable the old login item before copying anything.

1. In Finder, use **Go to Folder** to locate `~/Library/Containers/br.paker.Calendr/Data/Library/Application Support/Margin/`. For an unsandboxed development build, check `~/Library/Application Support/Margin/`. Confirm this is your Margin workspace, then back up the entire folder — including `margin.sqlite`, any SQLite sidecars (`-wal`, `-shm`) and `inbox.json` if present.
2. Launch Margin once to create its container, then quit. Open `~/Library/Containers/io.github.ber-ners.Margin/Data/Library/Application Support/`. If the new Margin folder contains work you want to keep, stop and retain both copies — there is no automatic merge. Otherwise rename the fresh folder as a backup and **copy** the old Margin folder here.
3. Reopen Margin and verify events, tasks, notes and focus records before retiring the old installation. Reconfigure preferences, shortcuts, login items and permissions in the new app, and keep the original container intact for rollback.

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
