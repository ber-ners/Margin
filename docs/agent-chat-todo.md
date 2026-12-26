# Margin 内置 AI 助手（Agent Chat）重构与完善 TODO

> 对应工作树：`/Users/lyf/Margin-agent-chat`（分支 `feat/agent-chat`，不改动 `/Users/lyf/Margin` 的 `master` 主分支）。
>
> **目标**：把当前原型级的内置 CLI AI 侧边栏，打磨成**对齐 Margin Liquid Glass 视觉体系、具备成熟本地多 Agent 全部基本功**的原生 macOS 体验（复用本机 Claude / Codex / Antigravity 订阅，零 WebView，公开 macOS API）。
>
> **长任务执行约定**：
> 1. 严格按编号顺序（`T1 → T14`）逐项推进；每完成一项必须经过「编译通过 + 相关单测通过 + 真实行为/界面核验」后，才将该项勾选为 `[x]`。
> 2. 每完成一个独立任务，在 `feat/agent-chat` 上提交一条规范的英文 Conventional Commit，并同步更新本文件进度表。
> 3. 所有新增 UI 文案统一走 `Strings.*`（先改 `en.lproj`，同步 `zh-Hans.lproj`，执行 `SyncLocalizations.swift` + `swiftgen`）。
> 4. 严禁修改 `references/token-monitor`；严禁使用私有 API；严禁在聊天与驱动中接触用户账号密码或写入第三方 CLI 凭据文件。

---

## 进度总览

| 阶段 | 任务 | 状态 | 核心交付 |
| :--- | :--- | :---: | :--- |
| 阶段一｜底座修复 | T1. CLI 模型发现、登录探测与持久化缓存 | `[x]` | 彻底解决 Antigravity 模型消失与 Codex 强度不全 |
| 阶段一｜底座修复 | T2. 三家驱动真流式、思考流与动态时间注入 | `[x]` | Claude 真逐字流式、ACP 思考/计划/工具态完整透出 |
| 阶段一｜底座修复 | T3. 增量 JSONL 存储与草稿/历史持久化 | `[x]` | 移除 400 条硬截断、支持分页加载与草稿不丢 |
| 阶段二｜视觉与驾驶舱 | T4. 对齐 Margin `MarginTheme` 与 Liquid Glass | `[x]` | 消除割裂边框与色带，响应深浅色与玻璃透明度 |
| 阶段二｜视觉与驾驶舱 | T5. 一体化模型/强度/额度三栏 Popover | `[x]` | 消灭「双箭头」原生菜单，中文强度 + 额度圆环 |
| 阶段二｜视觉与驾驶舱 | T6. 原生 Composer 重做与权限模式开关 | `[x]` | 1～6 行平滑撑高、单槽位发送/停止、权限胶囊、快捷键 |
| 阶段三｜Agent 基本功 | T7. 完整原生 Markdown 渲染与消息交互 | `[x]` | 代码块/表格/列表/链接、复制/重试/编辑、防抢滚动 |
| 阶段三｜Agent 基本功 | T8. 思考卡片、精细工具步骤与实时计时状态栏 | `[x]` | 折叠思考流、步骤状态与耗时、快捷回复与自由输入 |
| 阶段三｜Agent 基本功 | T9. 附件支持（粘贴截图 / 拖拽图片与文件） | `[x]` | `⌘V` 贴图、拖拽 PDF/文件、气泡缩略图与大图预览 |
| 阶段三｜Agent 基本功 | T10. `/` 斜杠命令、Skills 与 `@` 上下文引用 | `[x]` | `/clear` `/plan` `/today` `/undo` + `@日程/清单` |
| 阶段三｜Agent 基本功 | T11. 实时额度监控与限流编排器 | `[x]` | 5h/周额度拉取、速率配色、自动等待或切备用模型 |
| 阶段三｜Agent 基本功 | T12. 会话管理升级（搜索 / 重命名 / 置顶） | `[x]` | 会话列表面板、实时搜索、时间分组、置顶归档 |
| 阶段四｜业务融合与收口 | T13. Margin 原生日程预览 / 变更卡片与联动 | `[x]` | 一键确认落块、一键撤销 `operationId`、跳转定位 |
| 阶段四｜业务融合与收口 | T14. Settings 集成、本地化与全套验收 | `[x]` | 设置页体检与策略配置、全量单测、`ci-lint` 绿灯 |

