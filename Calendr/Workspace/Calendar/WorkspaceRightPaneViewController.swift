//
//  WorkspaceRightPaneViewController.swift
//  Calendr
//
//  Hosts the Calendar, Time Analytics, and full-pane AI Assistant workspaces in
//  the right split column. Calendar and Analytics stay alive so scroll position,
//  date, mode and selection survive every round trip; AI lazily mounts/unmounts
//  its SwiftUI tree while hidden to keep idle overhead near zero.
//  Public macOS APIs only.
//

import AppKit

final class WorkspaceRightPaneViewController: NSViewController {

    enum Pane: Int { case calendar = 0, analytics = 1, agentChat = 2 }

    let calendarViewController: WorkspaceCalendarViewController
    private let analyticsViewController: AnalyticsWorkspaceViewController
    private let agentChatViewController: AgentChatPanelViewController?
    private var current: Pane = .calendar

    /// The real time-analytics view (only meaningful while its pane is visible).
    var onboardingAnalyticsView: NSView? {
        isAnalyticsVisible ? analyticsViewController.view : nil
    }
    var isAnalyticsVisible: Bool { current == .analytics }
    var isAgentChatVisible: Bool { current == .agentChat }
    var currentPane: Pane { current }
    /// Fired whenever the right pane enters or leaves analytics.
    var onVisibilityChanged: ((Bool) -> Void)?

    private let paneMotion = MotionRunner()
    private var isHostWindowVisible = true

