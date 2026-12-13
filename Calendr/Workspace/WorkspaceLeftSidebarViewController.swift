//
//  WorkspaceLeftSidebarViewController.swift
//  Calendr
//
//  Left column ("Capture & Tasks") matching Margin's 2-column Workspace UI.
//  Supports quick Enter capture, inline editing, list filtering/creation,
//  drag-to-reorder, drag-to-calendar scheduling, and drop-to-unschedule.
//

import AppKit
import QuartzCore
import RxSwift

extension NSPasteboard.PasteboardType {
    static let marginTaskIds = NSPasteboard.PasteboardType("com.margin.workspace.task-ids")
    static let marginTimeBlockId = NSPasteboard.PasteboardType("com.margin.workspace.timeblock-id")
}

private enum SidebarRowMetrics {
    static let rowHeight: CGFloat = 30
    static let cornerRadius: CGFloat = 8
    static let horizontalInset: CGFloat = 10
    static let iconPointSize: CGFloat = 12.5
    static let iconWidth: CGFloat = 18
    static let itemSpacing: CGFloat = 10
}

private enum ListRowMetrics {
    static let height: CGFloat = 26
    static let visibleCount = 3
}

private final class QuickCaptureField: NSTextField {
    var onFocus: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        onFocus?()
        super.mouseDown(with: event)
    }
}

private final class QuickCaptureBox: NSView {
    weak var field: QuickCaptureField?

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point), let field else { return nil }
        return hit === field || hit.isDescendant(of: field) ? hit : self
    }

    override func mouseDown(with event: NSEvent) {
        if let field, window?.makeFirstResponder(field) == true {
            field.onFocus?()
        }
    }
}

final class WorkspaceLeftSidebarViewController: NSViewController {

    private let viewModel: WorkspaceViewModel
    private let disposeBag = DisposeBag()
    private var snapPopover: NSPopover?

    private let backgroundView = NSVisualEffectView()
    private let tintOverlay = NSView()
    private let calendarDivider = NSView()
    private var workspaceAppearance: WorkspaceAppearance = .glass
    private var workspaceGlassOpacity: Int = 35
    private struct ThemeKey: Equatable {
        let isDark: Bool
        let appearance: WorkspaceAppearance
        let glassOpacity: Int
    }
    private var lastThemeKey: ThemeKey?
    private let miniCalendar = SidebarMonthView()
    private let calendarViewport = NSView()
    private let listsScroll = NSScrollView()
    private let bucketSelectionPill = CALayer()
    private var bucketsStack: NSStackView!
    private var listHeight: NSLayoutConstraint?
    private var calendarRestTop: NSLayoutConstraint?
    private var captureFocused = false
    private var requestedListHeight: CGFloat = 0
    private var listCounts: [UUID: Int] = [:]

    // Quick Capture
    private let captureBox = QuickCaptureBox()
    private let captureIcon = NSImageView()
    private let captureField = QuickCaptureField()

    // Buckets
    private let inboxRow = SidebarBucketRow(iconName: "tray", title: Strings.Workspace.unscheduled)
    private let todayRow = SidebarBucketRow(iconName: "smallcircle.filled.circle", title: Strings.Workspace.today)
    private let scheduledRow = SidebarBucketRow(iconName: "calendar", title: Strings.Workspace.scheduled)

    // Tasks in the selected bucket
    private let sectionHeaderLabel = NSTextField(labelWithString: Strings.Workspace.unscheduled.uppercased())
    private let sectionMenuButton = SidebarMenuButton(cursor: .pointingHand)
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()
    private let emptyHintLabel = NSTextField(labelWithString: Strings.Workspace.emptyHint)

    // Lists Footer
    private let listsHeaderLabel = NSTextField(labelWithString: Strings.Workspace.lists.uppercased())
    private let addListButton = SidebarMenuButton(cursor: .pointingHand)
    private let listRows = NSStackView(.vertical)

    private var filterRows: [UUID: ListFilterRow] = [:]
    private var currentLists: [WorkspaceListItem] = []
    var onRevealSession: ((WorkspaceTimeBlockItem) -> Void)?
    private var schedules: [WorkspaceTaskSchedule] = [] {
        didSet { currentTasks = schedules.map(\.task) }
    }
    private var currentTasks: [WorkspaceTaskItem] = []
    private var expandedTaskIDs = Set<UUID>()
    private var expansionProgress: [UUID: CGFloat] = [:]
    private let motionRunner = MotionRunner()
    private var currentListFilterId: UUID?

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

    override func viewDidDisappear() {
        super.viewDidDisappear()
        motionRunner.finishAll()
    }

    func focusQuickCapture() {
        if view.window?.makeFirstResponder(captureField) == true {
            animateCaptureFocus(true)
        }
    }

    // MARK: - Setup

    private func setUpViews() {
        backgroundView.blendingMode = .behindWindow
        backgroundView.state = .active
        view.addSubview(backgroundView)
        backgroundView.edges(equalTo: view)

        tintOverlay.wantsLayer = true
        view.addSubview(tintOverlay)
        tintOverlay.edges(equalTo: view, margin: 8)
        tintOverlay.layer?.cornerRadius = 18
        tintOverlay.layer?.borderWidth = 1

        // Quick Capture box
        captureBox.wantsLayer = true
        captureBox.layer?.cornerRadius = SidebarRowMetrics.cornerRadius
        captureBox.layer?.borderWidth = 1

        captureIcon.image = NSImage(systemSymbolName: "plus", accessibilityDescription: "Add")?
            .withSymbolConfiguration(.init(pointSize: SidebarRowMetrics.iconPointSize, weight: .medium))
        captureIcon.imageScaling = .scaleNone
        captureIcon.imageAlignment = .alignCenter
        captureIcon.width(equalTo: SidebarRowMetrics.iconWidth)
        captureIcon.setContentHuggingPriority(.required, for: .horizontal)

        captureField.isBordered = false
        captureField.drawsBackground = false
        captureField.focusRingType = .none
        captureField.font = .systemFont(ofSize: 13)
        captureField.usesSingleLineMode = true
        captureField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        captureField.placeholderString = Self.cleanCapturePlaceholder
        captureField.delegate = self
        captureBox.field = captureField
        captureField.onFocus = { [weak self] in self?.animateCaptureFocus(true) }

        let captureStack = NSStackView(views: [captureIcon, captureField])
            .with(spacing: SidebarRowMetrics.itemSpacing)
            .with(alignment: .centerY)
        captureBox.addSubview(captureStack)
        captureStack.center(in: captureBox, orientation: .vertical)
        captureStack.leading(equalTo: captureBox, constant: SidebarRowMetrics.horizontalInset)
        captureStack.trailing(equalTo: captureBox, constant: -SidebarRowMetrics.horizontalInset)
        captureBox.height(equalTo: SidebarRowMetrics.rowHeight)

        // Buckets
        bucketsStack = NSStackView(views: [inboxRow, todayRow, scheduledRow])
            .with(orientation: .vertical)
            .with(alignment: .width)
            .with(spacing: 2)
        bucketsStack.wantsLayer = true
        bucketSelectionPill.cornerRadius = SidebarRowMetrics.cornerRadius
        bucketsStack.layer?.insertSublayer(bucketSelectionPill, at: 0)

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
        tableView.selectionHighlightStyle = .regular
        tableView.allowsMultipleSelection = true
        tableView.rowHeight = WorkspaceTaskRowView.headerHeight
        tableView.target = self
        tableView.action = #selector(toggleTaskRow)
        tableView.doubleAction = #selector(renameTaskRow)
        tableView.style = .plain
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
        listRows.spacing = 0
        listRows.translatesAutoresizingMaskIntoConstraints = false
        listRows.alignment = .width
        listsScroll.drawsBackground = false
        listsScroll.hasVerticalScroller = true
        listsScroll.autohidesScrollers = true
        listsScroll.scrollerStyle = .overlay
        listsScroll.verticalScroller?.refusesFirstResponder = true
        listsScroll.documentView = listRows
        listRows.top(equalTo: listsScroll.contentView)
        listRows.leading(equalTo: listsScroll.contentView)
        listRows.width(equalTo: listsScroll.contentView)
        // Let overflow scroll before compressing the header or the task area.
        listHeight = listsScroll.height(equalTo: 0, priority: .init(740))

        let topContent = NSStackView(views: [captureBox, bucketsStack, sectionHeader])
            .with(orientation: .vertical).with(alignment: .width).with(spacing: 10)
        calendarDivider.wantsLayer = true
        calendarDivider.height(equalTo: 1)
        let footerContent = NSStackView(views: [listsHeader, listsScroll, calendarDivider])
            .with(orientation: .vertical).with(alignment: .width).with(spacing: 6)
        miniCalendar.onSelect = { [weak self] date in self?.viewModel.navigate(date: date) }

        for child in [topContent, listContainer, footerContent] {
            view.addSubview(child)
            child.leading(equalTo: view, constant: 20)
            child.trailing(equalTo: view, constant: -20)
        }
        topContent.top(equalTo: view, constant: 44)
        listContainer.top(equalTo: topContent.bottomAnchor, constant: 2)
        footerContent.top(equalTo: listContainer.bottomAnchor, constant: 8)
        // Keep at least one task visible when the window is short and the sidebar is wide.
        listContainer.height(greaterThanOrEqualTo: 44)
        // Clip the translated month at the sidebar edge, keeping its day cells full size.
        calendarViewport.clipsToBounds = true
        view.addSubview(calendarViewport)
        calendarViewport.leading(equalTo: footerContent)
        calendarViewport.trailing(equalTo: footerContent)
        calendarViewport.top(equalTo: calendarDivider.bottomAnchor)
        calendarViewport.bottom(equalTo: view, constant: -18)
        calendarViewport.height(greaterThanOrEqualTo: 0)
        calendarViewport.addSubview(miniCalendar)
        footerContent.bottomAnchor.constraint(equalTo: miniCalendar.contentTopAnchor, constant: -6).isActive = true
        miniCalendar.center(in: footerContent, orientation: .horizontal)
        miniCalendar.height(equalTo: miniCalendar.widthAnchor)
        miniCalendar.width(lessThanOrEqualTo: footerContent.widthAnchor)
        miniCalendar.width(equalTo: footerContent.widthAnchor, priority: .defaultHigh)

        // Mirror the actual scroll viewport height from its compact baseline.
        // Each extra point moves the month down one point, leaving the list header fixed.
        let travel = NSLayoutGuide()
        view.addLayoutGuide(travel)
        calendarRestTop = travel.topAnchor.constraint(equalTo: calendarViewport.bottomAnchor)
        calendarRestTop?.isActive = true
        NSLayoutConstraint.activate([
            travel.leadingAnchor.constraint(equalTo: calendarViewport.leadingAnchor),
            travel.widthAnchor.constraint(equalToConstant: 0),
            travel.heightAnchor.constraint(equalTo: listsScroll.heightAnchor),
            travel.bottomAnchor.constraint(equalTo: miniCalendar.bottomAnchor)
        ])
    }

