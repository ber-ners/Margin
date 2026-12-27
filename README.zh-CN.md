<div align="center">
  <img src="resources/app-icon.png" alt="Margin app icon" width="128" height="128">
  <h1>Margin</h1>
  <p><strong>专为 macOS 打造的原生任务、日程与心流专注工作台。</strong></p>
  <p><a href="README.md">English</a> | <strong>简体中文</strong></p>
</div>

<p align="center">
  <a href="https://github.com/ber-ners/Margin/releases/latest"><img src="resources/readme-badges/download-macos-zh.svg" alt="下载 macOS 版" height="36"></a>
</p>

<p align="center">
  <a href="https://github.com/ber-ners/Margin/releases/latest"><img src="https://img.shields.io/github/v/release/ber-ners/Margin?style=flat&label=Release&labelColor=191F2A&color=191F2A&logo=data%3Aimage%2Fsvg%2Bxml%3Bbase64%2CPHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAxNCAxNCI%2BPGcgZmlsbD0ibm9uZSIgc3Ryb2tlPSIjOThCN0YwIiBzdHJva2Utd2lkdGg9IjEuMiIgc3Ryb2tlLWxpbmVjYXA9InJvdW5kIiBzdHJva2UtbGluZWpvaW49InJvdW5kIj48cGF0aCBkPSJNMSAxLjRoNmw2IDUuOC01LjQgNS42TDEgNi45VjEuNHoiLz48Y2lyY2xlIGN4PSI0LjYiIGN5PSI0LjciIHI9Ii42NSIvPjwvZz48L3N2Zz4%3D" alt="Latest release" height="23"></a>
  <a href="#安装"><img src="resources/readme-badges/macos.svg" alt="macOS 15+" height="23"></a>
  <a href="https://github.com/ber-ners/Margin/stargazers"><img src="https://img.shields.io/github/stars/ber-ners/Margin?style=flat&label=Stars&labelColor=191F2A&color=191F2A&logo=data%3Aimage%2Fsvg%2Bxml%3Bbase64%2CPHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAxNCAxNCI%2BPGcgZmlsbD0ibm9uZSIgc3Ryb2tlPSIjRDRBM0JFIiBzdHJva2Utd2lkdGg9IjEuMiIgc3Ryb2tlLWxpbmVjYXA9InJvdW5kIiBzdHJva2UtbGluZWpvaW49InJvdW5kIj48cGF0aCBkPSJtNyAxIDEuOCAzLjkgNC4yLjUtMy4xIDMgMC44IDQuM0w3IDEwLjVsLTMuNyAyLjIuOC00LjMtMy4xLTMgNC4yLS41eiIvPjwvZz48L3N2Zz4%3D" alt="GitHub Stars" height="23"></a><br />
  <a href="docs/agent-integration.md"><img src="resources/readme-badges/agent-cli.svg" alt="Agent CLI" height="23"></a>
  <a href="https://www.swift.org/"><img src="resources/readme-badges/swift.svg" alt="Swift" height="23"></a>
  <a href="https://sqlite.org/"><img src="resources/readme-badges/sqlite.svg" alt="SQLite" height="23"></a>
</p>

<p align="center">
  <a href="#核心功能">功能</a> ·
  <a href="#安装">安装</a> ·
  <a href="docs/usage.zh-CN.md">使用说明</a> ·
  <a href="CHANGELOG.md">更新日志</a>
</p>

## 界面预览

<p align="center">
  <img src="resources/readme-hero.png" alt="Margin 的六个界面：工作区、日期面板、菜单栏日历、待办、番茄钟和时间分析" width="880" />
</p>

## 核心功能

- **工作区**：日、周（5 天 / 7 天）和月视图。拖拽排期、批量落块、重复任务与例行时间块、12 色自定义清单、笔记与附件预览，全程支持 `⌘Z` 撤销/重做。
- **中文自然语言与快速记录**：Quick Capture 与工作区输入直接支持中文、英文与捷克语自然语言解析（如「明天下午 3 点到 4 点开会 /工作」），实时高亮预览并自动归类落块。
- **心流专注引擎与 Edge Dock**：屏幕边缘悬浮岛式 Edge Dock（支持 macOS 26 Liquid Glass 与磨砂外观），内置翻页番茄钟、短/长休、超流（Overflow）正向计时、事后补录与菜单栏实时倒计时胶囊。
- **Apple 日历双向同步与桌面贴纸**：可选导入 Apple 日历 / iCloud 日程并将 Margin 时间块反向镜像至专属 `Margin` 日历；支持桌面壁纸层/悬浮层贴纸卡片（四环横条 / 紧凑 / 中等布局）。
- **内置本地 AI 助手（`⌘⇧A`）**：原生可折叠侧栏，直接驱动本机已登录的 Claude Code、Codex 与 Antigravity CLI，支持 `@today`/`@inbox`/`@focus`/`@lists` 上下文注入、额度环与一键应用/撤销排期卡片，零 WebView、零云端代理。
- **时间分析**：按日、周、月或清单对比计划时长与真实专注记录，支持 7 日热力图与每日趋势线切换。

## 安装

需要 **macOS 15 或更新版本**。从 [Releases](https://github.com/ber-ners/Margin/releases/latest) 下载 `Margin-x.y.z.dmg`。

### 首次启动

Margin 用项目的证书签名，未经过 Apple 公证。若 macOS 提示无法验证，请先关闭提示，再到「系统设置 → 隐私与安全性」找到 Margin，点「仍要打开」。也可以按[终端说明](docs/usage.zh-CN.md#用终端处理首次启动提示)操作。

## 数据隐私与自动更新

- **本地优先**：所有清单、任务、时间块、日程、笔记附件与专注记录均保存在 `~/Library/Application Support/Margin/margin.sqlite`，无 WebView、无 Electron、无云端强制账号。旧版沙盒用户升级时会自动无损迁移数据。
- **应用内更新**：在「设置 → 关于」可检查并两阶段下载安装新版本（自动检查间隔约 12 小时，支持断点续传、保护进行中的专注会话与升级后 What's New 更新亮点展示）。

## Agent 集成与 CLI

外部 Agent 集成默认关闭，只接受本机（`127.0.0.1`）连接与 Bearer Token 鉴权。在「设置 → 代理集成」开启后，Codex、Claude Code 或 Nuphos 等工具可以通过 `marginctl` 读取日程；写入和删除需分别授权，所有写入均支持一键撤销。配置步骤见 [Agent 集成指南](docs/agent-integration.md) 和 [Margin Skill](skills/margin/SKILL.md)。

## 其他说明

- [使用说明](docs/usage.zh-CN.md)：快捷键、自然语言输入、多时区、日期链接和旧版迁移。
- [从源码构建](CONTRIBUTING.md)。

## 开源与协议

Margin 基于 [Calendr](https://github.com/pakerwreah/Calendr)，Edge Dock 的交互参考了 [Token Monitor](THIRD_PARTY_NOTICES.md#token-monitor)。项目使用 [MIT 许可证](LICENSE)，完整署名见 [第三方声明](THIRD_PARTY_NOTICES.md)。
