# Margin

A native macOS menu-bar calendar, screen-edge dashboard, local task workspace and quick-capture inbox. The menu bar, Edge Dock and workspace share one local data model. Requires macOS 15 or later.

[Releases](https://github.com/ber-ners/Margin/releases) · [Development and signing](CONTRIBUTING.md) · [Changes](CHANGELOG.md)

Open the DMG or unzip the release, then copy **Margin.app** into Applications. Updates use the versioned ZIP from the same repository.

Margin builds on [Calendr](https://github.com/pakerwreah/Calendr). See [LICENSE](LICENSE) and [third-party notices](THIRD_PARTY_NOTICES.md) for attribution.

## What's inside

- **Menu bar calendar and agenda** — check the date, browse months, review upcoming events and reminders, and manage event/reminder editing from the status item.
- **Edge Dock** — a native, non-activating panel on the screen edge with Date, Tasks, Events and Pomodoro modules. It supports auto-hide and always-visible modes, left/right placement, per-display positioning and configurable modules.
- **Workspace window** — a local day/week/month planner with task lists, time blocking, notes with attachments, a Pomodoro timer and a Time Analytics view comparing planned time with recorded focus.
- **Quick Capture and Inbox** — capture a thought or task from the Edge Dock or a global shortcut, search it locally and convert it into a reminder or calendar event.
- **Natural-language event entry** — type a title together with date, time, duration and calendar instructions.
- **Local-first data** — tasks, notes, focus sessions and captures are stored in Margin's own local SQLite container and stay in sync with the menu bar and Edge Dock through a single RxSwift state model.

All shortcuts, Edge Dock behavior, appearance and window background can be configured in Settings.

<table>
<tr>
  <td><img width="500" src="resources/screenshot.png" alt="Margin menu bar calendar" /></td>
  <td><img width="500" src="resources/app-icon.png" alt="Margin app icon" /></td>
</tr>
</table>

## Moving from an earlier Margin build

Older builds shared the Calendr identity. Install the first independent release manually. The new sandbox cannot silently read the old one. Quit both apps and disable the old login item before copying anything.

1. In Finder, use Go to Folder to locate `~/Library/Containers/br.paker.Calendr/Data/Library/Application Support/Margin/`. For an unsandboxed development build, check `~/Library/Application Support/Margin/`. Confirm this is your Margin workspace. Back up the entire folder, including `margin.sqlite`, any SQLite sidecars and `inbox.json`.
2. Launch Margin once to create its container, then quit. Open `~/Library/Containers/io.github.ber-ners.Margin/Data/Library/Application Support/`. If the new Margin folder contains work you want to keep, stop and retain both copies. There is no automatic merge. Otherwise rename the fresh folder as a backup and **copy** the old Margin folder here.
3. Reopen Margin and verify events, tasks and inbox before retiring the old installation. Reconfigure preferences, shortcuts, login and permissions in the new app. Leave the original preferences and container intact for rollback.

## Natural-language event entry

Create events faster by typing the title together with optional date, time, duration, all-day, and calendar instructions. Margin highlights recognized instructions while you type, immediately updates the event fields, and removes the instructions from the saved event title.

For example:

`Pickleball with Tom next Friday from 10 to 12 /sport`

- Dates: `today`, `tomorrow`, `yesterday`, `in a week`, `in 3 days`, `on Friday`, `at Friday`, `next Friday`, or `August 12`
- Times: `at 14`, `at 2pm`, `at noon`, `tomorrow morning`, `from 10 to 12`, or `at 22 until 1`
- Relative starts and durations: `in 2 hours`, `for 30 minutes`, `for 2 hours`, or `for 4 days`
- All-day events: `all day` or `full day`
- Calendars: add `/` followed by part of a calendar name, such as `/sport`, to fuzzy-match and select it

English and Czech instructions are supported. The parser follows Margin's preferred localization automatically. Unsupported localizations can still opt in to the English parser.

The feature can be enabled or disabled in Settings and defaults to enabled for English and Czech localizations. Numeric dates follow the date order configured by the active locale, and the first word is always preserved as event title text.

<table>
<tr>
  <td>
    <img width="500" src="resources/smart-event-entry.png" alt="Natural-language event entry with highlighted date, time, and calendar instructions" />
  </td>
</tr>
</table>

## Hidden features 🔍

### Display multiple timezones in the menu bar
- Format
`HH:mm | HH:mm@GMT+2 'LT' | HH:mm@GMT-3 'BR'`
- Result
`15:00 | 17:00 LT | 12:00 BR`

### Open date with a URL scheme
date|encoded
--|--
`december`|`margin://date/december` (defaults to current date and year)
`feb 10 2025`|`margin://date/feb%2010%202025`
`2nd of September 2025`|`margin://date/2nd%20of%20September%202025`

It has limited support to relative dates like: `today`, `yesterday`, `tomorrow` but will not work with `next week`, `last month`, etc.

That's how `NSDataDetector` works ¯\\_\(ツ\)\_/¯