    private func setUpBindings() {
        viewModel.workspaceAppearance
            .distinctUntilChanged()
            .bind { [weak self] in
                MarginTheme.workspaceAppearance = $0
                self?.workspaceAppearance = $0
                self?.applyTheme()
            }
            .disposed(by: disposeBag)

        viewModel.workspaceGlassOpacity
            .distinctUntilChanged()
            .bind { [weak self] in
                self?.workspaceGlassOpacity = $0
                self?.applyTheme()
            }
            .disposed(by: disposeBag)

        Observable.combineLatest(
            viewModel.focusDate,
            viewModel.dateProvider.calendarUpdated.startWith(viewModel.dateProvider.calendar)
        )
        .observe(on: MainScheduler.instance)
        .bind { [weak self] focus, calendar in
            guard let self else { return }
            miniCalendar.configure(focus: focus, today: viewModel.dateProvider.now, calendar: calendar)
        }
        .disposed(by: disposeBag)

        Observable.combineLatest(
            viewModel.dataProvider.timeBlocks,
            viewModel.dataProvider.events,
            viewModel.lists,
            viewModel.dateProvider.calendarUpdated.startWith(viewModel.dateProvider.calendar)
        )
        .map { blocks, events, lists, cal -> [Date: [NSColor]] in
            let order = Dictionary(uniqueKeysWithValues: lists.enumerated().map { ($1.id, $0) })
            let colors = Dictionary(uniqueKeysWithValues: lists.map { ($0.id, $0.color) })
            var perDay: [Date: Set<UUID>] = [:]
            func add(listId: UUID, start: Date, end: Date) {
                var day = cal.startOfDay(for: start)
                var guardCount = 0
                while day < end, guardCount < 62 {
                    perDay[day, default: []].insert(listId)
                    guard let next = cal.date(byAdding: .day, value: 1, to: day) else { break }
                    day = next
                    guardCount += 1
                }
            }
            blocks.forEach { add(listId: $0.listId, start: $0.startDate, end: $0.endDate) }
            events.forEach { add(listId: $0.listId, start: $0.startDate, end: $0.endDate) }
            return perDay.mapValues { ids in
                ids.filter { colors[$0] != nil }
                    .sorted { (order[$0] ?? .max) < (order[$1] ?? .max) }
                    .prefix(3)
                    .compactMap { colors[$0] }
            }
        }
        .observe(on: MainScheduler.instance)
        .bind { [weak self] markers in self?.miniCalendar.setMarkers(markers) }
        .disposed(by: disposeBag)

        viewModel.dataProvider.tasks
            .map { tasks in
                tasks.reduce(into: [UUID: Int]()) { counts, task in
                    if !task.isCompleted { counts[task.listId, default: 0] += 1 }
                }
            }
            .distinctUntilChanged()
            .observe(on: MainScheduler.instance)
            .bind { [weak self] counts in
                self?.listCounts = counts
                self?.rebuildListRows()
            }
            .disposed(by: disposeBag)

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
                inboxRow.isSelected = bucket == .inbox
                todayRow.isSelected = bucket == .today
                scheduledRow.isSelected = bucket == .scheduled
                switch bucket {
                case .inbox: sectionHeaderLabel.stringValue = Strings.Workspace.unscheduled.uppercased()
                case .today: sectionHeaderLabel.stringValue = Strings.Workspace.today.uppercased()
                case .scheduled: sectionHeaderLabel.stringValue = Strings.Workspace.scheduled.uppercased()
                }
                updateBucketSelection(bucket)
            }
            .disposed(by: disposeBag)

        viewModel.lists
            .bind { [weak self] lists in
                guard let self else { return }
                currentLists = lists
                rebuildListRows()
                refreshVisibleTasks()
            }
            .disposed(by: disposeBag)

        viewModel.selectedListFilterId
            .bind { [weak self] filterId in
                self?.currentListFilterId = filterId
                self?.rebuildListRows()
            }
            .disposed(by: disposeBag)

        viewModel.sidebarSchedules
            .bind { [weak self] rows in self?.applySchedules(rows) }
            .disposed(by: disposeBag)