---

## 阶段一｜底层探测、流式与存储缺陷修复

### - [x] T1. 修复 CLI 模型发现、登录探测与持久化缓存
> 涉及文件：`Calendr/AgentChat/AgentEnvironment.swift`、`Calendr/AgentChat/AgentChatCoordinator.swift`、`CalendrTests/AgentChatTests.swift`

- [x] 将 `agy models` 超时从 5 秒提升至 20 秒，并落地磁盘缓存（`agent-chat/models-cache.json`）：启动时先瞬时读取缓存立即展示完整模型列表，再后台静默刷新；探测失败时保留旧缓存并按退避策略重试，彻底消除 Antigravity 模型列表消失问题。
- [x] 修复 `isAntigravityLoggedIn()`：按日志文件名内嵌时间戳 `YYYYMMDD_HHMMSS` 倒序检查（对齐 CatBox `usage.mjs`），同时兼容检测 `~/.gemini/antigravity-cli/antigravity-oauth-token` 与 `cache/acp-auth-state.json`。
- [x] 修复 `loadCodexCachedModels()`：补齐 `minimal`、`low`、`medium`、`high`、`xhigh`、`max`、`ultra`、`persistent` 等有效思考强度解析，不丢弃 `~/.codex/models_cache.json` 中真实能力。
- [x] 模型排序与版本名规范化（对齐 CatBox：按模型家族与档位排序，保留清晰可读名称）。
- [x] 持久化每个 Agent 上次选择的 `(model, effort)` 偏好与全局默认 Agent，切换回来自动还原，不再每次重置成空白默认。
- [x] **验收标准**：本机运行可立即显示 Antigravity 全部可用模型（Gemini Neon / Carbon / Helium / Hydrogen / Orchestrator / Claude 等）与 Codex 完整模型/强度；新增单元测试验证缓存命中、时间戳排序与 Codex 强度解析。

### - [x] T2. 修复三家驱动流式输出、思考流与动态时间注入
> 涉及文件：`Calendr/AgentChat/ClaudeDriver.swift`、`Calendr/AgentChat/AcpDriver.swift`、`Calendr/AgentChat/CodexDriver.swift`、`Calendr/AgentChat/AgentDriverProtocol.swift`、`Calendr/AgentChat/MarginToolBridge.swift`

- [x] 扩展 `AgentEvent` 事件词汇：支持思考流 `.thinking(text: String, append: Bool, key: Int)`、结构化工具生命周期 `.toolStep(id: String, title: String, detail: String?, status: ToolStepStatus, outputSummary: String?)`、计划进度 `.planUpdate([PlanStep])`。
- [x] 修复 `ClaudeDriver`：启动参数补充 `--include-partial-messages`，解析 `stream_event`（`content_block_start` / `content_block_delta` 中的 `text_delta` 与 `thinking_delta`），实现真正的逐字流式输出与思考过程捕获，并避免和最终 `assistant` 消息重复渲染。
- [x] 修复 `AcpDriver`：不再将 `agent_thought_chunk`、`plan` 和 `tool_call_update` 吞为 `.alive`，完整转发思考流、计划更新与工具状态（运行中 / 完成 / 失败）；修复未显式选择模型时切换 effort 被静默忽略的问题。
- [x] 增强 `CodexDriver`：透出 `reasoning` 思考事件以及 `commandExecution` / `fileChange` / `mcpToolCall` 的进行中与完成状态。
- [x] 修复 `MarginToolBridge`：避免只在进程启动时注入一次静态 `Current local time`，改为在每轮新消息中附带轻量实时时间锚点（或在跨小时/跨日时刷新）。
- [x] **验收标准**：三家驱动均有真流式输出、可区分思考流与正文、工具步骤带状态变化；补充驱动事件解析单测。

### - [x] T3. 升级本地会话存储与草稿/历史持久化
> 涉及文件：`Calendr/AgentChat/AgentTranscriptStore.swift`、`Calendr/AgentChat/AgentChatCoordinator.swift`、`CalendrTests/AgentChatTests.swift`

