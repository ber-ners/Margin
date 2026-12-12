//
//  WorkspaceCalendarViewController.swift
//  Calendr
//
//  Right column ("Calendar") hosting the top toolbar (Month title, < >, Today,
//  Day | Week | Month), sticky weekday header, interactive TimelineCanvasView,
//  Month grid view, and on-demand lightweight detail/create popovers.
//

import AppKit
import RxSwift

final class WorkspaceCalendarViewController: NSViewController {

    var onOpenSettings: (() -> Void)?

    private let viewModel: WorkspaceViewModel
    private let disposeBag = DisposeBag()

    private let backgroundView = NSVisualEffectView()
    private let tintOverlay = NSView()
    private let foregroundContainer = NSView()
    private var workspaceAppearance: WorkspaceAppearance = .glass

    // Top Header
    private let navigationContainer = NSView()
    private let prevButton = ToolbarCircleButton(cursor: .pointingHand)
    private let nextButton = ToolbarCircleButton(cursor: .pointingHand)
    private let todayButton = ToolbarCircleButton(cursor: .pointingHand)
    private let taskPanel = WorkspaceTaskPanel()
    private let taskPanelButton = ToolbarCircleButton(cursor: .pointingHand)
    private lazy var panelOpen = taskPanel.trailingAnchor.constraint(equalTo: foregroundContainer.trailingAnchor)
    private lazy var panelClosed = taskPanel.leadingAnchor.constraint(equalTo: foregroundContainer.trailingAnchor)
    private let schedulingButton = ToolbarCircleButton(cursor: .pointingHand)
    private let weekendToggleButton = ToolbarCircleButton(cursor: .pointingHand)
    private let modeSegmentContainer = NSView()
    private var modeButtons: [CursorButton] = []
    private let settingsButton = ToolbarCircleButton(cursor: .pointingHand)

    var onSearch: (() -> Void)?
    private let searchButton = ToolbarCircleButton(cursor: .pointingHand)
    private let monthTitle = NSTextField(labelWithString: "")
    private let periodLabel = NSTextField(labelWithString: "")

    // Sticky Day Column Header
    private let dayHeaderView = WorkspaceDayHeaderView()
    private let dayHeaderDivider = NSView()

    // Scrollable Timeline & Month Grid
    private let timelineScrollView = NSScrollView()
    private let timelineCanvas = TimelineCanvasView()
    private let monthGridView = WorkspaceMonthGridView()

    private var currentLists: [WorkspaceListItem] = []
    private var currentMode: WorkspaceCalendarMode = .week
    private var hasScrolledToInitialHour = false

