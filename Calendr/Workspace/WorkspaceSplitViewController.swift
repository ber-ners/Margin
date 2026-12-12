//
//  WorkspaceSplitViewController.swift
//  Calendr
//
//  2-column NSSplitViewController: Left Capture & Tasks sidebar + Right Time-Blocking Calendar.
//

import AppKit

final class WorkspaceSplitViewController: NSSplitViewController {

    let sidebarViewController: WorkspaceLeftSidebarViewController
    let calendarViewController: WorkspaceCalendarViewController

    init(viewModel: WorkspaceViewModel) {
        self.sidebarViewController = WorkspaceLeftSidebarViewController(viewModel: viewModel)
        self.calendarViewController = WorkspaceCalendarViewController(viewModel: viewModel)
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = NSSize(width: 1120, height: 720)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        splitView.dividerStyle = .thin
        splitView.isVertical = true

        let sidebarItem = NSSplitViewItem(viewController: sidebarViewController)
        sidebarItem.minimumThickness = 250
        sidebarItem.maximumThickness = 340
        sidebarItem.canCollapse = true
        sidebarItem.holdingPriority = .defaultHigh

        let calendarItem = NSSplitViewItem(viewController: calendarViewController)
        calendarItem.minimumThickness = 600
        calendarItem.holdingPriority = .defaultLow

        addSplitViewItem(sidebarItem)
        addSplitViewItem(calendarItem)

        splitView.setPosition(280, ofDividerAt: 0)
    }
}
