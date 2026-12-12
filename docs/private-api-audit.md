# Calendr 已有私有 API 与非公开机制独立审计清单

> 审计范围：`/Users/lyf/Margin/Calendr/` 全部源码（排除 `Mocks/` 与自动生成文件）
>
> 审计目的：落实“**Margin 新增代码仅使用公开 macOS API**”约束，对上游 Calendr 已存在的 KVC / 私有框架 / 未公开系统约定逐项登记、评估风险与降级边界，确保后续开发只复用现有服务接口、不扩散私有 API 依赖。

---

## 1. 审计总览

| 编号 | 所在文件与位置 | 机制 / 私有 API | 用途 | 风险等级 | Margin 处置策略 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **PA-01** | `Calendr/Providers/CalendarServiceProvider.swift#L823-L851`、`#L396-L410` | `ReminderKit.framework` 私有模型 KVC（`EKReminder.persistentObject.reminder`、`flagged`、`hashtags`、`attachments`、`REMURLAttachment`、`REMFileAttachment`、`REMImageAttachment`、`com.apple.reminderkit`） | 读取 Apple Reminders 的旗标、标签、URL 与附件元数据 | **高**（macOS 大版本升级可能改名或移除内部属性） | **保留隔离**：已在 `try? safeValue(forKey:)` 保护下优雅降级为 `false`/`[]`/`nil`。Margin Edge Dock 仅消费 `EventModel` 公开字段，禁止直接访问 `ReminderKit`。 |
| **PA-02** | `Calendr/Models/Attachment.swift#L16-L106` | `EKEvent.safeValue(forKey: "attachments")` 与 `EKAttachment` KVC（`URL`、`localURL`、`fileName`、`fileSize`、`fileURL`、`uti`），以及 Group Container 路径拼接（`group.com.apple.calendar/Attachments`、`group.com.apple.reminders/Container_v1/Files`） | 读取与打开日程/提醒附件 | **高**（EventKit 私有属性 + 固定容器子路径假设） | **保留隔离**：通过 `ExceptionCatcher` 安全降级为空数组；Margin 不扩展新附件 KVC 键，仅复用现有 `Attachment` 与 `Workspace` 打开能力。 |
| **PA-03** | `Calendr/Providers/CalendarServiceProvider.swift#L610-L615` | `EKParticipant.setValue(status.rawValue, forKey: "participantStatus")` | 在日历列表中直接接受/暂定/拒绝会议邀请 | **中**（EventKit 未公开可写 setter，未来系统或沙盒收紧可能失效） | **保留隔离**：仅在原有邀请回复入口保留，通过 `CalendarServiceProviding.changeEventStatus` 暴露；Edge Dock 后续若支持回复邀请，仅复用该方法并捕获失败。 |
| **PA-04** | `Calendr/Providers/CalendarServiceProvider.swift#L669-L675` | `EKCalendar.safeValue(forKey: "selfIdentityEmail")` | 读取日历账户关联邮箱（注释明确提醒事项调用会引发内存泄漏，已加 `allowedEntityTypes == .event` 守卫） | **中** | **保留隔离**：仅用于 `CalendarAccount.email` 展示，已安全降级为 `nil`。Margin 严禁在 `.reminder` 日历上调用。 |
| **PA-05** | `Calendr/Providers/ScreenProvider.swift#L73-L82` | `CGSessionCopyCurrentDictionary()` 读取 `"CGSSessionScreenIsLocked"`；监听分布式通知 `"com.apple.screenIsLocked"` / `"com.apple.screenIsUnlocked"` | 全屏提醒前判断锁屏状态 | **低-中**（CoreGraphics 公开函数，但键名与通知名非正式公开常量；注：本机实测 App Sandbox 下通常仍可读当前用户会话字典） | **保留并复用**：仅用于判断锁屏抑制全屏弹窗，若键缺失已安全降级为 `false`。 |
| **PA-06** | `Calendr/Main/AppResignFocus.swift#L33-L49` | `CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID)` 匹配 `kCGWindowOwnerName == "WindowManager"` | 用户关闭桌面图标时点击桌面使 Popover 失焦 | **低**（公开 CoreGraphics API，依赖系统进程名 `"WindowManager"` 字符串） | **保留并参考**：Margin 三层 `NSPanel` 本身优先依赖 `ignoresMouseEvents` 与 `FocusManager`；该逻辑仅在原有全局失焦机制内保留。 |
| **PA-07** | `Calendr/Settings/StatusItemPreferredPosition.swift#L13-L51` | 读写 `UserDefaults` 键 `"NSStatusItem Preferred Position <name>"` | 记忆隐藏后重新显示的状态栏图标位置 | **低**（AppKit `NSStatusItem` 内部持久化键，仅影响菜单栏图标排序） | **保留隔离**：仅作用于菜单栏 `NSStatusItem`，Edge Dock 不使用。 |
| **PA-08** | `Calendr/Extensions/NSObject+KVC.swift` + `Calendr/ObjC/ExceptionCatcher.m` | Objective-C `@try/@catch` 捕获 `NSUndefinedKeyException` 的通用 KVC 包装器 | 保护 PA-01 ~ PA-04 不崩溃 | **基础设施** | **严禁新增调用**：Margin 新增代码不得调用 `safeValue(forKey:)` 或 `setValue(_:forKey:)` 访问私有键。 |
| **PA-09** | `Calendr/Utils/Inspect.swift` | Objective-C Runtime 属性/Ivar/Method 打印工具（`#if DEBUG` 包裹） | 仅本地调试自检 | **无（仅 Debug 编译）** | 保持 `#if DEBUG` 隔离，禁止进入 Release 逻辑或 Margin 业务代码。 |