    init(viewModel: WorkspaceViewModel) {
        self.viewModel = viewModel
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let root = AppearanceObservingView()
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

    override func viewDidAppear() {
        super.viewDidAppear()
        NSLog("DEBUG viewDidAppear header=\(dayHeaderView.bounds.width) clip=\(timelineScrollView.contentView.bounds.width) canvas=\(timelineCanvas.bounds.width) frame=\(timelineCanvas.frame)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self else { return }
            NSLog("DEBUG delayed header=\(self.dayHeaderView.bounds.width) clip=\(self.timelineScrollView.contentView.bounds.width) canvas=\(self.timelineCanvas.bounds.width) frame=\(self.timelineCanvas.frame)")
        }
        if !hasScrolledToInitialHour {
            hasScrolledToInitialHour = true
            scrollToInitialHour()
        }
    }

    // MARK: - Setup

    private func setUpViews() {
        view.wantsLayer = true

        backgroundView.material = .hudWindow
        backgroundView.blendingMode = .behindWindow
        backgroundView.state = .active
        backgroundView.wantsLayer = true
        backgroundView.layer?.zPosition = -20
        view.addSubview(backgroundView)
        backgroundView.edges(equalTo: view)

        tintOverlay.wantsLayer = true
        tintOverlay.layer?.zPosition = -10
        view.addSubview(tintOverlay)
        tintOverlay.edges(equalTo: view)

        foregroundContainer.wantsLayer = true
        foregroundContainer.layer?.zPosition = 10
        view.addSubview(foregroundContainer)
        foregroundContainer.edges(equalTo: view)

        // Top Bar
        configureNavButton(prevButton, symbol: "chevron.left", pointSize: 11, accessibility: Strings.Tooltips.Navigation.prevMonth, action: #selector(handlePrev))
        configureNavButton(todayButton, symbol: "smallcircle.filled.circle", pointSize: 11.5, accessibility: Strings.Tooltips.Navigation.today, action: #selector(handleToday))
        configureNavButton(nextButton, symbol: "chevron.right", pointSize: 11, accessibility: Strings.Tooltips.Navigation.nextMonth, action: #selector(handleNext))

        navigationContainer.wantsLayer = true
        navigationContainer.layer?.cornerRadius = 14
        navigationContainer.layer?.borderWidth = 1
        let navigationStack = NSStackView(views: [prevButton, todayButton, nextButton])
            .with(spacing: 2)
            .with(alignment: .centerY)
        navigationContainer.addSubview(navigationStack)
        navigationStack.edges(equalTo: navigationContainer, margins: .init(horizontal: 4, vertical: 2))

        configureCircleIconButton(
            taskPanelButton,
            image: NSImage(systemSymbolName: "sidebar.right", accessibilityDescription: Strings.Workspace.toggleTasks),
            tooltip: Strings.Workspace.toggleTasks,
            accessibilityLabel: Strings.Workspace.toggleTasks,
            action: #selector(toggleTaskPanel)
        )
        configureCircleIconButton(
            schedulingButton,
            image: NSImage(systemSymbolName: "slider.horizontal.3", accessibilityDescription: Strings.Workspace.dropMode),
            tooltip: Strings.Workspace.dropMode,
            accessibilityLabel: Strings.Workspace.dropMode,
            action: #selector(showSchedulingMenu)
        )
        let defaults = UserDefaults.standard
        let minutes = defaults.integer(forKey: "workspace.dropMinutes")
        timelineCanvas.dropOptions = TaskDropOptions(
            sequential: defaults.bool(forKey: "workspace.dropSequential"),
            minutes: (5...1440).contains(minutes) ? minutes : 60
        )
        updateSchedulingTooltip()

        weekendToggleButton.title = "5D"
        weekendToggleButton.font = .systemFont(ofSize: 11, weight: .semibold)
        weekendToggleButton.alignment = .center
        weekendToggleButton.isBordered = false
        weekendToggleButton.wantsLayer = true
        weekendToggleButton.layer?.cornerRadius = 16
        weekendToggleButton.layer?.borderWidth = 1
        weekendToggleButton.toolTip = Strings.Workspace.weekendToggleTooltip
        weekendToggleButton.target = self
        weekendToggleButton.action = #selector(handleToggleWeekend)
        weekendToggleButton.size(equalTo: 32)

        modeSegmentContainer.wantsLayer = true
        modeSegmentContainer.layer?.cornerRadius = 15
        modeSegmentContainer.layer?.borderWidth = 1

        let modeTitles = [Strings.Workspace.View.day, Strings.Workspace.View.week, Strings.Workspace.View.month]
        for (idx, title) in modeTitles.enumerated() {
            let btn = CursorButton(cursor: .pointingHand)
            btn.title = title
            btn.tag = idx
            btn.font = .systemFont(ofSize: 12, weight: .medium)
            btn.alignment = .center
            btn.isBordered = false
            btn.wantsLayer = true
            btn.layer?.cornerRadius = 12
            btn.target = self
            btn.action = #selector(handleSelectMode(_:))
            btn.size(equalTo: CGSize(width: 48, height: 24))
            modeButtons.append(btn)
        }
        let segmentStack = NSStackView(views: modeButtons).with(spacing: 2).with(alignment: .centerY)
        modeSegmentContainer.addSubview(segmentStack)
        segmentStack.edges(equalTo: modeSegmentContainer, margins: .init(horizontal: 3, vertical: 3))

        configureCircleIconButton(
            settingsButton,
            image: Icons.CalendarList.settings.withSymbolConfiguration(.init(pointSize: 13.5, weight: .medium)),
            tooltip: "\(Strings.Settings.title) (⌘,)",
            accessibilityLabel: Strings.Settings.title,
            action: #selector(handleOpenSettings)
        )

        configureCircleIconButton(
            searchButton,
            image: NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: Strings.search)?
                .withSymbolConfiguration(.init(pointSize: 13.5, weight: .medium)),
            tooltip: Strings.search,
            accessibilityLabel: Strings.search,
            action: #selector(handleSearch)
        )

        monthTitle.font = .systemFont(ofSize: 30, weight: .bold)
        periodLabel.font = .systemFont(ofSize: 12, weight: .medium)
        let heading = NSStackView(views: [monthTitle, periodLabel])
            .with(orientation: .vertical).with(alignment: .leading).with(spacing: 2)
        let tools = NSStackView(views: [weekendToggleButton, schedulingButton, settingsButton, searchButton, taskPanelButton])
            .with(spacing: 8).with(alignment: .centerY)

        dayHeaderView.height(equalTo: 42)
        dayHeaderDivider.wantsLayer = true
        dayHeaderDivider.height(equalTo: 1)

        // Timeline ScrollView
        timelineCanvas.frame = NSRect(x: 0, y: 0, width: 760, height: TimelineLayout.totalHeight)
        // Pin the document view width to the clip view width. An autoresizing mask makes
        // NSScrollView.tile() grow the document by the initial frame width instead of
        // replacing it, leaving the canvas wider than the visible area (header/column
        // misalignment and events clipped at the right edge).
        timelineCanvas.translatesAutoresizingMaskIntoConstraints = false
        timelineCanvas.calendar = viewModel.dateProvider.calendar
        timelineCanvas.nowProvider = { [weak self] in self?.viewModel.dateProvider.now ?? Date() }

        viewModel.taskSchedules
            .bind { [weak self] schedules in
                guard let self else { return }
                timelineCanvas.sidebarTasks = Dictionary(uniqueKeysWithValues: schedules.map { ($0.task.id, $0.task) })
                taskPanel.update(schedules, calendar: viewModel.dateProvider.calendar)
            }
            .disposed(by: disposeBag)
        taskPanel.onJump = { [weak self] block in
            guard let self else { return }
            viewModel.navigate(date: block.startDate, mode: currentMode == .month ? .day : nil,
                               itemId: WorkspaceCalendarItem.timeBlock(block).id)
            let calendar = viewModel.dateProvider.calendar
            let start = calendar.startOfDay(for: block.startDate)
            let hour = TimelineLayout.yOffset(for: block.startDate, dayStart: start) / TimelineLayout.defaultHourHeight
            scrollToHour(max(0, hour - 1))
        }
        timelineCanvas.onScheduleTasks = { [weak self] plan in
            self?.viewModel.scheduleTasks(plan) ?? false
        }
        timelineCanvas.onMoveOrResizeItem = { [weak self] item, newStart, newEnd in
            self?.viewModel.moveOrResize(item: item, toStart: newStart, endDate: newEnd)
        }
        timelineCanvas.onUnscheduleTimeBlock = { [weak self] blockId in
            self?.viewModel.unscheduleTimeBlock(blockId: blockId)
        }
        timelineCanvas.onToggleCompletion = { [weak self] item in
            self?.viewModel.toggleCalendarItemCompletion(item)
        }
        timelineCanvas.onSelectItem = { [weak self] item in
            self?.viewModel.selectedCalendarItemId.onNext(item?.id)
        }
        timelineCanvas.onInspectItem = { [weak self] item, rect in
            self?.showItemInspectorPopover(for: item, anchorRect: rect)
        }
        timelineCanvas.onCreateRange = { [weak self] start, end, rect in
            self?.showQuickCreatePopover(start: start, end: end, anchorRect: rect)
        }
        timelineCanvas.onCrossPeriodEdge = { [weak self] direction in
            if direction < 0 {
                self?.viewModel.previousPeriod()
            } else if direction > 0 {
                self?.viewModel.nextPeriod()
            }
        }

        timelineScrollView.documentView = timelineCanvas
        timelineScrollView.drawsBackground = false
        timelineScrollView.hasVerticalScroller = true
        timelineScrollView.autohidesScrollers = true
        timelineScrollView.scrollerStyle = .overlay

        monthGridView.isHidden = true
        monthGridView.onSelectDate = { [weak self] date in
            self?.viewModel.navigate(date: date, mode: .day)
        }

        for child in [modeSegmentContainer, tools, heading, navigationContainer, dayHeaderView,
                      dayHeaderDivider, timelineScrollView, monthGridView] {
            foregroundContainer.addSubview(child)
        }
        modeSegmentContainer.top(equalTo: foregroundContainer, constant: 11)
        modeSegmentContainer.center(in: foregroundContainer, orientation: .horizontal)
        tools.trailing(equalTo: foregroundContainer, constant: -18)
        tools.center(in: modeSegmentContainer, orientation: .vertical)
        heading.leading(equalTo: foregroundContainer, constant: 18)
        heading.top(equalTo: modeSegmentContainer.bottomAnchor, constant: 10)
        navigationContainer.trailing(equalTo: foregroundContainer, constant: -18)
        navigationContainer.center(in: heading, orientation: .vertical)
        heading.trailing(lessThanOrEqualTo: navigationContainer.leadingAnchor, constant: -8)

        foregroundContainer.addSubview(taskPanel)
        taskPanel.translatesAutoresizingMaskIntoConstraints = false
        taskPanel.top(equalTo: heading.bottomAnchor, constant: 8)
        taskPanel.bottom(equalTo: foregroundContainer)
        taskPanel.width(greaterThanOrEqualTo: 208)
        taskPanel.width(lessThanOrEqualTo: 280)
        taskPanel.width(equalTo: foregroundContainer, multiplier: 0.29, priority: .defaultHigh)
        setTaskPanelHidden(UserDefaults.standard.bool(forKey: "workspace.taskPanelHidden"))

        dayHeaderView.wantsLayer = true
        dayHeaderView.clipsToBounds = true
        dayHeaderView.top(equalTo: heading.bottomAnchor, constant: 8)
        dayHeaderView.leading(equalTo: foregroundContainer)
        dayHeaderView.trailing(equalTo: taskPanel.leadingAnchor)

        dayHeaderDivider.top(equalTo: dayHeaderView.bottomAnchor)
        dayHeaderDivider.leading(equalTo: foregroundContainer)
        dayHeaderDivider.trailing(equalTo: taskPanel.leadingAnchor)

        timelineScrollView.top(equalTo: dayHeaderDivider.bottomAnchor)
        timelineScrollView.leading(equalTo: foregroundContainer)
        timelineScrollView.trailing(equalTo: taskPanel.leadingAnchor)
        timelineScrollView.bottom(equalTo: foregroundContainer)

        NSLayoutConstraint.activate([
            timelineCanvas.topAnchor.constraint(equalTo: timelineScrollView.contentView.topAnchor),
            timelineCanvas.leadingAnchor.constraint(equalTo: timelineScrollView.contentView.leadingAnchor),
            timelineCanvas.widthAnchor.constraint(equalTo: timelineScrollView.contentView.widthAnchor),
            timelineCanvas.heightAnchor.constraint(equalToConstant: TimelineLayout.totalHeight)
        ])

        monthGridView.wantsLayer = true
        monthGridView.clipsToBounds = true
        monthGridView.top(equalTo: heading.bottomAnchor, constant: 8)
        monthGridView.leading(equalTo: foregroundContainer)
        monthGridView.trailing(equalTo: taskPanel.leadingAnchor)
        monthGridView.bottom(equalTo: foregroundContainer)
    }

    private func setUpBindings() {
        viewModel.workspaceAppearance
            .distinctUntilChanged()
            .bind { [weak self] in
                guard let self else { return }
                MarginTheme.workspaceAppearance = $0
                self.workspaceAppearance = $0
                self.timelineCanvas.workspaceAppearance = $0
                self.applyTheme()
            }
            .disposed(by: disposeBag)

        viewModel.dataProvider.allCollectionColors
            .observe(on: MainScheduler.instance)
            .bind { [weak self] map in
                guard let self else { return }
                timelineCanvas.listColors = map
                monthGridView.listColors = map
            }
            .disposed(by: disposeBag)

        viewModel.lists
            .bind { [weak self] lists in
                self?.currentLists = lists
            }
            .disposed(by: disposeBag)

        viewModel.calendarMode
            .bind { [weak self] mode in
                guard let self else { return }
                currentMode = mode
                let isMonth = mode == .month
                dayHeaderView.isHidden = isMonth
                dayHeaderDivider.isHidden = isMonth
                timelineScrollView.isHidden = isMonth
                monthGridView.isHidden = !isMonth
                schedulingButton.isHidden = isMonth
                weekendToggleButton.isHidden = mode != .week
                applyTheme()
            }
            .disposed(by: disposeBag)

        viewModel.showWeekend
            .bind { [weak self] includeWeekend in
                guard let self else { return }
                weekendToggleButton.title = includeWeekend ? "7D" : "5D"
                applyTheme()
            }
            .disposed(by: disposeBag)

        viewModel.snapInterval
            .bind { [weak self] interval in
                self?.timelineCanvas.snapInterval = interval
            }
            .disposed(by: disposeBag)

        viewModel.selectedCalendarItemId
            .bind { [weak self] itemId in
                self?.timelineCanvas.selectedItemId = itemId
            }
            .disposed(by: disposeBag)

        Observable.combineLatest(viewModel.visibleDates, viewModel.focusDate, viewModel.calendarMode)
            .bind { [weak self] dates, focus, mode in
                guard let self else { return }
                let cal = viewModel.dateProvider.calendar
                monthTitle.stringValue = DateFormatter(format: "yyyy.MM", calendar: cal).string(from: focus)
                periodLabel.isHidden = mode == .month
                let dayFormatter = DateFormatter(format: "MM.dd", calendar: cal)
                if mode == .week, let start = dates.first, let end = dates.last {
                    let number = cal.component(.weekOfYear, from: start)
                    periodLabel.stringValue = "\(dayFormatter.string(from: start)) - \(dayFormatter.string(from: end)) · W\(number)"
                } else {
                    let weekday = DateFormatter(template: "EEE", calendar: cal).string(from: focus)
                    periodLabel.stringValue = "\(dayFormatter.string(from: focus)) · \(weekday)"
                }
            }
            .disposed(by: disposeBag)

        Observable.combineLatest(viewModel.visibleDates, viewModel.calendarItems, viewModel.focusDate)
            .bind { [weak self] dates, items, focus in
                guard let self else { return }
                let cal = viewModel.dateProvider.calendar
                let now = viewModel.dateProvider.now
                dayHeaderView.configure(days: dates, today: now, calendar: cal)
                timelineCanvas.calendar = cal
                timelineCanvas.days = dates
                timelineCanvas.items = items
                monthGridView.configure(
                    dates: dates,
                    focusDate: focus,
                    today: now,
                    items: items,
                    calendar: cal
                )
            }
            .disposed(by: disposeBag)
    }

    private func applyTheme() {
        let isDark = MarginTheme.isDark(view.effectiveAppearance)
        let glass = workspaceAppearance == .glass
        backgroundView.isHidden = !glass
        backgroundView.material = isDark ? .hudWindow : .contentBackground
        let tint = glass
            ? MarginTheme.canvasGlassTint(isDark: isDark)
            : MarginTheme.canvasBackground(isDark: isDark)
        tintOverlay.layer?.backgroundColor = tint.cgColor

        navigationContainer.layer?.backgroundColor = MarginTheme.segmentedBackground(isDark: isDark).cgColor
        navigationContainer.layer?.borderColor = MarginTheme.hairlineColor(isDark: isDark).cgColor
        prevButton.contentTintColor = MarginTheme.secondaryText(isDark: isDark)
        todayButton.contentTintColor = MarginTheme.primaryText(isDark: isDark)
        todayButton.layer?.backgroundColor = MarginTheme.nestedOverlay(isDark: isDark, alpha: 0.08).cgColor
        nextButton.contentTintColor = MarginTheme.secondaryText(isDark: isDark)

        stylePillButton(weekendToggleButton, isDark: isDark)
        styleCircleIconButton(schedulingButton, isDark: isDark)
        styleCircleIconButton(settingsButton, isDark: isDark)
        styleCircleIconButton(searchButton, isDark: isDark)
        styleCircleIconButton(taskPanelButton, isDark: isDark)
        if !taskPanel.isHidden { taskPanelButton.contentTintColor = .controlAccentColor }

        modeSegmentContainer.layer?.backgroundColor = MarginTheme.segmentedBackground(isDark: isDark).cgColor
        modeSegmentContainer.layer?.borderColor = MarginTheme.hairlineColor(isDark: isDark).cgColor

        for (idx, btn) in modeButtons.enumerated() {
            let active = idx == currentMode.rawValue
            btn.layer?.backgroundColor = active
                ? MarginTheme.activeSegmentBackground(isDark: isDark).cgColor
                : NSColor.clear.cgColor
            btn.attributedTitle = NSAttributedString(
                string: btn.title,
                attributes: [
                    .foregroundColor: active ? MarginTheme.primaryText(isDark: isDark) : MarginTheme.secondaryText(isDark: isDark),
                    .font: NSFont.systemFont(ofSize: 12, weight: active ? .semibold : .medium)
                ]
            )
        }

        monthTitle.textColor = MarginTheme.primaryText(isDark: isDark)
        periodLabel.textColor = MarginTheme.secondaryText(isDark: isDark)
        dayHeaderDivider.layer?.backgroundColor = MarginTheme.hairlineColor(isDark: isDark).cgColor
        dayHeaderView.needsDisplay = true
        timelineCanvas.needsDisplay = true
        monthGridView.needsDisplay = true
    }

    private func stylePillButton(_ button: NSButton, isDark: Bool) {
        button.layer?.backgroundColor = MarginTheme.nestedOverlay(isDark: isDark, alpha: 0.06).cgColor
        button.layer?.borderColor = MarginTheme.hairlineColor(isDark: isDark).cgColor
        button.attributedTitle = NSAttributedString(
            string: button.title,
            attributes: [
                .foregroundColor: MarginTheme.primaryText(isDark: isDark),
                .font: button.font ?? NSFont.systemFont(ofSize: 12, weight: .medium)
            ]
        )
    }

    private func configureCircleIconButton(
        _ button: NSButton,
        image: NSImage?,
        tooltip: String,
        accessibilityLabel: String,
        action: Selector
    ) {
        button.image = image
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleProportionallyDown
        button.isBordered = false
        button.wantsLayer = true
        button.layer?.cornerRadius = 16
        button.layer?.borderWidth = 1
        button.toolTip = tooltip
        button.setAccessibilityLabel(accessibilityLabel)
        button.target = self
        button.action = action
        button.size(equalTo: 32)
    }

    private func styleCircleIconButton(_ button: NSButton, isDark: Bool) {
        button.layer?.backgroundColor = MarginTheme.nestedOverlay(isDark: isDark, alpha: 0.06).cgColor
        button.layer?.borderColor = MarginTheme.hairlineColor(isDark: isDark).cgColor
        button.contentTintColor = MarginTheme.secondaryText(isDark: isDark)
    }

    private func configureNavButton(_ button: NSButton, symbol: String, pointSize: CGFloat, accessibility: String, action: Selector) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: accessibility)?
            .withSymbolConfiguration(.init(pointSize: pointSize, weight: .semibold))
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleProportionallyDown
        button.isBordered = false
        button.wantsLayer = true
        button.layer?.cornerRadius = 11
        button.toolTip = accessibility
        button.setAccessibilityLabel(accessibility)
        button.target = self
        button.action = action
        button.size(equalTo: CGSize(width: 26, height: 24))
    }

    private func scrollToInitialHour() {
        let comps = viewModel.dateProvider.calendar.dateComponents([.hour, .minute], from: viewModel.dateProvider.now)
        let nowHour = CGFloat(comps.hour ?? 8) + CGFloat(comps.minute ?? 0) / 60.0
        let targetHour = nowHour > 16.5 ? min(15.0, max(7.5, nowHour - 8.0)) : 7.5
        scrollToHour(targetHour)
    }

    private func scrollToHour(_ hour: CGFloat) {
        let y = hour * TimelineLayout.defaultHourHeight
        timelineScrollView.contentView.scroll(to: NSPoint(x: 0, y: y))
        timelineScrollView.reflectScrolledClipView(timelineScrollView.contentView)
    }

    // MARK: - On-Demand Popovers (Inspector & Quick Create)

    private func showItemInspectorPopover(for item: WorkspaceCalendarItem, anchorRect: NSRect) {
        let popover = NSPopover()
        popover.behavior = .transient
        let vc = CalendarItemInspectorViewController(
            item: item,
            lists: currentLists,
            calendar: viewModel.dateProvider.calendar,
            onSave: { [weak self, weak popover] title, listId, start, end, notes, alertOffset in
                self?.viewModel.updateCalendarItemDetails(
                    item,
                    title: title,
                    listId: listId,
                    startDate: start,
                    endDate: end,
                    notes: notes,
                    alertOffset: alertOffset
                )
                popover?.close()
            },
            onDelete: { [weak self, weak popover] in
                self?.viewModel.deleteCalendarItem(item)
                popover?.close()
            }
        )
        popover.contentViewController = vc
        popover.show(relativeTo: anchorRect, of: timelineCanvas, preferredEdge: .minX)
    }

    private func showQuickCreatePopover(start: Date, end: Date, anchorRect: NSRect) {
        let popover = NSPopover()
        popover.behavior = .transient
        let vc = QuickRangeCreatePopoverViewController(
            start: start,
            end: end,
            lists: currentLists,
            calendar: viewModel.dateProvider.calendar
        ) { [weak self, weak popover] title, listId, createAsTask, alertOffset in
            guard let self else { return }
            if createAsTask {
                let task = viewModel.dataProvider.createTask(title: title, listId: listId, dueDate: nil)
                viewModel.scheduleTask(
                    taskId: task.id,
                    startDate: start,
                    duration: end.timeIntervalSince(start),
                    alertOffset: alertOffset
                )
            } else {
                viewModel.createStandaloneEvent(
                    title: title,
                    listId: listId,
                    startDate: start,
                    endDate: end,
                    alertOffset: alertOffset
                )
            }
            popover?.close()
        }
        popover.contentViewController = vc
        popover.show(relativeTo: anchorRect, of: timelineCanvas, preferredEdge: .maxX)
    }

    // MARK: - Actions

    @objc private func handleSearch() { onSearch?() }
    @objc private func handlePrev() { viewModel.previousPeriod() }
    @objc private func handleNext() { viewModel.nextPeriod() }
    @objc private func handleToday() { viewModel.goToToday() }
    func setTaskPanelHidden(_ hidden: Bool) {
        taskPanel.isHidden = hidden
        (hidden ? panelOpen : panelClosed).isActive = false
        (hidden ? panelClosed : panelOpen).isActive = true
    }

    @objc private func toggleTaskPanel() {
        setTaskPanelHidden(!taskPanel.isHidden)
        UserDefaults.standard.set(taskPanel.isHidden, forKey: "workspace.taskPanelHidden")
        applyTheme()
    }

    private func updateSchedulingTooltip() {
        let options = timelineCanvas.dropOptions
        let mode = options.sequential ? Strings.Workspace.sequential : Strings.Workspace.parallel
        schedulingButton.toolTip = [Strings.Workspace.dropMode, mode, Strings.Workspace.snapMinutes(options.minutes),
                                    Strings.Workspace.optionHint].joined(separator: " · ")
    }

    @objc private func showSchedulingMenu() {
        let menu = NSMenu()
        let options = timelineCanvas.dropOptions
        func choice(_ title: String, tag: Int, checked: Bool) {
            let item = menu.addItem(withTitle: title, action: #selector(changeScheduling(_:)), keyEquivalent: "")
            item.target = self
            item.tag = tag
            item.state = checked ? .on : .off
        }
        menu.addItem(withTitle: Strings.Workspace.dropMode, action: nil, keyEquivalent: "")
        choice(Strings.Workspace.parallel, tag: 0, checked: !options.sequential)
        choice(Strings.Workspace.sequential, tag: 1, checked: options.sequential)
        menu.addItem(withTitle: Strings.Workspace.optionHint, action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: Strings.Workspace.dropDuration, action: nil, keyEquivalent: "")
        for minutes in Set([15, 25, 30, 45, 60, 90, 120, options.minutes]).sorted() {
            choice(Strings.Workspace.snapMinutes(minutes), tag: minutes, checked: options.minutes == minutes)
        }
        choice(Strings.Workspace.customDuration, tag: -1, checked: false)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: schedulingButton.bounds.height), in: schedulingButton)
    }

