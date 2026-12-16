//
//  WorkspaceRightPaneViewController.swift
//  Calendr
//
//  Hosts the Calendar and Time Analytics workspaces in the right split column.
//  Both children stay alive; switching only toggles visibility so scroll
//  position, date, mode and selection survive every round trip.
//  Public macOS APIs only.
//

import AppKit

final class WorkspaceRightPaneViewController: NSViewController {

    enum Pane: Int { case calendar = 0, analytics = 1 }

    let calendarViewController: WorkspaceCalendarViewController
    private let analyticsViewController: AnalyticsWorkspaceViewController
    private var current: Pane = .calendar

    /// The real time-analytics view (only meaningful while its pane is visible).
    var onboardingAnalyticsView: NSView? {
        isAnalyticsVisible ? analyticsViewController.view : nil
    }
    var isAnalyticsVisible: Bool { current == .analytics }
    /// Fired whenever the visible pane changes between calendar and analytics.
    var onVisibilityChanged: ((Bool) -> Void)?

    private let paneMotion = MotionRunner()

    init(
        calendarViewController: WorkspaceCalendarViewController,
        analyticsViewController: AnalyticsWorkspaceViewController
    ) {
        self.calendarViewController = calendarViewController
        self.analyticsViewController = analyticsViewController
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

        calendarViewController.onToggleAnalytics = { [weak self] in
            guard let self else { return }
            self.show(self.current == .calendar ? .analytics : .calendar)
        }

        apply(calendarVisible: true, animated: false)
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        paneMotion.finishAll()
    }

    func show(_ pane: Pane) {
        guard pane != current else { return }
        apply(calendarVisible: pane == .calendar, animated: true)
    }

    func showFocusAnalytics(period: AnalyticsPeriod) {
        _ = view
        analyticsViewController.openFocus(period: period)
        show(.analytics)
    }

    private func apply(calendarVisible: Bool, animated: Bool) {
        current = calendarVisible ? .calendar : .analytics
        if calendarVisible { onVisibilityChanged?(false) }
        let canAnimate = animated && MarginMotion.canAnimate(in: view)
        calendarViewController.setAnalyticsActive(!calendarVisible, animated: canAnimate)

        // Unhide first so pending data can actually be drawn at the start
        // of the fade. Keep the current visual opacity for reversals.
        let analytics = analyticsViewController.view
        if !calendarVisible { analytics.isHidden = false }
        analyticsViewController.setPaneVisible(!calendarVisible)
        let start = analytics.alphaValue
        let end: CGFloat = calendarVisible ? 0 : 1
        let timing = MarginMotion.selection.remaining(from: start, to: end, animated: canAnimate)
        paneMotion.run("analytics", timing: timing, update: { [weak self] progress in
            let opacity = MarginMotion.lerp(start, end, progress)
            analytics.alphaValue = opacity
            analytics.isHidden = calendarVisible && opacity == 0
            self?.calendarViewController.setCalendarOpacity(1 - opacity)
        }, completion: { [weak self] in
            // A quickly reversed/cancelled transition did not show analytics.
            guard !calendarVisible, let self, isAnalyticsVisible else { return }
            onVisibilityChanged?(true)
        })
    }
}
