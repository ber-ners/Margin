//
//  WorkspaceLeftSidebarViewController.swift
//  Calendr
//
//  Left column ("Capture & Tasks") matching Margin's 2-column Workspace UI.
//  Supports quick Enter capture, inline editing, list filtering/creation,
//  drag-to-reorder, drag-to-calendar scheduling, and drop-to-unschedule.
//

import AppKit
import RxSwift

extension NSPasteboard.PasteboardType {
    static let marginTaskIds = NSPasteboard.PasteboardType("com.margin.workspace.task-ids")
    static let marginTimeBlockId = NSPasteboard.PasteboardType("com.margin.workspace.timeblock-id")
}

final class WorkspaceLeftSidebarViewController: NSViewController {

    var onOpenQuickCommand: (() -> Void)?

    private let viewModel: WorkspaceViewModel
    private let disposeBag = DisposeBag()

    private let backgroundView = NSVisualEffectView()
    private let tintOverlay = NSView()
    private let rightDivider = NSView()

    // Header
    private let titleLabel = NSTextField(labelWithString: "Margin")
    private let commandButton = CursorButton(cursor: .pointingHand)

    // Quick Capture
    private let captureBox = NSView()
    private let captureIcon = NSImageView()
    private let captureField = NSTextField()

    // Buckets
    private let inboxRow = SidebarBucketRow(iconName: "tray", title: Strings.EdgeDock.Tasks.unscheduledSection)
    private let todayRow = SidebarBucketRow(iconName: "smallcircle.filled.circle", title: Strings.Workspace.today)
    private let scheduledRow = SidebarBucketRow(iconName: "calendar", title: Strings.Workspace.scheduled)

    // Unscheduled Tasks List
    private let sectionHeaderLabel = NSTextField(labelWithString: Strings.EdgeDock.Tasks.unscheduledSection.uppercased())
    private let sectionMenuButton = CursorButton(cursor: .pointingHand)
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()
    private let emptyHintLabel = NSTextField(labelWithString: "输入想法或待办，回车保存后可直接拖入右侧日历")

    // Lists Footer
    private let listsHeaderLabel = NSTextField(labelWithString: Strings.Workspace.lists.uppercased())
    private let addListButton = CursorButton(cursor: .pointingHand)
    private let listsFlowStack = NSStackView(.vertical)

    private var currentLists: [WorkspaceListItem] = []
    private var currentTasks: [WorkspaceTaskItem] = []
    private var currentListFilterId: UUID?
    private var currentBucket: WorkspaceBucket = .inbox

    init(viewModel: WorkspaceViewModel) {
        self.viewModel = viewModel
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let root = DropAcceptingSidebarView()
        root.onUnscheduleTimeBlock = { [weak self] blockId in
            self?.viewModel.unscheduleTimeBlock(blockId: blockId)
        }
        root.onAppearanceChanged = { [weak self] in
            self?.applyTheme()
        }
        view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setUpViews()
        setUpBindings()
        applyTheme()
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        applyTheme()
    }

    func focusQuickCapture() {
        view.window?.makeFirstResponder(captureField)
    }

    // MARK: - Setup