    @objc private func changeScheduling(_ sender: NSMenuItem) {
        var options = timelineCanvas.dropOptions
        switch sender.tag {
        case 0, 1:
            options.sequential = sender.tag == 1
        case -1:
            let alert = NSAlert()
            alert.messageText = Strings.Workspace.dropDuration
            alert.informativeText = Strings.Workspace.customDuration
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 180, height: 24))
            field.integerValue = options.minutes
            alert.accessoryView = field
            alert.window.initialFirstResponder = field
            alert.addButton(withTitle: Strings.Workspace.save)
            alert.addButton(withTitle: Strings.Workspace.cancel)
            while true {
                guard alert.runModal() == .alertFirstButtonReturn else { return }
                if let value = Int(field.stringValue), (5...1440).contains(value) {
                    options.minutes = value
                    break
                }
                NSSound.beep()
                field.selectText(nil)
            }
        default:
            options.minutes = sender.tag
        }
        timelineCanvas.dropOptions = options
        UserDefaults.standard.set(options.minutes, forKey: "workspace.dropMinutes")
        UserDefaults.standard.set(options.sequential, forKey: "workspace.dropSequential")
        updateSchedulingTooltip()
    }

    @objc private func handleToggleWeekend() { viewModel.toggleWeekend() }
    @objc private func handleOpenSettings() { onOpenSettings?() }

    @objc private func handleSelectMode(_ sender: NSButton) {
        if let mode = WorkspaceCalendarMode(rawValue: sender.tag) {
            viewModel.setCalendarMode(mode)
        }
    }
}