- [x] 升级 `AgentTranscriptStore` 为 JSONL 增量追加模式（`appendItem`）+ 必要时原子压缩，移除 400 条硬截断，支持按最近窗口载入并向上分页加载历史消息。
- [x] 扩展 `ChatMessageItem` 与 `AgentConversationMeta`（向后兼容旧 JSONL）：支持思考内容、结构化工具步骤数组（状态/耗时/详情）、附件元数据、Margin `operationId`、会话置顶标记（`isPinned`）与末条预览摘要。
- [x] 新增每会话独立草稿持久化（未发送文本 + 附件列表）及近期已发消息历史环持久化（供 `↑/↓` 翻查）。
- [x] **验收标准**：发送 500+ 条模拟消息不丢失早期历史且写入无主线程卡顿；重启应用后草稿与会话元数据完整恢复；单测全通过。

---

## 阶段二｜视觉体系重构与核心驾驶舱

### - [x] T4. 面板视觉全面接入 Margin `MarginTheme` 与 Liquid Glass 体系
> 涉及文件：`Calendr/AgentChat/AgentChatPanelViewController.swift`、`Calendr/Workspace/WorkspaceSplitViewController.swift`、`Calendr/Theme/MarginTheme.swift`

- [x] 将 `AgentChatPanelViewController` 容器接入 Margin 主题观察（响应系统深浅色、`WorkspaceAppearance` 的 Liquid Glass / 磨砂 / 实色模式、以及玻璃透明度变化），与左侧栏和日历画布浑然一体。
- [x] 移除生硬的 `Divider().opacity(0.45)`、过重灰框与底部割裂色带，改用 `MarginTheme.hairlineColor`、`nestedOverlay`、`primaryText` / `secondaryText` 与 `cardRimColors` 统一质感。
- [x] 重新打磨顶部栏（克制的图标按钮 hover 态、标题排版与对齐）及空态引导视图（更通透精致的欢迎区与可点击提示卡片）。
- [x] **验收标准**：分别在深色 Liquid Glass、浅色 Liquid Glass、实色深色三种模式下启动 `Margin Dev` 肉眼验收，侧边栏与主画布风格一致，无色带断层或低对比度文字。

### - [x] T5. 重做一体式模型 / 强度 / 额度三栏 Popover（替换底部原生 `Menu`）
> 涉及文件：`Calendr/AgentChat/AgentChatPanelViewController.swift`、新增 `Calendr/AgentChat/AgentModelPickerPopover.swift`

- [x] 彻底移除导致「双箭头」与样式剥离的 SwiftUI `Menu` + `.menuStyle(.borderlessButton)`，改用自定义胶囊按钮（带悬停态、单一下拉微标、当前 Agent 标识、模型简称、中文强度微标与紧凑额度指示环）。
- [x] 点击底部胶囊弹出原生 macOS 风格 Popover 三栏选卡（参考 CatBox `model-picker` 布局）：
  - 左栏：**Agent 列表**（状态指示 / 额度圆环 / 未登录角标）；
  - 中栏：**模型列表**（清晰版本名 + 对应模型额度环）；
  - 右栏：**思考强度**（全中文映射：`自动 / 最小 / 低 / 中 / 高 / 超高 / 最高 / 极致 / 持久`，英文界面自动走规范英文 `Auto / Minimal / Low / Medium / High / XHigh / Max / Ultra`，彻底杜绝中英混排和 `Xhigh`）；
  - 底部：**实时额度详情条**（5 小时 / 周剩余百分比 + 重置倒计时；未登录时直接提供「去登录」按钮）。
- [x] 切换 Agent 或模型后即时更新底部胶囊，且在当前对话正在生成时平滑排队等待本轮结束切换并清晰提示。
- [x] **验收标准**：截图核验底部栏无双箭头、无样式错位；Antigravity 与 Codex 均能在同一面板顺畅选择模型和中文思考强度。

### - [x] T6. 重做原生 Composer 输入区与权限模式开关
> 涉及文件：`Calendr/AgentChat/AgentChatPanelViewController.swift`、`Calendr/AgentChat/AgentChatCoordinator.swift`