    private func setUpViews() {
        backgroundView.material = .hudWindow
        backgroundView.blendingMode = .behindWindow
        backgroundView.state = .active
        view.addSubview(backgroundView)
        backgroundView.edges(equalTo: view)

        tintOverlay.wantsLayer = true
        view.addSubview(tintOverlay)
        tintOverlay.edges(equalTo: view)

        rightDivider.wantsLayer = true
        view.addSubview(rightDivider)
        rightDivider.trailing(equalTo: view)
        rightDivider.top(equalTo: view)
        rightDivider.bottom(equalTo: view)
        rightDivider.width(equalTo: 1)

        // Header row (leaves space for macOS traffic lights on the left)
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.alignment = .center

        commandButton.title = "⌘ K"
        commandButton.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        commandButton.isBordered = false
        commandButton.wantsLayer = true
        commandButton.layer?.cornerRadius = 6
        commandButton.layer?.borderWidth = 1
        commandButton.target = self
        commandButton.action = #selector(handleQuickCommand)
        commandButton.size(equalTo: CGSize(width: 44, height: 24))

        let headerBar = NSView()
        headerBar.addSubview(titleLabel)
        headerBar.addSubview(commandButton)
        titleLabel.center(in: headerBar)
        commandButton.center(in: headerBar, orientation: .vertical)
        commandButton.trailing(equalTo: headerBar, constant: -14)
        headerBar.height(equalTo: 40)

        // Quick Capture box
        captureBox.wantsLayer = true
        captureBox.layer?.cornerRadius = 8
        captureBox.layer?.borderWidth = 1

        captureIcon.image = NSImage(systemSymbolName: "plus", accessibilityDescription: "Add")?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .medium))

        captureField.isBordered = false
        captureField.drawsBackground = false
        captureField.focusRingType = .none
        captureField.font = .systemFont(ofSize: 13)
        captureField.placeholderString = Self.cleanCapturePlaceholder
        captureField.delegate = self

        let captureStack = NSStackView(views: [captureIcon, captureField]).with(spacing: 8).with(alignment: .centerY)
        captureBox.addSubview(captureStack)
        captureStack.edges(equalTo: captureBox, margins: .init(horizontal: 10, vertical: 8))
        captureBox.height(equalTo: 36)

        // Buckets
        let bucketsStack = NSStackView(views: [inboxRow, todayRow, scheduledRow])
            .with(orientation: .vertical)
            .with(alignment: .width)
            .with(spacing: 2)

        inboxRow.onClick = { [weak self] in self?.viewModel.selectedBucket.onNext(.inbox) }
        todayRow.onClick = { [weak self] in self?.viewModel.selectedBucket.onNext(.today) }
        scheduledRow.onClick = { [weak self] in self?.viewModel.selectedBucket.onNext(.scheduled) }

        // Section Header (UNSCHEDULED)
        sectionHeaderLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        sectionMenuButton.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: "Options")?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
        sectionMenuButton.isBordered = false
        sectionMenuButton.target = self
        sectionMenuButton.action = #selector(handleSectionMenu(_:))
        sectionMenuButton.size(equalTo: 22)

        let sectionHeader = NSStackView(views: [sectionHeaderLabel, .spacer, sectionMenuButton])
            .with(alignment: .centerY)

        // TableView
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("TaskColumn"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.intercellSpacing = NSSize(width: 0, height: 4)
        tableView.selectionHighlightStyle = .none
        tableView.allowsMultipleSelection = true
        tableView.rowHeight = 38
        tableView.delegate = self
        tableView.dataSource = self
        tableView.setDraggingSourceOperationMask([.move, .copy], forLocal: true)
        tableView.registerForDraggedTypes([.marginTaskIds, .marginTimeBlockId])

        let contextMenu = NSMenu()
        contextMenu.delegate = self
        tableView.menu = contextMenu

        scrollView.documentView = tableView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay

        emptyHintLabel.font = .systemFont(ofSize: 12)
        emptyHintLabel.alignment = .center
        emptyHintLabel.maximumNumberOfLines = 2
        emptyHintLabel.lineBreakMode = .byWordWrapping

        let listContainer = NSView()
        listContainer.addSubview(scrollView)
        listContainer.addSubview(emptyHintLabel)
        scrollView.edges(equalTo: listContainer)
        emptyHintLabel.center(in: listContainer)
        emptyHintLabel.leading(greaterThanOrEqualTo: listContainer, constant: 16)
        emptyHintLabel.trailing(lessThanOrEqualTo: listContainer, constant: -16)

        // Lists Footer
        listsHeaderLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        addListButton.image = NSImage(systemSymbolName: "plus", accessibilityDescription: "New List")?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
        addListButton.isBordered = false
        addListButton.target = self
        addListButton.action = #selector(handleAddList(_:))
        addListButton.size(equalTo: 22)

        let listsHeader = NSStackView(views: [listsHeaderLabel, .spacer, addListButton]).with(alignment: .centerY)
        listsFlowStack.spacing = 6
        listsFlowStack.alignment = .leading

        let topContent = NSStackView(views: [
            headerBar,
            captureBox,
            bucketsStack,
            sectionHeader
        ])
        .with(orientation: .vertical)
        .with(alignment: .width)
        .with(spacing: 12)

        topContent.setCustomSpacing(8, after: headerBar)
        topContent.setCustomSpacing(16, after: bucketsStack)

        let footerContent = NSStackView(views: [listsHeader, listsFlowStack])
            .with(orientation: .vertical)
            .with(alignment: .width)
            .with(spacing: 8)

        view.addSubview(topContent)
        view.addSubview(listContainer)
        view.addSubview(footerContent)

        topContent.top(equalTo: view, constant: 6)
        topContent.leading(equalTo: view, constant: 14)
        topContent.trailing(equalTo: view, constant: -14)

        listContainer.top(equalTo: topContent.bottomAnchor, constant: 8)
        listContainer.leading(equalTo: view, constant: 10)
        listContainer.trailing(equalTo: view, constant: -10)

        footerContent.top(equalTo: listContainer.bottomAnchor, constant: 10)
        footerContent.leading(equalTo: view, constant: 14)
        footerContent.trailing(equalTo: view, constant: -14)
        footerContent.bottom(equalTo: view, constant: -14)
    }

    private func setUpBindings() {
        viewModel.bucketCounts
            .bind { [weak self] counts in
                self?.inboxRow.setCount(counts.inbox)
                self?.todayRow.setCount(counts.today)
                self?.scheduledRow.setCount(counts.scheduled)
            }
            .disposed(by: disposeBag)

        viewModel.selectedBucket
            .bind { [weak self] bucket in
                guard let self else { return }
                currentBucket = bucket
                inboxRow.isSelected = bucket == .inbox
                todayRow.isSelected = bucket == .today
                scheduledRow.isSelected = bucket == .scheduled
                switch bucket {
                case .inbox: sectionHeaderLabel.stringValue = Strings.EdgeDock.Tasks.unscheduledSection.uppercased()
                case .today: sectionHeaderLabel.stringValue = Strings.Workspace.today.uppercased()
                case .scheduled: sectionHeaderLabel.stringValue = Strings.Workspace.scheduled.uppercased()
                }
            }
            .disposed(by: disposeBag)

        viewModel.lists
            .bind { [weak self] lists in
                guard let self else { return }
                currentLists = lists
                rebuildListPills()
                if tableView.editedRow == -1 {
                    tableView.reloadData()
                }
            }
            .disposed(by: disposeBag)

        viewModel.selectedListFilterId
            .bind { [weak self] filterId in
                self?.currentListFilterId = filterId
                self?.rebuildListPills()
            }
            .disposed(by: disposeBag)

        viewModel.sidebarTasks
            .bind { [weak self] tasks in
                guard let self else { return }
                currentTasks = tasks
                emptyHintLabel.isHidden = !tasks.isEmpty
                if tableView.editedRow == -1 {
                    tableView.reloadData()
                }
            }
            .disposed(by: disposeBag)
    }

    private func applyTheme() {
        let isDark = MarginTheme.isDark(view.effectiveAppearance)
        backgroundView.material = isDark ? .hudWindow : .sidebar
        tintOverlay.layer?.backgroundColor = MarginTheme.sidebarBackground(isDark: isDark).cgColor
        rightDivider.layer?.backgroundColor = MarginTheme.hairlineColor(isDark: isDark).cgColor

        titleLabel.textColor = MarginTheme.primaryText(isDark: isDark)
        commandButton.contentTintColor = MarginTheme.secondaryText(isDark: isDark)
        commandButton.attributedTitle = NSAttributedString(
            string: "⌘ K",
            attributes: [
                .foregroundColor: MarginTheme.secondaryText(isDark: isDark),
                .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .medium)
            ]
        )
        commandButton.layer?.backgroundColor = MarginTheme.nestedOverlay(isDark: isDark, alpha: 0.06).cgColor
        commandButton.layer?.borderColor = MarginTheme.hairlineColor(isDark: isDark).cgColor

        captureBox.layer?.backgroundColor = MarginTheme.nestedOverlay(isDark: isDark, alpha: 0.05).cgColor
        captureBox.layer?.borderColor = MarginTheme.hairlineColor(isDark: isDark).cgColor
        captureIcon.contentTintColor = MarginTheme.secondaryText(isDark: isDark)
        captureField.textColor = MarginTheme.primaryText(isDark: isDark)
        captureField.placeholderAttributedString = NSAttributedString(
            string: Self.cleanCapturePlaceholder,
            attributes: [
                .foregroundColor: MarginTheme.secondaryText(isDark: isDark),
                .font: NSFont.systemFont(ofSize: 13)
            ]
        )

        sectionHeaderLabel.textColor = MarginTheme.secondaryText(isDark: isDark)
        sectionMenuButton.contentTintColor = MarginTheme.secondaryText(isDark: isDark)
        emptyHintLabel.textColor = MarginTheme.subtleText(isDark: isDark)
        listsHeaderLabel.textColor = MarginTheme.secondaryText(isDark: isDark)
        addListButton.contentTintColor = MarginTheme.secondaryText(isDark: isDark)

        [inboxRow, todayRow, scheduledRow].forEach { $0.applyTheme(isDark: isDark) }
        rebuildListPills()
        if tableView.editedRow == -1 {
            tableView.reloadData()
        }
    }

    private static var cleanCapturePlaceholder: String {
        let raw = Strings.Workspace.capturePlaceholder
        return raw.hasPrefix("+ ") ? String(raw.dropFirst(2)) : raw
    }

    private func rebuildListPills() {
        listsFlowStack.arrangedSubviews.forEach {
            listsFlowStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        let isDark = MarginTheme.isDark(view.effectiveAppearance)
        var rowStack = NSStackView(.horizontal).with(spacing: 8).with(alignment: .centerY)
        var currentRowWidth: CGFloat = 0
        let maxRowWidth: CGFloat = 248

        for list in currentLists {
            let pill = ListFilterPillButton(
                list: list,
                isSelected: currentListFilterId == list.id,
                isDark: isDark
            )
            pill.onTap = { [weak self] in
                self?.viewModel.toggleListFilter(list.id)
            }
            pill.onRename = { [weak self] newTitle in
                self?.viewModel.updateList(id: list.id, title: newTitle, colorHex: nil)
            }
            pill.onChangeColor = { [weak self] hex in
                self?.viewModel.updateList(id: list.id, title: nil, colorHex: hex)
            }
            pill.onDelete = { [weak self] in
                self?.viewModel.deleteList(id: list.id)
            }
            let width = pill.fittingSize.width
            if currentRowWidth > 0 && currentRowWidth + width + 8 > maxRowWidth {
                listsFlowStack.addArrangedSubview(rowStack)
                rowStack = NSStackView(.horizontal).with(spacing: 8).with(alignment: .centerY)
                currentRowWidth = 0
            }
            rowStack.addArrangedSubview(pill)
            currentRowWidth += width + 8
        }

        if !rowStack.arrangedSubviews.isEmpty {
            listsFlowStack.addArrangedSubview(rowStack)
        }
    }

    // MARK: - Actions

    @objc private func handleQuickCommand() {
        onOpenQuickCommand?()
    }

    @objc private func handleSectionMenu(_ sender: NSButton) {
        let menu = NSMenu()

        let showCompleted = (try? viewModel.showCompletedTasks.value()) ?? false
        let toggleDone = NSMenuItem(
            title: showCompleted ? "隐藏已完成" : "显示已完成",
            action: #selector(toggleShowCompleted),
            keyEquivalent: ""
        )
        toggleDone.target = self
        menu.addItem(toggleDone)

        menu.addItem(.separator())

        let currentSnap = (try? viewModel.snapInterval.value()) ?? .fifteenMinutes
        for interval in WorkspaceSnapInterval.allCases {
            let item = NSMenuItem(
                title: "吸附刻度：\(interval.rawValue) 分钟",
                action: #selector(selectSnapInterval(_:)),
                keyEquivalent: ""
            )
            item.tag = interval.rawValue
            item.state = interval == currentSnap ? .on : .off
            item.target = self
            menu.addItem(item)
        }

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc private func toggleShowCompleted() {
        let current = (try? viewModel.showCompletedTasks.value()) ?? false
        viewModel.showCompletedTasks.onNext(!current)
    }

    @objc private func selectSnapInterval(_ sender: NSMenuItem) {
        if let interval = WorkspaceSnapInterval(rawValue: sender.tag) {
            viewModel.setSnapInterval(interval)
        }
    }

    @objc private func handleAddList(_ sender: NSButton) {
        let popover = NSPopover()
        popover.behavior = .transient
        let vc = NewListPopoverViewController { [weak self, weak popover] title, colorHex in
            self?.viewModel.createList(title: title, colorHex: colorHex)
            popover?.close()
        }
        popover.contentViewController = vc
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
    }
}

// MARK: - NSTextFieldDelegate (Quick Capture)

extension WorkspaceLeftSidebarViewController: NSTextFieldDelegate {

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if control === captureField && commandSelector == #selector(NSResponder.insertNewline(_:)) {
            let text = captureField.stringValue
            if viewModel.quickCaptureTask(title: text) != nil {
                captureField.stringValue = ""
            }
            return true
        }
        return false
    }
}