// MARK: - Sticky Day Column Header

private final class WorkspaceDayHeaderView: NSView {

    private var days: [Date] = []
    private var today: Date = Date()
    private var calendar: Calendar = .current

    override var isFlipped: Bool { true }

    func configure(days: [Date], today: Date, calendar: Calendar) {
        self.days = days
        self.today = today
        self.calendar = calendar
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = MarginTheme.isDark(effectiveAppearance)

        guard !days.isEmpty else { return }
        let colWidth = TimelineLayout.dayColumnWidth(canvasWidth: bounds.width, dayCount: days.count)

        let weekdayFmt = DateFormatter(template: "EEE", calendar: calendar)
        let dayNumFmt = DateFormatter(format: "d", calendar: calendar)

        for (idx, day) in days.enumerated() {
            let x = TimelineLayout.rulerWidth + CGFloat(idx) * colWidth
            let isToday = calendar.isDate(day, inSameDayAs: today)

            if isToday {
                MarginTheme.todayColumnBackground(isDark: isDark).setFill()
                NSRect(x: x, y: 0, width: colWidth, height: bounds.height).fill()
            }
            let weekday = weekdayFmt.string(from: day) as NSString
            let wAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11, weight: .medium),
                .foregroundColor: MarginTheme.secondaryText(isDark: isDark)
            ]
            let wSize = weekday.size(withAttributes: wAttrs)
            let labelWidth = min(wSize.width, max(0, colWidth - 34))
            let dayNum = dayNumFmt.string(from: day)
            let dAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .bold),
                .foregroundColor: isToday ? NSColor.white : MarginTheme.primaryText(isDark: isDark)
            ]
            let center = NSPoint(x: x + (colWidth - labelWidth - 6) / 2, y: bounds.midY)
            if isToday {
                MarginTheme.currentTimeRed.setFill()
                NSBezierPath(ovalIn: NSRect(x: center.x - 12, y: center.y - 12, width: 24, height: 24)).fill()
            }
            let weekdayRect = NSRect(x: center.x + 18, y: center.y - wSize.height / 2,
                                     width: labelWidth, height: ceil(wSize.height))
            weekday.draw(in: weekdayRect, withAttributes: wAttrs)
            MarginTheme.drawGlyphCentered(dayNum, attributes: dAttrs, centerX: center.x, centerY: center.y)
        }
    }
}

