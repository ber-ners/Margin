//
//  WorkspaceCalendarViewController.swift
//  Calendr
//
//  Right column ("Calendar") hosting the top toolbar (Month title, < >, Today,
//  Day | Week | Month), sticky weekday header, interactive TimelineCanvasView,
//  Month grid view, and on-demand lightweight detail/create popovers.
//

import AppKit
import QuartzCore
import RxSwift

final class WorkspaceCalendarViewController: NSViewController {

    var onOpenSettings: (() -> Void)?
    var onToggleAnalytics: (() -> Void)?

    private let viewModel: WorkspaceViewModel
    private let disposeBag = DisposeBag()

    private let backgroundView = NSVisualEffectView()
    private let tintOverlay = NSView()
    private let foregroundContainer = NSView()
    private let calendarContentView = NSView()
    private var workspaceAppearance: WorkspaceAppearance = .glass
    private var isAnalyticsActive = false
    private var workspaceGlassOpacity: Int = 35

    // Top Header
    private let navigationContainer = NSView()
    private let prevButton = ToolbarCircleButton(cursor: .pointingHand)
    private let nextButton = ToolbarCircleButton(cursor: .pointingHand)
    private let todayButton = ToolbarCircleButton(cursor: .pointingHand)
    private let schedulingButton = ToolbarCircleButton(cursor: .pointingHand)
    private let weekendToggleButton = ToolbarCircleButton(cursor: .pointingHand)
    private let modeSegmentContainer = NSView()
    private var modeButtons: [CursorButton] = []
    private let settingsButton = ToolbarCircleButton(cursor: .pointingHand)

    var onSearch: (() -> Void)?
    private let searchCapsule = SearchCapsuleView()
    private let monthTitle = DigitFlipView()
    private let periodLabel = DigitFlipView()

    private let motionRunner = MotionRunner()
    private let modeSelectionPill = CALayer()
    private var headingFocus: Date?
    private var previousMode: WorkspaceCalendarMode = .week
    private var visibleDays: [Date] = []
    private var displayDays: [Date] = []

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

    override func viewDidDisappear() {
        super.viewDidDisappear()
        motionRunner.cancel("scroll")
        motionRunner.finishAll()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        if !hasScrolledToInitialHour {
            hasScrolledToInitialHour = true
            if let itemId = try? viewModel.selectedCalendarItemId.value(),
               let item = viewModel.dataProvider.calendarItem(id: itemId) {
                let rawY = TimelineLayout.yOffset(
                    for: item.startDate,
                    dayStart: viewModel.dateProvider.calendar.startOfDay(for: item.startDate)
                ) - 40
                let clip = timelineScrollView.contentView
                let y: CGFloat
                if timelineCanvas.bounds.height > clip.bounds.height {
                    y = min(max(0, rawY), timelineCanvas.bounds.height - clip.bounds.height)
                } else {
                    y = max(0, rawY)
                }
                clip.scroll(to: NSPoint(x: 0, y: y))
                timelineScrollView.reflectScrolledClipView(clip)
            } else {
                scrollToInitialHour()
            }
        }
    }

    // MARK: - Setup

    private func setUpViews() {
        view.wantsLayer = true

        backgroundView.material = .hudWindow
        backgroundView.blendingMode = .behindWindow
        backgroundView.state = .active
        view.addSubview(backgroundView)
        backgroundView.edges(equalTo: view)

        tintOverlay.wantsLayer = true
        view.addSubview(tintOverlay)
        tintOverlay.edges(equalTo: view)

        foregroundContainer.wantsLayer = true
        foregroundContainer.layer?.zPosition = 10
        view.addSubview(foregroundContainer)
        foregroundContainer.edges(equalTo: view)

        calendarContentView.wantsLayer = true
        foregroundContainer.addSubview(calendarContentView)
        calendarContentView.edges(equalTo: foregroundContainer)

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
            schedulingButton,
            image: NSImage(systemSymbolName: "chart.bar.fill", accessibilityDescription: Strings.workspaceTimeAnalytics)?
                .withSymbolConfiguration(.init(pointSize: 13.5, weight: .medium)),
            tooltip: Strings.workspaceTimeAnalytics,
            accessibilityLabel: Strings.workspaceTimeAnalytics,
            action: #selector(handleToggleAnalytics)
        )
        let defaults = UserDefaults.standard
        let minutes = defaults.integer(forKey: "workspace.dropMinutes")
        timelineCanvas.dropOptions = TaskDropOptions(
            sequential: defaults.bool(forKey: "workspace.dropSequential"),
            minutes: (5...1440).contains(minutes) ? minutes : 60
        )

