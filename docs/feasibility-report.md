# Margin 可行性报告与 Phase 0 源码审计

> 生成日期：2026-12-12（已按正式确认的技术路线与工程约束修订）
>
> 适用范围：Phase 0 源码审计与技术可行性评估（基于实际克隆仓库与本机工具链实测）
>
> 关联文档：[implementation-phases.md](file:///Users/lyf/Margin/docs/implementation-phases.md) · [private-api-audit.md](file:///Users/lyf/Margin/docs/private-api-audit.md)

---

## 1. 已确认技术路线与工程约束

### 1.1 正式技术路线
- **AppKit 为核心，SwiftUI 按需使用**：窗口、屏幕管理、鼠标事件、焦点控制由 AppKit 承担；适合声明式构建的新局部组件按需使用 SwiftUI + `NSHostingView`。
- **三层原生悬浮窗口**：使用独立 `NSPanel` 实现 `Peek`、`Rail`、`Bubble`。
- **异形轮廓与精细动画**：使用 Core Graphics（`CGPath` / `NSBezierPath`）实现 Token Monitor 式反向圆角与宽颈气泡轮廓，使用 Core Animation 与 AppKit 动画系统实现精细动画。
- **架构与资产保留**：保留 Calendr 原有 **MVVM + RxSwift** 架构、EventKit 数据服务及原有 AppKit / SwiftUI 组件。
- **纯净原生栈**：不引入 Electron、WebView（`WKWebView`）或外部后端服务。

### 1.2 补充工程约束
1. **不重写既有 UI**：不强制将 Calendr 原有 AppKit 组件重写为 SwiftUI。
2. **单一响应式状态源**：业务数据统一由 RxSwift 管理，SwiftUI 视图仅通过只读适配状态消费界面所需数据，避免维护重复状态源。
3. **基线测试优先清零**：优先修复 4 个因宿主 Locale 导致失败的 `SettingsViewModelTests` 用例，并作为独立 Commit 提交。
4. **Phase 1 前置核心验证**：在 Phase 1 模拟原型阶段即提前验证透明区域鼠标穿透、边缘唤醒、全局鼠标事件与非激活面板焦点控制。
5. **公开 API 与私有 API 隔离**：新增代码仅使用公开 macOS API；Calendr 既有私有 API 登记在独立审计清单 [private-api-audit.md](file:///Users/lyf/Margin/docs/private-api-audit.md)，只隔离复用、不扩散新增。
6. **性能数据实测原则**：原生实现的 CPU、内存、能耗及动画性能必须经过 Instruments / Activity Monitor 实测，未实测前不得提前宣称性能优势或承诺固定指标。
7. **参考仓库只读**：严禁修改 `/Users/lyf/Margin/references/token-monitor` 参考仓库。
8. **阶段范围冻结**：在原生窗口、反向圆角、鼠标交互与动画通过验证前，不提前开发 Inbox、AI 功能或其他扩展业务。

---

## 2. 仓库状态与基线环境

### 2.1 工作区目录布局
- **主工程**：`/Users/lyf/Margin`（MIT License，Copyright (c) 2021 Carlos César Neves Enumo）
- **UI 与交互参考**：`/Users/lyf/Margin/references/token-monitor`（MIT License，Copyright (c) 2026 Javis，独立只读参考目录，`--depth 1` 浅克隆）

> 分发与关于页需保留两个原始项目的版权声明与 MIT License。

### 2.2 本地构建与测试基线
- **实测环境**：macOS 26.6（Build `25G72`）、Xcode `27.2`（`27B52`）、Swift `6.4.2`（`arm64-apple-macosx26.0`）。
- **工程目标**：`Package.swift` 为 `swift-tools-version: 6.3`、`.macOS(.v15)`、`swiftLanguageModes: [.v5]`；`Calendr.xcodeproj` 中 `MACOSX_DEPLOYMENT_TARGET = 15.0`。
- **现有依赖**：`RxSwift` / `RxCocoa`、`KeyboardShortcuts`、`swift-collections`、`swift-clocks`、`sentry-cocoa`、`ZIPFoundation`。
- **初始基线测试诊断**：
  - 首次运行 `swift test`：49 个套件共 812 个测试，808 个通过，4 个失败（7 个 assertion），均位于 `SettingsViewModelTests`（`testChangeFullScreenEventAlertRange`、`testEventStatusItemCheckRangeZero_shouldDisplay30min`、`testChangeFutureEventsDays`、`testChangeEventStatusItemCheckRange`）。
  - 根因：`MockDateProvider()` 默认使用 `Calendar.gregorian`（未绑定 `locale`），导致 `DateComponentsFormatter` 回退到宿主中文 Locale（输出 `"in 5分钟"` 等），而测试断言英文字符串（`"in 5 minutes"` 等）。
  - 处置：在 `SettingsViewModelTests` 为 `MockDateProvider` 显式注入 `en_US` Locale（与同文件 `testDateFormatOptions` 等用例做法一致），已于 commit `3fe8e48` 单独提交修复；修复后复测 `swift test` **49 个套件 812 个测试全部通过（812/812）**。

---

## 3. 核心源码审计结论

### 3.1 Calendr 主工程审计
- **生命周期与窗口基础**：
  - `AppDelegate` 组装服务并初始化 `MainViewController`，同时调用 `setUpEditShortcuts()`（隐藏 `mainMenu` 支持文本框剪贴板快捷键）与 `setUpResignFocus()`。
  - `Calendr/Components/Popover.swift` 中的 `PopoverWindow: NSPanel` 已采用 `[.borderless, .nonactivatingPanel]` 与 `NSVisualEffectView.maskImage`，为三层面板提供了直接可参照的工程范式。
- **EventKit 数据流与业务缺口（Phase 3 补齐）**：
  - `CalendarServiceProvider` 单例持有 `EKEventStore`，监听 `EKEventStoreChanged` 与 60s 定时刷新。
  - 已有写接口：`createEvent`、`createReminder`、`completeReminder`、`rescheduleReminder`、`changeEventStatus`、`deleteEvent`。
  - **已发现缺口**：
    1. 缺少 `updateEvent` / `updateReminder`，现有 `EventEditorViewModel` / `ReminderEditorViewModel` 仅支持新建。
    2. `EventModel.init?(from reminder:)` 要求 `dueDateComponents` 非空，无截止日期（undated）提醒会被过滤。
    3. 中文农历/节气已内置于 `Calendr/Calendar/Plugins/Chinese/CalendarCellPlugin+Chinese.swift`，Date Module 可直接复用。
    4. `EventTitleParser` 仅支持英文和捷克语，中文解析按规划留待后续独立任务。
- **私有 API 审计**：
  - 经全仓排查，Calendr 存在 `PA-01` ~ `PA-09` 共 9 处既有私有/半公开机制（主要集中在 `ReminderKit` KVC、`EKAttachment` KVC、`EKParticipant` KVC、`EKCalendar.selfIdentityEmail`），均已登记于 [private-api-audit.md](file:///Users/lyf/Margin/docs/private-api-audit.md)。Margin 新增模块严禁新增或扩散私有 API 调用。

### 3.2 Token Monitor Edge Dock 审计
- **三层表面架构**（`src/electron/edgeDock/controller.js`）：`peek`、`rail`、`bubble` 三个独立窗口，常驻内存并通过透明度淡入淡出切换可见性（`150ms / 120ms`），避免重复 `orderOut/orderFront` 导致旧帧闪现；在 Darwin &lt; 25（macOS &lt; 26）上将隐藏表面停靠至屏幕外（`parkedCardBounds`）规避 Space 切换闪烁。
- **几何与状态机**（`src/electron/edgeDock/geometry.js`）：
  - 核心尺寸：`railWidth = 64`、`shoulder = 28`、`railRadius = 20`、`padding = 4`、`cellHeight = 70`、`minCellHeight = 54`、`cellGap = 2`、`peekWidth = 10`（规避 AppKit 最小窗口宽度钳制）、`peekLength = 88`、`handleWidth = 6`、`handleLength = 72`、`handleNearWidth = 8`、`handleNearLength = 80`、`wakeDepth = 24`、`approachDepth = 48`、`bubbleWidth = 280`、`bubbleTail = 12`、`bubbleNeck = 18`、`bubbleRadius = 18`、`bubbleGap = 4`、`screenMargin = 8`。
  - 交互时序：`revealDelay = 140ms`（`inPeek` 时 `60ms`）、`hideDelay = 320ms`、`bubbleDelay = 70ms`。
  - 状态机护栏：`edgeDockCorridorBounds` 保护 Rail→Bubble 过渡走廊；`inWake` 过滤鼠标主键按住状态，防止拖拽滚动条误触发；`overshootDepth = 24` 容忍多屏交界鼠标轻微越界。
- **路径与动效**（`shapes.js` / `cardSpring.js`）：
  - `ARC = 0.448` 三次贝塞尔曲线；`open: true` 时跳过屏幕贴边闭合边以消除多余描边；左右停靠通过 `mirrorX` 镜像；`bubbleCommands` 尾部尖端内缩 `1pt` 防止窗口边缘裁缺。
  - Bubble 切换采用闭式阻尼弹簧（`response = 0.5, damping = 0.86, 650ms`），打断重定向时保留当前速度。

---

## 4. 技术可行性与公开 API 边界

**结论：采用 AppKit 核心 + NSPanel + Core Graphics + Core Animation + RxSwift 的技术路线完全可行。** 原生 `NSPanel` 与 `NSVisualEffectView.maskImage` 均为公开稳定的 AppKit 接口，无需复刻 Token Monitor 在 Electron 中使用的 `koffi` C 桥接、JS 扫描线光栅化器与私有 `_setPreventsActivation:`。

同时，必须明确以下公开 API 边界与应对策略：

| 技术项 | Token Monitor 做法 | Margin 公开 API 方案与约束 |
| :--- | :--- | :--- |
| **非激活面板与键盘焦点** | 私有 `_setPreventsActivation:` | 公开 `NSPanel` + `[.borderless, .nonactivatingPanel]`。`PeekPanel` / `RailPanel` 固定 `canBecomeKey = false`；`BubblePanel` 仅在显式需要输入（如编辑器/搜索/输入框聚焦）时临时允许 `canBecomeKey = true` 并 `makeKeyAndOrderFront(nil)`，不激活 `NSApp`，失焦或 Esc 关闭后归还焦点。 |
| **反向圆角毛玻璃材质** | JS 栅格化 + 运行时 `setMaskImage:` | 公开 `NSVisualEffectView`（`.active`）+ `maskImage`（基于 `CGPath`/`NSBezierPath` 按 `backingScaleFactor` 栅格化生成的 `NSImage`）+ `CAShapeLayer` 轮廓描边，保证背景、材质与边框共用单一几何路径。 |
| **透明区域穿透与全局鼠标** | `setIgnoreMouseEvents(true, { forward: true })` + 定时轮询 | 公开 `NSPanel.ignoresMouseEvents` + `NSTrackingArea` + 按需 `NSEvent` 全局/局部监听与指针状态机。需在 **Phase 1 提前实测验证** 透明边距穿透、边缘唤醒与拖拽不丢帧的协同行为。 |
| **坐标系与多屏负坐标** | 全局 Top-Left（Y 向下） | `EdgeDockGeometry` 内部统一使用“目标屏幕局部 Top-Left 逻辑点”（纯函数可单测）；`ScreenPlacement` 负责与 `NSScreen.frame` / `visibleFrame`（左下原点、含负坐标）双向映射；形变绘制视图可设 `isFlipped = true`。 |
| **跨 Space 固定** | 私有 `SkyLight.framework` 建独立 Space | 遵守“新增代码仅使用公开 API”约束，使用公开 `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]`。三指滑动切换 Space 动画期间可能短暂伴随桌面过渡，属公开 API 固有行为，需在文档与验收中明确接受该近似表现。 |
| **全屏应用探测（`alwaysExceptFullScreen`）** | 私有 `SLSCopyManagedDisplaySpaces` | 不引入 SkyLight 私有接口。若提供“全屏时自动退回自动隐藏”，优先使用公开 `CGWindowListCopyWindowInfo(.optionOnScreenOnly)` 与 `NSScreen.visibleFrame == frame` 的低频启发式判断，并在 Phase 2 实测可靠性；`autoHide` 与 `always` 作为基础可靠模式。 |
| **状态源与组件复用** | JS 渲染层独立维护状态 | 严格保持 **RxSwift 单一业务状态源**：原有 `MainViewController` / 菜单栏与 Edge Dock 共享同一套 `CalendarServiceProvider` / `DateProvider` / `SettingsViewModel`；新 SwiftUI 视图通过轻量化适配层只读订阅 RxSwift 输出并回传用户意图，不各自维护第二份日历或提醒缓存。 |
| **性能与功耗** | JS `40ms/90ms` 轮询 | 原生版本在空闲/收起/展开态下的实际 CPU、内存、能耗与帧率**不在文档中预设优势结论**，统一纳入 Phase 1 初测与 Phase 5 Instruments 实测报告。 |

---

## 5. 代码处置清单

- **直接保留复用**：`CalendarServiceProvider`（读/建/完成/改期/删/改状态）、`DateProvider`、`ScreenProvider`、`LocalStorageProvider`、`Workspace`、`CalendarView` / `CalendarViewModel`、`ChineseCalendarCellPlugin`、`EventListView` / `EventListViewModel`、`EventDetailsViewController`、`EventEditorViewController`、`ReminderEditorViewController`、`KeyboardShortcuts`、`AppEditShortcuts`、`AppResignFocus`。
- **小幅适配扩展**：`AppDelegate.swift`（装配 `EdgeDockController`）、`SettingsViewModel.swift` / `SettingsViewController.swift` / `LocalStoragePrefs.swift`（Edge Dock 设置）、`CalendarServiceProvider.swift`（Phase 3 补 `updateEvent` / `updateReminder` 与可选无日期提醒查询）。
- **算法移植与全新模块**：`Calendr/EdgeDock/`（`Geometry`、`Shapes`、`Panels`、`Interaction`、`Motion`、`Controller`、`ViewModels`、`Views`）、`Calendr/QuickCapture/`（Phase 4）。
