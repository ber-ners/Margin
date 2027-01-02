//
//  WorkspaceSplitViewController.swift
//  Calendr
//
//  2-column NSSplitViewController: Left Capture & Tasks sidebar + Right Workspace
//  pane switching cleanly between Calendar, Time Analytics, and full-pane AI Assistant.
//

import AppKit
import RxSwift

final class WorkspaceSplitViewController: NSSplitViewController {

    // A starting frame only. A preferredContentSize constraint can override
    // AppKit's proposed content size while resizing or entering full screen.
    static let initialSize = NSSize(width: 1120, height: 720)

    let sidebarViewController: WorkspaceLeftSidebarViewController
    let calendarViewController: WorkspaceCalendarViewController
    private let rightPane: WorkspaceRightPaneViewController
    private var agentChatViewController: AgentChatPanelViewController?
    private let agentChatCoordinator: AgentChatCoordinator?

    /// Real onboarding targets exposed to the interactive guide.
    var onboardingTaskInputView: NSView? { sidebarViewController.onboardingTaskInputView }
    var onboardingTimelineView: NSView? { calendarViewController.onboardingTimelineView }
    var onboardingAnalyticsView: NSView? { rightPane.onboardingAnalyticsView }
    /// Called after the right pane switches between calendar and analytics.
    var onAnalyticsVisibilityChanged: ((Bool) -> Void)?
    var isAnalyticsVisible: Bool { rightPane.isAnalyticsVisible }
    var isAgentChatVisible: Bool { rightPane.isAgentChatVisible }
    var isAgentChatHistorySidebarOpen: Bool { agentChatViewController?.isHistorySidebarOpen ?? false }

    private let viewModel: WorkspaceViewModel
    private let disposeBag = DisposeBag()

    init(
        viewModel: WorkspaceViewModel,
        analyticsProvider: TimeAnalyticsProviding,
        agentChatCoordinator: AgentChatCoordinator? = nil
    ) {
        self.viewModel = viewModel
        self.agentChatCoordinator = agentChatCoordinator
        self.sidebarViewController = WorkspaceLeftSidebarViewController(viewModel: viewModel)
        self.calendarViewController = WorkspaceCalendarViewController(viewModel: viewModel)
        let analyticsViewController = AnalyticsWorkspaceViewController(
            provider: analyticsProvider,
            dateProvider: viewModel.dateProvider,
            appearance: viewModel.workspaceAppearance
        )
        let agentChatVC = agentChatCoordinator.map {
            AgentChatPanelViewController(
                coordinator: $0,
                workspaceAppearance: viewModel.workspaceAppearance,
                workspaceGlassOpacity: viewModel.workspaceGlassOpacity,
                initiallyExpanded: false,
                usesExternalToolbarHeader: true
            )
        }
        self.agentChatViewController = agentChatVC
        self.rightPane = WorkspaceRightPaneViewController(
            calendarViewController: calendarViewController,
            analyticsViewController: analyticsViewController,
            agentChatViewController: agentChatVC
        )
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let split = BorderlessSplitView(frame: NSRect(origin: .zero, size: Self.initialSize))
        split.dividerStyle = .thin
        split.isVertical = true
        splitView = split
        view = split
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        let sidebarItem = NSSplitViewItem(viewController: sidebarViewController)
        sidebarItem.minimumThickness = 250
        sidebarItem.maximumThickness = 340
        sidebarItem.canCollapse = true
        sidebarItem.holdingPriority = .defaultHigh

        let calendarItem = NSSplitViewItem(viewController: rightPane)
        calendarItem.minimumThickness = 600
        calendarItem.holdingPriority = .defaultLow

        sidebarViewController.onRevealSession = { [weak self] block in
            guard let self else { return }
            self.showCalendar()
            self.calendarViewController.revealSession(block)
        }

        addSplitViewItem(sidebarItem)
        addSplitViewItem(calendarItem)

        if let agentChatViewController {
            agentChatViewController.onOpenAnalytics = { [weak self] period in
                self?.showAnalytics(period: period)
            }
            agentChatViewController.onRevealMarginEntry = { [weak self] entry in
                guard let self else { return }
                if entry.targetKind == "task",
                   let rawID = entry.targetUUID,
                   let uuid = UUID(uuidString: rawID) {
                    self.sidebarViewController.revealTask(uuid)
                } else {
                    self.showCalendar()
                    let itemId: String? = entry.targetUUID.flatMap { raw in
                        if entry.targetKind == "block" { return "tb:\(raw)" }
                        if entry.targetKind == "event" { return "ev:\(raw)" }
                        return raw
                    }
                    self.calendarViewController.revealAgentTarget(id: itemId, date: entry.targetDate)
                }
            }
            sidebarViewController.onAskAI = { [weak self] task, resume in
                guard let self else { return }
                let list = self.sidebarViewController.currentLists.first { $0.id == task.listId }
                let entity = AgentMentionEntity(
                    kind: .task,
                    id: task.id,
                    title: task.title,
                    colorHex: list?.colorHex,
                    subtitle: list?.title,
                    hasNotes: !(task.notes?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true),
                    isCompleted: task.isCompleted
                )
                self.openAgentChat(with: entity, resume: resume)
            }
            calendarViewController.onAskAI = { [weak self] item, resume in
                guard let self else { return }
                let entity: AgentMentionEntity?
                switch item {
                case .timeBlock(let block):
                    let list = self.sidebarViewController.currentLists.first { $0.id == block.listId }
                    entity = AgentMentionEntity(
                        kind: .task,
                        id: block.taskId,
                        title: block.title,
                        colorHex: list?.colorHex,
                        subtitle: WorkspaceViewModel.formattedTimeRange(
                            start: block.startDate,
                            end: block.endDate,
                            calendar: self.viewModel.dateProvider.calendar
                        ),
                        hasNotes: !(block.notes?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true),
                        isCompleted: block.isCompleted
                    )
                case .event(let event):
                    let formatter = DateFormatter()
                    formatter.dateFormat = "MM-dd HH:mm"
                    entity = AgentMentionEntity(
                        kind: .event,
                        id: event.id,
                        title: event.title,
                        colorHex: nil,
                        subtitle: formatter.string(from: event.startDate),
                        hasNotes: !(event.notes?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true),
                        isCompleted: false
                    )
                case .focusSession:
                    entity = nil
                }
                if let entity {
                    self.openAgentChat(with: entity, resume: resume)
                }
            }
        }
        calendarViewController.sidebarDropTarget = sidebarViewController.view

        splitView.setPosition(280, ofDividerAt: 0)

        setUpWindowBorder()
        installPersistenceErrorAlertIfStandalone()

        rightPane.onVisibilityChanged = { [weak self] visible in
            self?.onAnalyticsVisibilityChanged?(visible)
        }
    }