        viewModel.linkedTaskID
            .distinctUntilChanged()
            .bind { [weak self] id in
                guard let self, let id, tableView.editedRow == -1,
                      let row = currentTasks.firstIndex(where: { $0.id == id }),
                      !tableView.selectedRowIndexes.contains(row) else { return }
                tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                tableView.scrollRowToVisible(row)
            }
            .disposed(by: disposeBag)
    }

    private func applySchedules(_ rows: [WorkspaceTaskSchedule]) {
        let old = Dictionary(uniqueKeysWithValues: schedules.map { ($0.task.id, $0) })
        let ids = rows.map { $0.task.id }
        let selected = Set(tableView.selectedRowIndexes.compactMap { oldIndex in
            currentTasks.indices.contains(oldIndex) ? currentTasks[oldIndex].id : nil
        })
        let changes = ids.difference(from: currentTasks.map(\.id))
        var removed = IndexSet()
        var inserted = IndexSet()
        for change in changes {
            switch change {
            case .remove(let index, _, _): removed.insert(index)
            case .insert(let index, _, _): inserted.insert(index)
            }
        }
        let animated = view.window?.isVisible == true && !MarginMotion.reduceMotionEnabled
        let changed = IndexSet(rows.indices.filter { old[ids[$0]] != rows[$0] && !inserted.contains($0) })
        emptyHintLabel.isHidden = !rows.isEmpty
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animated ? MarginMotion.selection.duration : 0
            tableView.beginUpdates()
            schedules = rows
            if !removed.isEmpty { tableView.removeRows(at: removed, withAnimation: animated ? .effectFade : []) }
            if !inserted.isEmpty { tableView.insertRows(at: inserted, withAnimation: animated ? .effectFade : []) }
            tableView.endUpdates()
            if !changed.isEmpty { tableView.noteHeightOfRows(withIndexesChanged: changed) }
        }
        if !changes.isEmpty {
            let selection = IndexSet(ids.indices.filter { selected.contains(ids[$0]) })
            if selection != tableView.selectedRowIndexes {
                tableView.selectRowIndexes(selection, byExtendingSelection: false)
            }
        }
        refreshVisibleTasks(changed)
    }

    private func refreshVisibleTasks(_ changed: IndexSet? = nil) {
        tableView.enumerateAvailableRowViews { [weak self] _, index in
            guard let self, currentTasks.indices.contains(index), changed?.contains(index) != false,
                  index != tableView.editedRow,
                  let cell = tableView.view(atColumn: 0, row: index, makeIfNecessary: false) as? WorkspaceTaskRowView,
                  !cell.isRenaming else { return }
            configure(cell, row: index)
        }
    }

    private func applyTheme() {
        let isDark = MarginTheme.isDark(view.effectiveAppearance)
        // Skip the expensive list/table rebuild when neither input changed.
        let themeKey = ThemeKey(isDark: isDark, appearance: workspaceAppearance, glassOpacity: workspaceGlassOpacity)
        guard themeKey != lastThemeKey else { return }
        lastThemeKey = themeKey
        view.wantsLayer = true
        let glass = workspaceAppearance == .glass
        let backdropAlpha = MarginTheme.glassBackdropAlpha(workspaceGlassOpacity)
        view.layer?.backgroundColor = (glass ? NSColor.clear : MarginTheme.canvasBackground(isDark: isDark)).cgColor
        backgroundView.isHidden = !glass || backdropAlpha <= 0
        backgroundView.alphaValue = glass ? backdropAlpha : 0
        backgroundView.material = MarginTheme.workspaceMaterial(isDark: isDark, opacity: workspaceGlassOpacity)
        let tint = glass
            ? MarginTheme.sidebarGlassTint(isDark: isDark, opacity: workspaceGlassOpacity)
            : MarginTheme.sidebarBackground(isDark: isDark)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tintOverlay.layer?.backgroundColor = tint.cgColor
        tintOverlay.layer?.borderColor = MarginTheme.hairlineColor(isDark: isDark).cgColor
        CATransaction.commit()
        calendarDivider.layer?.backgroundColor = MarginTheme.hairlineColor(isDark: isDark).cgColor
        miniCalendar.refresh()

        captureBox.layer?.backgroundColor = MarginTheme.inputBackground(isDark: isDark).cgColor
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

        bucketSelectionPill.backgroundColor = MarginTheme.selectedBackground(isDark: isDark).cgColor
        [inboxRow, todayRow, scheduledRow].forEach { $0.applyTheme(isDark: isDark) }
        rebuildListRows()
        refreshVisibleTasks()
    }

    private static var cleanCapturePlaceholder: String {
        let raw = Strings.Workspace.capturePlaceholder
        return raw.hasPrefix("+ ") ? String(raw.dropFirst(2)) : raw
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        if let bucket = try? viewModel.selectedBucket.value() { updateBucketSelection(bucket) }
    }

    private func updateBucketSelection(_ bucket: WorkspaceBucket) {
        let row: NSView
        switch bucket {
        case .inbox: row = inboxRow
        case .today: row = todayRow
        case .scheduled: row = scheduledRow
        }
        let target = row.convert(row.bounds, to: bucketsStack)
        guard !target.isEmpty, target != bucketSelectionPill.frame else { return }
        MarginMotion.move(bucketSelectionPill, to: target, animated: view.window?.isVisible == true)
    }

    private func updateListHeight() {
        guard let listHeight, let calendarRestTop else { return }
        let compact = CGFloat(min(ListRowMetrics.visibleCount, currentLists.count)) * ListRowMetrics.height
        let target = captureFocused ? CGFloat(currentLists.count) * ListRowMetrics.height : compact
        guard requestedListHeight != target else { return }
        requestedListHeight = target

        let startHeight = listsScroll.frame.height
        let visibleTarget = min(target, max(compact, startHeight + calendarViewport.frame.height))
        let startTop = calendarRestTop.constant
        let update: (CGFloat) -> Void = { progress in
            // Keep the full preferred height after motion so resizing can reveal more rows.
            listHeight.constant = progress >= 1 ? target : startHeight + (visibleTarget - startHeight) * progress
            calendarRestTop.constant = startTop + (-compact - startTop) * progress
        }
        guard view.window?.isVisible == true, !MarginMotion.reduceMotionEnabled else {
            motionRunner.cancel("capture.lists")
            update(1)
            restoreListScroller()
            return
        }

        // Intermediate clip sizes can briefly reveal the overlay thumb.
        // Leave space-reserving system scrollbars alone to avoid a width change.
        if listsScroll.scrollerStyle == .overlay {
            listsScroll.hasVerticalScroller = false
        }
        motionRunner.run("capture.lists", timing: MarginMotion.disclosure, update: update) { [weak self] in
            self?.restoreListScroller()
        }
    }

    private func restoreListScroller() {
        guard !listsScroll.hasVerticalScroller else { return }
        view.layoutSubtreeIfNeeded()
        listsScroll.hasVerticalScroller = true
        listsScroll.verticalScroller?.refusesFirstResponder = true
    }

    private func rebuildListRows() {
        let ids = Set(currentLists.map(\.id))
        for (id, row) in filterRows where !ids.contains(id) {
            listRows.removeArrangedSubview(row)
            row.removeFromSuperview()
            filterRows[id] = nil
        }
        let isDark = MarginTheme.isDark(view.effectiveAppearance)
        updateListHeight()
        for (index, list) in currentLists.enumerated() {
            let selected = currentListFilterId == list.id
            let count = listCounts[list.id, default: 0]
            if let row = filterRows[list.id] {
                if listRows.arrangedSubviews.firstIndex(of: row) != index {
                    listRows.removeArrangedSubview(row)
                    listRows.insertArrangedSubview(row, at: index)
                }
                row.update(count: count, list: list, isSelected: selected, isDark: isDark)
                continue
            }
            let row = ListFilterRow(count: count, list: list, isSelected: selected, isDark: isDark)
            filterRows[list.id] = row
            row.onTap = { [weak self] in
                self?.viewModel.toggleListFilter(list.id)
            }
            row.onRename = { [weak self] newTitle in
                self?.viewModel.updateList(id: list.id, title: newTitle, colorHex: nil)
            }
            row.onChangeColor = { [weak self] hex in
                self?.viewModel.updateList(id: list.id, title: nil, colorHex: hex)
            }
            row.onDelete = { [weak self] in
                self?.viewModel.deleteList(id: list.id)
            }
            listRows.insertArrangedSubview(row, at: index)
            if view.window?.isVisible == true, !MarginMotion.reduceMotionEnabled {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0
                fade.toValue = 1
                fade.duration = MarginMotion.disclosure.duration
                row.layer?.add(fade, forKey: "insert")
            }
        }
    }

    // MARK: - Actions

    @objc private func handleSectionMenu(_ sender: NSButton) {
        let popover = NSPopover()
        popover.behavior = .transient
        let vc = WorkspaceSnapSliderViewController(viewModel: viewModel)
        popover.contentViewController = vc
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
        snapPopover = popover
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

    func controlTextDidBeginEditing(_ obj: Notification) {
        animateCaptureFocus(true)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        animateCaptureFocus(false)
    }

    private func animateCaptureFocus(_ focused: Bool) {
        guard captureFocused != focused else { return }
        captureFocused = focused
        updateListHeight()
        let isDark = MarginTheme.isDark(view.effectiveAppearance)
        let background = focused
            ? MarginTheme.nestedOverlay(isDark: isDark, alpha: 0.08).cgColor
            : MarginTheme.inputBackground(isDark: isDark).cgColor
        let border = focused
            ? MarginTheme.activeSegmentBackground(isDark: isDark).cgColor
            : MarginTheme.hairlineColor(isDark: isDark).cgColor

        for (key, color) in [("backgroundColor", background), ("borderColor", border)] where !MarginMotion.reduceMotionEnabled {
            let animation = CABasicAnimation(keyPath: key)
            animation.fromValue = key == "backgroundColor"
                ? captureBox.layer?.presentation()?.backgroundColor
                : captureBox.layer?.presentation()?.borderColor
            animation.toValue = color
            animation.duration = MarginMotion.focus.duration
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
            captureBox.layer?.add(animation, forKey: "focus.\(key)")
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        captureBox.layer?.backgroundColor = background
        captureBox.layer?.borderColor = border
        CATransaction.commit()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if control === captureField && commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            view.window?.makeFirstResponder(nil)
            animateCaptureFocus(false)
            return true
        }
        if control === captureField && commandSelector == #selector(NSResponder.insertNewline(_:)) {
            let text = captureField.stringValue
            if viewModel.quickCaptureTask(title: text) != nil {
                captureField.stringValue = ""
                view.window?.makeFirstResponder(captureField)
            }
            return true
        }
        return false
    }
}

