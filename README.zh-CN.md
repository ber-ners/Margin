<div align="center">
  <img src="resources/app-icon.png" alt="Margin app icon" width="128" height="128">
  <h1>Margin</h1>
  <p><strong>在 Mac 上记待办、安排时间、记录专注。</strong></p>
  <p><a href="README.md">English</a> | <strong>简体中文</strong></p>
</div>

<p align="center">
  <a href="https://github.com/ber-ners/Margin/releases/latest"><img src="resources/readme-badges/download-macos-zh.svg" alt="下载 macOS 版" height="36"></a>
</p>

<p align="center">
  <a href="https://github.com/ber-ners/Margin/releases/latest"><img src="https://img.shields.io/github/v/release/ber-ners/Margin?style=flat&label=Release&labelColor=191F2A&color=191F2A&logo=data%3Aimage%2Fsvg%2Bxml%3Bbase64%2CPHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAxNCAxNCI%2BPGcgZmlsbD0ibm9uZSIgc3Ryb2tlPSIjOThCN0YwIiBzdHJva2Utd2lkdGg9IjEuMiIgc3Ryb2tlLWxpbmVjYXA9InJvdW5kIiBzdHJva2UtbGluZWpvaW49InJvdW5kIj48cGF0aCBkPSJNMSAxLjRoNmw2IDUuOC01LjQgNS42TDEgNi45VjEuNHoiLz48Y2lyY2xlIGN4PSI0LjYiIGN5PSI0LjciIHI9Ii42NSIvPjwvZz48L3N2Zz4%3D" alt="Latest release" height="23"></a>
  <a href="#安装"><img src="resources/readme-badges/macos.svg" alt="macOS 15+" height="23"></a>
  <a href="https://github.com/ber-ners/Margin/stargazers"><img src="https://img.shields.io/github/stars/ber-ners/Margin?style=flat&label=Stars&labelColor=191F2A&color=191F2A&logo=data%3Aimage%2Fsvg%2Bxml%3Bbase64%2CPHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAxNCAxNCI%2BPGcgZmlsbD0ibm9uZSIgc3Ryb2tlPSIjRDRBM0JFIiBzdHJva2Utd2lkdGg9IjEuMiIgc3Ryb2tlLWxpbmVjYXA9InJvdW5kIiBzdHJva2UtbGluZWpvaW49InJvdW5kIj48cGF0aCBkPSJtNyAxIDEuOCAzLjkgNC4yLjUtMy4xIDMgMC44IDQuM0w3IDEwLjVsLTMuNyAyLjIuOC00LjMtMy4xLTMgNC4yLS41eiIvPjwvZz48L3N2Zz4%3D" alt="GitHub Stars" height="23"></a>
  <a href="https://github.com/ber-ners/Margin/releases"><img src="https://img.shields.io/github/downloads/ber-ners/Margin/total?style=flat&label=Downloads&labelColor=191F2A&color=191F2A&logo=data%3Aimage%2Fsvg%2Bxml%3Bbase64%2CPHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAxNCAxNCI%2BPGcgZmlsbD0ibm9uZSIgc3Ryb2tlPSIjOENDOEI1IiBzdHJva2Utd2lkdGg9IjEuMiIgc3Ryb2tlLWxpbmVjYXA9InJvdW5kIiBzdHJva2UtbGluZWpvaW49InJvdW5kIj48cGF0aCBkPSJNNyAxLjV2N20tMi43LTIuN0w3IDguNWwyLjctMi43TTIuNSA5LjVWMTJoOVY5LjUiLz48L2c%2BPC9zdmc%2B" alt="GitHub Downloads" height="23"></a><br />
  <a href="docs/agent-integration.md"><img src="resources/readme-badges/agent-cli.svg" alt="Agent CLI" height="23"></a>
  <a href="https://www.swift.org/"><img src="resources/readme-badges/swift.svg" alt="Swift" height="23"></a>
  <a href="https://sqlite.org/"><img src="resources/readme-badges/sqlite.svg" alt="SQLite" height="23"></a>
</p>

<p align="center">
  <a href="#界面预览">界面预览</a> ·
  <a href="#安装">安装</a> ·
  <a href="#快速上手">快速上手</a> ·
  <a href="#核心功能">核心功能</a> ·
  <a href="#ai-助手与外部-agent">AI 助手与外部 Agent</a> ·
  <a href="docs/usage.zh-CN.md">使用说明</a> ·
  <a href="CHANGELOG.md">更新日志</a>
</p>

Margin 是一款原生 macOS 时间规划应用。先把待办记下来，想好什么时候做，再拖到日历上。同一件事可以分几天完成。回看「时间分析」时，你可以对照原计划和实际专注时间。

需要 **macOS 15 或更新版本**。日常规划可离线使用，无需注册账号。

## 界面预览

<p align="center">
  <img src="resources/readme-hero.png" alt="Margin 的工作台、日期面板、菜单栏日历、待办、番茄钟和时间分析" width="880" />
</p>

<p align="center">
  <img src="resources/edge-dock.png" alt="Edge Dock 的番茄钟和专注统计" height="310" />
  &nbsp;&nbsp;&nbsp;&nbsp;
  <img src="resources/menubar.png" alt="菜单栏日历与日程弹窗" height="310" />
</p>
<p align="center">
  <sub>左侧为屏幕边缘的 Edge Dock，右侧为菜单栏日历。</sub>
</p>

## 安装

