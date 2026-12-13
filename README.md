<p align="center">
  <img src="resources/banner.svg" alt="Margin — native macOS calendar, dashboard and local workspace" width="900" />
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-15%2B-4285f4?style=flat-square" alt="macOS 15 or later" />
  <img src="https://img.shields.io/badge/Swift-6.4-f47788?style=flat-square" alt="Swift 6.4" />
  <img src="https://img.shields.io/badge/license-MIT-52b788?style=flat-square" alt="MIT license" />
  <img src="https://img.shields.io/badge/data-local--first-49a3b0?style=flat-square" alt="Local-first data" />
  <img src="https://img.shields.io/badge/UI-native%20AppKit-9b7ede?style=flat-square" alt="Native AppKit UI" />
</p>

Margin is a **native macOS menu-bar calendar, screen-edge dashboard, local task workspace and quick-capture inbox**. The menu bar, Edge Dock and workspace share a single local data model. **Requires macOS 15 or later.**

> [Releases](https://github.com/ber-ners/Margin/releases) · [Development & signing](CONTRIBUTING.md) · [Changelog](CHANGELOG.md) · English · [简体中文](README.zh-CN.md)

## Installation

Open the DMG or unzip the release, then copy **Margin.app** into Applications. Updates use the versioned ZIP from the same repository.

Margin builds on [Calendr](https://github.com/pakerwreah/Calendr). See [LICENSE](LICENSE) and [third-party notices](THIRD_PARTY_NOTICES.md) for attribution.

## What's inside

| | Feature | Description |
|---|---|---|
| 🗓️ | Menu bar calendar & agenda | Check the date, browse months, review upcoming events and reminders, and edit events/reminders from the status item. |
| 🧭 | Edge Dock | A native, non-activating panel on the screen edge with Date, Tasks, Events and Pomodoro modules. Auto-hide or always-visible, left/right placement, per-display positioning and configurable modules. |
| 🗂️ | Workspace window | A local day/week/month planner with task lists, time blocking, notes with attachments, a Pomodoro timer and a Time Analytics view comparing planned time with recorded focus. |
| ⚡ | Quick Capture & Inbox | Capture a thought or task from the Edge Dock or a global shortcut, search it locally and convert it into a reminder or calendar event. |
| 🧠 | Natural-language entry | Type a title together with date, time, duration and calendar instructions. |
| 🔒 | Local-first data | Tasks, notes, focus sessions and captures live in Margin's own local SQLite container and stay in sync through a single RxSwift state model. |

All shortcuts, Edge Dock behavior, appearance and window background can be configured in Settings.

## Screenshots

<table>
<tr>
  <td><img width="500" src="resources/screenshot.png" alt="Margin menu bar calendar" /></td>
  <td><img width="500" src="resources/app-icon.png" alt="Margin app icon" /></td>
</tr>
</table>

## Natural-language event entry

Create events faster by typing the title together with optional date, time, duration, all-day and calendar instructions. Margin highlights recognized instructions as you type, updates the event fields immediately, and removes the instructions from the saved title.

Example:

`Pickleball with Tom next Friday from 10 to 12 /sport`

- **Dates:** `today`, `tomorrow`, `yesterday`, `in a week`, `in 3 days`, `on Friday`, `at Friday`, `next Friday`, `August 12`
- **Times:** `at 14`, `at 2pm`, `at noon`, `tomorrow morning`, `from 10 to 12`, `at 22 until 1`
- **Relative starts & durations:** `in 2 hours`, `for 30 minutes`, `for 2 hours`, `for 4 days`
- **All-day:** `all day` or `full day`
- **Calendars:** add `/` plus part of a calendar name (e.g. `/sport`) to fuzzy-match and select it

English and Czech instructions are supported. The parser follows Margin's preferred localization automatically; unsupported localizations can opt in to the English parser. The feature can be toggled in Settings (enabled by default for English and Czech). Numeric dates follow the active locale's date order, and the first word is always preserved as event title text.

<table>
<tr>
  <td><img width="500" src="resources/smart-event-entry.png" alt="Natural-language event entry with highlighted instructions" /></td>
</tr>
</table>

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

Limited relative dates are supported (`today`, `yesterday`, `tomorrow`), but not `next week`, `last month`, etc. — that's `NSDataDetector` for you ¯\\\_(ツ)\_/¯

</details>

## Moving from an earlier Margin build

Older builds shared the Calendr identity. Install the first independent release manually — the new sandbox cannot silently read the old one. Quit both apps and disable the old login item before copying anything.

1. In Finder, use **Go to Folder** to locate `~/Library/Containers/br.paker.Calendr/Data/Library/Application Support/Margin/`. For an unsandboxed development build, check `~/Library/Application Support/Margin/`. Confirm this is your Margin workspace, then back up the entire folder — including `margin.sqlite`, any SQLite sidecars and `inbox.json`.
2. Launch Margin once to create its container, then quit. Open `~/Library/Containers/io.github.ber-ners.Margin/Data/Library/Application Support/`. If the new Margin folder contains work you want to keep, stop and retain both copies — there is no automatic merge. Otherwise rename the fresh folder as a backup and **copy** the old Margin folder here.
3. Reopen Margin and verify events, tasks and inbox before retiring the old installation. Reconfigure preferences, shortcuts, login and permissions in the new app. Leave the original preferences and container intact for rollback.