    init(
        calendarViewController: WorkspaceCalendarViewController,
        analyticsViewController: AnalyticsWorkspaceViewController,
        agentChatViewController: AgentChatPanelViewController? = nil
    ) {
        self.calendarViewController = calendarViewController
        self.analyticsViewController = analyticsViewController
        self.agentChatViewController = agentChatViewController
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        view = NSView()
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        addChild(calendarViewController)
        addChild(analyticsViewController)

        calendarViewController.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(calendarViewController.view)
        NSLayoutConstraint.activate([
            calendarViewController.view.topAnchor.constraint(equalTo: view.topAnchor),
            calendarViewController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            calendarViewController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            calendarViewController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        analyticsViewController.view.wantsLayer = true
        analyticsViewController.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(analyticsViewController.view)
        NSLayoutConstraint.activate([
            analyticsViewController.view.topAnchor.constraint(equalTo: view.topAnchor, constant: 52),
            analyticsViewController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            analyticsViewController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            analyticsViewController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        if let agentChatViewController {
            addChild(agentChatViewController)

            agentChatViewController.view.wantsLayer = true
            agentChatViewController.view.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(agentChatViewController.view)
            NSLayoutConstraint.activate([
                agentChatViewController.view.topAnchor.constraint(equalTo: view.topAnchor, constant: 52),
                agentChatViewController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                agentChatViewController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                agentChatViewController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
            ])

            let headerAccessory = agentChatViewController.headerAccessoryView
            headerAccessory.wantsLayer = true
            headerAccessory.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(headerAccessory)
            NSLayoutConstraint.activate([
                headerAccessory.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
                headerAccessory.centerYAnchor.constraint(equalTo: calendarViewController.toolbarCenterYAnchor),
                headerAccessory.heightAnchor.constraint(equalToConstant: 36),
                headerAccessory.trailingAnchor.constraint(lessThanOrEqualTo: calendarViewController.toolbarLeadingAnchor, constant: -12)
            ])

            calendarViewController.setAgentChatAvailable(true)
            calendarViewController.onToggleAgentChat = { [weak self] in
                self?.toggleAgentChat()
            }
            agentChatViewController.onClose = { [weak self] in
                self?.show(.calendar)
            }
        }

        calendarViewController.onToggleAnalytics = { [weak self] in
            guard let self else { return }
            self.show(self.current == .analytics ? .calendar : .analytics)
        }

        apply(target: .calendar, animated: false)
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        paneMotion.finishAll()
    }

    func show(_ pane: Pane, animated: Bool = true) {
        _ = view
        if pane == .agentChat, agentChatViewController == nil {
            return
        }
        guard pane != current else { return }
        apply(target: pane, animated: animated)
    }

    func showFocusAnalytics(period: AnalyticsPeriod) {
        _ = view
        analyticsViewController.openFocus(period: period)
        show(.analytics)
    }

    func toggleAgentChat() {
        guard agentChatViewController != nil else { return }
        show(current == .agentChat ? .calendar : .agentChat)
    }

    func setAgentChatVisible(_ visible: Bool, animated: Bool = true) {
        guard agentChatViewController != nil else { return }
        if visible {
            show(.agentChat, animated: animated)
        } else if current == .agentChat {
            show(.calendar, animated: animated)
        }
    }

    func toggleAgentChatHistorySidebar() {
        guard current == .agentChat else { return }
        agentChatViewController?.toggleHistorySidebar()
    }

    func setHostWindowVisible(_ visible: Bool) {
        isHostWindowVisible = visible
        calendarViewController.setHostWindowVisible(visible)
        analyticsViewController.setPaneVisible(visible && current == .analytics)
        agentChatViewController?.setHostWindowVisible(visible)
    }

    private func apply(target: Pane, animated: Bool) {
        let previous = current
        current = target
        if previous == .analytics && target != .analytics {
            onVisibilityChanged?(false)
        }

        let canAnimate = animated && MarginMotion.canAnimate(in: view)
        calendarViewController.setAnalyticsActive(target == .analytics, animated: canAnimate)
        calendarViewController.setAgentChatActive(target == .agentChat, animated: canAnimate)
        calendarViewController.setPaneVisible(target == .calendar)

        let analyticsView = analyticsViewController.view
        let aiView = agentChatViewController?.view
        let aiHeader = agentChatViewController?.headerAccessoryView

        // Capture current opacities before unhiding targets so mid-flight reversals stay smooth.
        let calStart = calendarViewController.calendarOpacity
        let anaStart: CGFloat = analyticsView.isHidden ? 0 : analyticsView.alphaValue
        let aiStart: CGFloat = (aiView?.isHidden ?? true) ? 0 : (aiView?.alphaValue ?? 0)

        let calEnd: CGFloat = target == .calendar ? 1 : 0
        let anaEnd: CGFloat = target == .analytics ? 1 : 0
        let aiEnd: CGFloat = target == .agentChat ? 1 : 0

        if target == .analytics {
            analyticsView.isHidden = false
            analyticsViewController.setPaneVisible(isHostWindowVisible)
        } else {
            analyticsViewController.setPaneVisible(false)
        }

        if target == .agentChat {
            agentChatViewController?.setPanelExpanded(true)
            aiView?.isHidden = false
            aiHeader?.isHidden = false
        }

        let maxDelta = max(abs(calEnd - calStart), max(abs(anaEnd - anaStart), abs(aiEnd - aiStart)))
        let timing = MarginMotion.selection.remaining(from: 1 - maxDelta, to: 1, animated: canAnimate)

        paneMotion.run("pane.switch", timing: timing, update: { [weak self] progress in
            guard let self else { return }
            let calAlpha = MarginMotion.lerp(calStart, calEnd, progress)
            let anaAlpha = MarginMotion.lerp(anaStart, anaEnd, progress)
            let aiAlpha = MarginMotion.lerp(aiStart, aiEnd, progress)

            self.calendarViewController.setCalendarOpacity(calAlpha)

            analyticsView.alphaValue = anaAlpha
            analyticsView.isHidden = target != .analytics && anaAlpha == 0

            if let aiView, let aiHeader {
                aiView.alphaValue = aiAlpha
                aiHeader.alphaValue = aiAlpha
                let hideAI = target != .agentChat && aiAlpha == 0
                aiView.isHidden = hideAI
                aiHeader.isHidden = hideAI
            }
        }, completion: { [weak self] in
            guard let self, self.current == target else { return }
            if target == .analytics {
                self.onVisibilityChanged?(true)
            }
            if target != .agentChat {
                self.agentChatViewController?.setPanelExpanded(false)
            }
        })
    }
}
