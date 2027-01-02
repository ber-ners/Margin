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

final class WorkspaceLeftSidebarViewController: NSViewController, NSPopoverDelegate {

    let viewModel: WorkspaceViewModel
    private let disposeBag = DisposeBag()
    private var snapPopover: NSPopover?

    private var workspaceAppearance: WorkspaceAppearance = .glass
    private var workspaceGlassOpacity: Int = 35
    private struct ThemeKey: Equatable {
        let isDark: Bool
        let appearance: WorkspaceAppearance
        let glassOpacity: Int
    }
    private var lastThemeKey: ThemeKey?
    private let listsScroll = NSScrollView()
    private let bucketSelectionPill = CALayer()
    private var bucketsStack: NSStackView!
    private var listHeight: NSLayoutConstraint?
    private var captureFocused = false
    private var listCounts: [UUID: Int] = [:]

    // Quick Capture
    private let captureBox = QuickCaptureBox()
    private let captureIcon = NSImageView()
    private let captureField = QuickCaptureField()
    private lazy var captureStarterHint = WorkspaceStarterHint(
        id: "capture", target: self, forward: #selector(continueWorkspaceStarter), exit: #selector(exitWorkspaceStarter)
    )
    private lazy var scheduleStarterHint = WorkspaceStarterHint(
        id: "schedule", target: self, back: #selector(backWorkspaceStarter),
        forward: #selector(continueWorkspaceStarter), exit: #selector(exitWorkspaceStarter)
    )
    private lazy var adjustStarterHint = WorkspaceStarterHint(
        id: "adjust", target: self, back: #selector(backWorkspaceStarter),
        forward: #selector(continueWorkspaceStarter), exit: #selector(exitWorkspaceStarter)
    )
    private lazy var focusStarterHint = WorkspaceStarterHint(
        id: "focus", target: self, back: #selector(backWorkspaceStarter),
        forward: #selector(continueWorkspaceStarter), exit: #selector(exitWorkspaceStarter),
        navigation: #selector(openWorkspaceStarterFocus)
    )
    private lazy var statisticsStarterHint = WorkspaceStarterHint(
        id: "statistics", target: self, back: #selector(backWorkspaceStarter),
        forward: #selector(continueWorkspaceStarter), exit: #selector(exitWorkspaceStarter)
    )
    private var workspaceStarterStep: OnboardingWorkspaceStarter.Step?
    var workspaceStarterTaskID: UUID? {
        if case .schedule(let id, _) = workspaceStarterStep { return id }
        return nil
    }

    /// The real capture input, used by interactive onboarding to highlight it.
    var onboardingTaskInputView: NSView? { captureBox }
    /// Fired after a real quick-capture task was created from this field.
    var onTaskCaptured: ((WorkspaceTaskItem) -> Void)?
    var onBackWorkspaceStarter: (() -> Void)?
    var onContinueWorkspaceStarter: (() -> Void)?
    var onExitWorkspaceStarter: (() -> Void)?
    var onOpenWorkspaceStarterFocus: (() -> Bool)?

    // Buckets
    private let inboxRow = SidebarBucketRow(iconName: "tray", title: Strings.Workspace.unscheduled)
    private let todayRow = SidebarBucketRow(iconName: "smallcircle.filled.circle", title: Strings.Workspace.today)
    private let scheduledRow = SidebarBucketRow(iconName: "calendar", title: Strings.Workspace.scheduled)

    private let completedRow = SidebarBucketRow(iconName: "checkmark.circle", title: Strings.Workspace.completed)

    // Tasks in the selected bucket
    private let sectionHeaderLabel = NSTextField(labelWithString: Strings.Workspace.unscheduled.uppercased())
    private let sectionMenuButton = SidebarMenuButton(cursor: .pointingHand)
    private let scrollView = NSScrollView()
    let tableView = NSTableView()
    private let emptyHintLabel = NSTextField(labelWithString: Strings.Workspace.emptyHint)

    // Lists Footer
    private let listsHeaderLabel = NSTextField(labelWithString: Strings.Workspace.lists.uppercased())
    private let addListButton = SidebarMenuButton(cursor: .pointingHand)
    private let listRows = SidebarListTable()