// MARK: - NSTableViewDataSource & Delegate (Inline Edit, Reorder & Drag-to-Schedule)

private final class TaskSelectionRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        NSColor.controlAccentColor.withAlphaComponent(0.20).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 0), xRadius: 7, yRadius: 7).fill()
    }
}

extension WorkspaceLeftSidebarViewController: NSTableViewDataSource, NSTableViewDelegate {

    private func sessions(at row: Int) -> [WorkspaceTimeBlockItem] {
        guard schedules.indices.contains(row) else { return [] }
        return schedules[row].sessions
    }

    private func disclosureProgress(at row: Int) -> CGFloat {
        guard schedules.indices.contains(row) else { return 0 }
        let id = schedules[row].task.id
        if motionRunner.isAnimating("disclosure.\(id.uuidString)") {
            return expansionProgress[id] ?? 0
        }
        return expandedTaskIDs.contains(id) ? 1 : 0
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        let extra = CGFloat(sessions(at: row).count) * WorkspaceTaskRowView.sessionHeight * disclosureProgress(at: row)
        return WorkspaceTaskRowView.headerHeight + extra
    }

    @objc private func toggleTaskRow() {
        let row = tableView.clickedRow >= 0 ? tableView.clickedRow : tableView.selectedRow
        guard schedules.indices.contains(row), tableView.numberOfSelectedRows <= 1,
              !NSEvent.modifierFlags.contains(.command), !NSEvent.modifierFlags.contains(.shift) else { return }
        let task = schedules[row].task
        viewModel.selectedCalendarItemId.onNext(nil)
        viewModel.linkedTaskID.onNext(task.id)
        toggleSessions(for: task.id)
    }

    private func toggleSessions(for id: UUID) {
        guard let row = schedules.firstIndex(where: { $0.task.id == id }), !schedules[row].sessions.isEmpty else { return }
        if !expandedTaskIDs.insert(id).inserted { expandedTaskIDs.remove(id) }

        let target: CGFloat = expandedTaskIDs.contains(id) ? 1 : 0
        let key = "disclosure.\(id.uuidString)"
        let from = expansionProgress[id] ?? (target == 1 ? 0 : 1)
        expansionProgress[id] = from
        motionRunner.run(key, timing: MarginMotion.disclosure, update: { [weak self] progress in
            guard let self else { return }
            expansionProgress[id] = MarginMotion.lerp(from, target, progress)
            guard let index = currentTasks.firstIndex(where: { $0.id == id }) else { return }
            NSAnimationContext.runAnimationGroup { context in
                // The motion runner already interpolates height. Avoid nested AppKit easing.
                context.duration = 0
                self.tableView.noteHeightOfRows(withIndexesChanged: IndexSet(integer: index))
                self.updateDisclosureCell(row: index)
            }
        }, completion: { [weak self] in
            guard let self else { return }
            expansionProgress[id] = nil
        })
    }

    private func updateDisclosureCell(row: Int) {
        guard let cell = tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? WorkspaceTaskRowView else { return }
        cell.setDisclosureProgress(disclosureProgress(at: row))
    }