1. 从 [GitHub Releases](https://github.com/ber-ners/Margin/releases/latest) 下载 `Margin-x.y.z.dmg`。同一页面也提供 ZIP 和对应的 SHA-256 校验文件。
2. 打开 DMG，将 **Margin.app** 拖到 **Applications**，再从「应用程序」启动 Margin。

### 首次启动

> [!IMPORTANT]
> Margin 使用项目自签名证书，尚未经 Apple 公证。首次打开时，若 macOS 提示无法验证应用，请先确认下载来源是本仓库的 Releases。关闭提示后，前往「系统设置 → 隐私与安全性」，在「安全性」中找到 Margin，点「仍要打开」并按提示确认。

### 更新

在「设置 → 关于」中检查和下载新版本。下载支持断点续传，可以等这次专注结束后再点「重启并更新」。开启自动检查后，Margin 约每 12 小时检查一次。升级后可在「关于」中回看「更新内容」。

## 快速上手

1. **记一条待办。** 默认按 `⌘⇧F` 打开工作台，按 `⌘N` 定位到左上角输入框，输入「写周报」并回车。
2. **安排时间。** 从左侧「待安排」把它拖到右侧时间轴。拖动时间块的上边或下边调整起止时间。按住 `Option` 拖到另一天，就能为同一任务再安排一段时间。
3. **开始专注。** 将指针移到屏幕边缘，打开 Edge Dock 的「番茄钟」，点播放。可以选择当前计划，也可以自由专注。
4. **回看记录。** 点工作台右上角的柱状图，打开「时间分析」。计划按清单颜色显示，绿色代表实际专注。番茄钟每段连续专注满 **3 分钟** 才会保存，暂停前后分段计算，休息时间不计入专注。

如果已经想好时间，直接输入 `写周报 明天下午3点到4点半 /工作`。Margin 会把「写周报」排在明天 15:00–16:30。若已有「工作」清单，任务会归入该清单。

按 `⌘,` 打开「设置」，选择「使用指南」可回看操作步骤。

## 核心功能

| 场景 | 用法 |
| --- | --- |
| 日程安排 | 在日、周（5 天或 7 天）和月视图间切换。多条待办可以同时开始或依次排开，用 `⌘Z` 撤销排期，`⌘⇧Z` 重做。 |
| 重复任务 | 按每天、工作日、每周或每月重复。完成任务后自动生成下一次待办。移除例行时间块时可选仅本次或本次及后续。 |
| 清单与笔记 | 清单有 12 种颜色，可置顶和拖动排序。笔记支持图片、文件和链接，每条笔记的附件合计最多 20 MB。按 `⌘K` 搜索或执行快速命令。 |
| 快速记录 | 从 Edge Dock 打开快速记录浮窗，或为它设置全局快捷键。支持中文、英文和捷克语，可预览识别出的时间和清单。 |
| Edge Dock 与菜单栏 | 在屏幕左侧或右侧查看日期、待办和即将开始的日程。菜单栏显示专注或休息倒计时，也可查看多时区时间。 |
| 番茄钟与时间分析 | 倒计时归零后可继续正向计时，也能事后补录。按日、周、月或清单对比计划与专注，切换 7 日热力图和每日趋势线。勾选完成不会自动增加专注时长。 |
| Apple 日历 | 在「设置 → 日历」中选取要导入的日历。也可单独开启镜像，把时间块写入指定的 Apple 日历，并选择是否包含 Margin 自建日程。 |
| 桌面贴纸与外观 | 贴纸可固定在桌面或浮在窗口上方，有四环横条、紧凑和中等布局。工作台与 Edge Dock 可分别调整外观，macOS 26 支持 Liquid Glass。 |

## AI 助手与外部 Agent

### 在工作台内使用 AI 助手

先在本机安装并登录 Claude Code、Codex、Antigravity 或 CodeBuddy，再按 `⌘⇧A` 展开侧栏。无需开启外部 Agent 集成。

可以试着输入 `查看 @today 的日程，找一段 30 分钟的空档，先给我看安排`。也可以用 `@inbox`、`@focus` 和 `@lists` 引用收件箱、专注记录和清单。排期卡片支持预览、应用和撤销。

### Agent 集成与 CLI

外部 Agent 集成默认关闭。需要让 Codex、Claude Code、Nuphos 等工具从应用外访问 Margin 时，在「设置 → 代理集成」中开启，复制认证命令来配置随应用安装的 `marginctl`。服务只监听本机 `127.0.0.1`，使用令牌认证。

- 默认的「只读」权限可用于查询日程和预览计划。应用计划需要「读写」权限。
- 通过 CLI 删除或撤销操作还需开启「允许删除操作」。你在应用内点「撤销上一个操作」无需开启此权限。如果相关记录后来有改动，撤销可能会因冲突而停止。

[配置与命令示例](docs/agent-integration.md) · [Margin Skill](skills/margin/SKILL.md)

## 数据与隐私

- 正式版数据目录为 `~/Library/Application Support/Margin/`。工作台数据保存在 `margin.sqlite`，AI 对话和聊天附件另存于 `agent-chat/`。
- 系统日历和提醒事项访问需要授权。镜像到 iCloud 日历的内容会随该账户同步。
- AI 助手在本机调用命令行工具。根据工具配置，提示词、附件和引用的日程等内容可能会发送给对应的 AI 服务商。
- 从旧版沙盒升级时，Margin 会尝试迁移数据并保留原目录。若目标数据库已有用户数据，迁移会跳过。升级后请先核对任务、日程和专注记录，再清理旧版备份。

[快捷键、自然语言输入与迁移说明](docs/usage.zh-CN.md) · [从源码构建与参与贡献](CONTRIBUTING.md)

## 开源与协议

Margin 基于 [Calendr](https://github.com/pakerwreah/Calendr)，Edge Dock 的交互参考了 [Token Monitor](THIRD_PARTY_NOTICES.md#token-monitor)。项目使用 [MIT 许可证](LICENSE)，完整署名见 [第三方声明](THIRD_PARTY_NOTICES.md)。
