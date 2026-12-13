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

    private func apply(calendarVisible: Bool, animated: Bool) {
        current = calendarVisible ? .calendar : .analytics
        let canAnimate = animated && view.window?.isVisible == true && !MarginMotion.reduceMotionEnabled
        calendarViewController.setAnalyticsActive(!calendarVisible, animated: canAnimate)

        // Resume from the last displayed frame, including when a click reverses the fade.
        if !calendarVisible { analyticsViewController.refreshTime() }
        let analytics = analyticsViewController.view
        let start = analytics.alphaValue
        let end: CGFloat = calendarVisible ? 0 : 1
        let duration = canAnimate ? MarginMotion.selection.duration * abs(end - start) : 0
        let timing = MarginMotion.Timing(duration: duration, easing: MarginMotion.easeInOutCubic)
        paneMotion.run("analytics", timing: timing, update: { [weak self] progress in
            let opacity = MarginMotion.lerp(start, end, progress)
            analytics.alphaValue = opacity
            analytics.isHidden = opacity == 0
            self?.calendarViewController.setCalendarOpacity(1 - opacity)
        })
    }
}