---

## 2. 对比 Token Monitor 的私有 API 禁用边界

参考项目 `token-monitor` 在 macOS 上使用了以下私有机制，**Margin 明确禁止引入**：

1. **禁止引入 `SkyLight.framework` / `SLSSpaceCreate` / `SLSAddWindowsToSpaces`**（原位于 `macosSpaceBehavior.js`）：
   - Margin 使用公开 `NSWindow.CollectionBehavior`（`.canJoinAllSpaces`、`.fullScreenAuxiliary`、`.stationary`、`.ignoresCycle`）。
2. **禁止引入 `SLSCopyManagedDisplaySpaces` / `CGSCopyManagedDisplaySpaces`**（原位于 `fullScreenProbe.js`）：
   - Margin 不读取 WindowServer 私有 Space Type；若未来实现 `alwaysExceptFullScreen`，仅使用公开 `CGWindowListCopyWindowInfo` / `NSScreen.visibleFrame` 启发式或系统公开 API。
3. **禁止引入 `_setPreventsActivation:`**（原位于 `macosSpaceBehavior.js`）：
   - Margin 原生使用 `NSPanel` + `.nonactivatingPanel`（与 `Popover.swift` 一致），无需私有窗口标记。
4. **禁止硬编码调用 `NSVisualEffectView` 未公开方法或私有 Glass 视图**：
   - Margin 使用公开 `NSVisualEffectView.maskImage` + `CAShapeLayer` 绘制轮廓描边与剪裁。

---

## 3. 工程执行守则

- **PR / Commit 门禁**：`Calendr/EdgeDock/` 与 `Calendr/QuickCapture/` 目录下禁止出现 `safeValue(forKey:)`、`dlopen`、`dlsym`、`NSClassFromString`、`SkyLight`、`ReminderKit` 或任何下划线前缀私有 Selector。
- **App Store / 公证兼容性提醒**：若未来目标包含 Mac App Store 审核，需在 Phase 5 前评估 PA-01 ~ PA-04 是否触发私有 API 静态扫描或功能裁剪开关（目前 Calendr 为 GitHub / Homebrew 直接分发 + Hardened Runtime / 公证模式）。
