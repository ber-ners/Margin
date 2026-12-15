<p align="center">
  <img src="resources/app-icon.png" alt="Margin app icon" width="88" />
</p>

<p align="center">
  <img src="resources/banner.svg" alt="Margin — native macOS calendar, Edge Dock and local workspace" width="900" />
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-15%2B-4285f4?style=flat-square" alt="macOS 15 or later" />
  <img src="https://img.shields.io/badge/Xcode-27%20%C2%B7%20Swift-f47788?style=flat-square" alt="Xcode 27 · Swift" />
  <img src="https://img.shields.io/badge/license-MIT-52b788?style=flat-square" alt="MIT license" />
  <img src="https://img.shields.io/badge/data-local--first-49a3b0?style=flat-square" alt="Local-first data" />
  <img src="https://img.shields.io/badge/UI-AppKit%20%2B%20SwiftUI-9b7ede?style=flat-square" alt="Native AppKit and SwiftUI" />
</p>

Margin is a **native macOS menu-bar calendar, screen-edge dock, and local-first planning workspace**. The menu bar popover, Edge Dock, and Workspace window share a single local SQLite database and RxSwift state model — working completely offline without external accounts or system calendar permissions. **Requires macOS 15 or later.**

> [Releases](https://github.com/ber-ners/Margin/releases) · [Development & signing](CONTRIBUTING.md) · [Changelog](CHANGELOG.md) · English · [简体中文](README.zh-CN.md)

## Installation

Download the `.dmg` or `.zip` from [Releases](https://github.com/ber-ners/Margin/releases). The DMG is a standard drag-to-install layout: drag **Margin.app** to the **Applications** shortcut. From the ZIP, drag **Margin.app** into `/Applications` yourself.

### First launch (not notarized)

Public builds are **not notarized by Apple** — they are signed with Margin's own fixed self-signed `Margin Code Signing` certificate. If Gatekeeper blocks the first launch:

1. Open **Margin.app**, dismiss the warning, then go to **System Settings → Privacy & Security → Open Anyway**; or
2. If you choose to bypass Gatekeeper manually, run `xattr -dr com.apple.quarantine /Applications/Margin.app` in Terminal. This is optional and is never done automatically by the updater.

Once installed, in-app updates (**Preferences → About**) verify the release version, minimum macOS requirement, `ARCHIVE_SHA256` checksum, and bundle code signature before replacing **Margin.app** and relaunching. Fixed builds use a stable code identity so macOS permissions can survive an update.

Margin builds on [Calendr](https://github.com/pakerwreah/Calendr), and Edge Dock's interaction design takes inspiration from [Token Monitor](THIRD_PARTY_NOTICES.md#token-monitor). See [LICENSE](LICENSE) and [third-party notices](THIRD_PARTY_NOTICES.md) for full attribution.

## Features

| | Surface | Highlights |
|---|---|---|
| 🗂️ | **Workspace window** | Two-column planner with **Day / Week (5D or 7D) / Month** views, task buckets (*Unscheduled*, *Today*, *Scheduled*, *Completed*), **12-color custom lists** (pin & drag to reorder), drag-and-drop time blocking, multi-day & batch scheduling with `⌘Z` undo, inline image/file/link notes (up to 20 MB), `⌘K` quick command palette, and **Time Analytics**. |
| 🧭 | **Edge Dock** | Non-activating screen-edge panel with four modules: **Date** (with optional lunar calendar and list-color dots), **Tasks & Ideas** (Today & Unscheduled sections + inline quick add), **Events** (live countdowns that reveal cards in Workspace), and **Pomodoro** (flip clock, focus target picker, and live today/week/month stats). Supports Auto-Hide, Always Visible, Hide in Full Screen, left/right edge dragging, and per-display positioning. |
| 🗓️ | **Menu bar & Quick Capture** | Menu bar date/agenda popover, upcoming event & reminder status items, optional full-screen meeting alerts, multi-timezone status formatting, and a global **Quick Capture** panel that saves thoughts straight into Workspace's Unscheduled tasks. |
| 📊 | **Time Analytics** | Compare planned hours against recorded Pomodoro focus and completed scheduled tasks across Day, Week, and Month periods, broken down by list alongside a 7-day heatmap and daily trend line. |
| 🎨 | **Frosted glass & appearance** | Light, Dark, and System themes, Translucent or Solid Workspace backgrounds, plus independent blur and tint opacity sliders for Workspace and Edge Dock. |
| 🔒 | **Local-first SQLite** | All lists, tasks, time blocks, events, notes, attachments, focus segments, and captures live locally in `margin.sqlite` — no WebView, Electron, or external backend. |
| 🤖 | **Agent Integration & CLI (`marginctl`)** | A local-only loopback HTTP/JSON-RPC endpoint with bearer authentication, disabled by default, read-only/read-write modes, and independent delete protection. The bundled `marginctl` CLI and universal [skills/margin](skills/margin/SKILL.md) skill work with Claude Code, Codex, Nuphos, and other agent-agnostic clients. See the [Agent Integration Guide](docs/agent-integration.md). |

All behaviors, modules, appearance sliders, and global shortcuts can be configured in **Preferences** (`⌘,`). Agent access is configured separately in **Preferences → Agent Integration** and stays off until explicitly enabled.

## Screenshots

<p align="center">
  <img src="resources/workspace.jpg" alt="Margin Workspace window with frosted glass background" width="880" />
</p>

<p align="center">
  <img src="resources/edge-dock.png" alt="Margin Edge Dock with Pomodoro module and focus stats" height="310" />
  &nbsp;&nbsp;&nbsp;&nbsp;
  <img src="resources/menubar.png" alt="Margin menu bar calendar popover" height="310" />
</p>

## Shortcuts

| Scope | Shortcut | Action |
|---|---|---|
| Global | `⌘⇧F` *(default, customizable)* | Toggle Workspace window |
| Global | *Customizable in Preferences → Shortcuts* | Open Quick Capture, Toggle Edge Dock, Edge Dock Quick Add, New Event, New Reminder, Next Event / Reminder actions |
| Workspace | `⌘N` | Focus sidebar Quick Capture input |
| Workspace | `⌘K` | Open Quick Command palette & instant search |
| Workspace | `⌘Z` / `⌘⇧Z` | Undo / Redo scheduling & timeline edits |
| Workspace | `⌘,` / `⌘W` | Open Preferences / Close Workspace window |
| Workspace | `Option`-drag | Duplicate a time block to another slot (or switch batch-drop mode while dragging tasks) |

## Natural-language event entry

In the **Event** and **Reminder** editors, you can type a title together with optional date, time, duration, all-day, and calendar instructions. Margin highlights recognized instructions as you type, updates the fields immediately, and strips the instructions from the saved title.

Example:

`Pickleball with Tom next Friday from 10 to 12 /sport`

- **Dates:** `today`, `tomorrow`, `yesterday`, `in a week`, `in 3 days`, `on Friday`, `at Friday`, `next Friday`, `August 12`
- **Times:** `at 14`, `at 2pm`, `at noon`, `tomorrow morning`, `from 10 to 12`, `at 22 until 1`
- **Relative starts & durations:** `in 2 hours`, `for 30 minutes`, `for 2 hours`, `for 4 days`
- **All-day:** `all day` or `full day`
- **Calendars:** add `/` plus part of a calendar name (e.g. `/sport`) to fuzzy-match and select it

English and Czech parsers are built in. The parser follows Margin's preferred localization automatically; unsupported localizations can opt in to the English parser in **Preferences → General**. Numeric dates follow the active locale's date order, and the first word is always preserved as title text.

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

## Moving from an earlier Margin build

Older builds shared the Calendr bundle identity. Install the first independent release manually — the new sandbox cannot silently read the old one. Quit both apps and disable the old login item before copying anything.

1. In Finder, use **Go to Folder** to locate `~/Library/Containers/br.paker.Calendr/Data/Library/Application Support/Margin/`. For an unsandboxed development build, check `~/Library/Application Support/Margin/`. Confirm this is your Margin workspace, then back up the entire folder — including `margin.sqlite`, any SQLite sidecars (`-wal`, `-shm`), and `inbox.json` if present.
2. Launch Margin once to create its container, then quit. Open `~/Library/Containers/io.github.ber-ners.Margin/Data/Library/Application Support/`. If the new Margin folder contains work you want to keep, stop and retain both copies — there is no automatic merge. Otherwise rename the fresh folder as a backup and **copy** the old Margin folder here.
3. Reopen Margin and verify events, tasks, notes, and focus records before retiring the old installation. Reconfigure preferences, shortcuts, login items, and permissions in the new app, and keep the original container intact for rollback.
