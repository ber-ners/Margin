<p align="center">
  <img src="resources/app-icon.png" alt="Margin 应用图标" width="88" />
</p>

<p align="center">
  <img src="resources/banner.svg" alt="Margin — 原生 macOS 日历、Edge Dock 与本地工作区" width="900" />
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-15%2B-4285f4?style=flat-square" alt="macOS 15 或更高版本" />
  <img src="https://img.shields.io/badge/Xcode-27%20%C2%B7%20Swift-f47788?style=flat-square" alt="Xcode 27 · Swift" />
  <img src="https://img.shields.io/badge/license-MIT-52b788?style=flat-square" alt="MIT 许可" />
  <img src="https://img.shields.io/badge/data-local--first-49a3b0?style=flat-square" alt="本地优先数据" />
  <img src="https://img.shields.io/badge/UI-AppKit%20%2B%20SwiftUI-9b7ede?style=flat-square" alt="原生 AppKit 与 SwiftUI" />
</p>

Margin 是一款**原生 macOS 菜单栏日历、屏幕边缘停靠栏（Edge Dock）与本地优先计划工作区**。菜单栏弹窗、Edge Dock 与工作区窗口共享同一份本地 SQLite 数据库和 RxSwift 状态模型 —— 无需外部账号，也无需依赖系统日历权限即可完全离线使用。**需要 macOS 15 或更高版本。**