    private var filterRows: [UUID: ListFilterRow] = [:]
    var currentLists: [WorkspaceListItem] = [] {
        didSet { listColorsById = Dictionary(uniqueKeysWithValues: currentLists.map { ($0.id, $0.color) }) }
    }
    var listColorsById: [UUID: NSColor] = [:]
    private var pendingRevealID: UUID?
    var onRevealSession: ((WorkspaceTimeBlockItem) -> Void)?
    var onAskAI: ((WorkspaceTaskItem, Bool) -> Void)?
    var schedules: [WorkspaceTaskSchedule] = [] {
        didSet { currentTasks = schedules.map(\.task) }
    }
    var currentTasks: [WorkspaceTaskItem] = []
    var expandedTaskIDs = Set<UUID>()
    var expansionProgress: [UUID: CGFloat] = [:]
    let motionRunner = MotionRunner()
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
        let root = WorkspaceSidebarRootView()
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

    func showWorkspaceStarterStep(
        _ step: OnboardingWorkspaceStarter.Step?, canContinue: Bool = false, focusHasSession: Bool = false
    ) {
        let activeHint: WorkspaceStarterHint?
        let instructions: String
        switch step {
        case .capture:
            activeHint = captureStarterHint
            instructions = OnboardingL10n.string("onboarding.starter.capture")
        case .schedule(_, let title):
            activeHint = scheduleStarterHint
            let name = title.count > 21 ? String(title.prefix(21)) + "…" : title
            instructions = String(format: OnboardingL10n.string("onboarding.starter.schedule"), name)
        case .adjust:
            activeHint = adjustStarterHint
            instructions = OnboardingL10n.string("onboarding.guide.live.adjust")
        case .focus:
            activeHint = focusStarterHint
            instructions = OnboardingL10n.string(
                focusHasSession ? "onboarding.guide.live.focus.active" : "onboarding.guide.live.focus"
            )
        case .statistics:
            activeHint = statisticsStarterHint
            instructions = OnboardingL10n.string("onboarding.guide.live.statistics")
        case nil:
            activeHint = nil
            instructions = ""
        }
        let stepChanged = workspaceStarterStep != step
        let previousTaskID = workspaceStarterTaskID
        if stepChanged {
            workspaceStarterStep = step
            updateCapturePlaceholder(isDark: MarginTheme.isDark(view.effectiveAppearance))
            captureStarterHint.isHidden = step != .capture
            scheduleStarterHint.isHidden = workspaceStarterTaskID == nil
            if case .adjust = step { adjustStarterHint.isHidden = false }
            else { adjustStarterHint.isHidden = true }
            focusStarterHint.isHidden = step != .focus
            statisticsStarterHint.isHidden = step != .statistics
        }
        activeHint?.update(instructions: instructions, canContinue: canContinue)
        guard stepChanged else { return }
        if case .schedule(let id, _) = step { revealWorkspaceStarterTask(id) }

        let highlighted = [previousTaskID, workspaceStarterTaskID].compactMap { $0 }
        let changed = IndexSet(currentTasks.indices.filter { highlighted.contains(currentTasks[$0].id) })
        if !changed.isEmpty { refreshVisibleTasks(changed) }
    }

    func revealWorkspaceStarterTask(_ id: UUID) {
        // Let the sidebar render its saved/filtered rows first. Re-entering
        // Settings can request the same ID, which the normal Rx stream dedupes.
        DispatchQueue.main.async { [weak self] in
            guard let self, case .schedule(let taskID, _) = workspaceStarterStep, taskID == id else { return }
            viewModel.linkedTaskID.onNext(id)
            selectLinkedTask(id)
        }
    }