// MARK: - Month Grid View

private final class WorkspaceMonthGridView: NSView {

    var onSelectDate: ((Date) -> Void)?
    var listColors: [UUID: NSColor] = [:]

    private var dates: [Date] = []
    private var focusDate: Date = Date()
    private var today: Date = Date()
    private var items: [WorkspaceCalendarItem] = []
    private var calendar: Calendar = .current

    override var isFlipped: Bool { true }

    func configure(dates: [Date], focusDate: Date, today: Date, items: [WorkspaceCalendarItem], calendar: Calendar) {
        self.dates = dates
        self.focusDate = focusDate
        self.today = today
        self.items = items
        self.calendar = calendar
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = MarginTheme.isDark(effectiveAppearance)

        guard !dates.isEmpty else { return }
        let cols = 7
        let rows = max(1, Int(ceil(Double(dates.count) / 7.0)))
        let headerHeight: CGFloat = 28
        let cellW = bounds.width / CGFloat(cols)
        let cellH = (bounds.height - headerHeight) / CGFloat(rows)

        let weekdaySymbols = calendar.shortWeekdaySymbols
        for c in 0..<cols {
            let idx = (calendar.firstWeekday - 1 + c) % 7
            let label = weekdaySymbols[idx].uppercased() as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 10.5, weight: .semibold),
                .foregroundColor: MarginTheme.secondaryText(isDark: isDark)
            ]
            let size = label.size(withAttributes: attrs)
            label.draw(at: NSPoint(x: CGFloat(c) * cellW + (cellW - size.width) / 2, y: 7), withAttributes: attrs)
        }

        let focusMonth = calendar.component(.month, from: focusDate)
        for (i, date) in dates.enumerated() {
            let r = i / cols
            let c = i % cols
            let rect = NSRect(x: CGFloat(c) * cellW, y: headerHeight + CGFloat(r) * cellH, width: cellW, height: cellH)

            MarginTheme.gridLineColor(isDark: isDark, major: true).setStroke()
            NSBezierPath(rect: rect).stroke()

            let isCurrentMonth = calendar.component(.month, from: date) == focusMonth
            let isToday = calendar.isDate(date, inSameDayAs: today)
            let dayText = "\(calendar.component(.day, from: date))" as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: isToday ? .bold : .medium),
                .foregroundColor: isToday
                    ? MarginTheme.currentTimeRed
                    : (isCurrentMonth ? MarginTheme.primaryText(isDark: isDark) : MarginTheme.subtleText(isDark: isDark))
            ]
            dayText.draw(at: NSPoint(x: rect.minX + 8, y: rect.minY + 6), withAttributes: attrs)

            let dayStart = calendar.startOfDay(for: date)
            let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart
            let dayItems = items.filter { $0.endDate > dayStart && $0.startDate < dayEnd }
            for (chipIdx, item) in dayItems.prefix(3).enumerated() {
                let chipY = rect.minY + 26 + CGFloat(chipIdx) * 18
                guard chipY + 15 <= rect.maxY - 4 else { break }
                let chipRect = NSRect(x: rect.minX + 6, y: chipY, width: rect.width - 12, height: 15)
                let accent = MarginTheme.readableAccent(listColors[item.listId] ?? .systemBlue, isDark: isDark)
                MarginTheme.blockFill(accent: accent, isDark: isDark).setFill()
                NSBezierPath(roundedRect: chipRect, xRadius: 4, yRadius: 4).fill()
                (item.title as NSString).draw(
                    with: chipRect.insetBy(dx: 5, dy: 1),
                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 10.5, weight: .medium),
                        .foregroundColor: MarginTheme.primaryText(isDark: isDark)
                    ]
                )
            }
        }
    }

    override func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let headerHeight: CGFloat = 28
        guard pt.y >= headerHeight, !dates.isEmpty else { return }
        let rows = max(1, Int(ceil(Double(dates.count) / 7.0)))
        let cellW = bounds.width / 7.0
        let cellH = (bounds.height - headerHeight) / CGFloat(rows)
        let c = max(0, min(6, Int(pt.x / cellW)))
        let r = max(0, min(rows - 1, Int((pt.y - headerHeight) / cellH)))
        let idx = r * 7 + c
        if idx < dates.count {
            onSelectDate?(dates[idx])
        }
    }
}

