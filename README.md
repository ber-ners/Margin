# Margin

A native macOS screen-edge calendar, local task list and quick capture inbox. The menu bar and Edge Dock share a local workspace. Requires macOS 15 or later.

[Releases](https://github.com/ber-ners/Margin/releases) · [Development and signing](CONTRIBUTING.md) · [Changes](CHANGELOG.md)

Open the DMG or unzip the release, then copy **Margin.app** into Applications. Updates use the versioned ZIP from the same repository.

## Moving from an earlier Margin build

Older builds shared the Calendr identity. Install the first independent release manually. The new sandbox cannot silently read the old one. Quit both apps and disable the old login item before copying anything.

1. In Finder, use Go to Folder to locate `~/Library/Containers/br.paker.Calendr/Data/Library/Application Support/Margin/`. For an unsandboxed development build, check `~/Library/Application Support/Margin/`. Confirm this is your Margin workspace. Back up the entire folder, including `margin.sqlite`, any SQLite sidecars and `inbox.json`.
2. Launch Margin once to create its container, then quit. Open `~/Library/Containers/io.github.ber-ners.Margin/Data/Library/Application Support/`. If the new Margin folder contains work you want to keep, stop and retain both copies. There is no automatic merge. Otherwise rename the fresh folder as a backup and **copy** the old Margin folder here.
3. Reopen Margin and verify events, tasks and inbox before retiring the old installation. Reconfigure preferences, shortcuts, login and permissions in the new app. Leave the original preferences and container intact for rollback.

Margin builds on [Calendr](https://github.com/pakerwreah/Calendr). See [LICENSE](LICENSE) and [third-party notices](THIRD_PARTY_NOTICES.md) for attribution.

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