- [x] 重构 `NativeChatComposerView`：根据 `NSTextView` 真实排版高度动态计算 `intrinsicContentSize` / SwiftUI 尺寸，默认单行紧凑（约 34pt），随输入平滑撑高至最多 6 行后再内部滚动；彻底修复占位符垂直对齐与顶部裁切问题。
- [x] 支持输入区顶部细分隔热区拖拽自定义高度（双击恢复自动撑高）。
- [x] 合并主动作按钮为单槽位：空闲/有文字时显示发送按钮；运行中且输入框为空时切换为克制的停止按钮；运行中输入新消息时支持排队/插话发送，并在输入框上方展示**可查看、可一键撤回的排队消息条**。
- [x] 底部工具栏增加显式**权限模式切换胶囊**（绑定 `coordinator.askBeforeAct`）：「确认前询问（安全）」与「自动执行」，切换有清晰图标与提示，且持久化用户偏好。
- [x] 补齐键盘体验：`Esc` 一键打断当前生成（不冲突中文输入法候选态）、`↑/↓` 在光标位于首/尾行时翻查历史输入并保留当前草稿、`Enter` 发送 / `Shift+Enter` 换行。
- [x] **验收标准**：中文拼音/五笔输入法选词回车不误发；单行输入高度紧凑美观、多行平滑增高；权限切换可即时影响下一次工具调用审批行为；`Esc` 与 `↑/↓` 交互顺滑。

---

## 阶段三｜Agent 必备核心体验补齐

### - [x] T7. 完整原生 Markdown 渲染与消息交互操作
> 涉及文件：`Calendr/AgentChat/AgentChatPanelViewController.swift`、新增 `Calendr/AgentChat/AgentMarkdownView.swift`

- [x] 替换 `.inlineOnlyPreservingWhitespace` 为块级原生 Markdown 渲染器（不引入 WebView）：
  - 标题（H1–H3 层级排版）、段落与紧凑行距；
  - 围栏代码块（带语言标识栏、等宽字体、横向滚动、**一键复制代码**按钮）；
  - GFM 表格（自适应列宽、表头强调、斑马纹/细分隔线）；
  - 有序/无序列表及多级嵌套、引用块（带复制按钮）、分割线；
  - 行内代码、粗斜体、删除线、可点击 `https://` 链接与本地文件路径（点击在 Finder 定位或打开）。
- [x] 为每条消息增加底部信息与悬停操作栏：相对/精确时间戳、AI 回复支持**一键复制全文**与**重新生成**、用户消息支持**复制**与**编辑重发**。
- [x] 修复滚动劫持：记录用户是否处于底部附近（80pt 内），仅在贴底时跟随流式输出；用户主动上滑看历史时绝不拉回，并浮现原生毛玻璃「回到底部」圆形按钮。
- [x] **验收标准**：发送包含标题、表格、Swift 代码块、嵌套列表和 URL 的复杂回复，渲染清晰美观、代码可一键复制、上滑阅读不被流式输出打断。

### - [x] T8. 思考过程卡片、精细工具步骤与实时计时状态栏
> 涉及文件：`Calendr/AgentChat/AgentChatPanelViewController.swift`、`Calendr/AgentChat/AgentChatCoordinator.swift`

- [x] 新增可折叠 **思考过程（Thinking）卡片**：推理时实时展示摘要与呼吸动效，完成后自动收起为一行（如 `已思考 6 秒`），点击随时展开阅读全文。
- [x] 升级工具执行流展示：支持分组折叠，展开后每步展示动作图标 + 清晰标签 + 状态徽标（运行中转圈 / 成功绿勾 / 失败红叉）+ 单步耗时，点击单步可展开查看参数或精简输出摘要。
- [x] 增加输入区上方实时运行状态栏：展示当前阶段、实时正计时（`0:00`）、正在执行的动作名称；超时/卡顿横幅区分「温和停止」与「强制重置会话」。
- [x] 升级提问 / 审批卡片：选择题支持单选一键发送、多选勾选提交、以及每题独立的「其他（自定义输入）」框；对 AI 回复末尾的“确认执行吗 / 选方案 A 还是 B”支持轻量快捷回复芯片。
- [x] **验收标准**：执行复杂排程任务时，能清晰看到思考过程、每一步 `marginctl` 工具调用的实时状态与耗时、以及底部准确计时。

