# Margin 长期产品路线图与 TODO

> 基于 **Margin v0.5.0** 代码盘点与成熟 macOS 效率软件（Sunsama、Akiflow、Morgen、Amie、Things 3、滴答清单 TickTick、Structured、Sorted³、Fantastical、Dato、Session、Raycast Focus、Timing 及本地 MCP 生态）真实用户需求调研整理。
>
> **产品定力（守住边界）**：坚持 **100% 原生 AppKit + 120Hz 动效 + Local-First SQLite + 零 WebView + 零强制云账号/订阅**；不做重型团队项目管理（看板/甘特图），不做依赖云端代理/额外付费订阅的聊天 AI（内置 AI 助手侧栏直接驱动用户本机已登录的 Claude Code / Codex / Antigravity CLI），专注于成为 **macOS 原生心流时间块工作台 + Agent 友好个人时间操作系统**。

---

## 阶段一（v0.6）｜补齐日用留存基石

- [x] **1. 重复任务与例行时间块（Recurring Tasks & Routines）**
  - [x] `LocalRecurrenceRule` 模型（每天 / 工作日 / 每周 / 每月、间隔与可选结束日期），向后兼容 SQLite v5 JSON payload
  - [x] 确定性重复计算引擎 `RecurrenceEngine`（支持任务完成后自动生成下一次待办与对应时间块，防重复生成）
  - [x] 例行时间块系列（`routineSeriesId`）批量展开与「仅改本次 / 改本次及后续」编辑/删除作用域
  - [x] Workspace 侧边栏右键菜单、时间块 Inspector 重复设置与克制的循环微标展示
- [ ] **2. 任务子清单（Checklist）与预估时长（Estimated Duration）**
  - [ ] 单层扁平子步骤清单（Things 3 风格，任务卡片展示 `2/4` 进度）
  - [ ] 任务可选预估时长（15m / 30m / 45m / 1h / 2h），拖入时间轴自动落块
  - [ ] Time Analytics 增加「预估 vs 实际专注」偏差统计
- [ ] **3. 每日晨间规划 & 晚间收尾仪式（Daily Plan & Shutdown，轻量版 Sunsama）**
  - [ ] 非强制一键唤起的 Daily Review 浮层/面板
  - [ ] 聚合历史未完成已排程任务，一键「顺延到今天 / 放回待排 / 标为完成」
  - [ ] 今日总排程负载提醒（防过度排程）与晚间一句话小结
- [x] **4. 中文自然语言解析（Chinese NLP）并打通 Quick Capture**
  - [x] 新增 `ChineseEventTitleParser`（支持相对日期、中文公历、`本周/下周X`、上下午/晚上时刻与范围、`半小时/N小时/N分钟`、全天、`/清单`）
  - [x] `EventTitleParserLanguage` 接入 `.chinese`（自动识别简体/繁体中文环境）
  - [x] 新增 `QuickCaptureParser`，在 Quick Capture 浮窗实时展示解析出的时间/清单/标签/链接预览胶囊
  - [x] Quick Capture 与侧边栏提交时自动匹配清单、设置截止日或直接落排时间块

---

## 阶段二（v0.7）｜专注心流闭环 & 低成本跨端可见

- [x] **5. 番茄钟升级为完整「心流专注引擎」**
  - [x] 短休 / 长休自动节拍（休息时段与真实专注数据严格隔离，不写入 `FocusStore`）
  - [x] Overflow 超流模式（倒计时归零不打断，支持继续正向计时并完整记录真实心流与暂停分段）
  - [x] 漏开计时器后的事后补录专注记录（Retroactive Logging，支持快捷时长预设、关联任务与严格校验）
  - [x] 菜单栏实时倒计时胶囊（空闲自动隐藏，专注/超流/休息期展示状态与快捷控制菜单）
  - [x] 公开 Apple Shortcuts 专注开始/结束联动钩子
