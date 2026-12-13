<p align="center">
  <img src="resources/banner.svg" alt="Margin — native macOS calendar, dashboard and local workspace" width="900" />
</p>

<p align="center">
  <a href="#top-en">English</a> &nbsp;·&nbsp; <a href="#top-zh">简体中文</a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-15%2B-4285f4?style=flat-square" alt="macOS 15 or later" />
  <img src="https://img.shields.io/badge/Swift-6.4-f47788?style=flat-square" alt="Swift 6.4" />
  <img src="https://img.shields.io/badge/license-MIT-52b788?style=flat-square" alt="MIT license" />
  <img src="https://img.shields.io/badge/data-local--first-49a3b0?style=flat-square" alt="Local-first data" />
  <img src="https://img.shields.io/badge/UI-native%20AppKit-9b7ede?style=flat-square" alt="Native AppKit UI" />
</p>

<a id="top-en"></a>

---

## English

Margin is a **native macOS menu-bar calendar, screen-edge dashboard, local task workspace and quick-capture inbox**. The menu bar, Edge Dock and workspace share a single local data model. **Requires macOS 15 or later.**

> [Releases](https://github.com/ber-ners/Margin/releases) · [Development & signing](CONTRIBUTING.md) · [Changelog](CHANGELOG.md)

### Installation

Open the DMG or unzip the release, then copy **Margin.app** into Applications. Updates use the versioned ZIP from the same repository.

Margin builds on [Calendr](https://github.com/pakerwreah/Calendr). See [LICENSE](LICENSE) and [third-party notices](THIRD_PARTY_NOTICES.md) for attribution.

### What's inside

| | Feature | Description |
|---|---|---|
| 🗓️ | Menu bar calendar & agenda | Check the date, browse months, review upcoming events and reminders, and edit events/reminders from the status item. |
| 🧭 | Edge Dock | A native, non-activating panel on the screen edge with Date, Tasks, Events and Pomodoro modules. Auto-hide or always-visible, left/right placement, per-display positioning and configurable modules. |
| 🗂️ | Workspace window | A local day/week/month planner with task lists, time blocking, notes with attachments, a Pomodoro timer and a Time Analytics view comparing planned time with recorded focus. |
| ⚡ | Quick Capture & Inbox | Capture a thought or task from the Edge Dock or a global shortcut, search it locally and convert it into a reminder or calendar event. |
| 🧠 | Natural-language entry | Type a title together with date, time, duration and calendar instructions. |
| 🔒 | Local-first data | Tasks, notes, focus sessions and captures live in Margin's own local SQLite container and stay in sync through a single RxSwift state model. |

All shortcuts, Edge Dock behavior, appearance and window background can be configured in Settings.

### Screenshots

<table>
<tr>
  <td><img width="500" src="resources/screenshot.png" alt="Margin menu bar calendar" /></td>
  <td><img width="500" src="resources/app-icon.png" alt="Margin app icon" /></td>
</tr>
</table>

### Natural-language event entry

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

### Moving from an earlier Margin build

Older builds shared the Calendr identity. Install the first independent release manually — the new sandbox cannot silently read the old one. Quit both apps and disable the old login item before copying anything.

1. In Finder, use **Go to Folder** to locate `~/Library/Containers/br.paker.Calendr/Data/Library/Application Support/Margin/`. For an unsandboxed development build, check `~/Library/Application Support/Margin/`. Confirm this is your Margin workspace, then back up the entire folder — including `margin.sqlite`, any SQLite sidecars and `inbox.json`.
2. Launch Margin once to create its container, then quit. Open `~/Library/Containers/io.github.ber-ners.Margin/Data/Library/Application Support/`. If the new Margin folder contains work you want to keep, stop and retain both copies — there is no automatic merge. Otherwise rename the fresh folder as a backup and **copy** the old Margin folder here.
3. Reopen Margin and verify events, tasks and inbox before retiring the old installation. Reconfigure preferences, shortcuts, login and permissions in the new app. Leave the original preferences and container intact for rollback.

---

<p align="right"><a href="#top-zh">简体中文 →</a></p>

<a id="top-zh"></a>

---

## 简体中文

Margin 是一款**原生 macOS 菜单栏日历、屏幕边缘仪表盘、本地任务工作区与快速收件箱**。菜单栏、Edge Dock 与工作区共享同一套本地数据模型。**需要 macOS 15 或更高版本。**

> [下载发行版](https://github.com/ber-ners/Margin/releases) · [开发与签名](CONTRIBUTING.md) · [更新日志](CHANGELOG.md)

### 安装

打开 DMG 或解压发行包，将 **Margin.app** 拖入「应用程序」即可。更新使用同一仓库中带版本号的 ZIP 包。

Margin 基于 [Calendr](https://github.com/pakerwreah/Calendr) 构建。署名信息见 [LICENSE](LICENSE) 与 [第三方声明](THIRD_PARTY_NOTICES.md)。

### 功能一览

| | 功能 | 说明 |
|---|---|---|
| 🗓️ | 菜单栏日历与日程 | 查看日期、浏览月份、查阅即将到来的日程与提醒，并从状态栏直接编辑日程和提醒。 |
| 🧭 | Edge Dock | 屏幕边缘的原生非激活面板，包含日期、任务、日程与番茄钟模块。支持自动隐藏 / 常显、左右靠边、按显示器定位以及模块自定义。 |
| 🗂️ | 工作区窗口 | 本地日 / 周 / 月计划工具，含任务列表、时间块、带附件的笔记、番茄钟，以及对比计划时间与实际专注时长的时间分析视图。 |
| ⚡ | 快速捕捉与收件箱 | 从 Edge Dock 或全局快捷键捕捉想法与任务，在本地搜索，并可转换为提醒或日历日程。 |
| 🧠 | 自然语言输入 | 输入标题时可同时写上日期、时间、时长和日历指令。 |
| 🔒 | 本地优先数据 | 任务、笔记、专注记录与捕捉内容保存在 Margin 自带的本地 SQLite 容器中，通过统一的 RxSwift 状态模型保持同步。 |

所有快捷键、Edge Dock 行为、外观和窗口背景均可在「设置」中配置。

### 截图

<table>
<tr>
  <td><img width="500" src="resources/screenshot.png" alt="Margin 菜单栏日历" /></td>
  <td><img width="500" src="resources/app-icon.png" alt="Margin 应用图标" /></td>
</tr>
</table>

### 自然语言日程输入

只需输入标题，并附上可选的日期、时间、时长、全天和日历指令，即可更快创建日程。Margin 会在你输入时高亮已识别的指令、立即更新日程字段，并从保存的标题中移除这些指令。

示例：

`Pickleball with Tom next Friday from 10 to 12 /sport`

- **日期：** `today`、`tomorrow`、`yesterday`、`in a week`、`in 3 days`、`on Friday`、`at Friday`、`next Friday`、`August 12`
- **时间：** `at 14`、`at 2pm`、`at noon`、`tomorrow morning`、`from 10 to 12`、`at 22 until 1`
- **相对起始与时长：** `in 2 hours`、`for 30 minutes`、`for 2 hours`、`for 4 days`
- **全天：** `all day` 或 `full day`
- **日历：** 在 `/` 后加上日历名称的一部分（如 `/sport`）即可模糊匹配并选中

支持英语与捷克语指令。解析器会自动跟随 Margin 的首选语言；其他语言也可手动启用英语解析器。该功能可在「设置」中开关（英语和捷克语默认开启）。数字日期遵循当前语言的日期顺序，首个单词始终保留为日程标题文本。

<table>
<tr>
  <td><img width="500" src="resources/smart-event-entry.png" alt="自然语言日程输入，高亮显示已识别的指令" /></td>
</tr>
</table>

<details>
<summary><b>隐藏功能</b></summary>

**在菜单栏显示多个时区**

- 格式：`HH:mm | HH:mm@GMT+2 'LT' | HH:mm@GMT-3 'BR'`
- 结果：`15:00 | 17:00 LT | 12:00 BR`

**通过 URL Scheme 打开指定日期**

| 输入 | URL |
|---|---|
| `december` | `margin://date/december`（默认使用当前日期和年份） |
| `feb 10 2025` | `margin://date/feb%2010%202025` |
| `2nd of September 2025` | `margin://date/2nd%20of%20September%202025` |

仅支持有限的相对日期（`today`、`yesterday`、`tomorrow`），不支持 `next week`、`last month` 等 —— 这就是 `NSDataDetector` 的能力边界 ¯\\\_(ツ)\_/¯

</details>

### 从旧版 Margin 迁移

旧版本共用 Calendr 的应用标识。首个独立版本需要手动安装 —— 新的沙盒无法直接读取旧沙盒。在拷贝任何内容前，请先退出两个应用并禁用旧的登录项。

1. 在 Finder 中使用「前往文件夹」定位到 `~/Library/Containers/br.paker.Calendr/Data/Library/Application Support/Margin/`。如果是未沙盒的开发版，请查看 `~/Library/Application Support/Margin/`。确认这是你的 Margin 工作区后，备份整个文件夹 —— 包括 `margin.sqlite`、所有 SQLite 附属文件和 `inbox.json`。
2. 启动 Margin 一次以创建其容器，然后退出。打开 `~/Library/Containers/io.github.ber-ners.Margin/Data/Library/Application Support/`。如果新的 Margin 文件夹中有你想保留的内容，请先停止并保留两份拷贝 —— 系统不会自动合并。否则将新文件夹重命名作为备份，再把旧的 Margin 文件夹**拷贝**到这里。
3. 重新打开 Margin，确认日程、任务和收件箱无误后再停用旧版本。在新应用中重新配置偏好、快捷键、登录项与权限。保留原有的偏好和容器以便回滚。

---

<p align="right"><a href="#top-en">English →</a></p>
