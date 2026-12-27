# Margin 私有 API 与非公开机制审计清单

> 审计范围：`Calendr/` 全部源码（排除 `Mocks/` 与自动生成文件）
>
> 审计目的：落实“**Margin 新增代码仅使用公开 macOS API**”约束，对上游 Calendr 已存在且仍然保留的私有/半公开机制逐项登记，确保后续开发只隔离复用、不扩散私有 API 依赖。

---

## 1. 审计总览

| 编号 | 所在文件与位置 | 机制 / 私有 API | 用途 | 风险等级 | Margin 处置策略 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **PA-01** | 已移除 | `ReminderKit.framework` 私有模型 KVC | 读取 Apple Reminders 的旗标、标签、URL 与附件元数据 | 不适用 | **已退役**：`CalendarServiceProvider` 不再访问 `ReminderKit` 或私有 `EKReminder` 键。 |
| **PA-02** | `Calendr/Models/Attachment.swift:31-32` | Group Container 路径拼接（`group.com.apple.calendar/Attachments`、`group.com.apple.reminders/Container_v1/Files`） | 在已授权的容器目录中定位已知附件文件 | **低**（仅路径约定，无 KVC） | **部分保留**：`EKAttachment` KVC 已移除；当前只剩 Group Container 路径辅助，未扩展任何私有属性读取。 |
| **PA-03** | 已移除 | `EKParticipant.setValue(status.rawValue, forKey: "participantStatus")` | 直接接受/暂定/拒绝会议邀请 | 不适用 | **已退役**：邀请状态变更已改为公开 EventKit 路径或移除。 |
| **PA-04** | 已移除 | `EKCalendar.safeValue(forKey: "selfIdentityEmail")` | 读取日历账户关联邮箱 | 不适用 | **已退役**：不再通过私有 KVC 读取账户邮箱。 |
| **PA-05** | `Calendr/Providers/ScreenProvider.swift:77-85` | `CGSessionCopyCurrentDictionary()` 读取 `CGSSessionScreenIsLocked`；监听分布式通知 `com.apple.screenIsLocked` / `com.apple.screenIsUnlocked` | 全屏提醒前判断锁屏状态 | **低-中**（CoreGraphics 公开函数，但键名与通知名非正式公开常量） | **保留并复用**：仅用于判断锁屏抑制全屏弹窗，若键缺失安全降级为 `false`。 |
| **PA-06** | `Calendr/Main/AppResignFocus.swift:38-45` | `CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID)` 匹配 `kCGWindowOwnerName == "WindowManager"` | 用户关闭桌面图标时点击桌面使 Popover 失焦 | **低**（公开 CoreGraphics API，依赖系统进程名字符串） | **保留并参考**：仅在存在可见 Popover 时触发；Margin 三层 `NSPanel` 优先依赖 `ignoresMouseEvents` 与 `FocusManager`。 |
| **PA-07** | `Calendr/Settings/StatusItemPreferredPosition.swift:13-52` | 读写 `UserDefaults` 键 `NSStatusItem Preferred Position <name>` | 记忆隐藏后重新显示的状态栏图标位置 | **低**（AppKit 内部持久化键，仅影响菜单栏图标排序） | **保留隔离**：仅作用于菜单栏 `NSStatusItem`，Edge Dock 不使用。 |
| **PA-08** | 已移除 | `Calendr/Extensions/NSObject+KVC.swift` + `Calendr/ObjC/ExceptionCatcher.m` | 为私有 KVC 读取提供 `@try/@catch` 包装 | 不适用 | **已退役**：文件与调用均已移除；仓库中不得重新引入 `safeValue(forKey:)` 或 `setValue(_:forKey:)`。 |
| **PA-09** | 已移除 | `Calendr/Utils/Inspect.swift`（Objective-C Runtime 打印工具） | 历史本地调试工具 | 不适用 | **已退役**：无调用方，已从代码库移除。 |

---

## 2. 对比 Token Monitor 的私有 API 禁用边界

只读参考项目 `references/token-monitor` 在 macOS 上使用过以下私有机制，**Margin 明确禁止引入**：

1. **禁止引入 `SkyLight.framework` / `SLSSpaceCreate` / `SLSAddWindowsToSpaces`**：Margin 使用公开 `NSWindow.CollectionBehavior`。
2. **禁止引入 `SLSCopyManagedDisplaySpaces` / `CGSCopyManagedDisplaySpaces`**：Margin 不读取 WindowServer 私有 Space Type。
3. **禁止引入 `_setPreventsActivation:`**：Margin 使用 `NSPanel` + `.nonactivatingPanel`。
4. **禁止调用 `NSVisualEffectView` 未公开方法或私有 Glass 视图**：Margin 使用公开 `NSVisualEffectView.maskImage` 与 `CAShapeLayer`。

---

## 3. 工程执行守则

- **PR / Commit 门禁**：`ci-lint.sh` 对 `Calendr/`、`MarginCLI/` 与 `CalendrLauncher/`（含 `.swift`、`.m`、`.h`）扫描 `safeValue(forKey:)`、`setValue(_:forKey:)`、`dlopen`、`dlsym`、`NSClassFromString`、`NSSelectorFromString`、`Selector("_...")`、`perform(Selector(...))`、`SkyLight`、`ReminderKit`、`WKWebView` 与下划线前缀私有 Selector。
- **App Store / 公证兼容性提醒**：当前仅剩 PA-02 的公开容器路径辅助、PA-05/PA-06 的公开 CoreGraphics 用法与 PA-07 的 `UserDefaults` 键；若未来目标包含 Mac App Store 审核，应在发布前重新评估。