// MARK: - NSTableViewDataSource & Delegate (Inline Edit, Reorder & Drag-to-Schedule)

extension WorkspaceLeftSidebarViewController: NSTableViewDataSource, NSTableViewDelegate {

    func numberOfRows(in tableView: NSTableView) -> Int {
        currentTasks.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < currentTasks.count else { return nil }
        let task = currentTasks[row]
        let listColor = currentLists.first(where: { $0.id == task.listId })?.color ?? NSColor.systemBlue
        let isDark = MarginTheme.isDark(view.effectiveAppearance)

        let id = NSUserInterfaceItemIdentifier("WorkspaceTaskRowView")
        let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? WorkspaceTaskRowView) ?? WorkspaceTaskRowView(identifier: id)
        cell.configure(task: task, accentColor: listColor, isDark: isDark)
        cell.onToggleCompleted = { [weak self] completed in
            self?.viewModel.toggleTaskCompleted(id: task.id, isCompleted: completed)
        }
        cell.onCommitRename = { [weak self] newTitle in
            self?.viewModel.renameTask(id: task.id, title: newTitle)
        }
        return cell
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard row < currentTasks.count else { return nil }
        let selected = tableView.selectedRowIndexes
        let ids: [UUID]
        if selected.contains(row) && selected.count > 1 {
            ids = selected.compactMap { $0 < currentTasks.count ? currentTasks[$0].id : nil }
        } else {
            ids = [currentTasks[row].id]
        }

