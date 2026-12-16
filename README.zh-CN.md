<div align="center">
  <img src="resources/app-icon.png" alt="Margin app icon" width="128" height="128">
  <h1>Margin</h1>
  <p><strong></strong></p>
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

- **工作区**：日、周和月视图。排好的时间块可以拉长或缩短，一件事也能分几天做。待办可以按清单归类，笔记可以加附件。
- **Edge Dock 和菜单栏**：不用回到工作区，就能从屏幕边上记待办、看下个日程或开番茄钟。菜单栏能看月历和当天事项。
- **时间分析**：按日、周、月或清单看记录，或者用热力图回看最近一周的时间分布。

## 安装

需要 **macOS 15 或更新版本**。从 [Releases](https://github.com/ber-ners/Margin/releases/latest) 下载 `Margin-x.y.z.dmg`。

### 首次启动

Margin 用项目的证书签名，未经过 Apple 公证。若 macOS 提示无法验证，请先关闭提示，再到「系统设置 → 隐私与安全性」找到 Margin，点「仍要打开」。也可以按[终端说明](docs/usage.zh-CN.md#用终端处理首次启动提示)操作。

## Agent 集成与 CLI

Agent 集成默认关闭，只接受本机连接。在「设置 → 代理集成」开启后，Codex 或 Claude Code 等工具可以通过 `marginctl` 读取日程；写入和删除需要另外授权。配置步骤见 [Agent 集成指南](docs/agent-integration.md) 和 [Margin Skill](skills/margin/SKILL.md)。

## 其他说明

- [使用说明](docs/usage.zh-CN.md)：快捷键、自然语言输入、多时区、日期链接和旧版迁移。
- [从源码构建](CONTRIBUTING.md)。

## 开源与协议

Margin 基于 [Calendr](https://github.com/pakerwreah/Calendr)，Edge Dock 的交互参考了 [Token Monitor](THIRD_PARTY_NOTICES.md#token-monitor)。项目使用 [MIT 许可证](LICENSE)，完整署名见 [第三方声明](THIRD_PARTY_NOTICES.md)。