    func showAnalytics(period: AnalyticsPeriod) {
        rightPane.showFocusAnalytics(period: period)
    }

    func showCalendar() {
        rightPane.show(.calendar)
    }

    func toggleAgentChat() {
        rightPane.toggleAgentChat()
    }

    func setAgentChatVisible(_ visible: Bool) {
        rightPane.setAgentChatVisible(visible)
    }

    func openAgentChat(with entity: AgentMentionEntity, resume: Bool = false) {
        guard let coordinator = agentChatCoordinator else { return }
        if resume {
            setAgentChatVisible(true)
            coordinator.triggerResumeForWorkspaceEntity(entity)
        } else {
            coordinator.stageWorkspaceEntityInComposer(entity)
            setAgentChatVisible(true)
        }
    }

    func toggleAgentChatHistorySidebar() {
        rightPane.toggleAgentChatHistorySidebar()
    }

    func setHostWindowVisible(_ visible: Bool) {
        rightPane.setHostWindowVisible(visible)
    }

    func setWorkspaceWindowVisible(_ visible: Bool) {
        setHostWindowVisible(visible)
    }

    private func setUpWindowBorder() {
        guard let split = splitView as? BorderlessSplitView else { return }
        split.wantsLayer = true
        split.layer?.cornerRadius = 12

        split.onAppearanceChanged = { [weak self, weak split] in
            self?.applyWindowBorder(to: split)
        }
        viewModel.workspaceAppearance
            .distinctUntilChanged()
            .subscribe(onNext: { [weak self, weak split] mode in
                MarginTheme.workspaceAppearance = mode
                self?.applyWindowBorder(to: split)
            })
            .disposed(by: disposeBag)
        applyWindowBorder(to: split)
    }

    /// A window controller owns the alert when present. Standalone previews
    /// simply log the failure; no modal sheet runs in headless unit tests.
    private func installPersistenceErrorAlertIfStandalone() {
        viewModel.persistenceErrors
            .observe(on: MainScheduler.instance)
            .subscribe(onNext: { error in
                NSLog("Margin workspace persistence error: %@", error.localizedDescription)
            })
            .disposed(by: disposeBag)
    }

    private func applyWindowBorder(to split: BorderlessSplitView?) {
        guard let split, let layer = split.layer else { return }
        let isDark = MarginTheme.isDark(view.effectiveAppearance)
        let solid = MarginTheme.workspaceAppearance == .opaque
        layer.borderWidth = solid ? 1 : 0
        layer.borderColor = MarginTheme.windowBorder(isDark: isDark).cgColor
    }
}

/// Removes AppKit's default 1pt divider line so the sidebar's floating glass
/// card and the calendar's frosted surface meet without a dark vertical seam.
private final class BorderlessSplitView: NSSplitView {
    var onAppearanceChanged: (() -> Void)?

    override var dividerThickness: CGFloat { 0 }
    override var dividerColor: NSColor { .clear }
    override func drawDivider(in rect: NSRect) {}

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onAppearanceChanged?()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChanged?()
    }
}