        let item = NSPasteboardItem()
        let encoded = ids.map(\.uuidString).joined(separator: ",")
        item.setString(encoded, forType: .marginTaskIds)
        item.setString(currentTasks[row].title, forType: .string)
        return item
    }

    func tableView(
        _ tableView: NSTableView,
        validateDrop info: NSDraggingInfo,
        proposedRow row: Int,
        proposedDropOperation dropOperation: NSTableView.DropOperation
    ) -> NSDragOperation {
        if info.draggingPasteboard.types?.contains(.marginTimeBlockId) == true {
            tableView.setDropRow(-1, dropOperation: .on)
            return .move
        }
        if info.draggingPasteboard.types?.contains(.marginTaskIds) == true {
            if dropOperation == .on {
                tableView.setDropRow(row, dropOperation: .above)
            }
            return .move
        }
        return []
    }

    func tableView(
        _ tableView: NSTableView,
        acceptDrop info: NSDraggingInfo,
        row: Int,
        dropOperation: NSTableView.DropOperation
    ) -> Bool {
        let pb = info.draggingPasteboard

        if let blockIdString = pb.string(forType: .marginTimeBlockId),
           let blockId = UUID(uuidString: blockIdString) {
            viewModel.unscheduleTimeBlock(blockId: blockId)
            return true
        }

        if let rawIds = pb.string(forType: .marginTaskIds) {
            let movingIds = rawIds.split(separator: ",").compactMap { UUID(uuidString: String($0)) }
            guard !movingIds.isEmpty else { return false }
            let targetId = row < currentTasks.count ? currentTasks[row].id : nil
            viewModel.reorderVisibleTasks(movingIds: movingIds, beforeTargetId: targetId)
            return true
        }

        return false
    }
}