> [下载发行版](https://github.com/ber-ners/Margin/releases) · [开发与签名](CONTRIBUTING.md) · [更新日志](CHANGELOG.md) · [English](README.md) · 简体中文

## 安装

从 [Releases](https://github.com/ber-ners/Margin/releases) 下载 `.dmg` 或 `.zip`。DMG 采用标准拖拽安装布局：将 **Margin.app** 拖到 **Applications** 快捷方式；ZIP 则需自行把 **Margin.app** 拖入「应用程序」。

### 首次启动（未经公证）

公开发行版**未经 Apple 公证** —— 默认使用项目固定自签名的 `Margin Code Signing` 证书。首次打开若被 macOS 门禁拦截：

1. 先双击尝试打开 **Margin.app** 并关闭提示，随后前往 **系统设置 → 隐私与安全性 → 仍要打开**；或
2. 由你自行决定是否执行：`xattr -dr com.apple.quarantine /Applications/Margin.app`。此为可选项，更新器不会自动执行。

完成首次安装后，应用内自动更新（位于 **设置 → 关于**）会自动校验版本号、最低系统要求、`ARCHIVE_SHA256` 校验和与包体签名完整性，完成就地替换与重启。

Margin 基于 [Calendr](https://github.com/pakerwreah/Calendr) 构建，Edge Dock 的交互设计参考了 [Token Monitor](THIRD_PARTY_NOTICES.md#token-monitor)。完整署名信息见 [LICENSE](LICENSE) 与 [第三方声明](THIRD_PARTY_NOTICES.md)。

## 功能一览

| | 模块 | 说明 |
|---|---|---|
| 🗂️ | **工作区窗口** | 双栏原生计划工作区：支持 **日 / 周（5 日或 7 日）/ 月** 视图、任务分组（*未安排*、*今天*、*已排期*、*已完成*）、**12 色自定义清单**（支持置顶与拖拽排序）、拖拽时间块排期、跨天多时段与批量排期（支持 `⌘Z` 撤销/重做）、带内联图片/文件/链接附件的笔记（单条上限 20 MB）、`⌘K` 快速命令面板以及**时间分析**视图。 |
| 🧭 | **Edge Dock（边缘停靠栏）** | 屏幕边缘的原生非激活面板，内置四个模块：**日期**（可选农历与清单色点）、**待办与想法**（今日与未安排分区 + 内联快速添加）、**日程**（进行中倒计时，点击直接跳转并高亮工作区时间线卡片）、**番茄钟**（翻页时钟、并发计划/自由专注目标选择，以及点击直达对应周期时间分析的今日/本周/本月统计）。支持自动隐藏、始终显示、全屏时隐藏、拖拽切换左右边缘及按显示器记忆位置。 |
| 🗓️ | **菜单栏与快速记录** | 菜单栏日期与日程弹窗、即将到来的日程/提醒状态栏显示、可选全屏会议提醒、多时区状态栏格式，以及通过全局**快速记录**快捷键唤起悬浮框并直接写入工作区「未安排」任务。 |
| 📊 | **时间分析** | 按日、周、月对比「计划时长」与「实际专注 / 已完成排期任务」，支持按清单分布统计，以及近 7 天热力图与每日折线切换。 |
| 🎨 | **毛玻璃与外观** | 支持浅色 / 深色 / 跟随系统外观、工作区「毛玻璃 / 纯色」背景切换，以及工作区与 Edge Dock 各自独立的**背景模糊度与透明度**滑块。 |
| 🔒 | **本地优先 SQLite** | 所有清单、任务、时间块、日程、笔记附件、专注记录与捕捉内容均保存在本地 `margin.sqlite` 中 —— 无 WebView、无 Electron、无外部后端。 |
| 🤖 | **Agent 集成与 CLI（`marginctl`）** | 仅限本机的回环 HTTP/JSON-RPC 接口，使用持有者令牌认证；默认关闭，提供只读 / 读写模式与独立的删除保护。随应用分发的 `marginctl` 命令行工具和通用 [skills/margin](skills/margin/SKILL.md) 技能兼容 Claude Code、Codex、Nuphos 等智能体客户端。详见 [Agent 集成指南](docs/agent-integration.md)。 |

所有交互行为、Edge Dock 模块、外观参数与快捷键均可在 **设置**（`⌘,`）中配置。Agent 访问权限在 **设置 → Agent 集成** 中单独配置，未显式开启前始终保持关闭。

## 界面预览

<p align="center">
  <img src="resources/workspace.jpg" alt="Margin 工作区窗口（深色毛玻璃背景）" width="880" />
</p>

<p align="center">
  <img src="resources/edge-dock.png" alt="Margin Edge Dock 边缘停靠栏与番茄钟模块" height="310" />
  &nbsp;&nbsp;&nbsp;&nbsp;
  <img src="resources/menubar.png" alt="Margin 菜单栏日历弹窗" height="310" />
</p>

## 快捷键

| 范围 | 快捷键 | 功能 |
|---|---|---|
| 全局 | `⌘⇧F` *（默认，可自定义）* | 显示 / 隐藏工作区窗口 |
| 全局 | *可在「设置 → 快捷键」自定义* | 打开快速记录、切换 Edge Dock、Edge Dock 快速添加、新建日程、新建提醒、下一日程/提醒操作 |
| 工作区 | `⌘N` | 聚焦侧边栏快速添加输入框 |
| 工作区 | `⌘K` | 打开快速命令面板与全局搜索 |
| 工作区 | `⌘Z` / `⌘⇧Z` | 撤销 / 重做排期与时间线操作 |
| 工作区 | `⌘,` / `⌘W` | 打开设置 / 关闭工作区窗口 |
| 工作区 | `Option` + 拖拽 | 复制时间块到其他时段（拖拽多个任务时按住 `Option` 可切换同时开始 / 顺延接续） |

## 自然语言日程输入

在新建或编辑**日程 / 提醒**的标题输入框中，可以同时输入标题与可选的日期、时间、时长、全天和日历指令。Margin 会在你输入时高亮已识别的指令、实时更新对应字段，并在保存时自动从标题中移除这些指令。

示例：

`Pickleball with Tom next Friday from 10 to 12 /sport`

- **日期：** `today`、`tomorrow`、`yesterday`、`in a week`、`in 3 days`、`on Friday`、`at Friday`、`next Friday`、`August 12`
- **时间：** `at 14`、`at 2pm`、`at noon`、`tomorrow morning`、`from 10 to 12`、`at 22 until 1`
- **相对起始与时长：** `in 2 hours`、`for 30 minutes`、`for 2 hours`、`for 4 days`
- **全天：** `all day` 或 `full day`
- **日历：** 在 `/` 后加上日历名称的一部分（如 `/sport`）即可模糊匹配并选中

内置英语与捷克语指令解析器。解析器会自动跟随 Margin 的首选语言；其他语言也可在 **设置 → 通用** 中手动启用英语解析器。数字日期遵循当前语言环境的日期顺序，首个单词始终保留为标题文本。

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

仅支持有限的相对日期（`today`、`yesterday`、`tomorrow`），不支持 `next week`、`last month` 等 —— 这就是 `NSDataDetector` 的能力边界 ¯\\\_(ツ)\_/¯（同时保留 `calendr://date/...` 兼容）。

</details>

## 从旧版 Margin 迁移

旧版本共用 Calendr 的应用标识。首个独立版本需要手动安装 —— 新的沙盒无法直接读取旧沙盒。在拷贝任何内容前，请先退出两个应用并禁用旧的登录项。

1. 在 Finder 中使用「前往文件夹」定位到 `~/Library/Containers/br.paker.Calendr/Data/Library/Application Support/Margin/`。如果是未沙盒的开发版，请查看 `~/Library/Application Support/Margin/`。确认这是你的 Margin 工作区后，备份整个文件夹 —— 包括 `margin.sqlite`、SQLite 附属文件（`-wal`、`-shm`），以及旧版如存在的 `inbox.json`。
2. 启动 Margin 一次以创建其容器，然后退出。打开 `~/Library/Containers/io.github.ber-ners.Margin/Data/Library/Application Support/`。如果新的 Margin 文件夹中有你想保留的内容，请先停止并保留两份拷贝 —— 系统不会自动合并。否则将新文件夹重命名作为备份，再把旧的 Margin 文件夹**拷贝**到这里。
3. 重新打开 Margin，确认日程、任务、笔记与专注记录无误后再停用旧版本。在新应用中重新配置设置、快捷键、登录项与权限，并保留原容器以便需要时回滚。