    func revealTask(_ id: UUID) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            viewModel.linkedTaskID.onNext(id)
            selectLinkedTask(id)
        }
    }

    private func selectLinkedTask(_ id: UUID) {
        guard tableView.editedRow == -1, let row = currentTasks.firstIndex(where: { $0.id == id }) else { return }
        if !tableView.selectedRowIndexes.contains(row) {
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        tableView.scrollRowToVisible(row)
    }

    @objc private func backWorkspaceStarter() { onBackWorkspaceStarter?() }
    @objc private func continueWorkspaceStarter() { onContinueWorkspaceStarter?() }
    @objc private func exitWorkspaceStarter() { onExitWorkspaceStarter?() }
    @objc private func openWorkspaceStarterFocus() {
        guard workspaceStarterStep == .focus, onOpenWorkspaceStarterFocus?() != true else { return }
        focusStarterHint.detail.stringValue = OnboardingL10n.string("onboarding.guide.live.focus.unavailable")
    }

    // MARK: - Setup

    private func setUpViews() {
        // Quick Capture box
        captureBox.wantsLayer = true
        captureBox.layer?.cornerRadius = SidebarRowMetrics.cornerRadius
        captureBox.layer?.borderWidth = 1

        captureIcon.image = NSImage(systemSymbolName: "plus", accessibilityDescription: Strings.workspaceAddAccessibility)?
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
        bucketsStack = NSStackView(views: [inboxRow, todayRow, scheduledRow, completedRow])
            .with(orientation: .vertical)
            .with(alignment: .width)
            .with(spacing: 2)
        bucketsStack.wantsLayer = true
        bucketSelectionPill.cornerRadius = SidebarRowMetrics.cornerRadius
        bucketsStack.layer?.insertSublayer(bucketSelectionPill, at: 0)

        inboxRow.onClick = { [weak self] in self?.viewModel.selectedBucket.onNext(.inbox) }
        todayRow.onClick = { [weak self] in self?.viewModel.selectedBucket.onNext(.today) }
        completedRow.onClick = { [weak self] in self?.viewModel.selectedBucket.onNext(.completed) }
        scheduledRow.onClick = { [weak self] in self?.viewModel.selectedBucket.onNext(.scheduled) }

        // Section Header (UNSCHEDULED)
        sectionHeaderLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        sectionMenuButton.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: Strings.workspaceOptionsAccessibility)?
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
        tableView.registerForDraggedTypes([.marginTaskIds])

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
        addListButton.image = NSImage(systemSymbolName: "plus", accessibilityDescription: Strings.workspaceNewListAccessibility)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
        addListButton.isBordered = false
        addListButton.target = self
        addListButton.action = #selector(handleAddList(_:))
        addListButton.size(equalTo: 22)

        let listsHeader = NSStackView(views: [listsHeaderLabel, .spacer, addListButton]).with(alignment: .centerY)
        listRows.onMove = { [weak self] id, index in
            self?.moveList(id, to: index) ?? false
        }
        listsScroll.drawsBackground = false
        listsScroll.hasVerticalScroller = true
        listsScroll.autohidesScrollers = true
        listsScroll.scrollerStyle = .overlay
        listsScroll.verticalScroller?.refusesFirstResponder = true
        listsScroll.documentView = listRows
        listHeight = listsScroll.height(equalTo: 0)

        let topContent = NSStackView(views: [
            captureBox, captureStarterHint, adjustStarterHint, focusStarterHint, statisticsStarterHint,
            bucketsStack, sectionHeader, scheduleStarterHint
        ])
            .with(orientation: .vertical).with(alignment: .width).with(spacing: 10)
        topContent.detachesHiddenViews = true
        let footerContent = NSStackView(views: [listsHeader, listsScroll])
            .with(orientation: .vertical).with(alignment: .width).with(spacing: 6)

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
        footerContent.bottom(equalTo: view, constant: -18)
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

        let listCountsObs = Observable.combineLatest(viewModel.dataProvider.tasks, viewModel.selectedBucket)
            .map { tasks, bucket in
                tasks.reduce(into: [UUID: Int]()) { counts, task in
                    if task.isCompleted == (bucket == .completed) { counts[task.listId, default: 0] += 1 }
                }
            }
            .distinctUntilChanged()
            .observe(on: MainScheduler.instance)

        Observable.combineLatest(
            viewModel.lists,
            listCountsObs,
            viewModel.selectedListFilterId.distinctUntilChanged()
        )
        .observe(on: MainScheduler.instance)
        .bind { [weak self] lists, counts, filterId in
            guard let self else { return }
            let listsChanged = lists != self.currentLists
            self.currentLists = lists
            self.listCounts = counts
            self.currentListFilterId = filterId
            self.rebuildListRows()
            if listsChanged {
                if let id = self.pendingRevealID, let row = lists.firstIndex(where: { $0.id == id }) {
                    self.pendingRevealID = nil
                    self.listRows.scrollRowToVisible(row)
                }
                self.refreshVisibleTasks()
            }
        }
        .disposed(by: disposeBag)

        viewModel.bucketCounts
            .bind { [weak self] counts in
                self?.inboxRow.setCount(counts.inbox)
                self?.todayRow.setCount(counts.today)
                self?.completedRow.setCount(counts.completed)
                self?.scheduledRow.setCount(counts.scheduled)
            }
            .disposed(by: disposeBag)

        viewModel.selectedBucket
            .bind { [weak self] bucket in
                guard let self else { return }
                inboxRow.isSelected = bucket == .inbox
                todayRow.isSelected = bucket == .today
                scheduledRow.isSelected = bucket == .scheduled
                completedRow.isSelected = bucket == .completed
                emptyHintLabel.stringValue = bucket == .completed ? Strings.Workspace.completedEmpty : Strings.Workspace.emptyHint
                switch bucket {
                case .completed: sectionHeaderLabel.stringValue = Strings.Workspace.completed.uppercased()
                case .inbox: sectionHeaderLabel.stringValue = Strings.Workspace.unscheduled.uppercased()
                case .today: sectionHeaderLabel.stringValue = Strings.Workspace.today.uppercased()
                case .scheduled: sectionHeaderLabel.stringValue = Strings.Workspace.scheduled.uppercased()
                }
                updateBucketSelection(bucket)
            }
            .disposed(by: disposeBag)

        viewModel.sidebarSchedules
            .bind { [weak self] rows in self?.applySchedules(rows) }
            .disposed(by: disposeBag)

        viewModel.linkedTaskID
            .distinctUntilChanged()
            .bind { [weak self] id in
                guard let id else { return }
                self?.selectLinkedTask(id)
            }
            .disposed(by: disposeBag)
    }

    private func applySchedules(_ rows: [WorkspaceTaskSchedule]) {
        let old = Dictionary(uniqueKeysWithValues: schedules.map { ($0.task.id, $0) })
        let ids = rows.map { $0.task.id }
        let selected = Set(tableView.selectedRowIndexes.compactMap { oldIndex in
            currentTasks.indices.contains(oldIndex) ? currentTasks[oldIndex].id : nil
        })
        let changes = ids.difference(from: currentTasks.map(\.id)).inferringMoves()
        var removed = IndexSet()
        var inserted = IndexSet()
        var removedWithMoves = IndexSet()
        var insertedWithMoves = IndexSet()
        var moves: [(from: Int, to: Int)] = []
        for change in changes {
            switch change {
            case .remove(let index, _, let associated):
                removedWithMoves.insert(index)
                if let to = associated {
                    moves.append((index, to))
                } else {
                    removed.insert(index)
                }
            case .insert(let index, _, let associated):
                insertedWithMoves.insert(index)
                if associated == nil {
                    inserted.insert(index)
                }
            }
        }
        let animated = MarginMotion.canAnimate(in: view)
        let changed = IndexSet(rows.indices.filter { old[ids[$0]] != rows[$0] && !insertedWithMoves.contains($0) })
        let resized = IndexSet(changed.filter { index in
            guard let prev = old[ids[index]] else { return false }
            return prev.sessions.count != rows[index].sessions.count
        })
        emptyHintLabel.isHidden = !rows.isEmpty
        if changes.isEmpty {
            schedules = rows
            if !resized.isEmpty { tableView.noteHeightOfRows(withIndexesChanged: resized) }
            refreshVisibleTasks(changed)
            return
        }
        if removedWithMoves.count + insertedWithMoves.count > 40 {
            schedules = rows
            tableView.reloadData()
        } else if moves.count == 1 && removed.isEmpty && inserted.isEmpty {
            let move = moves[0]
            NSAnimationContext.runAnimationGroup { context in
                context.duration = animated ? MarginMotion.selection.duration : 0
                context.timingFunction = MarginMotion.selection.mediaTiming
                tableView.beginUpdates()
                schedules = rows
                tableView.moveRow(at: move.from, to: move.to)
                tableView.endUpdates()
                if !resized.isEmpty { tableView.noteHeightOfRows(withIndexesChanged: resized) }
            }
        } else {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = animated ? MarginMotion.selection.duration : 0
                context.timingFunction = MarginMotion.selection.mediaTiming
                tableView.beginUpdates()
                schedules = rows
                if !removedWithMoves.isEmpty { tableView.removeRows(at: removedWithMoves, withAnimation: animated ? .effectFade : []) }
                if !insertedWithMoves.isEmpty { tableView.insertRows(at: insertedWithMoves, withAnimation: animated ? .effectFade : []) }
                tableView.endUpdates()
                if !resized.isEmpty { tableView.noteHeightOfRows(withIndexesChanged: resized) }
            }
        }
        let selection = IndexSet(ids.indices.filter { selected.contains(ids[$0]) })
        if selection != tableView.selectedRowIndexes {
            tableView.selectRowIndexes(selection, byExtendingSelection: false)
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
        view.layer?.backgroundColor = NSColor.clear.cgColor

        captureBox.layer?.backgroundColor = MarginTheme.inputBackground(isDark: isDark).cgColor
        captureBox.layer?.borderColor = MarginTheme.hairlineColor(isDark: isDark).cgColor
        captureIcon.contentTintColor = MarginTheme.secondaryText(isDark: isDark)
        captureField.textColor = MarginTheme.primaryText(isDark: isDark)
        updateCapturePlaceholder(isDark: isDark)

        sectionHeaderLabel.textColor = MarginTheme.secondaryText(isDark: isDark)
        sectionMenuButton.contentTintColor = MarginTheme.secondaryText(isDark: isDark)
        emptyHintLabel.textColor = MarginTheme.subtleText(isDark: isDark)
        listsHeaderLabel.textColor = MarginTheme.secondaryText(isDark: isDark)
        addListButton.contentTintColor = MarginTheme.secondaryText(isDark: isDark)

        bucketSelectionPill.backgroundColor = MarginTheme.selectedBackground(isDark: isDark).cgColor
        [inboxRow, todayRow, scheduledRow, completedRow].forEach { $0.applyTheme(isDark: isDark) }
        rebuildListRows()
        refreshVisibleTasks()
    }

    private func updateCapturePlaceholder(isDark: Bool) {
        let placeholder = workspaceStarterStep == .capture
            ? OnboardingL10n.string("onboarding.starter.placeholder") : Self.cleanCapturePlaceholder
        captureField.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [
                .foregroundColor: MarginTheme.secondaryText(isDark: isDark),
                .font: NSFont.systemFont(ofSize: 13)
            ]
        )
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
        case .completed: row = completedRow
        }
        let target = row.convert(row.bounds, to: bucketsStack)
        guard !target.isEmpty, target != bucketSelectionPill.frame else { return }
        MarginMotion.move(bucketSelectionPill, to: target, animated: MarginMotion.canAnimate(in: view))
    }

    private func moveList(_ id: UUID, to index: Int?) -> Bool {
        do {
            if index == nil { pendingRevealID = id }
            try viewModel.moveList(id: id, to: index, in: currentLists)
            return true
        } catch {
            pendingRevealID = nil
            NSAlert(error: error).runModal()
            return false
        }
    }

    private func rebuildListRows() {
        let ids = Set(currentLists.map(\.id))
        filterRows = filterRows.filter { ids.contains($0.key) }
        let isDark = MarginTheme.isDark(view.effectiveAppearance)
        listHeight?.constant = CGFloat(min(currentLists.count, ListRowMetrics.maxVisibleRows)) * ListRowMetrics.height
        for list in currentLists {
            let selected = currentListFilterId == list.id
            let count = listCounts[list.id, default: 0]
            if let row = filterRows[list.id] {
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
            row.onTogglePin = { [weak self] in
                _ = self?.moveList(list.id, to: nil)
            }
            if MarginMotion.canAnimate(in: view) {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0
                fade.toValue = 1
                fade.duration = MarginMotion.disclosure.duration
                fade.timingFunction = MarginMotion.disclosure.mediaTiming
                row.layer?.add(fade, forKey: "insert")
            }
        }
        listRows.display(currentLists.compactMap { filterRows[$0.id] })
    }

    // MARK: - Actions

    @objc private func handleSectionMenu(_ sender: NSButton) {
        let popover = NSPopover()
        popover.behavior = .transient
        let vc = WorkspaceSnapSliderViewController(viewModel: viewModel)
        popover.contentViewController = vc
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
        popover.delegate = self
        snapPopover = popover
    }

    func popoverWillClose(_ notification: Notification) {
        guard (notification.object as? NSPopover) === snapPopover else { return }
        snapPopover = nil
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

/// One native-looking inline cue, placed beside the current real control.
private final class WorkspaceStarterHint: AppearanceObservingView {
    let detail = NSTextField(wrappingLabelWithString: "")
    private let forwardButton = NSButton()
    private var navigationButton: NSButton?
    private let progressDots: [NSView]
    private let activeStepIndex: Int
    private let rimGradient = CAGradientLayer()
    private let rimMask = CAShapeLayer()

    init(id: String, target: AnyObject, back: Selector? = nil, forward: Selector, exit: Selector,
         navigation: Selector? = nil) {
        let stepIdx = OnboardingWorkspaceStarter.guideTopics.firstIndex(of: id) ?? 0
        self.activeStepIndex = stepIdx
        self.progressDots = (0..<OnboardingWorkspaceStarter.guideTopics.count).map { _ in
            let dot = NSView()
            dot.wantsLayer = true
            dot.layer?.cornerRadius = 2.5
            dot.size(equalTo: 5)
            return dot
        }
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = SidebarRowMetrics.cornerRadius
        layer?.borderWidth = 1
        setAccessibilityIdentifier("workspace.onboarding.starter.\(id).card")

        rimGradient.locations = [0.0, 0.4, 1.0]
        rimGradient.zPosition = 5
        rimMask.fillColor = nil
        rimMask.strokeColor = NSColor.white.cgColor
        rimMask.lineWidth = 1
        rimGradient.mask = rimMask
        layer?.addSublayer(rimGradient)

        let headline = NSTextField(
            wrappingLabelWithString: OnboardingL10n.string("onboarding.starter.\(id).title")
        )
        headline.font = .systemFont(ofSize: 12, weight: .semibold)
        headline.textColor = .labelColor
        headline.setAccessibilityIdentifier("workspace.onboarding.starter.\(id).title")
        headline.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let dotsStack = NSStackView(views: progressDots)
            .with(orientation: .horizontal)
            .with(alignment: .centerY)
            .with(spacing: 3)
        dotsStack.setContentHuggingPriority(.required, for: .horizontal)
        dotsStack.setContentCompressionResistancePriority(.required, for: .horizontal)

        let headerRow = NSStackView(views: [headline, .spacer, dotsStack])
            .with(orientation: .horizontal)
            .with(alignment: .centerY)
            .with(spacing: 6)

        self.detail.font = .systemFont(ofSize: 11)
        self.detail.textColor = .secondaryLabelColor
        self.detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        self.detail.setAccessibilityIdentifier("workspace.onboarding.starter.hint")

        let exitButton = NSButton(title: OnboardingL10n.string("onboarding.guide.exit"), target: target, action: exit)
        let backButton = back.map { NSButton(title: OnboardingL10n.string("onboarding.action.back"), target: target, action: $0) }
        forwardButton.title = OnboardingL10n.string("onboarding.action.next")
        forwardButton.target = target
        forwardButton.action = forward
        for button in [backButton, forwardButton, exitButton].compactMap({ $0 }) {
            button.bezelStyle = .rounded
            button.controlSize = .small
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
            button.setContentHuggingPriority(.required, for: .horizontal)
        }
        backButton?.setAccessibilityIdentifier("workspace.onboarding.starter.back")
        forwardButton.setAccessibilityIdentifier("workspace.onboarding.starter.next")
        forwardButton.isHidden = true
        exitButton.setAccessibilityIdentifier("workspace.onboarding.starter.exit")

        var content: [NSView] = [headerRow, self.detail]
        if let navigation {
            let open = NSButton(
                title: OnboardingL10n.string("onboarding.guide.open_pomodoro"),
                target: target, action: navigation
            )
            open.bezelStyle = .rounded
            open.controlSize = .small
            open.setContentHuggingPriority(.required, for: .horizontal)
            open.setAccessibilityIdentifier("workspace.onboarding.starter.openPomodoro")
            navigationButton = open
            content.append(NSStackView(views: [open, .spacer]).with(alignment: .centerY))
        }
        var actions: [NSView] = [forwardButton, .spacer, exitButton]
        if let backButton { actions.insert(backButton, at: 0) }
        content.append(NSStackView(views: actions).with(alignment: .centerY).with(spacing: 4))
        let stack = NSStackView(views: content)
            .with(orientation: .vertical).with(alignment: .width).with(spacing: 5)
        addSubview(stack)
        stack.edges(equalTo: self, margins: .init(horizontal: 10, vertical: 7))

        onAppearanceChanged = { [weak self] in self?.applyAccent() }
        applyAccent()
        isHidden = true
    }

    override func layout() {
        super.layout()
        guard !bounds.isEmpty else { return }
        let radius = SidebarRowMetrics.cornerRadius
        let insetRect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = CGPath(
            roundedRect: insetRect,
            cornerWidth: max(0, radius - 0.5),
            cornerHeight: max(0, radius - 0.5),
            transform: nil
        )
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rimGradient.frame = bounds
        rimMask.frame = bounds
        rimMask.path = path
        CATransaction.commit()
    }

    func update(instructions: String, canContinue: Bool) {
        let nextText = canContinue ? OnboardingL10n.string("onboarding.guide.reviewed") : instructions
        if detail.stringValue != nextText, MarginMotion.canAnimate(in: self) {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = MarginMotion.focus.duration
            fade.timingFunction = MarginMotion.focus.mediaTiming
            detail.layer?.add(fade, forKey: "hintUpdate")
        }
        detail.stringValue = nextText
        forwardButton.isHidden = !canContinue
        navigationButton?.isHidden = canContinue
    }

    private func applyAccent() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = MarginTheme.isDark(effectiveAppearance)
            let accent = NSColor.controlAccentColor
            let rim = MarginTheme.cardRimColors(isDark: isDark)
            let inactiveDot = MarginTheme.hairlineColor(isDark: isDark, elevated: true)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer?.borderColor = accent.withAlphaComponent(isDark ? 0.48 : 0.42).cgColor
            layer?.backgroundColor = accent.withAlphaComponent(isDark ? 0.09 : 0.06).cgColor
            rimGradient.startPoint = isFlipped ? CGPoint(x: 0.5, y: 0.0) : CGPoint(x: 0.5, y: 1.0)
            rimGradient.endPoint = isFlipped ? CGPoint(x: 0.5, y: 1.0) : CGPoint(x: 0.5, y: 0.0)
            rimGradient.colors = [rim.top.cgColor, rim.mid.cgColor, rim.bottom.cgColor]
            for (index, dot) in progressDots.enumerated() {
                if index <= activeStepIndex {
                    dot.layer?.backgroundColor = accent.withAlphaComponent(index == activeStepIndex ? 1 : 0.50).cgColor
                } else {
                    dot.layer?.backgroundColor = inactiveDot.cgColor
                }
            }
            CATransaction.commit()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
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
        let isDark = MarginTheme.isDark(view.effectiveAppearance)
        let background = focused
            ? MarginTheme.nestedOverlay(isDark: isDark, alpha: 0.08).cgColor
            : MarginTheme.inputBackground(isDark: isDark).cgColor
        let border = focused
            ? MarginTheme.activeSegmentBackground(isDark: isDark).cgColor
            : MarginTheme.hairlineColor(isDark: isDark).cgColor

        let animated = MarginMotion.canAnimate(in: captureBox)
        for (key, color) in [("backgroundColor", background), ("borderColor", border)] {
            guard animated else {
                captureBox.layer?.removeAnimation(forKey: "focus.\(key)")
                continue
            }
            let animation = CABasicAnimation(keyPath: key)
            animation.fromValue = key == "backgroundColor"
                ? captureBox.layer?.presentation()?.backgroundColor
                : captureBox.layer?.presentation()?.borderColor
            animation.toValue = color
            animation.duration = MarginMotion.focus.duration
            animation.timingFunction = MarginMotion.focus.mediaTiming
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
            if let task = viewModel.quickCaptureTask(title: text) {
                captureField.stringValue = ""
                onTaskCaptured?(task)
                view.window?.makeFirstResponder(captureField)
            }
            return true
        }
        return false
    }
}