### - [x] T9. 附件支持（粘贴截图 / 拖拽图片与文件）
> 涉及文件：`Calendr/AgentChat/AgentChatPanelViewController.swift`、`Calendr/AgentChat/AgentChatCoordinator.swift`、`Calendr/AgentChat/AgentTranscriptStore.swift`

- [x] 支持三种添加附件入口：在输入框 `⌘V` 粘贴剪贴板截图/图片/文件、点击底部 `+` 按钮唤起系统文件选择器、直接拖拽图片/PDF/文本文件到聊天面板。
- [x] 附件统一落盘到会话专属目录（`agent-chat/attachments/<conversationID>/`），输入框上方展示缩略图 / 文件类型徽章预览条并支持单项移除（带单文件体积护栏）。
- [x] 发送时自动将附件规范化路径注入消息体（兼容 Claude / Codex / Antigravity 所有本地 CLI 直接读取），并在用户气泡中以缩略图/文件卡片回显（隐藏冗长本地路径），点击图片支持原图放大预览。
- [x] **验收标准**：截图复制后在输入框直接 `⌘V`，能看到缩略图并发送给 AI 成功识别内容排入日程。

### - [x] T10. `/` 斜杠命令、Skills 技能面板与 `@` Margin 上下文引用
> 涉及文件：`Calendr/AgentChat/AgentChatPanelViewController.swift`、`Calendr/AgentChat/AgentChatCoordinator.swift`、`Calendr/AgentChat/MarginToolBridge.swift`

- [x] 输入框首字符输入 `/` 时浮现原生命令菜单（支持模糊过滤、`↑/↓/Enter/Tab/Esc` 键盘操作）：
  - 内置命令：`/clear`（清空并新开对话）、`/today`（总结今日日程与未完成任务）、`/plan`（智能规划今日剩余时间并先预览）、`/inbox`（整理收件箱待办优先级）、`/undo`（撤销最近一次 AI 写操作）；
  - 本机 Skills 发现（扫描 `~/.agents/skills`、`~/.claude/skills` 等目录），选中后在输入框上方显示可移除的 `/skill` 标签（Codex 自动适配 `$skill`）。
- [x] 输入 `@` 或点击底部上下文按钮弹出 Margin 上下文选择器：支持一键附加 `@今天日程`、`@收件箱`、`@本周专注统计`、`@当前选中清单`，发送时作为结构化上下文注入提示词。
- [x] **验收标准**：敲 `/` 与 `@` 均可全键盘流畅选定，标签可退格删除，命令执行与上下文注入生效。

### - [x] T11. 实时额度监控服务与限流编排器（QuotaMonitor & LimitOrchestrator）
> 涉及文件：新增 `Calendr/AgentChat/AgentQuotaService.swift`、新增 `Calendr/AgentChat/AgentLimitOrchestrator.swift`、`Calendr/AgentChat/AgentChatCoordinator.swift`

- [x] 实现原生 Swift `AgentQuotaService`（对齐 CatBox `usage.mjs`）：
  - Claude：`claude -p /usage --strict-mcp-config` 解析 5h / 周 / 模型独立周额度与重置时间；
  - Codex：短连接 `codex app-server` 调用 `account/rateLimits/read` 解析 primary/secondary 窗口（兼容令牌自动续期重试）；
  - Antigravity：`agy -p /usage` 解析分组额度 + 扫描近 24 小时日志中的 `QUOTA_EXHAUSTED` 记录；
  - 3 分钟 TTL 缓存、并发请求去重、失败保留旧缓存、超过 `resetAt` 自动失效刷新。