// MARK: - On-Demand Inspector & Quick-Range Popovers

private enum WorkspaceAlertPreset {
    static var options: [(title: String, offset: TimeInterval?)] { [
        (Strings.Workspace.alertNone, nil),
        (Strings.Workspace.alertAtStart, 0),
        (Strings.Workspace.alertMinutesBefore(5), -300),
        (Strings.Workspace.alertMinutesBefore(15), -900),
        (Strings.Workspace.alertMinutesBefore(30), -1800),
        (Strings.Workspace.alertHourBefore, -3600)
    ] }

    static func populate(_ popup: NSPopUpButton, selectedOffset: TimeInterval?) {
        popup.removeAllItems()
        for option in options {
            popup.addItem(withTitle: option.title)
        }
        let idx = options.firstIndex { $0.offset == selectedOffset } ?? 0
        popup.selectItem(at: idx)
    }

    static func selectedOffset(in popup: NSPopUpButton) -> TimeInterval? {
        let idx = popup.indexOfSelectedItem
        return options.indices.contains(idx) ? options[idx].offset : nil
    }
}

private final class CalendarItemInspectorViewController: NSViewController {

    private let item: WorkspaceCalendarItem
    private let lists: [WorkspaceListItem]
    private let calendar: Calendar
    private let onSave: (String, UUID, Date, Date, String?, TimeInterval?) -> Void
    private let onDelete: () -> Void