// MARK: - Context Menu for Task Row

extension WorkspaceLeftSidebarViewController: NSMenuDelegate {

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let row = tableView.clickedRow
        guard row >= 0, row < currentTasks.count else { return }
        let task = currentTasks[row]

        let toggleItem = NSMenuItem(
            title: task.isCompleted ? "标为未完成" : "标为已完成",
            action: #selector(contextToggleTask(_:)),
            keyEquivalent: ""
        )
        toggleItem.representedObject = task
        toggleItem.target = self
        menu.addItem(toggleItem)

        let listMenu = NSMenu()
        for list in currentLists {
            let item = NSMenuItem(title: list.title, action: #selector(contextAssignList(_:)), keyEquivalent: "")
            item.representedObject = (task.id, list.id)
            item.state = list.id == task.listId ? .on : .off
            item.target = self
            listMenu.addItem(item)
        }
        let assignItem = NSMenuItem(title: "移动到清单", action: nil, keyEquivalent: "")
        assignItem.submenu = listMenu
        menu.addItem(assignItem)

        menu.addItem(.separator())

        let deleteItem = NSMenuItem(title: "删除任务", action: #selector(contextDeleteTask(_:)), keyEquivalent: "")
        deleteItem.representedObject = task.id
        deleteItem.target = self
        menu.addItem(deleteItem)
    }

    @objc private func contextToggleTask(_ sender: NSMenuItem) {
        guard let task = sender.representedObject as? WorkspaceTaskItem else { return }
        viewModel.toggleTaskCompleted(id: task.id, isCompleted: !task.isCompleted)
    }

    @objc private func contextAssignList(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? (UUID, UUID) else { return }
        viewModel.dataProvider.updateTask(id: pair.0, title: nil, notes: nil, listId: pair.1, dueDate: nil)
    }

    @objc private func contextDeleteTask(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        viewModel.dataProvider.deleteTask(id: id)
    }
}

// MARK: - Sidebar Subviews

private final class DropAcceptingSidebarView: NSView {

