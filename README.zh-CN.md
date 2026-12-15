<div align="center">
  <img src="resources/app-icon.png" alt="Margin app icon" width="128" height="128">
  <h1>Margin</h1>
  <p><strong>原生 macOS 日历、Edge Dock 与本地优先工作区。</strong></p>
  <p><a href="README.md">English</a> | <strong>简体中文</strong></p>
</div>

<p align="center">
  <a href="https://github.com/ber-ners/Margin/releases/latest"><img src="https://img.shields.io/badge/%E2%AC%87%20%E4%B8%8B%E8%BD%BD%20macOS%20%E7%89%88-%234285F4?style=for-the-badge&logo=apple&logoColor=white" alt="下载 macOS 版"></a>
</p>

<p align="center">
  <a href="https://github.com/ber-ners/Margin/releases/latest"><img src="https://img.shields.io/github/v/release/ber-ners/Margin?style=flat-square&label=%E6%9C%80%E6%96%B0%E7%89%88%E6%9C%AC&color=4285f4" alt="最新版本"></a>
  <a href="https://github.com/ber-ners/Margin/releases"><img src="https://img.shields.io/github/downloads/ber-ners/Margin/total?style=flat-square&label=%E7%B4%AF%E8%AE%A1%E4%B8%8B%E8%BD%BD&color=4285f4" alt="累计下载"></a>
  <a href="https://github.com/ber-ners/Margin"><img src="https://img.shields.io/github/stars/ber-ners/Margin?style=flat-square&label=Stars&color=4285f4" alt="GitHub Stars"></a>
  <img src="https://img.shields.io/badge/macOS-15%2B-4285f4?style=flat-square&logo=apple&logoColor=white" alt="需要 macOS 15 或更高版本">
  <a href="https://github.com/ber-ners/Margin/actions/workflows/margin-ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/ber-ners/Margin/margin-ci.yml?style=flat-square&label=CI&color=4285f4" alt="CI 构建状态"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/ber-ners/Margin?style=flat-square&label=License&color=4285f4" alt="MIT 许可"></a>
</p>

<p align="center">
  <a href="#核心功能">功能</a> ·
  <a href="#界面预览">界面预览</a> ·
  <a href="#安装">安装</a> ·
  <a href="#首次启动">首次启动</a> ·
  <a href="#agent-集成与-cli">Agent 集成</a> ·
  <a href="docs/agent-integration.md">文档</a> ·
  <a href="CHANGELOG.md">更新日志</a>
</p>

---

**Margin** 是一款原生 macOS 菜单栏日历、屏幕边缘停靠栏（Edge Dock）与本地优先工作区。菜单栏弹窗、**Edge Dock** 与**工作区**窗口共享同一份本地 SQLite 数据库和 RxSwift 状态模型，可完全离线使用 —— 无需账号、无 WebView、无 Electron，也没有外部后端。

- 🗂️ **真正可用的计划工作区** —— 日 / 周 / 月视图、拖拽时间块排期、12 色清单，以及带附件的笔记。
- 🧭 **今天的事项随时可见** —— 不抢焦点的 Edge Dock，内置日期、待办、日程与番茄钟。
- 🍅 **看清时间去了哪里** —— 时间分析对比「计划时长」与「实际专注 / 已完成排期任务」。
- 🔒 **数据只留在你的 Mac 上** —— 所有内容保存在本地单个 `margin.sqlite` 中，无需外部账号或后端。
- 🤖 **也为智能体而做** —— 可选开启、仅限本机的 Agent 集成与随应用分发的 `marginctl` 命令行工具。

需要 **macOS 15 或更高版本**。

## 核心功能

### 工作区

双栏计划工作区，支持 **日**、**周**（5 日或 7 日）与**月**视图。

- 任务分组：**未安排**、**今天**、**已排期**、**已完成**。
- **12 色自定义清单** —— 支持置顶与拖拽排序。
- 拖拽**时间块**排期；跨天多时段与批量排期，支持 `⌘Z` 撤销 / 重做。
- 笔记内联**图片、文件与链接附件**（单条上限 20 MB）。
- **快速命令面板**（`⌘K`）与即时搜索。
- **时间分析** —— 按日、周、月对比「计划时长」与「实际专注 / 已完成排期任务」，可按清单分布统计，并在近 7 天热力图与每日折线之间切换。

