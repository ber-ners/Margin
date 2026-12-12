# Margin 开发阶段规划（Phase 1 – Phase 5）

> 基础工程：`/Users/lyf/Margin`（AppKit 核心 + SwiftUI 按需 + RxSwift 单一状态源）
>
> 参考工程：`/Users/lyf/Margin/references/token-monitor`（只读参考，严禁修改）
>
> 私有 API 边界：新增代码仅使用公开 macOS API，既有私有 API 隔离清单见 [private-api-audit.md](file:///Users/lyf/Margin/docs/private-api-audit.md)

---

## 阶段总览与前置条件

```
Phase 0 (源码审计 + 独立修复基线 Locale 测试)
   │
   ▼
Phase 1 (三层 NSPanel + 反向圆角 + 穿透/唤醒/全局鼠标/非激活焦点前置验证，模拟数据)
   │
   ▼
Phase 2 (交互打磨 + 弹簧/展开动画 + 左右拖拽停靠 + 多显示器适配)
   │
   ▼
Phase 3 (接入 Calendr RxSwift/EventKit 业务 + 补齐编辑接口，形成日常可用 MVP)
   │
   ▼
Phase 4 (Quick Capture 与独立本地 Inbox，仅在核心 Dock 稳定后启动)
   │
   ▼
Phase 5 (品牌化 + 辅助功能 + Instruments 实测性能报告 + 签名发布)
```

### 全局工程守则
- **保留原有组件**：不强制将 Calendr 原有 AppKit 组件重写为 SwiftUI。
- **单一数据源**：业务状态统一由 RxSwift 管理；SwiftUI 视图（如新 Cell / Bubble / Capture）只消费来自 RxSwift 的可观察界面状态，不自建重复缓存或状态源。
- **范围纪律**：在 Phase 1–2 的窗口、反向圆角、鼠标穿透、非激活焦点与动画未验证达标前，严禁提前开发 Inbox、AI 功能或其他扩展业务。
- **性能实事求是**：任何 CPU、内存、能耗与帧率数据均须以实际测量为准，不提前宣称性能结论。

---

## 前置步骤（已完成 / 独立提交）

- 修复 `CalendrTests/SettingsViewModelTests.swift` 中因未绑定 `MockDateProvider` Locale 导致宿主中文环境下失败的 4 个测试用例，验证全量基线测试 100% 通过后单独提交（`test(settings): ...`）。
- 维护独立私有 API 审计清单 [private-api-audit.md](file:///Users/lyf/Margin/docs/private-api-audit.md)。

---

## Phase 1 — 原生 Edge Dock 原型与核心窗口机制验证（模拟数据）

### 目标
用模拟数据构建并运行真正的 AppKit 原生三层悬浮面板原型，并**提前在 Phase 1 完成四项高风险窗口机制的真机验证**：
1. **透明区域鼠标穿透**（`ignoresMouseEvents` 与透明边距穿透）
2. **边缘唤醒**（`wake` / `approach` / `trigger` 触发逻辑与主键拖拽防误触）
3. **全局鼠标事件**（全局/局部移动监听策略及空闲唤醒机制）
4. **非激活面板焦点**（Peek/Rail 不抢占当前应用焦点，Bubble 仅在模拟文本输入时获焦且不激活主应用）

### 新增与修改文件规划
- **工程入口**（最小并行接入，不影响原有菜单栏流程）：
  - `Calendr/Main/AppDelegate.swift`：装配并持有 `EdgeDockController`（支持并行运行或开关控制）。
  - `Calendr/Package.swift` & `Calendr.xcodeproj/project.pbxproj`：纳入新增源文件。
- **纯函数几何与状态层**（`Calendr/EdgeDock/`，无 UI 依赖，可独立单测）：
  - `Geometry/EdgeDockMetrics.swift`：移植 `EDGE_DOCK_METRICS`（`railWidth = 64`、`shoulder = 28`、`railRadius = 20`、`padding = 4`、`cellHeight = 70`、`minCellHeight = 54`、`cellGap = 2`、`peekWidth = 10`、`peekLength = 88`、`handleWidth = 6`、`handleLength = 72`、`bubbleWidth = 280`、`bubbleTail = 12`、`bubbleNeck = 18`、`bubbleRadius = 18`、`bubbleGap = 4`、`screenMargin = 8`）与 `EDGE_DOCK_TIMING`（`140ms / 320ms / 70ms`）。
  - `Geometry/EdgeDockGeometry.swift`：纯函数布局计算（`cellLayout`、`railBounds`、`peekBounds`、`handleBounds`、`handleZones`、`triggerBounds`、`overshootBounds`、`cellAt`、`bubbleBounds`、`corridorBounds`）。
  - `Geometry/ScreenPlacement.swift`：`NSScreen.frame` / `visibleFrame`（AppKit 左下原点，支持负坐标多屏）与内部 Top-Left 坐标互转。
  - `Shapes/EdgeDockShapes.swift`：基于 `ARC = 0.448` 用 Core Graphics (`CGPath`) 实现 `PeekShape`、`RailShape`（上下反向圆角 Concave Shoulders + 开放描边 + 左右镜像）与 `BubbleShape`（宽颈连接尾 + 1pt 尖端内缩）。
  - `Controller/EdgeDockState.swift`：移植 `createEdgeDockIntent` 状态机（dwell 唤出、离开延迟、corridor 走廊保护、快速切换）。
- **AppKit 三层窗口与交互验证层**：
  - `Panels/EdgeDockPanel.swift`：`NSPanel` 基类（`[.borderless, .nonactivatingPanel]`、`isOpaque = false`、`backgroundColor = .clear`、`level = .floating`、`collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]`）。
  - `Panels/PeekPanel.swift`、`Panels/RailPanel.swift`、`Panels/BubblePanel.swift`：集成 `NSVisualEffectView`（`.active` + Retina `maskImage`）与 `CAShapeLayer` 描边；支持 `BubblePanel` 按需动态切换 `canBecomeKey` 用于测试输入焦点。
  - `Interaction/PointerTracker.swift`：早期原生指针跟踪与透明穿透控制器（验证 `ignoresMouseEvents` 动态切换、边缘全局鼠标感知、主键状态检测）。
  - `Interaction/FocusManager.swift`：分离“显示态 / 悬停态 / 键盘焦点态”，验证 Bubble 输入框获焦及 Esc 关闭后外部应用焦点不被破坏。
  - `Motion/EdgeDockAnimator.swift`：基础淡入淡出（150ms / 120ms）与状态切换协调。
  - `Controller/EdgeDockController.swift`：三层 Panel 生命周期与模拟数据调度。
  - `Views/RailView.swift`、`Views/EdgeDockCellViews.swift`、`Views/MockBubbleView.swift`：模拟 5 个模块（Date / Tasks / Events / Inbox / QuickAdd）与带模拟输入框的 Mock Bubble（用于验证非激活焦点）。
- **Phase 1 单元测试（`CalendrTests/EdgeDock/`）**：
  - `EdgeDockGeometryTests.swift`（布局、左右镜像、Bubble 边界与 `tailY` 钳制）
  - `ScreenPlacementTests.swift`（负坐标与多缩放率显示器坐标互转）
  - `EdgeDockShapesTests.swift`（路径闭合/开放描边、左右对称性）
  - `EdgeDockStateTests.swift`（dwell 唤出、corridor 防误关、快速切换）

### Phase 1 验收标准
- 透明 `NSPanel` 上下反向圆角自然连接屏幕边缘，Retina 显示清晰，无白边/黑边/锯齿/矩形背景泄露。
- 透明区域对后方应用（如浏览器/Xcode/终端）鼠标点击完全穿透；Peek 10pt 窗口仅在 Handle 区域接管指针。
- 鼠标移至屏幕边缘能稳定唤醒 Rail；切换至其他应用并点击 Peek/Rail/Bubble（含 Bubble 内模拟输入框输入文字、按 Esc 关闭）全程不意外激活 Calendr 设置窗口或打乱前台应用堆栈。
- 全部新增单测与现有测试通过，记录原型初步内存与 CPU 观测基线（仅作记录）。

---

## Phase 2 — 交互与视觉完善

### 目标
完善精细视觉、完整动效、左右拖拽停靠、多显示器热插拔与显示模式，使外壳体验达到可长期驻留水准。

### 核心任务
1. **动画与微交互完善（`Motion/EdgeDockAnimator.swift`）**：
   - 移植 `cardSpring.js` 闭式阻尼弹簧（`response = 0.5, damping = 0.86, 650ms`），Bubble 切换模块或高度变化时保持速度连续无跳变，并支持操作打断反向动画。
   - 实现 Peek 接近区放大动画（`6x72 -> 8x80`）及 Always 模式 `600ms` 展开动画（`unfurl`）。
   - 支持系统 **Reduce Motion**（`accessibilityDisplayShouldReduceMotion`），隐藏态自动停止任何持续动画。
   - 完善 `HoverIntent.swift`（首开 70ms 意图防抖，已展开状态格间 0ms 切换）。
2. **多停靠模式与多显示器适配**：
   - 实现左侧 / 右侧边缘拖拽停靠与垂直位置调节（`offset: 0.0...1.0`），拖拽离边时形变为胶囊态并支持吸附回边缘。
   - 响应 `NSApplication.didChangeScreenParametersNotification` 处理显示器热插拔、分辨率/缩放变更；屏幕高度不足时自动触发紧凑密度（`70pt -> 54pt`）。
   - 支持 **Auto-Hide（自动隐藏）**、**Always（常驻）** 两种核心模式，并评估实现基于公开窗口/菜单栏 API 的可选 **Always Except Full-Screen** 降级策略。
   - 校验 macOS &lt; 26 兼容路径（隐藏面板离屏停靠防止 Space 切换闪烁）及深浅色外观跟随。

### Phase 2 验收标准
- 鼠标在 Rail、桥接走廊、Bubble 间快速滑动、中断切换不闪烁、不误关。
- 左右停靠镜像正确，跨显示器拖拽与热插拔后布局不偏移。
- 隐藏状态无常驻定时器或动画功耗。

---

## Phase 3 — Calendr 业务接入（可用 MVP）

### 目标
将模拟数据替换为真实 Calendr RxSwift 数据流与 EventKit 服务，保持原有菜单栏入口并行工作且状态实时一致。

### 核心任务
1. **扩展 EventKit 服务与编辑器（最小必要改动）**：
   - 在 `CalendarServiceProvider.swift` 新增 `updateEvent(...)` 与 `updateReminder(...)`，保持仅使用公开 EventKit API（不扩展私有 `ReminderKit` KVC）。
   - 扩展 `EventEditorViewModel` / `ReminderEditorViewModel` 以支持编辑现有日程与提醒。
   - 补齐提醒事项拉取策略：明确区分**今日到期**（含已完成/未完成）、**逾期未完成**，并评估按需读取无截止日期提醒（不污染原有按天日历视图）。
2. **RxSwift 单一状态桥接（`Calendr/EdgeDock/ViewModels/`）**：
   - `EdgeDockViewModel.swift`：直接订阅共享的 `CalendarServiceProvider`、`DateProvider`、`CalendarListViewModel`、`SettingsViewModel`；将日期、今日任务统计、下一日程与列表投影为只读界面状态。
   - 若部分模块视图使用 SwiftUI + `NSHostingView`，通过轻量桥接对象只读接收来自 RxSwift 的状态快照与回调闭包，**不在 SwiftUI 层维护独立数据源**。
3. **业务模块落地**：
   - **Date Module**：显示今日公历、月份、星期及可选农历/节气（复用 `ChineseLunarDate` / `ChineseSolarTerm`）；Bubble 复用现有 `CalendarView` 月历组件与日期切换交互（不强制重写为 SwiftUI）。
   - **Tasks Module**：进度环（`done / total` 严格以**今日到期任务**为口径）+ 数字变化平滑动画；Bubble 独立分组展示今日任务与逾期任务，支持勾选完成、快速新建、改期与查看所属列表。
   - **Events Module**：显示今日剩余日程数、下一日程开始时间及倒计时；Bubble 复用或对接 `EventListViewModel` / `EventDetailsViewController` / `EventEditorViewController`，支持查看、新建、编辑日程及日历/全天/重复/提醒设置。
   - **Quick Add（基础版）**：Rail 底部紧凑入口支持新建任务、新建日程（Quick Capture 入口在 Phase 4 解锁），支持通过 `KeyboardShortcuts` 配置全局快捷键。
   - **Settings 集成**：在 `SettingsViewController` 新增 Edge Dock 设置页（启用开关、停靠边、显示模式、模块显隐、尺寸、快捷键）。
4. **Phase 3 测试**：
   - 跨天数据自动更新、时区与夏令时、全天/重复事件、今日任务统计口径、EventKit 权限拒绝降级、Calendr 原有全套测试回归。

### Phase 3 验收标准
- 原有菜单栏 Popover 与 Edge Dock 双入口共享同一套 EventKit 数据与设置，任一侧增删改勾选后另一侧即时同步。
- 全量测试通过，无回归问题，App 可作为日常日程与提醒边缘工作台使用。

---

## Phase 4 — Quick Capture 与本地 Inbox

### 目标
在 Edge Dock 核心交互与 Calendr 业务稳定运行后，建设独立于 EventKit 的本地速记 Inbox 与转任务/日程工作流（严格区分 Apple Notes，不通过 EventKit 访问 Apple Notes）。

### 核心任务
1. **数据层（`Calendr/QuickCapture/`）**：
   - `CaptureModel.swift`：支持临时文本、网页链接（URL 识别）、标签/待处理状态。
   - `CaptureStore.swift`：沙盒容器内 `Application Support/Margin/` 本地轻量持久化（如 JSON 或 SQLite/SwiftData），通过 RxSwift 暴露变化流。
2. **输入与列表交互**：
   - `CaptureView.swift`：全局快捷键或 Rail Quick Add 唤起紧凑输入面板，非激活面板获焦输入，回车即存、Esc 关闭。
   - `InboxCell.swift` & Inbox Bubble：列表展示、行内编辑、关键词搜索、删除。
3. **一键转化流转**：
   - 将 Inbox 记录转化为系统提醒事项（调用 `CalendarServiceProvider.createReminder`）或日历事件（调用 `createEvent` 或预填打开编辑器），并处理原记录保留或归档。
4. **Phase 4 测试**：Inbox 本地存储读写与异常恢复、搜索过滤、转换为任务/日程逻辑测试。

---

## Phase 5 — 产品化、性能实测与发布

### 目标
完成品牌标识、辅助功能完善、实机性能采集调优与签名发布流程。

### 核心任务
1. **品牌与资源合规**：
   - 更新 Margin 应用名称、图标（`AppIcon`）与本地化文案（遵守 `Localizable.strings` + `swiftgen` 规范）。
   - 确认包内与关于页完整保留 Calendr 与 Token Monitor 的 MIT License 版权声明。
2. **辅助功能与边界体验**：
   - 完善 EventKit 权限缺失时的模块降级视图与系统设置跳转。
   - 完善 VoiceOver Accessibility 标签、键盘操作顺序与 Reduce Motion 表现。
3. **实测性能采集与调优**（使用 Instruments / Activity Monitor 实测，严禁编造数据）：
   - 实测并记录以下 6 项数据：
     1. 冷启动耗时
     2. 收起态 / 常驻空闲态 CPU 占用
     3. 常驻内存与长时间运行内存波动（Leaks / Allocations 检查）
     4. Core Animation 帧率（Bubble 弹簧切换、Rail 展开/收起）
     5. 窗口唤出响应延迟
     6. 多显示器热插拔与高分辨率缩放下的表现
   - 针对实测热点消除隐藏态定时器、无效重绘或过度 `EKEventStore` 查询。
4. **最终验证与打包发布**：
   - 全量 `swift test` 与 Xcode Test Plan 通过。
   - 验证 `assemble.sh` / Xcode Archive、Hardened Runtime 签名、公证（Notarization）与最终使用说明文档。