    var onUnscheduleTimeBlock: ((UUID) -> Void)?
    var onAppearanceChanged: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.marginTimeBlockId])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onAppearanceChanged?()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChanged?()
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        sender.draggingPasteboard.types?.contains(.marginTimeBlockId) == true ? .move : []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let raw = sender.draggingPasteboard.string(forType: .marginTimeBlockId),
              let blockId = UUID(uuidString: raw) else {
            return false
        }
        onUnscheduleTimeBlock?(blockId)
        return true
    }
}

private final class SidebarBucketRow: NSView {

    var onClick: (() -> Void)?

    var isSelected: Bool = false {
        didSet {
            if isSelected != oldValue {
                applyTheme(isDark: MarginTheme.isDark(effectiveAppearance))
            }
        }
    }

    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "0")
    private var isHovered = false

    init(iconName: String, title: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8

        iconView.image = NSImage(systemSymbolName: iconName, accessibilityDescription: title)?
            .withSymbolConfiguration(.init(pointSize: 12.5, weight: .medium))

        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: 13, weight: .medium)

        countLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        countLabel.alignment = .right

        let stack = NSStackView(views: [iconView, titleLabel, .spacer, countLabel])
            .with(spacing: 10)
            .with(alignment: .centerY)
        addSubview(stack)
        stack.edges(equalTo: self, margins: .init(horizontal: 10, vertical: 7))
        height(equalTo: 32)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow],
            owner: self
        ))
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        applyTheme(isDark: MarginTheme.isDark(effectiveAppearance))
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        applyTheme(isDark: MarginTheme.isDark(effectiveAppearance))
    }

    override func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if bounds.contains(pt) {
            onClick?()
        }
    }

    func setCount(_ count: Int) {
        countLabel.stringValue = "\(count)"
    }

    func applyTheme(isDark: Bool) {
        if isSelected {
            layer?.backgroundColor = MarginTheme.nestedOverlay(isDark: isDark, alpha: 0.09).cgColor
            iconView.contentTintColor = MarginTheme.primaryText(isDark: isDark)
            titleLabel.textColor = MarginTheme.primaryText(isDark: isDark)
            countLabel.textColor = MarginTheme.primaryText(isDark: isDark).withAlphaComponent(0.85)
        } else {
            layer?.backgroundColor = isHovered
                ? MarginTheme.nestedOverlay(isDark: isDark, alpha: 0.05).cgColor
                : NSColor.clear.cgColor
            iconView.contentTintColor = MarginTheme.secondaryText(isDark: isDark)
            titleLabel.textColor = MarginTheme.secondaryText(isDark: isDark)
            countLabel.textColor = MarginTheme.subtleText(isDark: isDark)
        }
    }
}

private final class WorkspaceTaskRowView: NSTableCellView, NSTextFieldDelegate {

    var onToggleCompleted: ((Bool) -> Void)?
    var onCommitRename: ((String) -> Void)?

    private let cardView = NSView()
    private let checkboxButton = CursorButton(cursor: .pointingHand)
    private let titleField = NSTextField()
    private let durationBadge = NSTextField(labelWithString: "")
    private let listDot = NSView()

    private var task: WorkspaceTaskItem?
    private var accentColor: NSColor = .systemBlue
    private var isDark = true
    private var isHovered = false

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        cardView.wantsLayer = true
        cardView.layer?.cornerRadius = 8
        cardView.layer?.borderWidth = 1
        addSubview(cardView)
        cardView.edges(equalTo: self, margins: .init(horizontal: 2, vertical: 1))