### Edge Dock（边缘停靠栏）

停靠在屏幕边缘、不抢焦点的原生面板，内置四个模块：

| 模块 | 作用 |
|---|---|
| **日期** | 显示日期，可选开启农历与清单色点。 |
| **待办与想法** | 今日与未安排两个分区，支持内联快速添加。 |
| **日程** | 即将到来的日程实时倒计时，点击即可在工作区中显示对应卡片。 |
| **番茄钟** | 翻页时钟、专注目标选择（计划目标或自由专注），以及今日 / 本周 / 本月统计；点击可直达对应周期的时间分析。 |

支持自动隐藏或始终显示、全屏时隐藏，并可拖拽切换到左 / 右屏幕边缘；每台显示器各自记住位置。

### 菜单栏与快速记录

- 菜单栏日期与日程弹窗。
- 即将到来的日程 / 提醒状态栏显示。
- 可选的全屏会议提醒。
- 多时区状态栏格式。
- 全局**快速记录**面板：随时记下的想法直接进入工作区「未安排」任务。

### 外观

支持浅色、深色与跟随系统外观，工作区可选毛玻璃或纯色背景，工作区与 Edge Dock 各自拥有独立的模糊度与透明度滑块。

模块、外观滑块、快捷键与交互行为均可在 **设置**（`⌘,`）中配置。

## 界面预览

<p align="center">
  <img src="resources/workspace.jpg" alt="Margin 工作区窗口（深色毛玻璃背景）" width="880" />
</p>

<p align="center">
  <img src="resources/edge-dock.png" alt="Margin Edge Dock 边缘停靠栏与番茄钟模块" height="310" />
  &nbsp;&nbsp;&nbsp;&nbsp;
  <img src="resources/menubar.png" alt="Margin 菜单栏日历弹窗" height="310" />
</p>
<p align="center">
  <sub>Edge Dock 与番茄钟模块（左） · 菜单栏日历弹窗（右）</sub>
</p>

## 安装

