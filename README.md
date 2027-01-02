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
  <a href="https://github.com/ber-ners/Margin/stargazers"><img src="https://img.shields.io/github/stars/ber-ners/Margin?style=flat&amp;label=Stars&amp;labelColor=191F2A&amp;color=191F2A&amp;logo=data%3Aimage%2Fsvg%2Bxml%3Bbase64%2CPHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAxNCAxNCI%2BPGcgZmlsbD0ibm9uZSIgc3Ryb2tlPSIjRDRBM0JFIiBzdHJva2Utd2lkdGg9IjEuMiIgc3Ryb2tlLWxpbmVjYXA9InJvdW5kIiBzdHJva2UtbGluZWpvaW49InJvdW5kIj48cGF0aCBkPSJtNyAxIDEuOCAzLjkgNC4yLjUtMy4xIDMgMC44IDQuM0w3IDEwLjVsLTMuNyAyLjIuOC00LjMtMy4xLTMgNC4yLS41eiIvPjwvZz48L3N2Zz4%3D" alt="GitHub Stars" height="23"></a>
  <a href="https://github.com/ber-ners/Margin/releases"><img src="https://img.shields.io/github/downloads/ber-ners/Margin/total?style=flat&amp;label=Downloads&amp;labelColor=191F2A&amp;color=191F2A&amp;logo=data%3Aimage%2Fsvg%2Bxml%3Bbase64%2CPHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAxNCAxNCI%2BPGcgZmlsbD0ibm9uZSIgc3Ryb2tlPSIjOENDOEI1IiBzdHJva2Utd2lkdGg9IjEuMiIgc3Ryb2tlLWxpbmVjYXA9InJvdW5kIiBzdHJva2UtbGluZWpvaW49InJvdW5kIj48cGF0aCBkPSJNNyAxLjV2N20tMi43LTIuN0w3IDguNWwyLjctMi43TTIuNSA5LjVWMTJoOVY5LjUiLz48L2c%2BPC9zdmc%2B" alt="GitHub Downloads" height="23"></a><br />
  <a href="docs/agent-integration.md"><img src="resources/readme-badges/agent-cli.svg" alt="Agent CLI" height="23"></a>
  <a href="https://www.swift.org/"><img src="resources/readme-badges/swift.svg" alt="Swift" height="23"></a>
  <a href="https://sqlite.org/"><img src="resources/readme-badges/sqlite.svg" alt="SQLite" height="23"></a>
</p>

<p align="center">
  <a href="#screenshots">Screenshots</a> ·
  <a href="#installation">Installation</a> ·
  <a href="#quick-start">Quick start</a> ·
  <a href="#core-features">Features</a> ·
  <a href="#ai-assistant-and-external-agents">AI and agents</a> ·
  <a href="#guides--reference">Guides</a> ·
  <a href="CHANGELOG.md">Changelog</a>
</p>

Jot down a task when it comes to mind. When you know when to do it, drag it from the sidebar onto your calendar. You can spread one task across several days and compare the time you planned with the time you spent focusing.

Requires **macOS 15 or later**. Everyday planning works offline without an account.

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

## Installation

