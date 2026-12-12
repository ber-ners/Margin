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

    private let viewModel: WorkspaceViewModel
    private let disposeBag = DisposeBag()

    private let backgroundView = NSVisualEffectView()
    private let tintOverlay = NSView()
    private let foregroundContainer = NSView()

    // Top Header
    private let monthTitleLabel = NSTextField(labelWithString: "")
    private let prevButton = CursorButton(cursor: .pointingHand)
    private let nextButton = CursorButton(cursor: .pointingHand)
    private let todayButton = CursorButton(cursor: .pointingHand)
    private let weekendToggleButton = CursorButton(cursor: .pointingHand)
    private let modeSegmentContainer = NSView()
    private var modeButtons: [CursorButton] = []

    private let topDivider = NSView()

    // Sticky Day Column Header
    private let dayHeaderView = WorkspaceDayHeaderView()
    private let dayHeaderDivider = NSView()

    // Scrollable Timeline & Month Grid
    private let timelineScrollView = NSScrollView()
    private let timelineCanvas = TimelineCanvasView()
    private let monthGridView = WorkspaceMonthGridView()

    private var currentDays: [Date] = []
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
        monthTitleLabel.font = .systemFont(ofSize: 20, weight: .bold)

        configureNavChevron(prevButton, symbol: "chevron.left", accessibility: "Previous", action: #selector(handlePrev))
        configureNavChevron(nextButton, symbol: "chevron.right", accessibility: "Next", action: #selector(handleNext))

        todayButton.title = Strings.Tooltips.Navigation.today
        todayButton.font = .systemFont(ofSize: 12, weight: .medium)
        todayButton.isBordered = false
        todayButton.wantsLayer = true
        todayButton.layer?.cornerRadius = 7
        todayButton.layer?.borderWidth = 1
        todayButton.target = self
        todayButton.action = #selector(handleToday)
        todayButton.size(equalTo: CGSize(width: 58, height: 26))

        weekendToggleButton.title = "5D"
        weekendToggleButton.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        weekendToggleButton.isBordered = false
        weekendToggleButton.wantsLayer = true
        weekendToggleButton.layer?.cornerRadius = 7
        weekendToggleButton.layer?.borderWidth = 1
        weekendToggleButton.toolTip = "切换 5 天 / 7 天周视图"
        weekendToggleButton.target = self
        weekendToggleButton.action = #selector(handleToggleWeekend)
        weekendToggleButton.size(equalTo: CGSize(width: 34, height: 26))

        modeSegmentContainer.wantsLayer = true
        modeSegmentContainer.layer?.cornerRadius = 8
        modeSegmentContainer.layer?.borderWidth = 1

        let modeTitles = [Strings.Workspace.View.day, Strings.Workspace.View.week, Strings.Workspace.View.month]
        for (idx, title) in modeTitles.enumerated() {
            let btn = CursorButton(cursor: .pointingHand)
            btn.title = title
            btn.tag = idx
            btn.font = .systemFont(ofSize: 12, weight: .medium)
            btn.isBordered = false
            btn.wantsLayer = true
            btn.layer?.cornerRadius = 6
            btn.target = self
            btn.action = #selector(handleSelectMode(_:))
            btn.size(equalTo: CGSize(width: 56, height: 24))
            modeButtons.append(btn)
        }
        let segmentStack = NSStackView(views: modeButtons).with(spacing: 2).with(alignment: .centerY)
        modeSegmentContainer.addSubview(segmentStack)
        segmentStack.edges(equalTo: modeSegmentContainer, margins: .init(horizontal: 3, vertical: 3))

        let topBar = NSStackView(views: [
            monthTitleLabel,
            prevButton,
            nextButton,
            todayButton,
            .spacer,
            weekendToggleButton,
            modeSegmentContainer
        ])
        .with(spacing: 10)
        .with(alignment: .centerY)
        topBar.setCustomSpacing(16, after: monthTitleLabel)
        topBar.setCustomSpacing(4, after: prevButton)
        topBar.setCustomSpacing(8, after: nextButton)

        topDivider.wantsLayer = true
        topDivider.height(equalTo: 1)

        dayHeaderView.height(equalTo: 48)
        dayHeaderDivider.wantsLayer = true
        dayHeaderDivider.height(equalTo: 1)

        // Timeline ScrollView
        timelineCanvas.frame = NSRect(x: 0, y: 0, width: 760, height: TimelineLayout.totalHeight)
        timelineCanvas.autoresizingMask = [.width]
        timelineCanvas.calendar = viewModel.dateProvider.calendar
        timelineCanvas.nowProvider = { [weak self] in self?.viewModel.dateProvider.now ?? Date() }

        timelineCanvas.onScheduleTasks = { [weak self] taskIds, start, duration in
            guard let self else { return }
            for (idx, taskId) in taskIds.enumerated() {
                let offsetStart = start.addingTimeInterval(TimeInterval(idx) * duration)
                viewModel.scheduleTask(taskId: taskId, startDate: offsetStart, duration: duration)
            }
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

        foregroundContainer.addSubview(topBar)
        foregroundContainer.addSubview(topDivider)
        foregroundContainer.addSubview(dayHeaderView)
        foregroundContainer.addSubview(dayHeaderDivider)
        foregroundContainer.addSubview(timelineScrollView)
        foregroundContainer.addSubview(monthGridView)

        topBar.wantsLayer = true
        topBar.top(equalTo: foregroundContainer, constant: 12)
        topBar.leading(equalTo: foregroundContainer, constant: 20)
        topBar.trailing(equalTo: foregroundContainer, constant: -20)

        topDivider.top(equalTo: topBar.bottomAnchor, constant: 10)
        topDivider.leading(equalTo: foregroundContainer)
        topDivider.trailing(equalTo: foregroundContainer)

        dayHeaderView.wantsLayer = true
        dayHeaderView.clipsToBounds = true
        dayHeaderView.top(equalTo: topDivider.bottomAnchor)
        dayHeaderView.leading(equalTo: foregroundContainer)
        dayHeaderView.trailing(equalTo: foregroundContainer)

        dayHeaderDivider.top(equalTo: dayHeaderView.bottomAnchor)
        dayHeaderDivider.leading(equalTo: foregroundContainer)
        dayHeaderDivider.trailing(equalTo: foregroundContainer)

        timelineScrollView.top(equalTo: dayHeaderDivider.bottomAnchor)
        timelineScrollView.leading(equalTo: foregroundContainer)
        timelineScrollView.trailing(equalTo: foregroundContainer)
        timelineScrollView.bottom(equalTo: foregroundContainer)

        monthGridView.wantsLayer = true
        monthGridView.clipsToBounds = true
        monthGridView.top(equalTo: topDivider.bottomAnchor)
        monthGridView.leading(equalTo: foregroundContainer)
        monthGridView.trailing(equalTo: foregroundContainer)
        monthGridView.bottom(equalTo: foregroundContainer)
    }

    private func setUpBindings() {
        viewModel.calendarHeaderTitle
            .bind(to: monthTitleLabel.rx.text)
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

        Observable.combineLatest(viewModel.visibleDates, viewModel.calendarItems)
            .bind { [weak self] dates, items in
                guard let self else { return }
                currentDays = dates
                let cal = viewModel.dateProvider.calendar
                let now = viewModel.dateProvider.now
                dayHeaderView.configure(days: dates, today: now, calendar: cal)
                timelineCanvas.calendar = cal
                timelineCanvas.days = dates
                timelineCanvas.items = items
                monthGridView.configure(
                    dates: dates,
                    focusDate: (try? viewModel.focusDate.value()) ?? now,
                    today: now,
                    items: items,
                    calendar: cal
                )
            }
            .disposed(by: disposeBag)
    }

    private func applyTheme() {
        let isDark = MarginTheme.isDark(view.effectiveAppearance)
        backgroundView.material = isDark ? .hudWindow : .contentBackground
        tintOverlay.layer?.backgroundColor = MarginTheme.canvasBackground(isDark: isDark).cgColor

        monthTitleLabel.textColor = MarginTheme.primaryText(isDark: isDark)
        prevButton.contentTintColor = MarginTheme.secondaryText(isDark: isDark)
        nextButton.contentTintColor = MarginTheme.secondaryText(isDark: isDark)

        stylePillButton(todayButton, isDark: isDark)
        stylePillButton(weekendToggleButton, isDark: isDark)

        modeSegmentContainer.layer?.backgroundColor = MarginTheme.nestedOverlay(isDark: isDark, alpha: 0.05).cgColor
        modeSegmentContainer.layer?.borderColor = MarginTheme.hairlineColor(isDark: isDark).cgColor

        for (idx, btn) in modeButtons.enumerated() {
            let active = idx == currentMode.rawValue
            btn.layer?.backgroundColor = active
                ? MarginTheme.nestedOverlay(isDark: isDark, alpha: 0.12).cgColor
                : NSColor.clear.cgColor
            btn.attributedTitle = NSAttributedString(
                string: btn.title,
                attributes: [
                    .foregroundColor: active ? MarginTheme.primaryText(isDark: isDark) : MarginTheme.secondaryText(isDark: isDark),
                    .font: NSFont.systemFont(ofSize: 12, weight: active ? .semibold : .medium)
                ]
            )
        }

        topDivider.layer?.backgroundColor = MarginTheme.hairlineColor(isDark: isDark).cgColor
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

    private func configureNavChevron(_ button: NSButton, symbol: String, accessibility: String, action: Selector) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: accessibility)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold))
        button.isBordered = false
        button.target = self
        button.action = action
        button.size(equalTo: 24)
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

    @objc private func handlePrev() { viewModel.previousPeriod() }
    @objc private func handleNext() { viewModel.nextPeriod() }
    @objc private func handleToday() { viewModel.goToToday() }
    @objc private func handleToggleWeekend() { viewModel.toggleWeekend() }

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

        let weekdayFmt = DateFormatter(format: "EEE", calendar: calendar)
        weekdayFmt.locale = Locale(identifier: "en_US_POSIX")
        let dayNumFmt = DateFormatter(format: "d", calendar: calendar)

        for (idx, day) in days.enumerated() {
            let x = TimelineLayout.rulerWidth + CGFloat(idx) * colWidth
            let isToday = calendar.isDate(day, inSameDayAs: today)

            let weekday = weekdayFmt.string(from: day).uppercased() as NSString
            let wAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 10.5, weight: .semibold),
                .foregroundColor: isToday ? MarginTheme.primaryText(isDark: isDark) : MarginTheme.secondaryText(isDark: isDark)
            ]
            let wSize = weekday.size(withAttributes: wAttrs)
            weekday.draw(at: NSPoint(x: x + (colWidth - wSize.width) / 2, y: 5), withAttributes: wAttrs)

            let dayNum = dayNumFmt.string(from: day) as NSString
            let numColor = isToday
                ? (isDark ? NSColor(srgbRed: 30 / 255, green: 34 / 255, blue: 38 / 255, alpha: 1) : .white)
                : MarginTheme.primaryText(isDark: isDark)
            let dAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 13.5, weight: .bold),
                .foregroundColor: numColor
            ]
            let dSize = dayNum.size(withAttributes: dAttrs)
            let center = NSPoint(x: x + colWidth / 2, y: 33)

            if isToday {
                let badgeRect = NSRect(x: center.x - 13, y: center.y - 11, width: 26, height: 22)
                let badgeFill = isDark ? MarginTheme.todayBadgeFill : NSColor(srgbRed: 48 / 255, green: 52 / 255, blue: 56 / 255, alpha: 1)
                badgeFill.setFill()
                NSBezierPath(roundedRect: badgeRect, xRadius: 11, yRadius: 11).fill()
            }

            dayNum.draw(at: NSPoint(x: center.x - dSize.width / 2, y: center.y - dSize.height / 2), withAttributes: dAttrs)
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
    static let options: [(title: String, offset: TimeInterval?)] = [
        ("无提醒", nil),
        ("开始时", 0),
        ("提前 5 分钟", -300),
        ("提前 15 分钟", -900),
        ("提前 30 分钟", -1800),
        ("提前 1 小时", -3600)
    ]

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

        let kindLabel = NSTextField(labelWithString: item.isTimeBlock ? "时间块 (关联任务)" : "独立日程")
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
        notesField.placeholderString = "备注..."

        let deleteTitle = item.isTimeBlock ? "取消排期" : "删除日程"
        let deleteButton = NSButton(title: deleteTitle, target: self, action: #selector(handleDelete))
        deleteButton.bezelStyle = .rounded

        let saveButton = NSButton(title: "保存", target: self, action: #selector(handleSave))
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
    private let asTaskCheckbox = NSButton(checkboxWithTitle: "同时保存为任务（时间块）", target: nil, action: nil)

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

        titleField.placeholderString = "输入日程或任务标题..."
        for list in lists {
            listPopup.addItem(withTitle: list.title)
        }
        WorkspaceAlertPreset.populate(alertPopup, selectedOffset: nil)

        let createButton = NSButton(title: "创建", target: self, action: #selector(handleCreate))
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