        checkboxButton.isBordered = false
        checkboxButton.bezelStyle = .regularSquare
        checkboxButton.target = self
        checkboxButton.action = #selector(handleToggle)
        checkboxButton.size(equalTo: 18)

        titleField.isBordered = false
        titleField.drawsBackground = false
        titleField.focusRingType = .none
        titleField.font = .systemFont(ofSize: 13)
        titleField.lineBreakMode = .byTruncatingTail
        titleField.delegate = self

        durationBadge.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        durationBadge.setContentHuggingPriority(.required, for: .horizontal)

        listDot.wantsLayer = true
        listDot.layer?.cornerRadius = 3.5
        listDot.size(equalTo: 7)

        let stack = NSStackView(views: [checkboxButton, titleField, durationBadge, listDot])
            .with(spacing: 8)
            .with(alignment: .centerY)
        cardView.addSubview(stack)
        stack.edges(equalTo: cardView, margins: .init(horizontal: 8, vertical: 6))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow],
            owner: self
        ))
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        applyVisuals()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        applyVisuals()
    }

    func configure(task: WorkspaceTaskItem, accentColor: NSColor, isDark: Bool) {
        self.task = task
        self.accentColor = MarginTheme.readableAccent(accentColor, isDark: isDark)
        self.isDark = isDark

        titleField.stringValue = task.title
        if task.scheduledBlockCount > 0 {
            durationBadge.isHidden = false
            durationBadge.stringValue = WorkspaceViewModel.formattedDuration(task.scheduledDuration)
        } else {
            durationBadge.isHidden = true
            durationBadge.stringValue = ""
        }

        applyVisuals()
    }

    private func applyVisuals() {
        guard let task else { return }
        let completed = task.isCompleted

        let symbolName = completed ? "checkmark.circle.fill" : "circle"
        checkboxButton.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Complete")?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .regular))
        checkboxButton.contentTintColor = completed
            ? accentColor
            : MarginTheme.secondaryText(isDark: isDark).withAlphaComponent(0.75)

        let textColor = completed
            ? MarginTheme.subtleText(isDark: isDark)
            : MarginTheme.primaryText(isDark: isDark)

        if completed {
            titleField.attributedStringValue = NSAttributedString(
                string: task.title,
                attributes: [
                    .foregroundColor: textColor,
                    .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                    .font: NSFont.systemFont(ofSize: 13)
                ]
            )
        } else {
            titleField.textColor = textColor
            titleField.font = .systemFont(ofSize: 13)
        }

        durationBadge.textColor = MarginTheme.secondaryText(isDark: isDark)
        listDot.layer?.backgroundColor = accentColor.cgColor

        cardView.layer?.backgroundColor = isHovered
            ? MarginTheme.nestedOverlay(isDark: isDark, alpha: 0.06).cgColor
            : NSColor.clear.cgColor
        cardView.layer?.borderColor = isHovered
            ? MarginTheme.hairlineColor(isDark: isDark, elevated: true).cgColor
            : NSColor.clear.cgColor
    }

    @objc private func handleToggle() {
        guard let task else { return }
        onToggleCompleted?(!task.isCompleted)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard let task else { return }
        let updated = titleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if updated.isEmpty {
            titleField.stringValue = task.title
        } else if updated != task.title {
            onCommitRename?(updated)
        }
    }
}

private final class ListFilterPillButton: NSView {

    var onTap: (() -> Void)?
    var onRename: ((String) -> Void)?
    var onChangeColor: ((String) -> Void)?
    var onDelete: (() -> Void)?

    private let list: WorkspaceListItem
    private let dot = NSView()
    private let label = NSTextField(labelWithString: "")