1. 打开[最新正式版本](https://github.com/ber-ners/Margin/releases/latest)，下载 **`Margin-x.y.z.dmg`**。
2. 双击打开下载好的 DMG。
3. 将 **Margin.app** 拖入 **Applications（应用程序）** 快捷方式。
4. 从「应用程序」中启动 **Margin**。

> [!WARNING]
> 请只从本仓库的 [Releases](https://github.com/ber-ners/Margin/releases) 下载 Margin。不要运行其他来源提供的安装包或二进制文件。

每个版本以 DMG 为主，同时附带 ZIP 与 `.sha256` 校验文件。

## 首次启动

> [!IMPORTANT]
> Margin 使用项目固定的 `Margin Code Signing` 证书自签名，**未经 Apple 公证**。因此首次打开时，macOS Gatekeeper 可能弹出安全提示。每次安装只需处理一次。

### 方法一：系统设置（无需终端）

1. 尝试打开 **Margin**，macOS 会提示无法验证该应用；点击**完成**关闭提示。
2. 打开 **系统设置 → 隐私与安全性**，向下滚动到「安全性」区域。
3. 在「已阻止使用 Margin，因为无法验证其开发者」旁点击**仍要打开**，输入密码确认，并在随后弹出的对话框中再次点击**仍要打开**。
4. Margin 将正常打开，之后不会再被询问。

### 方法二：终端

如果你更习惯命令行，可以清除 macOS 加在下载应用上的隔离属性：

```bash
xattr -dr com.apple.quarantine /Applications/Margin.app
```

然后照常打开 Margin 即可。应用内更新器不会替你执行这条命令。

> [!CAUTION]
> 请仅对从本官方仓库下载并确认可信的软件执行 `xattr` 命令。它会移除整个应用包的下载隔离标记。

### 操作截图

1. **Gatekeeper 安全提示** —— 首次打开 Margin 时弹出的对话框（_占位：`docs/images/first-launch/gatekeeper-warning.png`_）。
2. **仍要打开** —— 关闭提示后的「系统设置 → 隐私与安全性」（_占位：`docs/images/first-launch/open-anyway.png`_）。

> [!NOTE]
> 以上路径的真实 macOS 截图仍待补充，目前使用占位说明，不使用示意图或合成图。

## 自动更新

Margin 内置自动更新，发布新版本后不必每次手动重新下载 DMG。

- 打开 **设置 → 关于**，点击**检查更新**。
- 如有新版本，按钮会直接显示新版本号 —— 点击即可下载并安装。
- 首次安装更新时，macOS 会要求你确认 Margin 所在的文件夹，以授权应用替换自身。请保持该位置不变并确认。
- 勾选**自动检查更新**后，Margin 会约每 3 小时在后台检查一次；发现新版本时会发送通知。

替换 **Margin.app** 之前，更新器会校验版本号、最低 macOS 版本要求以及压缩包的 `ARCHIVE_SHA256` 校验和；安装完成后会自动重启 Margin。Debug 构建不会自动检查更新。

## Agent 集成与 CLI

Margin 提供可选开启、仅限本机的 Agent 集成，让命令行智能体能够读取日程、规划时间、管理任务与快速记录，并撤销自己的操作。

- **通信方式：** 仅限回环地址（`127.0.0.1`）的 HTTP / JSON-RPC 接口，使用持有者令牌认证。
- **默认关闭：** 在 **设置 → 代理集成** 中开启，并在同一面板复制令牌或现成的 `marginctl auth set` 授权命令。
- **权限控制：** 只读（默认）或读写，另有独立的「允许删除操作」开关。
- **客户端：** 随应用分发的 `marginctl` 命令行工具与通用的 [`skills/margin`](skills/margin/SKILL.md) 技能，兼容 Claude Code、Codex、Nuphos 等智能体客户端。

完整配置、命令与安全模型见：**[Agent 集成指南](docs/agent-integration.md)** · **[Margin Skill](skills/margin/SKILL.md)**

## 数据与隐私

- **本地优先。** 清单、任务、时间块、日程、笔记、附件、专注记录与快速记录都保存在 Margin 容器内的单个 `margin.sqlite` 文件中 —— 无 WebView、无 Electron、无外部后端。
- **沙盒运行。** 正式版本运行在 App Sandbox 中；系统日历与提醒事项权限完全可选，无论是否授权，本地优先的数据都可正常使用。
- **无云端。** 没有外部后端，也不需要账号；联网仅用于检查更新以及天气功能。
- **Agent 访问由你掌控。** Agent 集成在你明确开启前保持关闭；开启后也只接受来自本机的连接。

## 使用文档

- [Agent 集成指南](docs/agent-integration.md) —— 架构、安全模型、`marginctl` 安装与客户端接入
- [Margin Skill](skills/margin/SKILL.md) —— 面向智能体的操作说明与安全约束
- [更新日志](CHANGELOG.md) —— 每个版本的变化
- [第三方声明](THIRD_PARTY_NOTICES.md) —— 完整开源署名

<details>
<summary><b>快捷键</b></summary>

| 范围 | 快捷键 | 功能 |
|---|---|---|
| 全局 | `⌘⇧F` *（默认，可自定义）* | 显示 / 隐藏工作区窗口 |
| 全局 | *可在「设置 → 快捷键」自定义* | 打开快速记录、切换 Edge Dock、Edge Dock 快速添加、新建日程、新建提醒、下一日程/提醒操作 |
| 工作区 | `⌘N` | 聚焦侧边栏快速添加输入框 |
| 工作区 | `⌘K` | 打开快速命令面板与全局搜索 |
| 工作区 | `⌘Z` / `⌘⇧Z` | 撤销 / 重做排期与时间线操作 |
| 工作区 | `⌘,` / `⌘W` | 打开设置 / 关闭工作区窗口 |
| 工作区 | `Option` + 拖拽 | 复制时间块到其他时段（拖拽多个任务时按住 `Option` 可切换同时开始 / 顺延接续） |

</details>

<details>
<summary><b>自然语言日程输入</b></summary>

在新建或编辑**日程 / 提醒**的标题输入框中，可以同时输入标题与可选的日期、时间、时长、全天和日历指令。Margin 会在你输入时高亮已识别的指令、实时更新对应字段，并在保存时自动从标题中移除这些指令。

示例：`Pickleball with Tom next Friday from 10 to 12 /sport`

- **日期：** `today`、`tomorrow`、`yesterday`、`in a week`、`in 3 days`、`on Friday`、`at Friday`、`next Friday`、`August 12`
- **时间：** `at 14`、`at 2pm`、`at noon`、`tomorrow morning`、`from 10 to 12`、`at 22 until 1`
- **相对起始与时长：** `in 2 hours`、`for 30 minutes`、`for 2 hours`、`for 4 days`
- **全天：** `all day` 或 `full day`
- **日历：** 在 `/` 后加上日历名称的一部分（如 `/sport`）即可模糊匹配并选中

内置英语与捷克语指令解析器。解析器会自动跟随 Margin 的首选语言；其他语言也可在 **设置 → 通用** 中手动启用英语解析器。数字日期遵循当前语言环境的日期顺序，首个单词始终保留为标题文本。

</details>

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

<details>
<summary><b>从旧版 Margin 迁移</b></summary>

旧版本共用 Calendr 的应用标识。首个独立版本需要手动安装 —— 新的沙盒无法直接读取旧沙盒。在拷贝任何内容前，请先退出两个应用并禁用旧的登录项。

1. 在 Finder 中使用「前往文件夹」定位到 `~/Library/Containers/br.paker.Calendr/Data/Library/Application Support/Margin/`。如果是未沙盒的开发版，请查看 `~/Library/Application Support/Margin/`。确认这是你的 Margin 工作区后，备份整个文件夹 —— 包括 `margin.sqlite`、SQLite 附属文件（`-wal`、`-shm`），以及旧版如存在的 `inbox.json`。
2. 启动 Margin 一次以创建其容器，然后退出。打开 `~/Library/Containers/io.github.ber-ners.Margin/Data/Library/Application Support/`。如果新的 Margin 文件夹中有你想保留的内容，请先停止并保留两份拷贝 —— 系统不会自动合并。否则将新文件夹重命名作为备份，再把旧的 Margin 文件夹**拷贝**到这里。
3. 重新打开 Margin，确认日程、任务、笔记与专注记录无误后再停用旧版本。在新应用中重新配置设置、快捷键、登录项与权限，并保留原容器以便需要时回滚。

</details>

<details>
<summary><b>从源码构建</b></summary>

使用 Xcode 27（Swift 6.4）打开 `Calendr.xcodeproj` 并运行 **Calendr** scheme。无需凭据的本地构建命令：

```sh
xcodebuild -project Calendr.xcodeproj -scheme Calendr -configuration Debug \
  -destination platform=macOS -xcconfig utils/AdHoc.xcconfig build
```

签名、本地化与发布细节见 [CONTRIBUTING.md](CONTRIBUTING.md)。

</details>

## 开发与贡献

欢迎参与贡献。Margin 坚持使用原生 AppKit 菜单栏与 Edge Dock、RxSwift MVVM 以及本地数据边界。

- 环境搭建、Xcode 命令、签名与发布流程见 [CONTRIBUTING.md](CONTRIBUTING.md)。
- 请从 `master` 创建主题分支，使用英文 Conventional Commits，并在 [CHANGELOG.md](CHANGELOG.md) 中记录用户可见的变化。
- 每个 PR 都会运行提交检查、发布自动化测试以及 macOS `UnitTests` 测试计划。

<p align="center"><a href="#margin">回到顶部</a></p>

## 开源署名与 License

Margin 基于 [Calendr](https://github.com/pakerwreah/Calendr)（作者 Carlos César Neves Enumo，MIT 许可证）构建；Edge Dock 的交互设计参考了 [Token Monitor](THIRD_PARTY_NOTICES.md#token-monitor)（作者 Javis，MIT 许可证）。完整署名见 [LICENSE](LICENSE) 与 [第三方声明](THIRD_PARTY_NOTICES.md)。

Margin 以 [MIT 许可证](LICENSE) 发布。