    private let titleField = NSTextField()
    private let listPopup = NSPopUpButton()
    private let startPicker = NSDatePicker()
    private let endPicker = NSDatePicker()
    private let alertPopup = NSPopUpButton()
    private let notesField = NSTextField()

    init(
        item: WorkspaceCalendarItem,
        lists: [WorkspaceListItem],
        calendar: Calendar,
        onSave: @escaping (String, UUID, Date, Date, String?, TimeInterval?) -> Void,
        onDelete: @escaping () -> Void
    ) {
        self.item = item
        self.lists = lists
        self.calendar = calendar
        self.onSave = onSave
        self.onDelete = onDelete
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 256))

        let kindLabel = NSTextField(labelWithString: item.isTimeBlock ? Strings.Workspace.kindTimeBlock : Strings.Workspace.kindEvent)
        kindLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        kindLabel.textColor = .secondaryLabelColor

        titleField.stringValue = item.title
        titleField.font = .systemFont(ofSize: 13, weight: .medium)

        for list in lists {
            listPopup.addItem(withTitle: list.title)
        }
        if let idx = lists.firstIndex(where: { $0.id == item.listId }) {
            listPopup.selectItem(at: idx)
        }

        [startPicker, endPicker].forEach {
            $0.datePickerStyle = .textField
            $0.datePickerElements = [.yearMonthDay, .hourMinute]
            $0.calendar = calendar
        }
        startPicker.dateValue = item.startDate
        endPicker.dateValue = item.endDate

        WorkspaceAlertPreset.populate(alertPopup, selectedOffset: item.alertOffset)

        notesField.stringValue = item.notes ?? ""
        notesField.placeholderString = Strings.Workspace.notesPlaceholder

        let deleteTitle = item.isTimeBlock ? Strings.Workspace.unschedule : Strings.Workspace.deleteEvent
        let deleteButton = NSButton(title: deleteTitle, target: self, action: #selector(handleDelete))
        deleteButton.bezelStyle = .rounded

        let saveButton = NSButton(title: Strings.Workspace.save, target: self, action: #selector(handleSave))
        saveButton.bezelStyle = .rounded
        saveButton.keyEquivalent = "\r"

        let actions = NSStackView(views: [deleteButton, .spacer, saveButton]).with(alignment: .centerY)
        let stack = NSStackView(views: [kindLabel, titleField, listPopup, startPicker, endPicker, alertPopup, notesField, actions])
            .with(orientation: .vertical)
            .with(alignment: .width)
            .with(spacing: 8)
        view.addSubview(stack)
        stack.edges(equalTo: view, margins: .init(horizontal: 14, vertical: 14))
    }

    @objc private func handleSave() {
        let selectedIdx = max(0, listPopup.indexOfSelectedItem)
        let listId = lists.indices.contains(selectedIdx) ? lists[selectedIdx].id : item.listId
        let start = startPicker.dateValue
        let end = max(start.addingTimeInterval(300), endPicker.dateValue)
        let notes = notesField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let alertOffset = WorkspaceAlertPreset.selectedOffset(in: alertPopup)
        onSave(titleField.stringValue, listId, start, end, notes.isEmpty ? nil : notes, alertOffset)
    }

    @objc private func handleDelete() {
        onDelete()
    }
}

