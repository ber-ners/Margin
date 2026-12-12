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
import RxSwift

final class WorkspaceRightPaneViewController: NSViewController {

    enum Pane: Int { case calendar = 0, analytics = 1 }

    let calendarViewController: WorkspaceCalendarViewController
    private let analyticsViewController: AnalyticsWorkspaceViewController
    private let switcher = NSSegmentedControl(labels: ["Calendar", "Analytics"], trackingMode: .selectOne, target: nil, action: nil)
    private var current: Pane = .calendar

    private let disposeBag = DisposeBag()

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
        for child in [calendarViewController, analyticsViewController] {
            child.view.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(child.view)
            NSLayoutConstraint.activate([
                child.view.topAnchor.constraint(equalTo: view.topAnchor),
                child.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                child.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                child.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
            ])
        }

        switcher.selectedSegment = Pane.calendar.rawValue
        switcher.segmentStyle = .rounded
        switcher.font = .systemFont(ofSize: 11, weight: .medium)
        switcher.target = self
        switcher.action = #selector(switchPane(_:))
        switcher.translatesAutoresizingMaskIntoConstraints = false
        switcher.setAccessibilityLabel("Workspace view")
        view.addSubview(switcher)
        NSLayoutConstraint.activate([
            switcher.topAnchor.constraint(equalTo: view.topAnchor, constant: 10),
            switcher.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            switcher.widthAnchor.constraint(equalToConstant: 176)
        ])

        apply(calendarVisible: true)
    }

    func show(_ pane: Pane) {
        switcher.selectedSegment = pane.rawValue
        apply(calendarVisible: pane == .calendar)
    }

    @objc private func switchPane(_ sender: NSSegmentedControl) {
        guard let pane = Pane(rawValue: sender.selectedSegment) else { return }
        show(pane)
    }

    private func apply(calendarVisible: Bool) {
        calendarViewController.view.isHidden = !calendarVisible
        analyticsViewController.view.isHidden = calendarVisible
        current = calendarVisible ? .calendar : .analytics
    }
}