    @objc private func renameTaskRow() {
        let row = tableView.clickedRow
        guard schedules.indices.contains(row),
              let cell = tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? WorkspaceTaskRowView else { return }
        cell.beginRename()
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let id = NSUserInterfaceItemIdentifier("TaskSelectionRowView")
        let view = tableView.makeView(withIdentifier: id, owner: self) as? TaskSelectionRowView ?? TaskSelectionRowView()
        view.identifier = id
        return view
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        currentTasks.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < currentTasks.count else { return nil }
        let id = NSUserInterfaceItemIdentifier("WorkspaceTaskRowView")
        let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? WorkspaceTaskRowView) ?? WorkspaceTaskRowView(identifier: id)
        configure(cell, row: row)
        return cell
    }

    private func configure(_ cell: WorkspaceTaskRowView, row: Int) {
        let task = currentTasks[row]
        let listColor = currentLists.first(where: { $0.id == task.listId })?.color ?? NSColor.systemBlue
        let isDark = MarginTheme.isDark(view.effectiveAppearance)

        cell.configure(task: task, accentColor: listColor, isDark: isDark)
        let rowSessions = sessions(at: row)
        cell.setSessions(rowSessions, expandable: !rowSessions.isEmpty,
                         calendar: viewModel.dateProvider.calendar)
        cell.setDisclosureProgress(disclosureProgress(at: row))
        cell.onDisclosure = { [weak self] in self?.toggleSessions(for: task.id) }
        cell.onReveal = { [weak self] block in self?.onRevealSession?(block) }
        cell.onToggleSession = { [weak self] block in self?.viewModel.toggleSessionCompleted(block) }
        cell.onToggleCompleted = { [weak self] completed in
            self?.viewModel.toggleTaskCompleted(id: task.id, isCompleted: completed)
        }
        cell.onCommitRename = { [weak self] newTitle in
            self?.viewModel.renameTask(id: task.id, title: newTitle)
        }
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
            title: task.isCompleted ? Strings.Workspace.markIncomplete : Strings.Workspace.markComplete,
            action: #selector(contextToggleTask(_:)),
            keyEquivalent: ""
        )
        toggleItem.representedObject = task
        toggleItem.target = self
        menu.addItem(toggleItem)

        let schedule = NSMenuItem(title: Strings.Workspace.multipleDays, action: #selector(scheduleAcrossDays(_:)), keyEquivalent: "")
        schedule.target = self
        schedule.representedObject = task
        menu.addItem(schedule)

        let listMenu = NSMenu()
        for list in currentLists {
            let item = NSMenuItem(title: list.title, action: #selector(contextAssignList(_:)), keyEquivalent: "")
            item.representedObject = (task.id, list.id)
            item.state = list.id == task.listId ? .on : .off
            item.target = self
            listMenu.addItem(item)
        }
        let assignItem = NSMenuItem(title: Strings.Workspace.moveToList, action: nil, keyEquivalent: "")
        assignItem.submenu = listMenu
        menu.addItem(assignItem)

        menu.addItem(.separator())

        let deleteItem = NSMenuItem(title: Strings.Workspace.deleteTask, action: #selector(contextDeleteTask(_:)), keyEquivalent: "")
        deleteItem.representedObject = task.id
        deleteItem.target = self
        menu.addItem(deleteItem)
    }

    @objc private func scheduleAcrossDays(_ sender: NSMenuItem) {
        guard let task = sender.representedObject as? WorkspaceTaskItem else { return }
        let calendar = viewModel.dateProvider.calendar
        let date = (try? viewModel.focusDate.value()) ?? viewModel.dateProvider.now
        let start = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: date) ?? date
        let minutes = UserDefaults.standard.integer(forKey: "workspace.dropMinutes")
        let editor = TaskSessionEditor(calendar: calendar, start: start, minutes: (5...1440).contains(minutes) ? minutes : 60)
        let alert = NSAlert()
        alert.messageText = task.title
        alert.informativeText = Strings.Workspace.dayHint
        alert.accessoryView = editor
        alert.addButton(withTitle: Strings.Workspace.save)
        alert.addButton(withTitle: Strings.Workspace.cancel)
        while alert.runModal() == .alertFirstButtonReturn {
            guard let plan = WorkspaceViewModel.sessionPlan(task: task, sessions: editor.sessions),
                  let first = plan.first else {
                alert.informativeText = Strings.Workspace.dayError
                continue
            }
            guard viewModel.scheduleTasks(plan) else {
                alert.informativeText = Strings.Workspace.dayFailed
                continue
            }
            viewModel.navigate(bucket: .scheduled, date: first.startDate)
            if plan.contains(where: { calendar.isDateInWeekend($0.startDate) }) {
                viewModel.showWeekend.onNext(true)
            }
            return
        }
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

private final class TaskSessionEditor: NSView {
    private final class Rows: NSView {
        override var isFlipped: Bool { true }
    }

    private let calendar: Calendar
    private let rows = Rows()
    private var controls: [(date: NSDatePicker, minutes: NSTextField, remove: NSButton)] = []

    var sessions: [(start: Date, minutes: Int)] {
        controls.map {
            let start = calendar.dateInterval(of: .minute, for: $0.date.dateValue)?.start ?? $0.date.dateValue
            return (start, Int($0.minutes.stringValue.trimmingCharacters(in: .whitespaces)) ?? 0)
        }
    }

    init(calendar: Calendar, start: Date, minutes: Int) {
        self.calendar = calendar
        super.init(frame: NSRect(x: 0, y: 0, width: 370, height: 180))
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 36, width: 370, height: 144))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.documentView = rows
        addSubview(scroll)
        let add = NSButton(title: Strings.Workspace.anotherDay, target: self, action: #selector(addDay))
        add.sizeToFit()
        addSubview(add)
        append(start: start, minutes: minutes)
        addDay()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func addDay() {
        guard let last = sessions.last, let next = calendar.date(byAdding: .day, value: 1, to: last.start) else { return }
        append(start: next, minutes: last.minutes)
    }

    private func append(start: Date, minutes: Int) {
        let date = NSDatePicker()
        date.datePickerStyle = .textFieldAndStepper
        date.datePickerElements = [.yearMonthDay, .hourMinute]
        date.calendar = calendar
        date.timeZone = calendar.timeZone
        date.dateValue = start
        let field = NSTextField(string: String(minutes))
        field.setAccessibilityLabel(Strings.Workspace.dropDuration)
        let remove = NSButton(title: "−", target: self, action: #selector(removeDay(_:)))
        remove.toolTip = Strings.Workspace.removeSlot
        remove.setAccessibilityLabel(Strings.Workspace.removeSlot)
        controls.append((date, field, remove))
        rows.addSubview(date)
        rows.addSubview(field)
        rows.addSubview(remove)
        arrange()
        rows.scrollToVisible(date.frame)
    }

    @objc private func removeDay(_ sender: NSButton) {
        guard controls.count > 1, let index = controls.firstIndex(where: { $0.remove === sender }) else { return }
        let row = controls.remove(at: index)
        row.date.removeFromSuperview()
        row.minutes.removeFromSuperview()
        row.remove.removeFromSuperview()
        arrange()
    }

    private func arrange() {
        rows.frame.size = NSSize(width: 350, height: max(144, CGFloat(controls.count) * 36))
        for (index, row) in controls.enumerated() {
            let y = CGFloat(index) * 36 + 4
            row.date.frame = NSRect(x: 0, y: y, width: 242, height: 26)
            row.minutes.frame = NSRect(x: 248, y: y, width: 58, height: 24)
            row.remove.frame = NSRect(x: 310, y: y, width: 38, height: 26)
            row.remove.isEnabled = controls.count > 1
        }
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

private final class SidebarMenuButton: CursorButton {
    override func mouseDown(with event: NSEvent) {
        guard !MarginMotion.reduceMotionEnabled else {
            super.mouseDown(with: event)
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = MarginMotion.press.duration
            animator().alphaValue = 0.62
        }
        super.mouseDown(with: event)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = MarginMotion.hover.duration
            animator().alphaValue = 1
        }
    }
}

private final class SidebarBucketRow: NSView {

    var onClick: (() -> Void)?

    var isSelected: Bool = false {
        didSet {
            if isSelected != oldValue {
                if window?.isVisible == true, !MarginMotion.reduceMotionEnabled {
                    let fade = CATransition()
                    fade.type = .fade
                    fade.duration = MarginMotion.selection.duration
                    layer?.add(fade, forKey: "selection")
                }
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
        layer?.cornerRadius = SidebarRowMetrics.cornerRadius

        iconView.image = NSImage(systemSymbolName: iconName, accessibilityDescription: title)?
            .withSymbolConfiguration(.init(pointSize: SidebarRowMetrics.iconPointSize, weight: .medium))
        iconView.imageScaling = .scaleNone
        iconView.imageAlignment = .alignCenter
        iconView.width(equalTo: SidebarRowMetrics.iconWidth)
        iconView.setContentHuggingPriority(.required, for: .horizontal)

        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: 13, weight: .medium)

        countLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        countLabel.alignment = .right

        let stack = NSStackView(views: [iconView, titleLabel, .spacer, countLabel])
            .with(spacing: SidebarRowMetrics.itemSpacing)
            .with(alignment: .centerY)
        addSubview(stack)
        stack.center(in: self, orientation: .vertical)
        stack.leading(equalTo: self, constant: SidebarRowMetrics.horizontalInset)
        stack.trailing(equalTo: self, constant: -SidebarRowMetrics.horizontalInset)
        height(equalTo: SidebarRowMetrics.rowHeight)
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
        // The shared pill owns the selected background so it can slide.
        layer?.backgroundColor = !isSelected && isHovered
            ? MarginTheme.nestedOverlay(isDark: isDark, alpha: 0.05).cgColor
            : NSColor.clear.cgColor
        if isSelected {
            iconView.contentTintColor = MarginTheme.primaryText(isDark: isDark)
            titleLabel.textColor = MarginTheme.primaryText(isDark: isDark)
            countLabel.textColor = MarginTheme.primaryText(isDark: isDark).withAlphaComponent(0.85)
        } else {
            iconView.contentTintColor = MarginTheme.secondaryText(isDark: isDark)
            titleLabel.textColor = MarginTheme.secondaryText(isDark: isDark)
            countLabel.textColor = MarginTheme.subtleText(isDark: isDark)
        }
    }
}

private final class WorkspaceTaskRowView: NSTableCellView, NSTextFieldDelegate {

    static let headerHeight: CGFloat = 32
    static let sessionHeight: CGFloat = 26
    var onDisclosure: (() -> Void)?
    var onReveal: ((WorkspaceTimeBlockItem) -> Void)?
    private let disclosure = CursorButton(cursor: .pointingHand)
    private var sessionButtons: [NSButton] = []
    private var sessionChecks: [NSButton] = []
    private var sessions: [WorkspaceTimeBlockItem] = []

    var onToggleCompleted: ((Bool) -> Void)?
    var onToggleSession: ((WorkspaceTimeBlockItem) -> Void)?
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
        cardView.clipsToBounds = true
        cardView.layer?.cornerRadius = 8
        cardView.layer?.borderWidth = 1
        addSubview(cardView)
        cardView.edges(equalTo: self, margins: .init(horizontal: 2, vertical: 1))

        checkboxButton.wantsLayer = true
        titleField.wantsLayer = true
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

        disclosure.isBordered = false
        disclosure.wantsLayer = true
        disclosure.target = self
        disclosure.action = #selector(handleDisclosure)
        disclosure.toolTip = Strings.Workspace.toggleSessions
        disclosure.setAccessibilityLabel(Strings.Workspace.toggleSessions)
        disclosure.size(equalTo: 14)
        titleField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let stack = NSStackView(views: [disclosure, checkboxButton, titleField, durationBadge, listDot])
            .with(spacing: 8)
            .with(alignment: .centerY)
        cardView.addSubview(stack)
        stack.leading(equalTo: cardView, constant: 8)
        stack.trailing(equalTo: cardView, constant: -8)
        stack.top(equalTo: cardView, constant: 4)
        stack.height(equalTo: Self.headerHeight - 10)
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

    var isRenaming: Bool { titleField.currentEditor() != nil }

    func configure(task: WorkspaceTaskItem, accentColor: NSColor, isDark: Bool) {
        if self.task?.id == task.id, self.task?.isCompleted != task.isCompleted {
            animateCompletion()
        }
        self.task = task
        self.accentColor = MarginTheme.readableAccent(accentColor, isDark: isDark)
        self.isDark = isDark

        titleField.stringValue = task.title
        if task.scheduledBlockCount > 0 {
            durationBadge.isHidden = false
            let duration = WorkspaceViewModel.formattedDuration(task.scheduledDuration)
            durationBadge.stringValue = task.scheduledBlockCount > 1 ? "\(task.scheduledBlockCount) · \(duration)" : duration
        } else {
            durationBadge.isHidden = true
            durationBadge.stringValue = ""
        }

        applyVisuals()
    }

    func setDisclosureProgress(_ progress: CGFloat) {
        let angle = (CGFloat.pi / 2) * min(1, max(0, progress))
        guard let layer = disclosure.layer else { return }
        let x = layer.bounds.width * (0.5 - layer.anchorPoint.x)
        let y = layer.bounds.height * (0.5 - layer.anchorPoint.y)
        var transform = CATransform3DMakeTranslation(x, y, 0)
        transform = CATransform3DRotate(transform, disclosure.isFlipped ? angle : -angle, 0, 0, 1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = CATransform3DTranslate(transform, -x, -y, 0)
        CATransaction.commit()
        for (index, button) in sessionButtons.enumerated() {
            let fraction = max(0, min(1, progress * CGFloat(sessionButtons.count) - CGFloat(index)))
            button.alphaValue = fraction
            sessionChecks[index].alphaValue = fraction
            button.isHidden = fraction == 0
            sessionChecks[index].isHidden = fraction == 0
        }
    }

    func setSessions(_ blocks: [WorkspaceTimeBlockItem], expandable: Bool, calendar: Calendar) {
        sessions = blocks
        disclosure.isHidden = !expandable
        disclosure.image = NSImage(systemSymbolName: "chevron.right",
                                   accessibilityDescription: Strings.Workspace.toggleSessions)?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
        disclosure.contentTintColor = MarginTheme.secondaryText(isDark: isDark)
        titleField.isSelectable = !expandable
        titleField.isEditable = !expandable
        sessionButtons.forEach { $0.removeFromSuperview() }
        sessionButtons.removeAll()
        sessionChecks.forEach { $0.removeFromSuperview() }
        sessionChecks.removeAll()
        guard !blocks.isEmpty else { return }

        let date = DateFormatter(format: "MM.dd", calendar: calendar)
        let time = DateFormatter(format: "HH:mm", calendar: calendar)
        for (index, block) in blocks.enumerated() {
            let button = CursorButton(cursor: .pointingHand)
            let start = date.string(from: block.startDate) + "   " + time.string(from: block.startDate)
            let endDay = calendar.isDate(block.startDate, inSameDayAs: block.endDate) ? "" : date.string(from: block.endDate) + " "
            button.title = start + "–" + endDay + time.string(from: block.endDate)
            button.toolTip = button.title + "  ·  " + WorkspaceViewModel.formattedDuration(block.endDate.timeIntervalSince(block.startDate))
            button.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            button.isBordered = false
            button.alignment = .left
            button.lineBreakMode = .byTruncatingTail
            button.contentTintColor = MarginTheme.secondaryText(isDark: isDark)
            button.tag = index
            button.target = self
            button.action = #selector(revealSession(_:))
            button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            cardView.addSubview(button)
            button.leading(equalTo: cardView, constant: 52)
            button.trailing(equalTo: cardView, constant: -6)
            button.top(equalTo: cardView, constant: Self.headerHeight - 2 + CGFloat(index) * Self.sessionHeight)
            button.height(equalTo: Self.sessionHeight - 2)
            sessionButtons.append(button)

            let check = CursorButton(cursor: .pointingHand)
            check.isBordered = false
            check.image = NSImage(systemSymbolName: block.isCompleted ? "checkmark.circle.fill" : "circle",
                                  accessibilityDescription: "Complete")?
                .withSymbolConfiguration(.init(pointSize: 12, weight: .regular))
            check.contentTintColor = block.isCompleted
                ? MarginTheme.secondaryText(isDark: isDark)
                : MarginTheme.secondaryText(isDark: isDark).withAlphaComponent(0.75)
            check.tag = index
            check.target = self
            check.action = #selector(toggleSession(_:))
            cardView.addSubview(check)
            check.leading(equalTo: cardView, constant: 32)
            check.size(equalTo: 18)
            check.centerYAnchor.constraint(equalTo: button.centerYAnchor).isActive = true
            sessionChecks.append(check)
        }
    }

    @objc private func handleDisclosure() { onDisclosure?() }

    @objc private func toggleSession(_ sender: NSButton) {
        guard sessions.indices.contains(sender.tag) else { return }
        onToggleSession?(sessions[sender.tag])
    }

    @objc private func revealSession(_ sender: NSButton) {
        guard sessions.indices.contains(sender.tag) else { return }
        onReveal?(sessions[sender.tag])
    }

    func beginRename() {
        titleField.isEditable = true
        titleField.selectText(nil)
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

    private func animateCompletion() {
        guard !MarginMotion.reduceMotionEnabled else { return }
        for control in [checkboxButton as NSView, titleField] {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = MarginMotion.focus.duration
            control.layer?.add(fade, forKey: "completion")
        }
    }

    @objc private func handleToggle() {
        guard let task else { return }
        animateCompletion()
        onToggleCompleted?(!task.isCompleted)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        if !disclosure.isHidden {
            titleField.isEditable = false
            titleField.isSelectable = false
        }
        guard let task else { return }
        let updated = titleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if updated.isEmpty {
            titleField.stringValue = task.title
        } else if updated != task.title {
            onCommitRename?(updated)
        }
    }
}

private final class ListFilterRow: NSView {

    var onTap: (() -> Void)?
    var onRename: ((String) -> Void)?
    var onChangeColor: ((String) -> Void)?
    var onDelete: (() -> Void)?

    private var list: WorkspaceListItem
    private let countLabel = NSTextField(labelWithString: "")
    private let dot = NSView()
    private let label = NSTextField(labelWithString: "")

    func update(count: Int, list: WorkspaceListItem, isSelected: Bool, isDark: Bool) {
        self.list = list
        let accent = MarginTheme.readableAccent(list.color, isDark: isDark)
        label.stringValue = list.title
        label.font = .systemFont(ofSize: 12.5, weight: isSelected ? .semibold : .medium)
        label.textColor = MarginTheme.primaryText(isDark: isDark)
        countLabel.stringValue = String(count)
        countLabel.textColor = MarginTheme.secondaryText(isDark: isDark)
        let fill = isSelected ? MarginTheme.blockFill(accent: accent, isDark: isDark, isHovered: true) : NSColor.clear
        MarginMotion.fill(layer, with: fill, timing: MarginMotion.disclosure)
        MarginMotion.fill(dot.layer, with: accent, timing: MarginMotion.disclosure)
    }

    init(count: Int, list: WorkspaceListItem, isSelected: Bool, isDark: Bool) {
        self.list = list
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6
        height(equalTo: ListRowMetrics.height)

        let accent = MarginTheme.readableAccent(list.color, isDark: isDark)
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3.5
        dot.layer?.backgroundColor = accent.cgColor
        dot.size(equalTo: 7)

        label.stringValue = list.title
        label.font = .systemFont(ofSize: 12.5, weight: isSelected ? .semibold : .medium)
        label.textColor = MarginTheme.primaryText(isDark: isDark)
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        countLabel.stringValue = String(count)
        countLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        countLabel.textColor = MarginTheme.secondaryText(isDark: isDark)
        countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        layer?.backgroundColor = isSelected
            ? MarginTheme.blockFill(accent: accent, isDark: isDark, isHovered: true).cgColor
            : NSColor.clear.cgColor
        let stack = NSStackView(views: [dot, label, .spacer, countLabel]).with(spacing: 10).with(alignment: .centerY)
        addSubview(stack)
        stack.edges(equalTo: self, margins: .init(horizontal: 10, vertical: 4))

        let menu = NSMenu()
        let renameItem = NSMenuItem(title: Strings.Workspace.renameList, action: #selector(handleRename), keyEquivalent: "")
        renameItem.target = self
        menu.addItem(renameItem)

        let colorMenu = NSMenu()
        for preset in MarginTheme.presetPaletteHexes {
            let item = NSMenuItem(title: preset.name, action: #selector(handleColor(_:)), keyEquivalent: "")
            item.representedObject = preset.hex
            item.target = self
            colorMenu.addItem(item)
        }
        let colorParent = NSMenuItem(title: Strings.Workspace.changeColor, action: nil, keyEquivalent: "")
        colorParent.submenu = colorMenu
        menu.addItem(colorParent)

        menu.addItem(.separator())
        let delItem = NSMenuItem(title: Strings.Workspace.deleteList, action: #selector(handleDelete), keyEquivalent: "")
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
        alert.messageText = Strings.Workspace.renameList
        let field = NSTextField(string: list.title)
        field.frame = NSRect(x: 0, y: 0, width: 220, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: Strings.Workspace.save)
        alert.addButton(withTitle: Strings.Workspace.cancel)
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

private final class NewListPopoverViewController: NSViewController, NSTextFieldDelegate {

    private let onCreate: (String, String) -> Void
    private let nameBox = NSView()
    private let nameField = NSTextField()
    private let createButton = PopoverCircleIconButton(cursor: .pointingHand)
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
        let root = AppearanceObservingView(frame: NSRect(x: 0, y: 0, width: 236, height: 96))
        root.onAppearanceChanged = { [weak self] in
            self?.applyTheme()
        }
        view = root

        nameBox.wantsLayer = true
        nameBox.layer?.cornerRadius = 8
        nameBox.layer?.borderWidth = 1
        nameBox.height(equalTo: 34)

        nameField.isBordered = false
        nameField.drawsBackground = false
        nameField.focusRingType = .none
        nameField.font = .systemFont(ofSize: 13)
        nameField.placeholderString = Strings.Workspace.listNamePlaceholder
        nameField.delegate = self

        nameBox.addSubview(nameField)
        nameField.edges(equalTo: nameBox, margins: .init(horizontal: 10, vertical: 7))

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

        createButton.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: Strings.Workspace.createList)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold))
        createButton.imagePosition = .imageOnly
        createButton.imageScaling = .scaleProportionallyDown
        createButton.isBordered = false
        createButton.wantsLayer = true
        createButton.layer?.cornerRadius = 14
        createButton.layer?.borderWidth = 1
        createButton.toolTip = Strings.Workspace.createList
        createButton.setAccessibilityLabel(Strings.Workspace.createList)
        createButton.keyEquivalent = "\r"
        createButton.target = self
        createButton.action = #selector(handleCreate)
        createButton.size(equalTo: 28)

        let bottomRow = NSStackView(views: [swatchStack, .spacer, createButton])
            .with(alignment: .centerY)

        let stack = NSStackView(views: [nameBox, bottomRow])
            .with(orientation: .vertical)
            .with(alignment: .width)
            .with(spacing: 12)
        view.addSubview(stack)
        stack.edges(equalTo: view, margins: .init(horizontal: 14, vertical: 14))
        applyTheme()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(nameField)
    }

    private func applyTheme() {
        let isDark = MarginTheme.isDark(view.effectiveAppearance)
        nameBox.layer?.backgroundColor = MarginTheme.inputBackground(isDark: isDark).cgColor
        nameBox.layer?.borderColor = MarginTheme.hairlineColor(isDark: isDark).cgColor
        nameField.textColor = MarginTheme.primaryText(isDark: isDark)
        nameField.placeholderAttributedString = NSAttributedString(
            string: Strings.Workspace.listNamePlaceholder,
            attributes: [
                .foregroundColor: MarginTheme.secondaryText(isDark: isDark),
                .font: NSFont.systemFont(ofSize: 13)
            ]
        )
        createButton.layer?.backgroundColor = MarginTheme.nestedOverlay(isDark: isDark, alpha: 0.08).cgColor
        createButton.layer?.borderColor = MarginTheme.hairlineColor(isDark: isDark).cgColor
        createButton.contentTintColor = MarginTheme.primaryText(isDark: isDark)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            handleCreate()
            return true
        }
        return false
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

private final class PopoverCircleIconButton: CursorButton {
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }
}

private final class WorkspaceSnapSliderViewController: NSViewController {

    private let viewModel: WorkspaceViewModel
    private let slider = NSSlider(value: 15, minValue: 0, maxValue: 60, target: nil, action: nil)
    private let valueLabel = NSTextField(labelWithString: "")
    private let toggleButton = NSButton(title: "", target: nil, action: nil)
    private let disposeBag = DisposeBag()

    init(viewModel: WorkspaceViewModel) {
        self.viewModel = viewModel
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 132))
        root.wantsLayer = true
        view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let isDark = MarginTheme.isDark(view.effectiveAppearance)
        view.layer?.backgroundColor = MarginTheme.popoverBackground(isDark: isDark).cgColor

        let titleLabel = NSTextField(labelWithString: Strings.Workspace.snapTitle)
        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLabel.textColor = MarginTheme.secondaryText(isDark: isDark)

        valueLabel.font = .systemFont(ofSize: 12, weight: .medium)
        valueLabel.textColor = MarginTheme.primaryText(isDark: isDark)
        valueLabel.alignment = .right

        slider.allowsTickMarkValuesOnly = true
        slider.numberOfTickMarks = 13 // 0, 5, 10 ... 60 minutes
        slider.controlSize = .small
        slider.refusesFirstResponder = true
        slider.target = self
        slider.action = #selector(sliderChanged)

        let lowLabel = NSTextField(labelWithString: "0h")
        let highLabel = NSTextField(labelWithString: "1h")
        for label in [lowLabel, highLabel] {
            label.font = .systemFont(ofSize: 10)
            label.textColor = MarginTheme.secondaryText(isDark: isDark)
        }

        let separator = NSView()
        separator.wantsLayer = true
        separator.layer?.backgroundColor = MarginTheme.hairlineColor(isDark: isDark).cgColor
        separator.height(equalTo: 1)

        toggleButton.isBordered = false
        toggleButton.font = .systemFont(ofSize: 12)
        toggleButton.contentTintColor = MarginTheme.secondaryText(isDark: isDark)
        toggleButton.target = self
        toggleButton.action = #selector(toggleCompleted)

        let header = NSStackView(views: [titleLabel, .spacer, valueLabel])
        let ticks = NSStackView(views: [lowLabel, .spacer, highLabel])
        let stack = NSStackView(views: [header, slider, ticks, separator, toggleButton])
            .with(orientation: .vertical)
            .with(alignment: .width)
            .with(spacing: 8)
        view.addSubview(stack)
        stack.edges(equalTo: view, margins: NSEdgeInsets(top: 14, left: 16, bottom: 12, right: 16))

        viewModel.snapInterval
            .observe(on: MainScheduler.instance)
            .bind { [weak self] interval in
                guard let self else { return }
                slider.integerValue = interval.minutes
                valueLabel.stringValue = Self.snapText(interval.minutes)
            }
            .disposed(by: disposeBag)

        viewModel.showCompletedTasks
            .observe(on: MainScheduler.instance)
            .bind { [weak self] show in
                self?.toggleButton.title = show ? Strings.Workspace.hideCompleted : Strings.Workspace.showCompleted
            }
            .disposed(by: disposeBag)
    }

    private static func snapText(_ minutes: Int) -> String {
        minutes == 0 ? Strings.Workspace.snapOff : Strings.Workspace.snapMinutes(minutes)
    }

    @objc private func sliderChanged() {
        viewModel.setSnapInterval(WorkspaceSnapInterval(minutes: slider.integerValue))
    }

    @objc private func toggleCompleted() {
        let current = (try? viewModel.showCompletedTasks.value()) ?? false
        viewModel.showCompletedTasks.onNext(!current)
    }
}

private final class SidebarMonthView: NSView {
    var onSelect: ((Date) -> Void)?

    private let title = NSTextField(labelWithString: "")
    private var weekdays: [NSTextField] = []
    private var buttons: [NSButton] = []
    private var dotViews: [[NSView]] = []
    private var markers: [Date: [NSColor]] = [:]
    private static let maxDots = 3
    private static let dotSize: CGFloat = 4
    private let contentGuide = NSLayoutGuide()
    /// Top edge of the visible calendar content (below any empty trailing week).
    var contentTopAnchor: NSLayoutYAxisAnchor { contentGuide.topAnchor }
    private var swipeDelta: CGFloat = 0
    private var swipeHandled = false
    private var headerTop: NSLayoutConstraint?
    private var gridBottom: NSLayoutConstraint?
    private var dates: [Date] = []
    private var calendar = Calendar.current
    private var focus = Date()
    private var month = Date()
    private var gridView: NSStackView!
    private let selectionLayer = CALayer()
    private var lastSelectedDay: Date?
    private var today = Date()
    private weak var selectedDayButton: NSButton?
    private var hasConfigured = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        let grid = NSStackView(.vertical).with(spacing: 0).with(distribution: .fillEqually)
        grid.wantsLayer = true
        gridView = grid
        grid.layer?.insertSublayer(selectionLayer, at: 0)
        addSubview(grid)
        addLayoutGuide(contentGuide)
        contentGuide.topAnchor.constraint(equalTo: grid.topAnchor).isActive = true
        headerTop = grid.top(equalTo: self)
        grid.leading(equalTo: self)
        grid.trailing(equalTo: self)
        gridBottom = grid.bottom(equalTo: self)
        let pan = NSPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        // A pan recognizer delays primary mouse events by default, which makes day buttons need a second click.
        pan.delaysPrimaryMouseButtonEvents = false
        addGestureRecognizer(pan)
        for r in 0...6 {
            let row = NSStackView(.horizontal).with(spacing: 0).with(distribution: .fillEqually)
            row.alignment = .centerY
            grid.addArrangedSubview(row)
            row.width(equalTo: grid.widthAnchor)
            for _ in 0..<7 {
                if r == 0 {
                    let label = NSTextField(labelWithString: "")
                    label.alignment = .center
                    label.font = .systemFont(ofSize: 11, weight: .medium)
                    weekdays.append(label)
                    row.addArrangedSubview(label)
                } else {
                    let cell = NSView()
                    row.addArrangedSubview(cell)
                    cell.height(equalTo: row.heightAnchor)
                    let button = CursorButton(cursor: .pointingHand)
                    button.tag = buttons.count
                    button.target = self
                    button.action = #selector(selectDay(_:))
                    button.isBordered = false
                    button.wantsLayer = true
                    cell.addSubview(button)
                    // Circle is shrunk so up to 3 list-color dots fit right below it.
                    button.height(equalTo: cell.heightAnchor, constant: -7)
                    button.width(equalTo: button.heightAnchor)
                    button.topAnchor.constraint(equalTo: cell.topAnchor, constant: 0.5).isActive = true
                    button.centerXAnchor.constraint(equalTo: cell.centerXAnchor).isActive = true
                    buttons.append(button)

                    var dots: [NSView] = []
                    for _ in 0..<Self.maxDots {
                        let dot = NSView()
                        dot.wantsLayer = true
                        dot.layer?.cornerRadius = Self.dotSize / 2
                        dot.size(equalTo: Self.dotSize)
                        dot.isHidden = true
                        dots.append(dot)
                    }
                    let dotStack = NSStackView(views: dots).with(spacing: 2).with(alignment: .centerY)
                    dotStack.translatesAutoresizingMaskIntoConstraints = false
                    cell.addSubview(dotStack)
                    dotStack.topAnchor.constraint(equalTo: button.bottomAnchor, constant: 1).isActive = true
                    dotStack.centerXAnchor.constraint(equalTo: cell.centerXAnchor).isActive = true
                    dotViews.append(dots)
                }
            }
        }
    }

    override func layout() {
        super.layout()
        for button in buttons {
            button.layer?.cornerRadius = button.bounds.height / 2
        }
        if let button = selectedDayButton {
            moveSelection(to: button, animated: false)
        }
        // A month with five weeks leaves an empty row at the bottom: shift the calendar down into it.
        let hiddenWeeks = (0..<6).filter { rowIsHidden($0 * 7) }.count
        let rowHeight = max(0, bounds.height) / 7
        let offset = CGFloat(hiddenWeeks) * rowHeight
        if headerTop?.constant != offset {
            headerTop?.constant = offset
            gridBottom?.constant = offset
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Per-day (start of day) list colors, already de-duplicated and ordered.
    func setMarkers(_ markers: [Date: [NSColor]]) {
        self.markers = markers
        refresh()
    }

    func configure(focus: Date, today: Date, calendar: Calendar) {
        self.today = today
        self.calendar = calendar
        self.focus = focus
        let nextMonth = calendar.dateInterval(of: .month, for: focus)?.start ?? focus
        let monthChanged = hasConfigured && !calendar.isDate(nextMonth, equalTo: month, toGranularity: .month)
        let direction: CGFloat = nextMonth > month ? 1 : -1
        month = nextMonth
        hasConfigured = true
        refresh()
        if monthChanged { animateMonthSlide(direction) }
    }

    private func animateMonthSlide(_ direction: CGFloat) {
        guard !MarginMotion.reduceMotionEnabled, let layer = gridView.layer else { return }
        let animation = CABasicAnimation(keyPath: "transform.translation.x")
        animation.fromValue = (layer.presentation()?.transform.m41 ?? 0) + 32 * direction
        animation.toValue = 0
        animation.duration = MarginMotion.disclosure.duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(animation, forKey: "monthSlide")
    }

    private func moveSelection(to button: NSButton, animated: Bool) {
        let rect = button.convert(button.bounds, to: gridView)
        selectionLayer.cornerRadius = rect.height / 2
        MarginMotion.move(selectionLayer, to: rect, animated: animated)
    }

    func refresh() {
        let dark = MarginTheme.isDark(effectiveAppearance)
        let primary = MarginTheme.primaryText(isDark: dark)
        title.stringValue = DateFormatter(template: "yMMMM", calendar: calendar).string(from: month)
        title.textColor = primary
        for (i, label) in weekdays.enumerated() {
            label.stringValue = calendar.veryShortWeekdaySymbols[(calendar.firstWeekday - 1 + i) % 7]
            label.textColor = MarginTheme.secondaryText(isDark: dark)
        }
        guard let start = calendar.dateInterval(of: .weekOfYear, for: month)?.start else { return }
        dates = buttons.indices.compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
        let fullDate = DateFormatter(template: "yMMMMdEEEE", calendar: calendar)
        let monthEnd = calendar.dateInterval(of: .month, for: month)?.end ?? month
        var selectedButton: NSButton?
        for (index, (button, date)) in zip(buttons, dates).enumerated() {
            // Hide a trailing week row that belongs entirely to the next month.
            let rowStart = dates[index - index % 7]
            let hideRow = rowStart >= monthEnd
            button.isHidden = hideRow
            let selected = calendar.isDate(date, inSameDayAs: focus)
            let inMonth = calendar.isDate(date, equalTo: month, toGranularity: .month)
            let isToday = calendar.isDate(date, inSameDayAs: today)
            let color = selected ? MarginTheme.canvasBackground(isDark: dark)
                : (isToday ? MarginTheme.currentTimeRed : (inMonth ? primary : MarginTheme.subtleText(isDark: dark)))
            if let lastSelectedDay, lastSelectedDay != focus,
               calendar.isDate(lastSelectedDay, equalTo: focus, toGranularity: .month),
               selected || calendar.isDate(date, inSameDayAs: lastSelectedDay),
               !MarginMotion.reduceMotionEnabled {
                let fade = CATransition()
                fade.type = .fade
                fade.duration = MarginMotion.selection.duration
                button.layer?.add(fade, forKey: "day.title")
            }
            button.layer?.backgroundColor = NSColor.clear.cgColor
            button.attributedTitle = NSAttributedString(
                string: String(calendar.component(.day, from: date)),
                attributes: [.font: NSFont.systemFont(ofSize: 11.5, weight: .medium), .foregroundColor: color]
            )
            button.setAccessibilityLabel(fullDate.string(from: date))
            if selected, !hideRow { selectedButton = button }
        }

        selectedDayButton = nil
        layoutSubtreeIfNeeded()
        selectedDayButton = selectedButton
        if let selectedButton {
            let sameMonth = lastSelectedDay.map { calendar.isDate($0, equalTo: focus, toGranularity: .month) } ?? false
            selectionLayer.backgroundColor = primary.cgColor
            moveSelection(to: selectedButton, animated: sameMonth && lastSelectedDay != focus)
        } else {
            MarginMotion.move(selectionLayer, to: .zero, animated: false)
        }
        lastSelectedDay = focus
        for (index, date) in dates.enumerated() where dotViews.indices.contains(index) {
            let colors = rowIsHidden(index) ? [] : (markers[calendar.startOfDay(for: date)] ?? [])
            for (slot, dot) in dotViews[index].enumerated() {
                let visible = slot < colors.count
                if visible {
                    MarginMotion.fill(dot.layer, with: MarginTheme.readableAccent(colors[slot], isDark: dark),
                                      timing: MarginMotion.hover)
                }
                let target: CGFloat = visible ? 1 : 0
                guard visible || !dot.isHidden, dot.alphaValue != target || dot.isHidden else { continue }
                if dot.isHidden { dot.alphaValue = 0 }
                dot.isHidden = false
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = MarginMotion.reduceMotionEnabled ? 0 : MarginMotion.hover.duration
                    dot.animator().alphaValue = target
                }, completionHandler: {
                    if dot.alphaValue == 0 { dot.isHidden = true }
                })
            }
        }
    }

    private func rowIsHidden(_ index: Int) -> Bool {
        guard buttons.indices.contains(index) else { return false }
        return buttons[index].isHidden
    }

    private func shiftMonth(by step: Int) {
        guard let next = calendar.date(byAdding: .month, value: step, to: month) else { return }
        month = next
        refresh()
        animateMonthSlide(step > 0 ? 1 : -1)
    }

    /// Drag left for the next month, right for the previous one.
    @objc private func handlePan(_ recognizer: NSPanGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        let dx = recognizer.translation(in: self).x
        guard abs(dx) > 40 else { return }
        shiftMonth(by: dx < 0 ? 1 : -1)
    }

    /// Trackpad two-finger horizontal swipe.
    override func scrollWheel(with event: NSEvent) {
        guard abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) else {
            return super.scrollWheel(with: event)
        }
        switch event.phase {
        case .began:
            swipeDelta = 0
            swipeHandled = false
        case .changed:
            swipeDelta += event.scrollingDeltaX
            if !swipeHandled, abs(swipeDelta) > 40 {
                swipeHandled = true
                shiftMonth(by: swipeDelta < 0 ? 1 : -1)
            }
        default: break
        }
    }

    @objc private func selectDay(_ sender: NSButton) {
        guard dates.indices.contains(sender.tag) else { return }
        onSelect?(dates[sender.tag])
    }
}
