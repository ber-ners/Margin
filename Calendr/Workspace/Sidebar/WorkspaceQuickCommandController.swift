//
//  WorkspaceQuickCommandController.swift
//  Calendr
//
//  ⌘K quick command palette & instant search across Tasks, Time Blocks, Events, and Lists.
//

import AppKit
import RxSwift

final class WorkspaceQuickCommandController: NSViewController, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {

    private typealias ResultRow = WorkspaceViewModel.SearchResult

    var onDismiss: (() -> Void)?

    private let viewModel: WorkspaceViewModel
    private let disposeBag = DisposeBag()
    private let searchField = NSTextField()
    private let tableView = NSTableView()
    private let scrollView = NSScrollView()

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

        searchField.placeholderString = Strings.workspaceQuickCommandPlaceholder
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

        viewModel.searchResults
            .bind { [weak self] in self?.show(results: $0) }
            .disposed(by: disposeBag)
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        searchField.stringValue = ""
        viewModel.searchQuery.onNext("")
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(searchField)
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        viewModel.searchQuery.onNext("")
    }

    private func show(results: [ResultRow]) {
        self.results = results
        tableView.reloadData()
        if !results.isEmpty {
            tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        viewModel.searchQuery.onNext(searchField.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            activateSelectedRow()
            return true
        }
        if commandSelector == #selector(NSResponder.moveUp(_:)),
           tableView.selectedRow > 0 {
            tableView.selectRowIndexes(IndexSet(integer: tableView.selectedRow - 1), byExtendingSelection: false)
            tableView.scrollRowToVisible(tableView.selectedRow)
            return true
        }
        if commandSelector == #selector(NSResponder.moveDown(_:)),
           tableView.selectedRow + 1 < results.count {
            tableView.selectRowIndexes(IndexSet(integer: tableView.selectedRow + 1), byExtendingSelection: false)
            tableView.scrollRowToVisible(tableView.selectedRow)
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

    private func subtitle(for entry: ResultRow) -> (String, String) {
        switch entry {
        case .task(let task):
            return (task.title, task.isUnscheduled
                ? Strings.Workspace.commandTaskUnscheduled
                : Strings.Workspace.commandTaskScheduled(WorkspaceViewModel.formattedDuration(task.scheduledDuration)))
        case .calendarItem(let item):
            let subtitle: String
            if item.isTimeBlock {
                subtitle = Strings.Workspace.commandTimeBlock
            } else if item.isFocusSession {
                subtitle = Strings.focusCommandSubtitle
            } else {
                subtitle = Strings.Workspace.commandEvent
            }
            return (item.title, subtitle)
        case .list(let list):
            return (Strings.Workspace.commandList(list.title), Strings.Workspace.commandFilterList)
        }
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let entry = results[safe: row] else { return nil }
        let isDark = MarginTheme.isDark(view.effectiveAppearance)
        let id = QuickCommandRowView.reuseIdentifier
        let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? QuickCommandRowView)
            ?? QuickCommandRowView(identifier: id)
        let (title, sub) = subtitle(for: entry)
        cell.configure(title: title, subtitle: sub, isDark: isDark)
        return cell
    }
}

private final class QuickCommandRowView: NSTableCellView {
    static let reuseIdentifier = NSUserInterfaceItemIdentifier("QuickCommandRowView")

    private let titleLabel = NSTextField(labelWithString: "")
    private let subLabel = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        subLabel.font = .systemFont(ofSize: 11)
        subLabel.setContentHuggingPriority(.required, for: .horizontal)
        let stack = NSStackView(views: [titleLabel, .spacer, subLabel]).with(alignment: .centerY)
        addSubview(stack)
        stack.edges(equalTo: self, margins: .init(horizontal: 10, vertical: 6))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(title: String, subtitle: String, isDark: Bool) {
        titleLabel.stringValue = title
        titleLabel.textColor = MarginTheme.primaryText(isDark: isDark)
        subLabel.stringValue = subtitle
        subLabel.textColor = MarginTheme.secondaryText(isDark: isDark)
    }
}