- [x] **6. Apple 日历 / iCloud 双向同步（导入 Apple 日历到 Margin + 镜像 Margin 到 Apple 日历）**
  - [x] 补齐沙盒日历权限声明（`com.apple.security.personal-information.calendars` + `NSCalendarsFullAccessUsageDescription`），默认关闭、用户主动开启才申请权限
  - [x] 支持从 Apple 日历（iCloud / 订阅 / Google 等已接入系统日历）按所选日历导入日程至 Margin 本地 SQLite，并监听 `EKEventStoreChanged` 自动刷新
  - [x] 支持将 Margin 时间块与自建日程镜像到指定或新建的 `Margin` Apple 日历，双边标记防回环、按变更防抖差量增删改、完成态标记 `✓`
  - [x] 「设置 → 日历」提供分方向开关、可读日历勾选列表、目标日历选择、创建专属日历、立即同步与状态反馈

---

## 阶段三（v0.8）｜放大 Local-First Agent 护城河与智能排程

- [ ] **7. 原生 MCP Server（`marginctl mcp` over stdio）**
  - [ ] 在 `MarginCLI` 内新增标准 Model Context Protocol stdio 子命令，复用现有 loopback JSON-RPC、Bearer Token 与 Undo 审计
  - [ ] 在「设置 → Agent Integration」提供一键复制 Claude Code / Cursor / Antigravity MCP 配置
- [ ] **8. 本地确定性智能空档排程 & 时段模板（Frames / Auto-Slot）**
  - [ ] 自定义每日精力时段模板（如深度工作 / 沟通杂务）
  - [ ] 纯本地确定性算法根据日历空闲槽位与任务预估时长一键生成排程预览（支持 `⌘Z` 撤销）
- [ ] **9. 数据主权：周报导出与自动滚动备份**
  - [ ] 一键导出周/月专注与计划报告（Markdown / CSV，可直接贴入周报或 Obsidian）
  - [ ] 本地 SQLite 自动滚动快照（保留最近 7 份）+ JSON / `.ics` 备份导出与导入

---

## 阶段四（v0.9–v1.0）｜系统生态、稳定性清债与分发转化

- [ ] **10. macOS 系统生态融合**
  - [ ] App Intents / Apple Shortcuts（快速记录、查询今日计划、启停番茄钟）
  - [x] 原生桌面贴纸卡片（Desktop Sticky：壁纸层/悬浮层切换、紧凑专注环与中等今日时间轴、直接勾选与实时番茄钟，零签名门槛开箱即用；后续接入 Apple Developer ID 后可平滑扩展 WidgetKit 通知中心组件）
  - [ ] 会议链接一键入会增强（补齐腾讯会议、飞书会议、钉钉会议与 Edge Dock 快捷入会）
- [ ] **11. 工程质量与更新分发收口**
  - [x] 修复 `WorkspaceViewModelTests.shortFocusMistapIsHiddenAndFocusDeletionSupportsUndo()` 先写后订阅 CI 竞态
  - [x] `.github/workflows/margin-release.yml` 补充 SwiftPM 缓存与 `MARGIN_ED25519_PRIVATE_KEY_BASE64` 密钥透传
  - [x] 修复 `Calendr/Tools/SyncLocalizations.swift` 跳过正文 `/* ... */` 块注释
  - [ ] 更新器增加 GitHub Releases 静态重定向降级（免疫 API 403 限流）与可选「后台静默下载 + 退出时自动安装」
  - [ ] 补齐 `README.md` 真实首次启动截图；按需启用 Apple Developer ID 公证消除 Gatekeeper 首次拦截

---

## 刻意不做（Anti-Goals）

- ❌ 重型团队协作、多人权限、看板/甘特图
- ❌ 依赖云端代理、自建 LLM 账号或 WebView 套壳的聊天机器人（内置侧栏仅作为本机 CLI Agent 与 `marginctl` 的原生壳层）
- ❌ 放弃原生 AppKit 转向 Electron / WebView
- ❌ 过早自研复杂多端实时云同步后端（优先 SQLite 本地主权 + iCloud 日历镜像）
