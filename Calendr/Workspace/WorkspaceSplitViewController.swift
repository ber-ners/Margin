//
//  WorkspaceSplitViewController.swift
//  Calendr
//
//  2-column NSSplitViewController: Left Capture & Tasks sidebar + Right Time-Blocking Calendar.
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
    private var agentChatItem: NSSplitViewItem?
    private var agentChatViewController: AgentChatPanelViewController?
    private var agentChatToggleGeneration: UInt64 = 0
    private var isAnimatingAgentChatCollapse = false

    /// Real onboarding targets exposed to the interactive guide.
    var onboardingTaskInputView: NSView? { sidebarViewController.onboardingTaskInputView }
    var onboardingTimelineView: NSView? { calendarViewController.onboardingTimelineView }
    var onboardingAnalyticsView: NSView? { rightPane.onboardingAnalyticsView }
    /// Called after the right pane switches between calendar and analytics.
    var onAnalyticsVisibilityChanged: ((Bool) -> Void)?
    var isAnalyticsVisible: Bool { rightPane.isAnalyticsVisible }

    private let viewModel: WorkspaceViewModel
    private let disposeBag = DisposeBag()

    init(
        viewModel: WorkspaceViewModel,
        analyticsProvider: TimeAnalyticsProviding,
        agentChatCoordinator: AgentChatCoordinator? = nil
    ) {
        self.viewModel = viewModel
        self.sidebarViewController = WorkspaceLeftSidebarViewController(viewModel: viewModel)
        self.calendarViewController = WorkspaceCalendarViewController(viewModel: viewModel)
        let analyticsViewController = AnalyticsWorkspaceViewController(
            provider: analyticsProvider,
            dateProvider: viewModel.dateProvider,
            appearance: viewModel.workspaceAppearance
        )
        self.rightPane = WorkspaceRightPaneViewController(
            calendarViewController: calendarViewController,
            analyticsViewController: analyticsViewController
        )
        if let agentChatCoordinator {
            self.agentChatViewController = AgentChatPanelViewController(
                coordinator: agentChatCoordinator,
                workspaceAppearance: viewModel.workspaceAppearance,
                workspaceGlassOpacity: viewModel.workspaceGlassOpacity,
                initiallyExpanded: false
            )
        }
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
            let chatItem = NSSplitViewItem(viewController: agentChatViewController)
            chatItem.minimumThickness = 340
            chatItem.maximumThickness = 520
            chatItem.canCollapse = true
            chatItem.isCollapsed = true
            chatItem.holdingPriority = .defaultHigh
            addSplitViewItem(chatItem)
            self.agentChatItem = chatItem

            calendarViewController.setAgentChatAvailable(true)
            calendarViewController.onToggleAgentChat = { [weak self] in
                self?.toggleAgentChat()
            }
            agentChatViewController.onClose = { [weak self] in
                self?.setAgentChatVisible(false)
            }
            agentChatViewController.onRevealMarginEntry = { [weak self] entry in
                guard let self else { return }
                if entry.targetKind == "task",
                   let rawID = entry.targetUUID,
                   let uuid = UUID(uuidString: rawID) {
                    self.sidebarViewController.revealWorkspaceStarterTask(uuid)
                } else {
                    self.showCalendar()
                    let itemId: String? = entry.targetUUID.flatMap { raw in
                        if entry.targetKind == "block" { return "block:\(raw)" }
                        if entry.targetKind == "event" { return "event:\(raw)" }
                        return raw
                    }
                    self.calendarViewController.revealAgentTarget(id: itemId, date: entry.targetDate)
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
        guard let agentChatItem else { return }
        setAgentChatVisible(agentChatItem.isCollapsed)
    }

    func setAgentChatVisible(_ visible: Bool) {
        guard let agentChatItem else { return }
        let targetCollapsed = !visible
        guard agentChatItem.isCollapsed != targetCollapsed else { return }
        agentChatToggleGeneration &+= 1
        let generation = agentChatToggleGeneration
        if visible {
            isAnimatingAgentChatCollapse = false
            agentChatViewController?.setPanelExpanded(true)
        } else {
            isAnimatingAgentChatCollapse = true
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.2
            context.allowsImplicitAnimation = true
            agentChatItem.animator().isCollapsed = targetCollapsed
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.agentChatToggleGeneration == generation else { return }
                self.isAnimatingAgentChatCollapse = false
                if !visible, self.agentChatItem?.isCollapsed == true {
                    self.agentChatViewController?.setPanelExpanded(false)
                }
            }
        })
        calendarViewController.setAgentChatActive(visible, animated: true)
    }

    func setWorkspaceWindowVisible(_ visible: Bool) {
        agentChatViewController?.setHostWindowVisible(visible)
    }

    override func splitViewDidResizeSubviews(_ notification: Notification) {
        super.splitViewDidResizeSubviews(notification)
        guard let agentChatItem, !isAnimatingAgentChatCollapse else { return }
        agentChatViewController?.setPanelExpanded(!agentChatItem.isCollapsed)
        calendarViewController.setAgentChatActive(!agentChatItem.isCollapsed, animated: false)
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