1. Download `Margin-x.y.z.dmg` from this repository’s [latest release](https://github.com/ber-ners/Margin/releases/latest). The release also includes a ZIP and SHA-256 checksums for both downloads.
2. Open the DMG, drag **Margin.app** onto **Applications**, then open Margin from Applications.

### First Launch

> [!IMPORTANT]
> Margin uses the project’s self-signed `Margin Code Signing` certificate and **is not notarized by Apple**. If macOS cannot verify the app, first confirm that you downloaded it from this repository’s [Releases](https://github.com/ber-ners/Margin/releases).

Dismiss the warning, open **System Settings → Privacy & Security** and scroll to **Security**. Click **Open Anyway** next to Margin, authenticate and confirm.

<details>
<summary>Terminal alternative for a trusted download</summary>

This removes the download quarantine flag from the entire app bundle. It does not verify the download.

```bash
xattr -dr com.apple.quarantine /Applications/Margin.app
```

</details>

### Updating

In **Preferences → About**, click **Check for updates**. Downloads can resume after an interruption. You can finish a focus session before choosing **Restart & Update**. Open **What's new** in the same pane to revisit release highlights.

Automatic checks run about every 12 hours when enabled. Before installation, Margin checks the version, minimum macOS requirement, archive SHA-256 and bundle signature. It also supports Ed25519 verification of update metadata.

## Quick Start

1. **Capture a task.** Press `⌘⇧F` (the default shortcut) to open the Workspace. Press `⌘N`, type “Write weekly report” and press Return.
2. **Make time for it.** Drag the task from **Unscheduled** onto the timeline. Drag the top or bottom edge to adjust the hours. To add another session for the same task, hold `Option` and drag the block to another day.
3. **Start focusing.** Move the pointer to the screen edge, open **Pomodoro** in Edge Dock and press Play. Pick a current plan or start a free focus session.
4. **Review your time.** Click the bar chart at the top right of the Workspace to open **Time Analytics**. Plans use list colors and recorded focus appears in green. Each new Pomodoro segment needs at least **3 continuous minutes** to be saved. Pausing splits the session into segments. Breaks are excluded.

Already know the time? Enter `Write weekly report tomorrow from 10 to 12 /work` to schedule the task for tomorrow from 10 am to noon. If you have a Work list, Margin files the task there.

Press `⌘,` and open **Guide** in Preferences to revisit these steps.

## Core Features

### Workspace

- **Calendar.** Switch between Day, Week (5 or 7 days) and Month. Schedule multiple tasks together or back to back, then undo the drop with `⌘Z`.
- **Tasks and routines.** Browse Unscheduled, Today, Scheduled and Completed. Repeat tasks daily, on weekdays, weekly or monthly. Completing a recurring task creates its next occurrence. Remove a routine block just once or for this and all future occurrences.
- **Lists and notes.** Choose from 12 list colors, pin lists and drag to reorder. Add images, files and links to notes. Attachments can total up to 20 MB per note. Press `⌘K` for Quick Command and search.
- **Apple Calendar.** In **Preferences → Calendars**, select calendars to import. Separately, you can mirror time blocks to a calendar you choose, optionally include events created in Margin, or create a dedicated Margin calendar.
- **Time Analytics.** Compare plans and recorded focus by day, week, month or list. Switch between a 7-day heatmap and a daily trend line. Completing a scheduled task does not add a focus session.
- **[AI assistant](#ai-assistant-and-external-agents).** Press `⌘⇧A` to ask about your schedule or preview a plan in the sidebar.

### Edge Dock

Open the panel at either screen edge while keeping your current window active. Edge Dock remembers its position on each display. You can set it to auto-hide, stay visible or hide in full screen.

| Module | What it does |
|---|---|
| **Date** | Shows the date, optional lunar calendar and dots in your list colors. |
| **Tasks & Ideas** | Shows Today and Unscheduled, with a field for adding tasks. |
| **Events** | Counts down to upcoming events. Click one to reveal it in the Workspace. |
| **Pomodoro** | Focus on a plan or start a free session. Take short or long breaks, keep counting past zero with Overflow, or log time afterward. Click a day, week or month total to open that period in Time Analytics. |

### Menu Bar, Desktop Sticky & Quick Capture

- Check your agenda, upcoming events, reminders and multiple time zones in the menu bar. A countdown appears during focus sessions and breaks. Full-screen meeting alerts are optional.
- Pin a Desktop Sticky card to the desktop or float it above windows. Choose a horizontal four-ring strip, Compact or Medium layout.
- Open Quick Capture from Edge Dock or a global shortcut. Preview dates, times and `/list` matches as you type in English, Chinese or Czech.

### Appearance

Choose Light, Dark or System in **Preferences**. Adjust blur and tint separately for the Workspace and Edge Dock. The Workspace supports solid backgrounds and Liquid Glass on macOS 26, with a frosted fallback on macOS 15.

## AI Assistant and External Agents

### In the Workspace

Install and sign in to **Claude Code**, **Codex**, **Antigravity** or **CodeBuddy** on your Mac. Press `⌘⇧A` to open the assistant sidebar. The built-in assistant works with external Agent Integration switched off.

Try `Look at @today and find a free 30-minute slot. Show me the plan first.` Use `@inbox`, `@focus` and `@lists` to include captures, focus records and lists. Schedule cards let you preview, apply and undo changes.

### Agent Integration & CLI

To access Margin from another tool such as Claude Code, Codex or Nuphos, enable **Preferences → Agent Integration** and copy the authentication command for the bundled `marginctl` CLI. The service is off by default, listens only on `127.0.0.1` and requires a bearer token.

- **Read-Only** is the default. You can inspect your schedule and preview a plan. Applying a plan requires **Read & Write**.
- CLI deletes and `undo` also require **Allow delete operations**. You can use **Undo Last Operation** in the app without enabling that permission. Undo can stop if affected records have changed since the operation.

[Setup and command examples](docs/agent-integration.md) · [Margin Skill](skills/margin/SKILL.md)

## Data & Privacy

- Release builds store workspace data in `~/Library/Application Support/Margin/margin.sqlite`. Assistant conversations and chat attachments live separately in the `agent-chat/` folder alongside the database.
- Calendar and Reminders access is optional. Items mirrored to an iCloud calendar sync through that account.
- The assistant runs a CLI on your Mac. Depending on its configuration, the CLI may send prompts, attachments and schedule context to its AI provider.
- The main app runs outside the App Sandbox with Hardened Runtime so it can launch installed tools. Its login helper is sandboxed.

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
| Workspace | `⌘⇧A` | Show or hide the AI assistant sidebar |
| Workspace | `⌘Z` / `⌘⇧Z` | Undo / Redo scheduling & timeline edits |
| Workspace | `⌘,` / `⌘W` | Open Preferences / Close Workspace window |
| Workspace | `Option`-drag | Duplicate a time block to another slot (or switch batch-drop mode while dragging tasks) |

</details>

<details>
<summary><b>Natural-language event entry</b></summary>

In the **Event** and **Reminder** editors, you can type a title together with optional date, time, duration, all-day and calendar instructions. Margin highlights recognized instructions as you type, updates the fields and removes the instructions from the saved title. Try `Pickleball with Tom next Friday from 10 to 12 /sport`.

- **Dates:** `today`, `tomorrow`, `yesterday`, `in a week`, `in 3 days`, `on Friday`, `at Friday`, `next Friday`, `August 12`
- **Times:** `at 14`, `at 2pm`, `at noon`, `tomorrow morning`, `from 10 to 12`, `at 22 until 1`
- **Relative starts & durations:** `in 2 hours`, `for 30 minutes`, `for 2 hours`, `for 4 days`
- **All-day:** `all day` or `full day`
- **Calendars:** add `/` plus part of a calendar name (e.g. `/sport`) to fuzzy-match and select it

Margin supports English, Simplified and Traditional Chinese, and Czech. The editor follows the app language. For other languages, you can enable English parsing in **Preferences → General**. Numeric dates follow the active locale’s date order.

</details>

<details>
<summary><b>Time zones and date links</b></summary>

**Display multiple time zones in the menu bar**

- Format: `HH:mm | HH:mm@GMT+2 'LT' | HH:mm@GMT-3 'BR'`
- Result: `15:00 | 17:00 LT | 12:00 BR`

**Open a date with a URL scheme**

| Input | URL |
|---|---|
| `december` | `margin://date/december` (defaults to current date and year) |
| `feb 10 2025` | `margin://date/feb%2010%202025` |
| `2nd of September 2025` | `margin://date/2nd%20of%20September%202025` |

You can also use `today`, `yesterday` and `tomorrow`. Phrases such as `next week` and `last month` are unsupported. Older `calendr://date/...` links still work.

</details>

### Moving from an earlier Margin build

When you upgrade from a sandboxed `io.github.ber-ners.Margin` build, Margin attempts to copy the database, legacy inbox and preferences to the current installation. The original container stays intact. Migration skips a destination database that already contains user data. Check your tasks, events and focus records before removing any backup.

For older `br.paker.Calendr` builds, follow these steps only if the destination has no data you need to keep. Copying a folder does not merge two workspaces.

1. Quit both apps and disable the old login item.
2. In Finder, open `~/Library/Containers/br.paker.Calendr/Data/Library/Application Support/Margin/` and back up the entire folder (`margin.sqlite`, `-wal`, `-shm`, and `inbox.json`).
3. Copy the backed-up `Margin` folder to `~/Library/Application Support/Margin/` (back up any existing folder there first).
4. Reopen Margin and verify events, tasks, notes and focus records before retiring the old installation.

## Development & Contributing

<details>
<summary><b>Building from source</b></summary>

Open `Calendr.xcodeproj` in Xcode 27 (Swift 6.4) and run the **Calendr** scheme. For a credential-free local build:

```sh
xcodebuild -project Calendr.xcodeproj -scheme Calendr -configuration Debug \
  -destination platform=macOS -xcconfig utils/AdHoc.xcconfig build
```

</details>

See [CONTRIBUTING.md](CONTRIBUTING.md) for Xcode setup, signing and releases. Keep the menu bar and Edge Dock native to AppKit, use RxSwift MVVM and preserve local data boundaries.

Use a topic branch for larger or risky changes. Write English Conventional Commits and record user-visible changes in the [changelog](CHANGELOG.md). Margin CI skips README-only changes.

<p align="center"><a href="#margin">Back to top</a></p>

## Credits & License

Margin is built on [Calendr](https://github.com/pakerwreah/Calendr) by Carlos César Neves Enumo (MIT License). Edge Dock's interaction design takes inspiration from [Token Monitor](THIRD_PARTY_NOTICES.md#token-monitor) by Javis (MIT License). Full attribution is in [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Margin is released under the [MIT License](LICENSE).