- [x] 实现原生 SwiftUI 双层额度圆环与进度条视图（外环 5 小时、内扇区每周、速率配色 + 时间刻度线 + 悬停 Tooltip）。
- [x] 实现 `AgentLimitOrchestrator`（对齐 CatBox `limits.mjs`）：支持三种可配置策略——`stop`（停下等待人工处理）、`wait`（按 `resetAt + 60s` 自动唤醒续跑，未知恢复时间指数退避）、`switch`（按备用模型优先级自动检查余量并无缝交接继续）；等待状态落盘持久化，重启后自动续接。
- [x] **验收标准**：三栏选卡与底部胶囊实时显示真实额度圆环和重置倒计时；单元测试覆盖各家额度文本解析、速率颜色计算与限流状态机。

### - [x] T12. 会话管理升级（搜索、重命名、置顶、归档）
> 涉及文件：`Calendr/AgentChat/AgentChatPanelViewController.swift`、`Calendr/AgentChat/AgentTranscriptStore.swift`、`Calendr/AgentChat/AgentChatCoordinator.swift`

- [x] 将顶部隐藏下拉菜单升级为独立的「历史会话」Popover / 列表抽屉：支持实时关键词搜索、按置顶 + 今天 / 本周 / 更早分组、展示每段会话的 Agent 微标、更新时间与末句预览。
- [x] 支持行内/右键重命名对话、置顶/取消置顶、一键新建、一键清空当前对话、以及带二次确认的删除。
- [x] **验收标准**：管理 20+ 条对话时可毫秒级检索切换，置顶与重命名重启后持久化保留。

---

## 阶段四｜Margin 深度业务融合与设置闭环

### - [x] T13. Margin 原生日程预览 / 变更卡片与工作台联动
> 涉及文件：`Calendr/AgentChat/AgentChatPanelViewController.swift`、`Calendr/AgentChat/MarginToolBridge.swift`、`Calendr/AgentChat/AgentChatCoordinator.swift`、`Calendr/Workspace/WorkspaceSplitViewController.swift`

- [x] 让 `MarginToolBridge` 旁路捕获内置 AI 调用 `marginctl` 产生的结构化 `plan preview`、新建/修改日程与任务结果及 `operationId`，回传给 `AgentChatCoordinator`。
- [x] 在对话流内渲染原生 Margin 业务卡片：
  - 规划预览卡：清晰列出建议新增/调整的时间块、起止时间、冲突警告，提供一键「确认应用」与「取消」按钮；
  - 写入结果卡：展示已落块的日程/任务摘要，提供一键「撤销此操作（Undo）」按钮（直调 `MarginAgentService` 撤销并实时更新卡片为已撤销状态）；
  - 点击卡片中的任务或时间块，直接在 Margin 主工作台日历时间轴或左侧清单中高亮定位。
- [x] **验收标准**：说“帮我规划今天剩下的日程”，先出现原生预览卡，点“确认应用”后右侧日历实时落块并显示可一键撤销的结果卡。

### - [x] T14. `Settings > Agent` 融合内置 AI 助手管理与全套发布级验收
> 涉及文件：`Calendr/Settings/AgentIntegrationSettingsViewController.swift`、`Calendr/Assets/en.lproj/Localizable.strings`、`Calendr/Assets/zh-Hans.lproj/Localizable.strings`、`Calendr/Constants/Strings.generated.swift`、`CalendrTests/AgentChatTests.swift`

- [x] 在「设置 → Agent」新增「内置 AI 助手」分区（与原有外部 IPC 清晰分隔）：
  - 本机已发现 CLI 体检表（Claude / Codex / Antigravity：路径、版本、登录状态、一键登录/重检）；
  - 默认权限策略（操作前确认 / 自动执行）、默认模型偏好；
  - 额度用完时的默认策略（停止 / 等恢复自动续跑 / 自动切备用模型）及备用模型排序配置。
- [x] 全量收口中英文文案：校验 `en.lproj` / `zh-Hans.lproj` / `Strings.generated.swift` 146 项 `agent_chat.*` 零遗漏，并通过 `plutil -lint` 校验（注：仓库基线 `Localizable.strings` 含 `/* Onboarding */` 块注释，未改动基线格式）。
- [x] 最终回归验收：
  - 运行完整 `xcodebuild ... -testPlan UnitTests test` 全部通过；
  - 运行 `bash utils/ci-lint.sh --commit-range master..HEAD` 通过；
  - 编译并启动新版 `Margin Dev` 进行完整端到端真机体验核验。