    init(list: WorkspaceListItem, isSelected: Bool, isDark: Bool) {
        self.list = list
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.borderWidth = 1

        let accent = MarginTheme.readableAccent(list.color, isDark: isDark)
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3.5
        dot.layer?.backgroundColor = accent.cgColor
        dot.size(equalTo: 7)

        label.stringValue = list.title
        label.font = .systemFont(ofSize: 11.5, weight: isSelected ? .semibold : .medium)
        label.textColor = isSelected ? MarginTheme.primaryText(isDark: isDark) : MarginTheme.secondaryText(isDark: isDark)

        layer?.backgroundColor = isSelected
            ? MarginTheme.blockFill(accent: accent, isDark: isDark, isHovered: true).cgColor
            : MarginTheme.nestedOverlay(isDark: isDark, alpha: 0.04).cgColor
        layer?.borderColor = isSelected
            ? MarginTheme.blockBorder(accent: accent, isDark: isDark, isSelected: true).cgColor
            : MarginTheme.hairlineColor(isDark: isDark).cgColor

        let stack = NSStackView(views: [dot, label]).with(spacing: 6).with(alignment: .centerY)
        addSubview(stack)
        stack.edges(equalTo: self, margins: .init(horizontal: 8, vertical: 4))

        let menu = NSMenu()
        let renameItem = NSMenuItem(title: "重命名清单", action: #selector(handleRename), keyEquivalent: "")
        renameItem.target = self
        menu.addItem(renameItem)

        let colorMenu = NSMenu()
        for preset in MarginTheme.presetPaletteHexes {
            let item = NSMenuItem(title: preset.name, action: #selector(handleColor(_:)), keyEquivalent: "")
            item.representedObject = preset.hex
            item.target = self
            colorMenu.addItem(item)
        }
        let colorParent = NSMenuItem(title: "更改颜色", action: nil, keyEquivalent: "")
        colorParent.submenu = colorMenu
        menu.addItem(colorParent)

        menu.addItem(.separator())
        let delItem = NSMenuItem(title: "删除清单", action: #selector(handleDelete), keyEquivalent: "")
        delItem.target = self
        menu.addItem(delItem)
        self.menu = menu
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if bounds.contains(pt) {
            onTap?()
        }
    }

    @objc private func handleRename() {
        let alert = NSAlert()
        alert.messageText = "重命名清单"
        let field = NSTextField(string: list.title)
        field.frame = NSRect(x: 0, y: 0, width: 220, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn {
            let updated = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !updated.isEmpty { onRename?(updated) }
        }
    }

    @objc private func handleColor(_ sender: NSMenuItem) {
        if let hex = sender.representedObject as? String {
            onChangeColor?(hex)
        }
    }

    @objc private func handleDelete() {
        onDelete?()
    }
}

private final class NewListPopoverViewController: NSViewController {

    private let onCreate: (String, String) -> Void
    private let nameField = NSTextField()
    private var selectedHex = MarginTheme.presetPaletteHexes[0].hex
    private var swatchButtons: [(button: NSButton, hex: String)] = []

    init(onCreate: @escaping (String, String) -> Void) {
        self.onCreate = onCreate
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 220, height: 112))
        nameField.placeholderString = "清单名称（如：科研）"

        let swatchStack = NSStackView(.horizontal).with(spacing: 8)
        for preset in MarginTheme.presetPaletteHexes {
            let btn = CursorButton(cursor: .pointingHand)
            btn.title = ""
            btn.isBordered = false
            btn.wantsLayer = true
            btn.layer?.cornerRadius = 9
            btn.layer?.backgroundColor = (MarginTheme.color(fromHex: preset.hex) ?? .systemBlue).cgColor
            btn.layer?.borderWidth = preset.hex == selectedHex ? 2 : 0
            btn.layer?.borderColor = NSColor.white.cgColor
            btn.size(equalTo: 18)
            btn.target = self
            btn.action = #selector(selectSwatch(_:))
            swatchButtons.append((btn, preset.hex))
            swatchStack.addArrangedSubview(btn)
        }

        let createButton = NSButton(title: "创建清单", target: self, action: #selector(handleCreate))
        createButton.bezelStyle = .rounded
        createButton.keyEquivalent = "\r"

        let stack = NSStackView(views: [nameField, swatchStack, createButton])
            .with(orientation: .vertical)
            .with(alignment: .width)
            .with(spacing: 10)
        view.addSubview(stack)
        stack.edges(equalTo: view, margins: .init(horizontal: 14, vertical: 14))
    }

    @objc private func selectSwatch(_ sender: NSButton) {
        for entry in swatchButtons {
            if entry.button === sender {
                selectedHex = entry.hex
                entry.button.layer?.borderWidth = 2
            } else {
                entry.button.layer?.borderWidth = 0
            }
        }
    }

    @objc private func handleCreate() {
        let trimmed = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onCreate(trimmed, selectedHex)
    }
}