        weekendToggleButton.title = "/"
        weekendToggleButton.font = .systemFont(ofSize: 16, weight: .medium)
        weekendToggleButton.alignment = .center
        weekendToggleButton.image = nil
        weekendToggleButton.imagePosition = .noImage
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
        modeSelectionPill.cornerRadius = 12
        modeSegmentContainer.layer?.insertSublayer(modeSelectionPill, at: 0)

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

        searchCapsule.onQueryChanged = { [weak self] query in
            self?.viewModel.searchQuery.onNext(query)
        }
        searchCapsule.onSubmit = { [weak self] in
            self?.onSearch?()
        }

        // Tabular figures keep the heading width stable while digits flip.
        monthTitle.font = .monospacedDigitSystemFont(ofSize: 30, weight: .bold)
        periodLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        let heading = NSStackView(views: [monthTitle, periodLabel])
            .with(orientation: .vertical).with(alignment: .leading).with(spacing: 2)
        let tools = NSStackView(views: [weekendToggleButton, schedulingButton, settingsButton, searchCapsule])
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
        timelineCanvas.nowProvider = { [weak self] in self?.viewModel.dateProvider.now ?? Date() }

        viewModel.sidebarTasks
            .bind { [weak self] tasks in
                self?.timelineCanvas.sidebarTasks = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0) })
            }
            .disposed(by: disposeBag)
        timelineCanvas.onScheduleTasks = { [weak self] plan in
            self?.viewModel.scheduleBlocks(plan) ?? []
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
            if case .timeBlock(let block)? = item {
                self?.viewModel.linkedTaskID.onNext(block.taskId)
            } else {
                self?.viewModel.linkedTaskID.onNext(nil)
            }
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

        NotificationCenter.default.addObserver(self, selector: #selector(cancelScroll),
                                               name: NSScrollView.willStartLiveScrollNotification, object: timelineScrollView)
        timelineScrollView.documentView = timelineCanvas
        timelineScrollView.drawsBackground = false
        timelineScrollView.hasVerticalScroller = true
        timelineScrollView.autohidesScrollers = true
        timelineScrollView.scrollerStyle = .overlay

        monthGridView.isHidden = true
        monthGridView.onSelectDate = { [weak self] date in
            self?.viewModel.navigate(date: date, mode: .day)
        }

        for child in [modeSegmentContainer, heading, navigationContainer, dayHeaderView,
                      dayHeaderDivider, timelineScrollView, monthGridView] {
            calendarContentView.addSubview(child)
        }
        foregroundContainer.addSubview(tools)
        modeSegmentContainer.top(equalTo: calendarContentView, constant: 11)
        // Stay centered until the trailing tools need the space, then yield
        // just enough to preserve the gap at the minimum window width.
        let centered = modeSegmentContainer.centerXAnchor.constraint(equalTo: calendarContentView.centerXAnchor)
        centered.priority = .defaultHigh
        centered.isActive = true
        modeSegmentContainer.trailingAnchor.constraint(lessThanOrEqualTo: tools.leadingAnchor, constant: -12).isActive = true
        tools.trailing(equalTo: foregroundContainer, constant: -18)
        tools.center(in: modeSegmentContainer, orientation: .vertical)
        heading.leading(equalTo: calendarContentView, constant: 18)
        heading.top(equalTo: modeSegmentContainer.bottomAnchor, constant: 10)
        navigationContainer.trailing(equalTo: calendarContentView, constant: -18)
        navigationContainer.center(in: heading, orientation: .vertical)
        heading.trailing(lessThanOrEqualTo: navigationContainer.leadingAnchor, constant: -8)

        dayHeaderView.wantsLayer = true
        dayHeaderView.clipsToBounds = true
        dayHeaderView.top(equalTo: heading.bottomAnchor, constant: 8)
        dayHeaderView.leading(equalTo: calendarContentView)
        dayHeaderView.trailing(equalTo: calendarContentView)

        dayHeaderDivider.top(equalTo: dayHeaderView.bottomAnchor)
        dayHeaderDivider.leading(equalTo: calendarContentView)
        dayHeaderDivider.trailing(equalTo: calendarContentView)

        timelineScrollView.top(equalTo: dayHeaderDivider.bottomAnchor)
        timelineScrollView.leading(equalTo: calendarContentView)
        timelineScrollView.trailing(equalTo: calendarContentView)
        timelineScrollView.bottom(equalTo: calendarContentView)

        NSLayoutConstraint.activate([
            timelineCanvas.topAnchor.constraint(equalTo: timelineScrollView.contentView.topAnchor),
            timelineCanvas.leadingAnchor.constraint(equalTo: timelineScrollView.contentView.leadingAnchor),
            timelineCanvas.widthAnchor.constraint(equalTo: timelineScrollView.contentView.widthAnchor),
            timelineCanvas.heightAnchor.constraint(equalToConstant: TimelineLayout.totalHeight)
        ])

        monthGridView.wantsLayer = true
        monthGridView.clipsToBounds = true
        monthGridView.top(equalTo: heading.bottomAnchor, constant: 8)
        monthGridView.leading(equalTo: calendarContentView)
        monthGridView.trailing(equalTo: calendarContentView)
        monthGridView.bottom(equalTo: calendarContentView)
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

        viewModel.workspaceGlassOpacity
            .distinctUntilChanged()
            .bind { [weak self] in
                guard let self else { return }
                self.workspaceGlassOpacity = $0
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
            .distinctUntilChanged()
            .bind { [weak self] mode in
                guard let self else { return }
                currentMode = mode
                weekendToggleButton.isHidden = calendarContentView.isHidden || mode != .week
                updateModeSelectionPill(animated: true)
                applyTheme(moveModePill: false)
            }
            .disposed(by: disposeBag)

        viewModel.showWeekend
            .distinctUntilChanged()
            .bind { [weak self] includeWeekend in
                guard let self else { return }
                weekendToggleButton.toolTip = "\(includeWeekend ? "7D" : "5D") · \(Strings.Workspace.weekendToggleTooltip)"
            }
            .disposed(by: disposeBag)

        viewModel.snapInterval
            .bind { [weak self] interval in
                self?.timelineCanvas.snapInterval = interval
            }
            .disposed(by: disposeBag)

        viewModel.linkedTaskID
            .distinctUntilChanged()
            .bind { [weak self] id in
                guard let self else { return }
                timelineCanvas.linkedTaskID = id
                guard let id, currentMode != .month, (try? viewModel.selectedCalendarItemId.value()) == nil,
                      let frame = timelineCanvas.nearestFrame(for: id),
                      !frame.intersects(timelineCanvas.visibleRect) else { return }
                scrollSmoothly(to: frame.minY - TimelineLayout.defaultHourHeight, highlight: false)
            }
            .disposed(by: disposeBag)

        viewModel.selectedCalendarItemId
            .bind { [weak self] itemId in
                guard let self else { return }
                timelineCanvas.selectedItemId = itemId
                guard let itemId,
                      let item = viewModel.dataProvider.calendarItem(id: itemId) else { return }
                if let frame = timelineCanvas.frame(forItemId: itemId),
                   frame.intersects(timelineCanvas.visibleRect) { return }
                let y = TimelineLayout.yOffset(
                    for: item.startDate,
                    dayStart: viewModel.dateProvider.calendar.startOfDay(for: item.startDate)
                )
                scrollSmoothly(to: y - 40, highlight: false)
            }
            .disposed(by: disposeBag)

        viewModel.calendarPresentation
            .bind { [weak self] state in
                guard let self else { return }
                let focus = state.focus
                let mode = state.mode
                let dates = state.dates
                let previousFocus = headingFocus
                if previousFocus != focus || visibleDays != dates || previousMode != mode {
                    updateHeading(state)
                }
                present(state, previousFocus: previousFocus)
            }
            .disposed(by: disposeBag)
    }

    private func updateHeading(_ state: WorkspaceViewModel.CalendarPresentation) {
        let focus = state.focus
        let mode = state.mode
        let dates = state.dates
        let cal = state.calendar
        let forward = focus >= (headingFocus ?? focus)
        let animate = headingFocus != nil && headingFocus != focus
        headingFocus = focus
        let title = DateFormatter(format: "yyyy.MM", calendar: cal).string(from: focus)
        monthTitle.display(title, forward: forward, animated: animate)
        periodLabel.isHidden = mode == .month
        let dayFormatter = DateFormatter(format: "MM.dd", calendar: cal)
        let period: String
        if mode == .week, let start = dates.first, let end = dates.last {
            let number = cal.component(.weekOfYear, from: start)
            period = "\(dayFormatter.string(from: start)) - \(dayFormatter.string(from: end)) · W\(number)"
        } else {
            let weekday = DateFormatter(template: "EEE", calendar: cal).string(from: focus)
            period = "\(dayFormatter.string(from: focus)) · \(weekday)"
        }
        let rangeChanged = mode == .week && previousMode == .week && !visibleDays.isEmpty && dates != visibleDays
        let rangeForward = animate ? forward : (dates.first ?? focus) >= (visibleDays.first ?? focus)
        periodLabel.display(period, forward: rangeForward, animated: animate || rangeChanged)
    }

    private func applyTheme(moveModePill: Bool = true) {
        let isDark = MarginTheme.isDark(view.effectiveAppearance)
        let glass = workspaceAppearance == .glass
        let backdropAlpha = MarginTheme.glassBackdropAlpha(workspaceGlassOpacity)
        backgroundView.isHidden = !glass || backdropAlpha <= 0
        backgroundView.alphaValue = glass ? backdropAlpha : 0
        backgroundView.material = MarginTheme.workspaceMaterial(isDark: isDark, opacity: workspaceGlassOpacity)
        let tint = glass
            ? MarginTheme.canvasGlassTint(isDark: isDark, opacity: workspaceGlassOpacity)
            : MarginTheme.canvasBackground(isDark: isDark)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tintOverlay.layer?.backgroundColor = tint.cgColor
        CATransaction.commit()

        navigationContainer.layer?.backgroundColor = MarginTheme.segmentedBackground(isDark: isDark).cgColor
        navigationContainer.layer?.borderColor = MarginTheme.hairlineColor(isDark: isDark).cgColor
        prevButton.contentTintColor = MarginTheme.secondaryText(isDark: isDark)
        todayButton.contentTintColor = MarginTheme.primaryText(isDark: isDark)
        todayButton.layer?.backgroundColor = MarginTheme.nestedOverlay(isDark: isDark, alpha: 0.08).cgColor
        nextButton.contentTintColor = MarginTheme.secondaryText(isDark: isDark)

        stylePillButton(weekendToggleButton, isDark: isDark)
        styleCircleIconButton(schedulingButton, isDark: isDark, active: isAnalyticsActive)
        styleCircleIconButton(settingsButton, isDark: isDark)
        searchCapsule.applyTheme(isDark: isDark)

        modeSegmentContainer.layer?.backgroundColor = MarginTheme.segmentedBackground(isDark: isDark).cgColor
        modeSegmentContainer.layer?.borderColor = MarginTheme.hairlineColor(isDark: isDark).cgColor
        modeSelectionPill.backgroundColor = MarginTheme.activeSegmentBackground(isDark: isDark).cgColor
        if moveModePill { updateModeSelectionPill(animated: false) }

        for (idx, btn) in modeButtons.enumerated() {
            let active = idx == currentMode.rawValue
            if !moveModePill, !MarginMotion.reduceMotionEnabled {
                let fade = CATransition()
                fade.type = .fade
                fade.duration = MarginMotion.selection.duration
                fade.timingFunction = MarginMotion.selection.mediaTiming
                btn.layer?.add(fade, forKey: "mode.title")
            }
            btn.layer?.backgroundColor = NSColor.clear.cgColor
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

    private func updateModeSelectionPill(animated: Bool) {
        let index = currentMode.rawValue
        let target = CGRect(x: 3 + CGFloat(index) * 50, y: 3, width: 48, height: 24)
        MarginMotion.move(modeSelectionPill, to: target, animated: animated)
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
        tooltip: String?,
        accessibilityLabel: String,
        action: Selector?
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
        if let action {
            button.target = self
            button.action = action
        }
        button.size(equalTo: 32)
    }

    private func styleCircleIconButton(_ button: NSButton, isDark: Bool, active: Bool = false, animated: Bool = false) {
        let fill = active
            ? MarginTheme.activeSegmentBackground(isDark: isDark)
            : MarginTheme.nestedOverlay(isDark: isDark, alpha: 0.06)
        MarginMotion.fill(button.layer, with: fill, timing: MarginMotion.selection,
                          animated: animated && MarginMotion.canAnimate(in: button))
        button.layer?.borderColor = MarginTheme.hairlineColor(isDark: isDark, elevated: active).cgColor
        button.contentTintColor = active ? MarginTheme.primaryText(isDark: isDark) : MarginTheme.secondaryText(isDark: isDark)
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

    private func present(_ state: WorkspaceViewModel.CalendarPresentation, previousFocus: Date?) {
        let month = state.mode == .month
        let switchingMonth = month != (previousMode == .month)
        let modeChanged = state.mode != previousMode
        let datesChanged = state.dates != visibleDays
        let canAnimate = !visibleDays.isEmpty && MarginMotion.canAnimate(in: calendarContentView)
        let navigating = !modeChanged && datesChanged && (month || state.dates.count == visibleDays.count) &&
            previousFocus != state.focus
        if modeChanged || datesChanged {
            motionRunner.cancel("scroll")
            let direction: CGFloat = state.focus < (previousFocus ?? state.focus) ? -1 : 1
            transitionCalendar(toMonth: month, switchingMonth: switchingMonth,
                               direction: direction, animated: canAnimate && (switchingMonth || navigating))
        }
        defer {
            previousMode = state.mode
            visibleDays = state.dates
        }
        let now = viewModel.dateProvider.now
        if month {
            motionRunner.cancel("columns.weight")
            monthGridView.configure(dates: state.dates, focusDate: state.focus, today: now,
                                    items: state.items, calendar: state.calendar)
            return
        }

        timelineCanvas.prepareNoteImages(for: state.items, dates: state.dates, calendar: state.calendar) { [viewModel] item in
            (try? viewModel.dataProvider.noteFiles(for: item)) ?? []
        }
        if !datesChanged && !modeChanged {
            timelineCanvas.configure(days: displayDays, items: state.items, calendar: state.calendar,
                                     weights: timelineCanvas.columnWeights)
            dayHeaderView.configure(days: displayDays, today: now, calendar: state.calendar)
            return
        }

        motionRunner.cancel("columns.weight")
        timelineCanvas.isMorphing = false
        let morph = canAnimate && !switchingMonth && !navigating
        let old = Dictionary(uniqueKeysWithValues: zip(displayDays, timelineCanvas.columnWeights))
        let dates = morph ? Set(displayDays.filter { old[$0, default: 0] > 0 } + state.dates).sorted() : state.dates
        // Fractions sum to one at both endpoints, so a 1 → 7 transition
        // does not spend most of its time squeezed into the first few frames.
        let target: [CGFloat] = dates.map { state.dates.contains($0) ? 1 / CGFloat(state.dates.count) : 0 }
        let from = morph ? dates.map { old[$0] ?? 0 } : target
        displayDays = dates
        dayHeaderView.configure(days: dates, today: now, calendar: state.calendar)
        dayHeaderView.columnWeights = from
        timelineCanvas.configure(days: dates, items: state.items, calendar: state.calendar, weights: from)
        guard from != target else { return }
        timelineCanvas.isMorphing = true
        let timing = modeChanged ? MarginMotion.morph : MarginMotion.reflow
        motionRunner.run("columns.weight", timing: timing, update: { [weak self] t in
            guard let self else { return }
            let weights = MarginMotion.lerp(from, target, t)
            dayHeaderView.columnWeights = weights
            timelineCanvas.interpolateColumns(weights)
        }, completion: { [weak self] in
            guard let self else { return }
            self.timelineCanvas.isMorphing = false
            // Drop columns that faded out during a 7D -> 5D reflow.
            let surviving = Set(zip(dates, target).filter { $0.1 > 0 }.map(\.0))
            guard surviving != Set(self.displayDays) else { return }
            self.displayDays = self.displayDays.filter { surviving.contains($0) }
            self.dayHeaderView.configure(days: self.displayDays, today: now, calendar: state.calendar)
            let weights = Array(repeating: 1 / CGFloat(max(1, self.displayDays.count)), count: self.displayDays.count)
            self.timelineCanvas.configure(days: self.displayDays, items: state.items,
                                          calendar: state.calendar, weights: weights)
        })
    }

    private var outgoing: NSView?

    private func transitionCalendar(toMonth month: Bool, switchingMonth: Bool, direction: CGFloat, animated: Bool) {
        motionRunner.cancel("navigation.slide")
        let timeline: [NSView] = [dayHeaderView, dayHeaderDivider, timelineScrollView]
        let incoming: [NSView] = month ? [monthGridView] : timeline
        let previous: [NSView] = previousMode == .month ? [monthGridView] : timeline
        // Capture only the visible calendar body, including any unfinished fade.
        var rect = previous.reduce(CGRect.null) { $0.union($1.frame) }
        if !switchingMonth && !month {
            rect.origin.x += TimelineLayout.rulerWidth
            rect.size.width -= TimelineLayout.rulerWidth
        }
        let snapshot = animated ? CalendarSnapshot.capture(calendarContentView, rect: rect) : nil
        outgoing?.removeFromSuperview()
        outgoing = snapshot
        for child in timeline + [monthGridView] {
            child.alphaValue = 1
            child.isHidden = !incoming.contains(child)
        }
        let offset: CGFloat = switchingMonth ? 0 : direction * 40
        let setProgress: (CGFloat) -> Void = { [weak self] t in
            guard let self else { return }
            self.dayHeaderView.contentOffsetX = offset * (1 - t)
            self.timelineCanvas.contentOffsetX = offset * (1 - t)
            self.dayHeaderView.contentAlpha = t
            self.timelineCanvas.contentAlpha = switchingMonth ? 1 : t
            self.monthGridView.offsetX = offset * (1 - t)
            self.monthGridView.alphaValue = month ? max(0.01, t) : 1
            if switchingMonth {
                self.timelineScrollView.alphaValue = max(0.01, t)
                self.dayHeaderDivider.alphaValue = t
            }
        }
        guard let snapshot else {
            setProgress(1)
            return
        }
        calendarContentView.addSubview(snapshot)
        setProgress(0)
        motionRunner.run("navigation.slide", timing: MarginMotion.navigation, update: { [weak self] t in
            guard self != nil else { return }
            setProgress(t)
            snapshot.alphaValue = 1 - t
            snapshot.shift = -offset * t
            snapshot.scale = switchingMonth ? 1 - 0.018 * t : 1
        }, completion: { [weak self] in
            snapshot.removeFromSuperview()
            self?.outgoing = nil
        })
    }

    // MARK: - On-Demand Popovers (Inspector & Quick Create)

    private func showItemInspectorPopover(for item: WorkspaceCalendarItem, anchorRect: NSRect) {
        let popover = NSPopover()
        popover.behavior = .transient
        let files: [NoteFile]
        do {
            files = try viewModel.dataProvider.noteFiles(for: item)
        } catch {
            NSAlert(error: error).runModal()
            return
        }
        let vc = CalendarItemInspectorViewController(
            item: item,
            files: files,
            lists: currentLists,
            calendar: viewModel.dateProvider.calendar,
            onSave: { [weak self, weak popover] title, listId, start, end, notes, alertOffset, files in
                try self?.viewModel.updateCalendarItemDetails(
                    item,
                    title: title,
                    listId: listId,
                    startDate: start,
                    endDate: end,
                    notes: notes,
                    alertOffset: alertOffset,
                    files: files
                )
                if let files { self?.timelineCanvas.updateNoteImages(files, for: item) }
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

    @objc private func handlePrev() {
        viewModel.previousPeriod()
    }

    @objc private func handleNext() {
        viewModel.nextPeriod()
    }

    @objc private func handleToday() {
        viewModel.goToToday()
        guard currentMode != .month else { return }
        let now = viewModel.dateProvider.now
        let y = TimelineLayout.yOffset(for: now, dayStart: viewModel.dateProvider.calendar.startOfDay(for: now), calendar: viewModel.dateProvider.calendar)
        scrollSmoothly(to: y - timelineScrollView.contentView.bounds.height * 0.4, highlight: true)
    }

    func revealSession(_ block: WorkspaceTimeBlockItem) {
        viewModel.linkedTaskID.onNext(nil)
        viewModel.navigate(date: block.startDate, mode: currentMode == .month ? .day : nil,
                           itemId: WorkspaceCalendarItem.timeBlock(block).id)
        let calendar = viewModel.dateProvider.calendar
        let start = calendar.startOfDay(for: block.startDate)
        let hour = TimelineLayout.yOffset(for: block.startDate, dayStart: start, calendar: viewModel.dateProvider.calendar) / TimelineLayout.defaultHourHeight
        scrollSmoothly(to: (hour - 1) * TimelineLayout.defaultHourHeight, highlight: false)
    }

    @objc private func cancelScroll(_ notification: Notification) {
        motionRunner.cancel("scroll")
    }

    private func scrollSmoothly(to y: CGFloat, highlight: Bool) {
        let clip = timelineScrollView.contentView
        let start = clip.bounds.minY
        let target = max(0, min(y, timelineCanvas.bounds.height - clip.bounds.height))
        motionRunner.run("scroll", timing: MarginMotion.reflow, update: { [weak self] t in
            guard let self else { return }
            clip.scroll(to: NSPoint(x: 0, y: MarginMotion.lerp(start, target, t)))
            timelineScrollView.reflectScrolledClipView(clip)
        }, completion: { [weak self] in
            if highlight { self?.timelineCanvas.flashCurrentTime() }
        })
    }

    func setAnalyticsActive(_ active: Bool, animated: Bool) {
        isAnalyticsActive = active
        styleCircleIconButton(schedulingButton, isDark: MarginTheme.isDark(view.effectiveAppearance),
                              active: active, animated: animated)
    }

    func setCalendarOpacity(_ opacity: CGFloat) {
        calendarContentView.alphaValue = opacity
        calendarContentView.isHidden = opacity == 0
        weekendToggleButton.alphaValue = opacity
        weekendToggleButton.isHidden = opacity == 0 || currentMode != .week
    }

    @objc private func handleToggleWeekend() { viewModel.toggleWeekend() }
    @objc private func handleToggleAnalytics() { onToggleAnalytics?() }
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
    var columnWeights: [CGFloat] = [] {
        didSet { if oldValue != columnWeights { needsDisplay = true } }
    }
    var contentOffsetX: CGFloat = 0 {
        didSet { if oldValue != contentOffsetX { needsDisplay = true } }
    }
    var contentAlpha: CGFloat = 1 {
        didSet { if oldValue != contentAlpha { needsDisplay = true } }
    }

    override var isFlipped: Bool { true }

    private var labels: [(weekday: String, number: String)] = []

    func configure(days: [Date], today: Date, calendar: Calendar) {
        if self.days != days || self.calendar != calendar {
            let weekday = DateFormatter(template: "EEE", calendar: calendar)
            let day = DateFormatter(format: "d", calendar: calendar)
            labels = days.map { (weekday.string(from: $0), day.string(from: $0)) }
        }
        self.days = days
        self.today = today
        self.calendar = calendar
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = MarginTheme.isDark(effectiveAppearance)

        guard !days.isEmpty else { return }
        let columnFrames = TimelineLayout.dayColumnFrames(
            canvasWidth: bounds.width,
            weights: columnWeights.isEmpty ? Array(repeating: 1, count: days.count) : columnWeights
        )

        let context = NSGraphicsContext.current?.cgContext
        context?.saveGState()
        context?.translateBy(x: contentOffsetX, y: 0)
        context?.setAlpha(contentAlpha)

        for (idx, day) in days.enumerated() {
            guard columnFrames.indices.contains(idx) else { continue }
            let column = columnFrames[idx]
            let colWidth = column.width
            guard colWidth > 1 else { continue }
            context?.saveGState()
            defer { context?.restoreGState() }
            context?.clip(to: CGRect(x: column.minX, y: 0, width: colWidth, height: bounds.height))
            context?.setAlpha(contentAlpha * min(1, colWidth / 34))
            let x = column.minX
            let isToday = calendar.isDate(day, inSameDayAs: today)

            if isToday {
                MarginTheme.todayColumnBackground(isDark: isDark).setFill()
                NSRect(x: x, y: 0, width: colWidth, height: bounds.height).fill()
            }
            let weekday = labels[idx].weekday as NSString
            let wAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11, weight: .medium),
                .foregroundColor: MarginTheme.secondaryText(isDark: isDark)
            ]
            let wSize = weekday.size(withAttributes: wAttrs)
            let labelWidth = min(wSize.width, max(0, colWidth - 34))
            let dayNum = labels[idx].number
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
        context?.restoreGState()
    }
}

// MARK: - Month Grid View

private final class CalendarSnapshot: NSImageView {
    var shift: CGFloat = 0 { didSet { needsDisplay = true } }
    var scale: CGFloat = 1 { didSet { needsDisplay = true } }

    static func capture(_ view: NSView, rect: CGRect) -> CalendarSnapshot? {
        guard !rect.isEmpty, let rep = view.bitmapImageRepForCachingDisplay(in: rect) else { return nil }
        view.cacheDisplay(in: rect, to: rep)
        let image = NSImage(size: rect.size)
        image.addRepresentation(rep)
        let snapshot = CalendarSnapshot(frame: rect)
        snapshot.image = image
        snapshot.clipsToBounds = true
        return snapshot
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: bounds.width * (1 - scale) / 2, dy: bounds.height * (1 - scale) / 2)
        image?.draw(in: rect.offsetBy(dx: shift, dy: 0))
    }
}

private final class WorkspaceMonthGridView: NSView {
    var offsetX: CGFloat = 0 { didSet { needsDisplay = true } }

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
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current?.cgContext.translateBy(x: offsetX, y: 0)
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
                let rawAccent: NSColor
                if item.isFocusSession {
                    rawAccent = MarginTheme.pomodoroGreen
                } else {
                    rawAccent = listColors[item.listId] ?? .systemBlue
                }
                let accent = MarginTheme.readableAccent(rawAccent, isDark: isDark)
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
        guard bounds.width.isFinite, bounds.width > 0,
              bounds.height.isFinite, bounds.height > headerHeight else { return }
        let rows = max(1, Int(ceil(Double(dates.count) / 7.0)))
        let cellW = bounds.width / 7.0
        let cellH = (bounds.height - headerHeight) / CGFloat(rows)
        let c = max(0, min(6, Int((pt.x - offsetX) / cellW)))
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
    private var listChoices: [UUID?] = []
    private let onSave: (String, UUID, Date, Date, String?, TimeInterval?, [NoteFile]?) throws -> Void
    private let onDelete: () -> Void

    private let titleField = NSTextField()
    private let listPopup = NSPopUpButton()
    private let alertPopup = NSPopUpButton()
    private let notesField: WorkspaceNotesEditor

    init(
        item: WorkspaceCalendarItem,
        files: [NoteFile],
        lists: [WorkspaceListItem],
        calendar: Calendar,
        onSave: @escaping (String, UUID, Date, Date, String?, TimeInterval?, [NoteFile]?) throws -> Void,
        onDelete: @escaping () -> Void
    ) {
        self.item = item
        notesField = WorkspaceNotesEditor(notes: item.notes, files: files)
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
        view = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 168))

        let kindText: String
        if item.isTimeBlock {
            kindText = Strings.Workspace.kindTimeBlock
        } else if item.isFocusSession {
            kindText = Strings.focusCommandSubtitle
        } else {
            kindText = Strings.Workspace.kindEvent
        }
        let kindLabel = NSTextField(labelWithString: kindText)
        kindLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        kindLabel.textColor = .secondaryLabelColor

        let headerRow: NSView
        if item.isFocusSession {
            let range = WorkspaceViewModel.formattedTimeRange(start: item.startDate, end: item.endDate, calendar: calendar)
            let duration = WorkspaceViewModel.formattedDuration(item.endDate.timeIntervalSince(item.startDate))
            let timeLabel = NSTextField(labelWithString: "\(range) · \(duration)")
            timeLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            timeLabel.textColor = .secondaryLabelColor
            headerRow = NSStackView(views: [kindLabel, .spacer, timeLabel]).with(alignment: .centerY)
        } else {
            headerRow = kindLabel
        }

        titleField.stringValue = item.title
        titleField.font = .systemFont(ofSize: 13, weight: .medium)

        // Focus sessions can be uncategorized. Keep an explicit uncategorized
        // choice so saving never silently reassigns them to the first list.
        // Events use collections; time blocks and focus sessions use task lists.
        let isEvent = !item.isTimeBlock && !item.isFocusSession
        let availableLists = isEvent ? lists : lists.filter { $0.id == item.listId || !item.isTimeBlock }
        var choices: [UUID?] = availableLists.map(\.id)
        if item.isFocusSession {
            choices.insert(nil, at: 0)
        }
        listChoices = choices
        for (index, choice) in choices.enumerated() {
            listPopup.addItem(withTitle: choice.flatMap { id in availableLists.first { $0.id == id }?.title } ?? "—")
            if choice == item.listId { listPopup.selectItem(at: index) }
        }

        alertPopup.isHidden = item.isFocusSession

        notesField.isHidden = item.isFocusSession

        let deleteTitle: String
        if item.isTimeBlock {
            deleteTitle = Strings.Workspace.unschedule
        } else if item.isFocusSession {
            deleteTitle = Strings.focusDelete
        } else {
            deleteTitle = Strings.Workspace.deleteEvent
        }
        let deleteButton = NSButton(title: deleteTitle, target: self, action: #selector(handleDelete))
        deleteButton.bezelStyle = .rounded

        let saveButton = NSButton(title: Strings.Workspace.save, target: self, action: #selector(handleSave))
        saveButton.bezelStyle = .rounded
        saveButton.keyEquivalent = "\r"

        let actions = NSStackView(views: [deleteButton, .spacer, saveButton]).with(alignment: .centerY)
        let popups = NSStackView(views: [listPopup, alertPopup])
            .with(orientation: .horizontal)
            .with(alignment: .centerY)
            .with(distribution: .fillEqually)
            .with(spacing: 8)
        let stack = NSStackView(views: [headerRow, titleField, popups, notesField, actions])
            .with(orientation: .vertical)
            .with(alignment: .width)
            .with(spacing: 8)
        view.addSubview(stack)
        stack.edges(equalTo: view, margins: .init(horizontal: 14, vertical: 14))
        notesField.onResize = { [weak self, weak stack] in
            guard let self, let stack else { return }
            let size = NSSize(width: 306, height: stack.fittingSize.height + 28)
            self.view.setFrameSize(size)
            self.preferredContentSize = size
        }
        notesField.onResize?()
    }

    @objc private func handleSave() {
        let selectedId = listChoices[safe: listPopup.indexOfSelectedItem] ?? item.listId
        let listId = selectedId ?? AnalyticsCategory.uncategorized.id
        let notes = notesField.plainNotes
        let alertOffset = WorkspaceAlertPreset.selectedOffset(in: alertPopup)
        guard !titleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            view.window?.makeFirstResponder(titleField)
            NSSound.beep()
            return
        }
        do {
            try onSave(titleField.stringValue, listId, item.startDate, item.endDate, notes.isEmpty ? nil : notes, alertOffset,
                       notesField.changedFiles)
        } catch {
            NSAlert(error: error).runModal()
        }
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

    override func mouseDown(with event: NSEvent) {
        animatePress(to: 0.95)
        super.mouseDown(with: event)
        animatePress(to: 1)
    }

    private func animatePress(to scale: CGFloat) {
        guard let backing = layer else { return }
        guard MarginMotion.canAnimate(in: self) else {
            backing.removeAnimation(forKey: "press")
            backing.transform = CATransform3DIdentity
            return
        }
        let x = bounds.width * (0.5 - backing.anchorPoint.x) * (1 - scale)
        let y = bounds.height * (0.5 - backing.anchorPoint.y) * (1 - scale)
        let target = CATransform3DScale(CATransform3DMakeTranslation(x, y, 0), scale, scale, 1)
        let animation = CABasicAnimation(keyPath: "transform")
        animation.fromValue = layer?.presentation()?.transform ?? CATransform3DIdentity
        animation.toValue = target
        let timing = scale == 1 ? MarginMotion.hover : MarginMotion.press
        animation.duration = timing.duration
        animation.timingFunction = timing.mediaTiming
        layer?.add(animation, forKey: "press")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.transform = target
        CATransaction.commit()
    }
}
