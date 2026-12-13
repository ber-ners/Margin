//
//  WorkspaceQuickCommandController.swift
//  Calendr
//
//  ⌘K quick command palette & instant search across Tasks, Time Blocks, Events, and Lists.
//

import AppKit
import RxSwift

final class WorkspaceQuickCommandController: NSViewController, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {

    private enum ResultRow {
        case task(WorkspaceTaskItem)
        case calendarItem(WorkspaceCalendarItem)
        case list(WorkspaceListItem)

        var title: String {
            switch self {
            case .task(let task): return task.title
            case .calendarItem(let item): return item.title
            case .list(let list): return Strings.Workspace.commandList(list.title)
            }
        }

        var subtitle: String {
            switch self {
            case .task(let task):
                return task.isUnscheduled ? Strings.Workspace.commandTaskUnscheduled : Strings.Workspace.commandTaskScheduled(WorkspaceViewModel.formattedDuration(task.scheduledDuration))
            case .calendarItem(let item):
                if item.isTimeBlock { return Strings.Workspace.commandTimeBlock }
                if item.isFocusSession {
                    return Locale.preferredLanguages.first?.hasPrefix("zh") == true ? "专注记录" : "Focus Session"
                }
                return Strings.Workspace.commandEvent
            case .list:
                return Strings.Workspace.commandFilterList
            }
        }
    }

    var onDismiss: (() -> Void)?

    private let viewModel: WorkspaceViewModel
    private let disposeBag = DisposeBag()
    private let searchField = NSTextField()
    private let tableView = NSTableView()
    private let scrollView = NSScrollView()

    private var allTasks: [WorkspaceTaskItem] = []
    private var allBlocks: [WorkspaceTimeBlockItem] = []
    private var allEvents: [WorkspaceCalendarEventItem] = []
    private var allLists: [WorkspaceListItem] = []
    private var results: [ResultRow] = []

    init(viewModel: WorkspaceViewModel) {
        self.viewModel = viewModel
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 460, height: 320))
        root.wantsLayer = true
        let isDark = MarginTheme.isDark(NSApp.effectiveAppearance)
        root.layer?.backgroundColor = MarginTheme.popoverBackground(isDark: isDark).cgColor
        view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let isDark = MarginTheme.isDark(view.effectiveAppearance)

        searchField.placeholderString = "搜索任务、日程或清单，回车快速跳转..."
        searchField.font = .systemFont(ofSize: 14)
        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.textColor = MarginTheme.primaryText(isDark: isDark)
        searchField.delegate = self

        let divider = NSView()
        divider.wantsLayer = true
        divider.layer?.backgroundColor = MarginTheme.hairlineColor(isDark: isDark).cgColor
        divider.height(equalTo: 1)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("CommandColumn"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.rowHeight = 36
        tableView.delegate = self
        tableView.dataSource = self
        tableView.target = self
        tableView.doubleAction = #selector(activateSelectedRow)

        scrollView.documentView = tableView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true

        view.addSubview(searchField)
        view.addSubview(divider)
        view.addSubview(scrollView)

        searchField.top(equalTo: view, constant: 14)
        searchField.leading(equalTo: view, constant: 16)
        searchField.trailing(equalTo: view, constant: -16)

        divider.top(equalTo: searchField.bottomAnchor, constant: 10)
        divider.leading(equalTo: view)
        divider.trailing(equalTo: view)

        scrollView.top(equalTo: divider.bottomAnchor, constant: 6)
        scrollView.leading(equalTo: view, constant: 8)
        scrollView.trailing(equalTo: view, constant: -8)
        scrollView.bottom(equalTo: view, constant: -8)

        Observable.combineLatest(
            viewModel.dataProvider.tasks,
            viewModel.dataProvider.timeBlocks,
            viewModel.dataProvider.events,
            viewModel.dataProvider.lists
        )
        .bind { [weak self] tasks, blocks, events, lists in
            guard let self else { return }
            allTasks = tasks
            allBlocks = blocks
            allEvents = events
            allLists = lists
            rebuildResults()
        }
        .disposed(by: disposeBag)
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(searchField)
    }

    private func rebuildResults() {
        let query = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var items: [ResultRow] = []

        for task in allTasks where query.isEmpty || task.title.lowercased().contains(query) {
            items.append(.task(task))
        }
        for block in allBlocks where query.isEmpty || block.title.lowercased().contains(query) {
            items.append(.calendarItem(.timeBlock(block)))
        }
        for event in allEvents where query.isEmpty || event.title.lowercased().contains(query) {
            items.append(.calendarItem(.event(event)))
        }
        for list in allLists where query.isEmpty || list.title.lowercased().contains(query) {
            items.append(.list(list))
        }

        results = Array(items.prefix(30))
        tableView.reloadData()
        if !results.isEmpty {
            tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        rebuildResults()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            activateSelectedRow()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            onDismiss?()
            return true
        }
        return false
    }

    @objc private func activateSelectedRow() {
        let row = tableView.selectedRow
        guard row >= 0, row < results.count else {
            onDismiss?()
            return
        }
        switch results[row] {
        case .task(let task):
            viewModel.navigate(bucket: task.isCompleted ? .completed : (task.isUnscheduled ? .inbox : .scheduled))
        case .calendarItem(let item):
            viewModel.navigate(date: item.startDate, itemId: item.id)
        case .list(let list):
            viewModel.selectedListFilterId.onNext(list.id)
        }
        onDismiss?()
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        results.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < results.count else { return nil }
        let entry = results[row]
        let isDark = MarginTheme.isDark(view.effectiveAppearance)

        let cell = NSTableCellView()
        let titleLabel = NSTextField(labelWithString: entry.title)
        titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
        titleLabel.textColor = MarginTheme.primaryText(isDark: isDark)

        let subLabel = NSTextField(labelWithString: entry.subtitle)
        subLabel.font = .systemFont(ofSize: 11)
        subLabel.textColor = MarginTheme.secondaryText(isDark: isDark)

        let stack = NSStackView(views: [titleLabel, .spacer, subLabel]).with(alignment: .centerY)
        cell.addSubview(stack)
        stack.edges(equalTo: cell, margins: .init(horizontal: 10, vertical: 6))
        return cell
    }
}