private final class QuickRangeCreatePopoverViewController: NSViewController {

    private let start: Date
    private let end: Date
    private let lists: [WorkspaceListItem]
    private let calendar: Calendar
    private let onCreate: (String, UUID?, Bool, TimeInterval?) -> Void

    private let titleField = NSTextField()
    private let listPopup = NSPopUpButton()
    private let alertPopup = NSPopUpButton()
    private let asTaskCheckbox = NSButton(checkboxWithTitle: Strings.Workspace.saveAsTask, target: nil, action: nil)

    init(
        start: Date,
        end: Date,
        lists: [WorkspaceListItem],
        calendar: Calendar,
        onCreate: @escaping (String, UUID?, Bool, TimeInterval?) -> Void
    ) {
        self.start = start
        self.end = end
        self.lists = lists
        self.calendar = calendar
        self.onCreate = onCreate
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 184))

        let rangeLabel = NSTextField(labelWithString: WorkspaceViewModel.formattedTimeRange(start: start, end: end, calendar: calendar))
        rangeLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        rangeLabel.textColor = .secondaryLabelColor

        titleField.placeholderString = Strings.Workspace.eventTitlePlaceholder
        for list in lists {
            listPopup.addItem(withTitle: list.title)
        }
        WorkspaceAlertPreset.populate(alertPopup, selectedOffset: nil)

        let createButton = NSButton(title: Strings.Workspace.create, target: self, action: #selector(handleCreate))
        createButton.bezelStyle = .rounded
        createButton.keyEquivalent = "\r"

        let stack = NSStackView(views: [rangeLabel, titleField, listPopup, alertPopup, asTaskCheckbox, createButton])
            .with(orientation: .vertical)
            .with(alignment: .width)
            .with(spacing: 8)
        view.addSubview(stack)
        stack.edges(equalTo: view, margins: .init(horizontal: 14, vertical: 14))
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(titleField)
    }

    @objc private func handleCreate() {
        let title = titleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let idx = listPopup.indexOfSelectedItem
        let listId = lists.indices.contains(idx) ? lists[idx].id : lists.first?.id
        onCreate(title, listId, asTaskCheckbox.state == .on, WorkspaceAlertPreset.selectedOffset(in: alertPopup))
    }
}

/// Keeps SF Symbol `alignmentRectInsets` from expanding the button frame beyond
/// its constrained circular bounds in the top toolbar.
private final class ToolbarCircleButton: CursorButton {
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }
}
