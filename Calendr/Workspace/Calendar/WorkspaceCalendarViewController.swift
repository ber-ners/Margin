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
    var onToggleAgentChat: (() -> Void)?
    var onAskAI: ((WorkspaceCalendarItem, Bool) -> Void)?

    private let viewModel: WorkspaceViewModel
    private let disposeBag = DisposeBag()

    private let foregroundContainer = NSView()
    private let calendarContentView = NSView()
    private let toolbarStack: NSStackView = {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.alignment = .centerY
        return stack
    }()
    private var workspaceAppearance: WorkspaceAppearance = .glass
    private var isAnalyticsActive = false
    private var emphasizesGuideAnalytics = false
    private var workspaceGlassOpacity: Int = 35

    var toolbarLeadingAnchor: NSLayoutXAxisAnchor { toolbarStack.leadingAnchor }
    var toolbarCenterYAnchor: NSLayoutYAxisAnchor { toolbarStack.centerYAnchor }
    var calendarOpacity: CGFloat { calendarContentView.isHidden ? 0 : calendarContentView.alphaValue }

    // Top Header
    private let navigationContainer = NSView()
    private let prevButton = ToolbarCircleButton(cursor: .pointingHand)
    private let nextButton = ToolbarCircleButton(cursor: .pointingHand)
    private let todayButton = ToolbarCircleButton(cursor: .pointingHand)
    private let schedulingButton = ToolbarCircleButton(cursor: .pointingHand)
    private let agentChatButton = ToolbarCircleButton(cursor: .pointingHand)
    private var isAgentChatActive = false
    private let weekendToggleButton = ToolbarCircleButton(cursor: .pointingHand)
    private let modeSegmentContainer = NSView()
    private var modeButtons: [CursorButton] = []
    enum UpdateBadgeStyle: Equatable {
        case none
        case available
        case ready
    }

    private let settingsButton = ToolbarCircleButton(cursor: .pointingHand)
    private let settingsUpdateBadge = NSView()
    private var settingsUpdateBadgeStyle: UpdateBadgeStyle = .none

    var onSearch: (() -> Void)?
    private let searchCapsule = SearchCapsuleView()
    private let monthTitle = DigitFlipView()
    private let periodLabel = DigitFlipView()

    private let motionRunner = MotionRunner()
    private let modeSelectionPill = CALayer()
    private var headingFocus: Date?
    private var headingFormatterCalendar: Calendar?
    private var headingMonthFormatter: DateFormatter?
    private var headingDayFormatter: DateFormatter?
    private var headingWeekdayFormatter: DateFormatter?
    private var previousMode: WorkspaceCalendarMode = .week
    private var visibleDays: [Date] = []
    private var displayDays: [Date] = []
    private var isRevealingSession = false

    // Sticky Day Column Header
    private let dayHeaderView = WorkspaceDayHeaderView()
    private let dayHeaderDivider = NSView()

    // Scrollable Timeline & Month Grid
    private let timelineScrollView = NSScrollView()
    private let timelineCanvas = TimelineCanvasView()
    var sidebarDropTarget: NSView? {
        get { timelineCanvas.sidebarDropTarget }
        set { timelineCanvas.sidebarDropTarget = newValue }
    }
    private lazy var timelineHeight = timelineCanvas.heightAnchor.constraint(equalToConstant: TimelineLayout.totalHeight)
    private let monthGridView = WorkspaceMonthGridView()

    /// The real timeline canvas, used by interactive onboarding to highlight it.
    var onboardingTimelineView: NSView? { timelineScrollView }

    private var inspectorPanel: CalendarInspectorPanel?
    private var currentLists: [WorkspaceListItem] = []
    private var currentCalendars: [WorkspaceListItem] = []
    private var currentMode: WorkspaceCalendarMode = .week
    private var hasScrolledToInitialHour = false
    private var isPaneVisible = true
    private var isHostWindowVisible = true
    private var pendingPresentation: WorkspaceViewModel.CalendarPresentation?
    private(set) var appliedPresentationCountForTesting = 0

    private var isEffectivelyVisible: Bool {
        isPaneVisible && isHostWindowVisible
    }

    init(viewModel: WorkspaceViewModel) {
        self.viewModel = viewModel
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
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
        inspectorPanel?.close()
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
                    dayStart: viewModel.dateProvider.calendar.startOfDay(for: item.startDate),
                    calendar: viewModel.dateProvider.calendar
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
        configureCircleIconButton(
            agentChatButton,
            image: NSImage(systemSymbolName: "sparkles", accessibilityDescription: Strings.AgentChat.panelTitle)?
                .withSymbolConfiguration(.init(pointSize: 13.5, weight: .medium)),
            tooltip: "\(Strings.AgentChat.panelTitle) (⌘⇧A)",
            accessibilityLabel: Strings.AgentChat.panelTitle,
            action: #selector(handleToggleAgentChat)
        )
        agentChatButton.isHidden = true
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
        settingsUpdateBadge.wantsLayer = true
        settingsUpdateBadge.layer?.cornerRadius = 3.5
        settingsUpdateBadge.layer?.borderWidth = 1.5
        settingsUpdateBadge.isHidden = true
        settingsUpdateBadge.translatesAutoresizingMaskIntoConstraints = false
        settingsUpdateBadge.setAccessibilityIdentifier("workspace.settingsUpdateBadge")
        settingsButton.addSubview(settingsUpdateBadge)
        NSLayoutConstraint.activate([
            settingsUpdateBadge.widthAnchor.constraint(equalToConstant: 7),
            settingsUpdateBadge.heightAnchor.constraint(equalToConstant: 7),
            settingsUpdateBadge.topAnchor.constraint(equalTo: settingsButton.topAnchor, constant: 4),
            settingsUpdateBadge.trailingAnchor.constraint(equalTo: settingsButton.trailingAnchor, constant: -4)
        ])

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
        for tool in [weekendToggleButton, schedulingButton, agentChatButton, settingsButton, searchCapsule] {
            toolbarStack.addArrangedSubview(tool)
        }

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
        timelineCanvas.onDocumentHeightChange = { [weak self] in self?.timelineHeight.constant = $0 }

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
        foregroundContainer.addSubview(toolbarStack)
        modeSegmentContainer.top(equalTo: calendarContentView, constant: 11)
        // Stay centered until the trailing tools need the space, then yield
        // just enough to preserve the gap at the minimum window width.
        let centered = modeSegmentContainer.centerXAnchor.constraint(equalTo: calendarContentView.centerXAnchor)
        centered.priority = .defaultHigh
        centered.isActive = true
        modeSegmentContainer.trailingAnchor.constraint(lessThanOrEqualTo: toolbarStack.leadingAnchor, constant: -12).isActive = true
        toolbarStack.trailing(equalTo: foregroundContainer, constant: -18)
        toolbarStack.center(in: modeSegmentContainer, orientation: .vertical)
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
            timelineHeight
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

        viewModel.eventCalendars
            .bind { [weak self] calendars in self?.currentCalendars = calendars }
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
                let previous = currentMode
                currentMode = mode
                weekendToggleButton.isHidden = calendarContentView.isHidden || mode != .week
                updateModeSelectionPill(animated: true)
                updateModeButtonTitles(isDark: MarginTheme.isDark(view.effectiveAppearance), animated: true, previousMode: previous)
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
            .distinctUntilChanged()
            .bind { [weak self] itemId in
                guard let self else { return }
                timelineCanvas.selectedItemId = itemId
                guard let itemId, !isRevealingSession else { return }
                if let frame = timelineCanvas.frame(forItemId: itemId),
                   frame.intersects(timelineCanvas.visibleRect) { return }
                guard let item = viewModel.cachedCalendarItem(id: itemId) ?? viewModel.dataProvider.calendarItem(id: itemId) else { return }
                let y = TimelineLayout.yOffset(
                    for: item.startDate,
                    dayStart: viewModel.dateProvider.calendar.startOfDay(for: item.startDate),
                    calendar: viewModel.dateProvider.calendar
                )
                scrollSmoothly(to: y - 40, highlight: false)
            }
            .disposed(by: disposeBag)

        viewModel.calendarPresentation
            .bind { [weak self] state in
                guard let self else { return }
                guard self.isEffectivelyVisible else {
                    self.pendingPresentation = state
                    return
                }
                self.pendingPresentation = nil
                self.applyPresentation(state, allowAnimation: true)
            }
            .disposed(by: disposeBag)
    }

    func setPaneVisible(_ visible: Bool) {
        guard isPaneVisible != visible else { return }
        isPaneVisible = visible
        syncVisibilityState()
    }

    func setHostWindowVisible(_ visible: Bool) {
        guard isHostWindowVisible != visible else { return }
        isHostWindowVisible = visible
        syncVisibilityState()
    }

    private func syncVisibilityState() {
        if isEffectivelyVisible {
            if let pending = pendingPresentation {
                pendingPresentation = nil
                applyPresentation(pending, allowAnimation: false)
            }
            timelineCanvas.syncCurrentTimeTimer(refreshIfStarting: true)
        } else {
            motionRunner.cancel("scroll")
            motionRunner.finishAll()
            timelineCanvas.syncCurrentTimeTimer(refreshIfStarting: false)
        }
    }

    private func applyPresentation(_ state: WorkspaceViewModel.CalendarPresentation, allowAnimation: Bool) {
        appliedPresentationCountForTesting += 1
        let focus = state.focus
        let mode = state.mode
        let dates = state.dates
        let previousFocus = headingFocus
        if previousFocus != focus || visibleDays != dates || previousMode != mode {
            updateHeading(state, allowAnimation: allowAnimation)
        }
        present(state, previousFocus: previousFocus, allowAnimation: allowAnimation)
    }

    private func updateHeading(_ state: WorkspaceViewModel.CalendarPresentation, allowAnimation: Bool = true) {
        let focus = state.focus
        let mode = state.mode
        let dates = state.dates
        let cal = state.calendar
        if headingFormatterCalendar != cal {
            headingFormatterCalendar = cal
            headingMonthFormatter = DateFormatter(format: "yyyy.MM", calendar: cal)
            headingDayFormatter = DateFormatter(format: "MM.dd", calendar: cal)
            headingWeekdayFormatter = DateFormatter(template: "EEE", calendar: cal)
        }
        let monthFormatter = headingMonthFormatter ?? DateFormatter(format: "yyyy.MM", calendar: cal)
        let dayFormatter = headingDayFormatter ?? DateFormatter(format: "MM.dd", calendar: cal)
        let weekdayFormatter = headingWeekdayFormatter ?? DateFormatter(template: "EEE", calendar: cal)
        let forward = focus >= (headingFocus ?? focus)
        let animate = allowAnimation && headingFocus != nil && headingFocus != focus
        headingFocus = focus
        let title = monthFormatter.string(from: focus)
        monthTitle.display(title, forward: forward, animated: animate)
        periodLabel.isHidden = mode == .month
        let period: String
        if mode == .week, let start = dates.first, let end = dates.last {
            let number = cal.component(.weekOfYear, from: start)
            period = "\(dayFormatter.string(from: start)) - \(dayFormatter.string(from: end)) · W\(number)"
        } else {
            let weekday = weekdayFormatter.string(from: focus)
            period = "\(dayFormatter.string(from: focus)) · \(weekday)"
        }
        let rangeChanged = mode == .week && previousMode == .week && !visibleDays.isEmpty && dates != visibleDays
        let rangeForward = animate ? forward : (dates.first ?? focus) >= (visibleDays.first ?? focus)
        periodLabel.display(period, forward: rangeForward, animated: allowAnimation && (animate || rangeChanged))
    }

    private func updateModeButtonTitles(isDark: Bool, animated: Bool, previousMode: WorkspaceCalendarMode? = nil) {
        let canAnimate = animated && MarginMotion.canAnimate(in: modeSegmentContainer)
        for (idx, btn) in modeButtons.enumerated() {
            let active = idx == currentMode.rawValue
            let changed = previousMode == nil || idx == previousMode?.rawValue || active
            guard changed else { continue }
            if canAnimate {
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
    }

    private func applyTheme(moveModePill: Bool = true) {
        let isDark = MarginTheme.isDark(view.effectiveAppearance)

        navigationContainer.layer?.backgroundColor = MarginTheme.segmentedBackground(isDark: isDark).cgColor
        navigationContainer.layer?.borderColor = MarginTheme.hairlineColor(isDark: isDark).cgColor
        prevButton.contentTintColor = MarginTheme.secondaryText(isDark: isDark)
        todayButton.contentTintColor = MarginTheme.primaryText(isDark: isDark)
        todayButton.layer?.backgroundColor = MarginTheme.nestedOverlay(isDark: isDark, alpha: 0.08).cgColor
        nextButton.contentTintColor = MarginTheme.secondaryText(isDark: isDark)

        stylePillButton(weekendToggleButton, isDark: isDark)
        styleCircleIconButton(schedulingButton, isDark: isDark, active: isAnalyticsActive)
        styleCircleIconButton(agentChatButton, isDark: isDark, active: isAgentChatActive)
        styleCircleIconButton(settingsButton, isDark: isDark)
        styleSettingsUpdateBadge(isDark: isDark)
        searchCapsule.applyTheme(isDark: isDark)

        modeSegmentContainer.layer?.backgroundColor = MarginTheme.segmentedBackground(isDark: isDark).cgColor
        modeSegmentContainer.layer?.borderColor = MarginTheme.hairlineColor(isDark: isDark).cgColor
        modeSelectionPill.backgroundColor = MarginTheme.activeSegmentBackground(isDark: isDark).cgColor
        if moveModePill { updateModeSelectionPill(animated: false) }

        updateModeButtonTitles(isDark: isDark, animated: !moveModePill)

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
        let guided = button === schedulingButton && emphasizesGuideAnalytics
        button.layer?.borderColor = guided
            ? NSColor.controlAccentColor.cgColor
            : MarginTheme.hairlineColor(isDark: isDark, elevated: active).cgColor
        button.contentTintColor = guided
            ? .controlAccentColor
            : (active ? MarginTheme.primaryText(isDark: isDark) : MarginTheme.secondaryText(isDark: isDark))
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

    private func present(_ state: WorkspaceViewModel.CalendarPresentation, previousFocus: Date?, allowAnimation: Bool = true) {
        let month = state.mode == .month
        let switchingMonth = month != (previousMode == .month)
        let modeChanged = state.mode != previousMode
        let datesChanged = state.dates != visibleDays
        let canAnimate = allowAnimation && !visibleDays.isEmpty && MarginMotion.canAnimate(in: calendarContentView)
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
        let now = state.today
        if month {
            motionRunner.cancel("columns.weight")
            timelineCanvas.isMorphing = false
            monthGridView.configure(dates: state.dates, focusDate: state.focus, today: now,
                                    items: state.items, calendar: state.calendar)
            return
        }

        timelineCanvas.prepareNoteImagesAsync(for: state.items, dates: state.dates, calendar: state.calendar) { [viewModel] item in
            try? viewModel.dataProvider.noteFiles(for: item)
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
            // Commit only geometry. Completion, edits and the current day may
            // have changed while the outgoing columns were shrinking.
            let weights = Array(repeating: 1 / CGFloat(max(1, self.displayDays.count)), count: self.displayDays.count)
            self.dayHeaderView.configure(days: self.displayDays, today: self.viewModel.dateProvider.now,
                                         calendar: self.timelineCanvas.calendar)
            self.dayHeaderView.columnWeights = weights
            self.timelineCanvas.finishColumnTransition(days: self.displayDays, weights: weights)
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
        // Remove any previous in-flight outgoing snapshot before capturing so rapid
        // Next/Prev clicks never bake a double-exposed ghost snapshot.
        outgoing?.removeFromSuperview()
        outgoing = nil
        let snapshot = animated ? CalendarSnapshot.capture(calendarContentView, rect: rect) : nil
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
        guard viewModel.canInspect(item) else {
            NSSound.beep()
            return
        }
        guard let parent = timelineCanvas.window else { return }
        inspectorPanel?.close()
        let panel = CalendarInspectorPanel()
        let originalFiles: [NoteFile]
        do {
            originalFiles = try viewModel.dataProvider.noteFiles(for: item)
        } catch {
            NSAlert(error: error).runModal()
            return
        }
        let vc = CalendarItemInspectorViewController(
            item: item,
            files: originalFiles,
            lists: item.isTimeBlock || item.isFocusSession ? currentLists : currentCalendars,
            calendar: viewModel.dateProvider.calendar,
            onSave: { [weak self, weak panel] title, listId, start, end, notes, alertOffset, files in
                try self?.viewModel.updateCalendarItemDetails(
                    item,
                    title: title,
                    listId: listId,
                    startDate: start,
                    endDate: end,
                    notes: notes,
                    alertOffset: alertOffset,
                    files: files,
                    originalFiles: originalFiles
                )
                if let self, self.previousMode != .month, let files {
                    self.timelineCanvas.updateNoteImages(files, for: item)
                }
                panel?.close()
            },
            onUpdateRecurrence: { [weak self] rule in
                if case .timeBlock(let block) = item {
                    self?.viewModel.applyRoutineRecurrence(blockId: block.id, rule: rule)
                }
            },
            onAskAI: onAskAI == nil || item.isFocusSession ? nil : { [weak self, weak panel] resume in
                panel?.close()
                self?.onAskAI?(item, resume)
            },
            onDelete: { [weak self, weak panel] in
                guard let self else { return }
                if case .timeBlock(let block) = item, block.routineSeriesId != nil {
                    let alert = NSAlert()
                    alert.messageText = Strings.Recurrence.deleteRoutineTitle
                    alert.informativeText = Strings.Recurrence.deleteRoutineMessage
                    alert.addButton(withTitle: Strings.Recurrence.onlyThis)
                    alert.addButton(withTitle: Strings.Recurrence.thisAndFuture)
                    alert.addButton(withTitle: Strings.Workspace.cancel)
                    let response = alert.runModal()
                    if response == .alertFirstButtonReturn {
                        if self.viewModel.deleteRoutineTimeBlock(id: block.id, scope: .thisOnly) { panel?.close() }
                    } else if response == .alertSecondButtonReturn {
                        if self.viewModel.deleteRoutineTimeBlock(id: block.id, scope: .thisAndFuture) { panel?.close() }
                    }
                    return
                }
                if self.viewModel.deleteCalendarItem(item) { panel?.close() }
            }
        )
        inspectorPanel = panel
        let anchor = parent.convertToScreen(timelineCanvas.convert(anchorRect, to: nil))
        panel.present(vc, from: parent, anchor: anchor)
    }

    private func showQuickCreatePopover(start: Date, end: Date, anchorRect: NSRect) {
        let popover = NSPopover()
        popover.behavior = .transient
        let vc = QuickRangeCreatePopoverViewController(
            start: start,
            end: end,
            lists: currentLists,
            eventCalendars: currentCalendars,
            calendar: viewModel.dateProvider.calendar
        ) { [weak self, weak popover] title, listId, createAsTask, alertOffset in
            guard let self else { return }
            if createAsTask {
                guard viewModel.createScheduledTask(title: title, listId: listId, startDate: start,
                                                    endDate: end, alertOffset: alertOffset) != nil else { return }
            } else {
                guard viewModel.createStandaloneEvent(title: title, listId: listId, startDate: start,
                                                      endDate: end, alertOffset: alertOffset) else { return }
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
        isRevealingSession = true
        defer { isRevealingSession = false }
        viewModel.linkedTaskID.onNext(nil)
        viewModel.navigate(date: block.startDate, mode: currentMode == .month ? .day : nil,
                           itemId: WorkspaceCalendarItem.timeBlock(block).id)
        let calendar = viewModel.dateProvider.calendar
        let start = calendar.startOfDay(for: block.startDate)
        let hour = TimelineLayout.yOffset(for: block.startDate, dayStart: start, calendar: viewModel.dateProvider.calendar) / TimelineLayout.defaultHourHeight
        scrollSmoothly(to: (hour - 1) * TimelineLayout.defaultHourHeight, highlight: false)
    }

    func revealAgentTarget(id: String?, date: Date?) {
        let targetDate = date ?? viewModel.dateProvider.now
        viewModel.navigate(
            date: targetDate,
            mode: currentMode == .month ? .day : nil,
            itemId: id
        )
        let calendar = viewModel.dateProvider.calendar
        let start = calendar.startOfDay(for: targetDate)
        let hour = TimelineLayout.yOffset(for: targetDate, dayStart: start, calendar: calendar) / TimelineLayout.defaultHourHeight
        scrollSmoothly(to: max(0, (hour - 1) * TimelineLayout.defaultHourHeight), highlight: false)
    }

    @objc private func cancelScroll(_ notification: Notification) {
        motionRunner.cancel("scroll")
        timelineCanvas.clearHoverOnScroll()
    }

    private func scrollSmoothly(to y: CGFloat, highlight: Bool) {
        let clip = timelineScrollView.contentView
        let start = clip.bounds.minY
        let target = max(0, min(y, timelineCanvas.bounds.height - clip.bounds.height))
        guard abs(target - start) >= 0.5 else {
            motionRunner.cancel("scroll")
            if highlight { timelineCanvas.flashCurrentTime() }
            return
        }
        motionRunner.run("scroll", timing: MarginMotion.reflow, update: { [weak self] t in
            guard let self else { return }
            clip.scroll(to: NSPoint(x: 0, y: MarginMotion.lerp(start, target, t)))
            timelineScrollView.reflectScrolledClipView(clip)
        }, completion: { [weak self] in
            if highlight { self?.timelineCanvas.flashCurrentTime() }
        })
    }

    func showWorkspaceStarterTarget(_ step: OnboardingWorkspaceStarter.Step?) {
        if case .adjust(let id) = step {
            timelineCanvas.guideResizeItemID = "tb:\(id.uuidString)"
        } else {
            timelineCanvas.guideResizeItemID = nil
        }
        let highlightAnalytics = step == .statistics
        if emphasizesGuideAnalytics != highlightAnalytics {
            emphasizesGuideAnalytics = highlightAnalytics
            styleCircleIconButton(schedulingButton, isDark: MarginTheme.isDark(view.effectiveAppearance),
                                  active: isAnalyticsActive)
        }
    }

    // The toolbar stays visible in Analytics and AI views. Its root view's alpha
    // does not indicate whether the selected card is still a keyboard deletion target.
    func canDeleteSelection(id: String) -> Bool {
        guard !isAnalyticsActive, !isAgentChatActive, currentMode != .month, calendarContentView.alphaValue > 0.5,
              !timelineCanvas.isHiddenOrHasHiddenAncestor, !timelineCanvas.isMorphing,
              !motionRunner.isAnimating("navigation.slide") else { return false }
        return timelineCanvas.hasVisibleSelection(id: id)
    }

    func setAnalyticsActive(_ active: Bool, animated: Bool) {
        isAnalyticsActive = active
        styleCircleIconButton(schedulingButton, isDark: MarginTheme.isDark(view.effectiveAppearance),
                              active: active, animated: animated)
    }

    func setUpdateBadge(style: UpdateBadgeStyle, tooltip: String? = nil) {
        settingsUpdateBadgeStyle = style
        settingsUpdateBadge.isHidden = (style == .none)
        settingsButton.toolTip = tooltip ?? "\(Strings.Settings.title) (⌘,)"
        styleSettingsUpdateBadge(isDark: MarginTheme.isDark(view.effectiveAppearance))
    }

    private func styleSettingsUpdateBadge(isDark: Bool) {
        guard settingsUpdateBadgeStyle != .none else { return }
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            let fill: NSColor = switch settingsUpdateBadgeStyle {
            case .none: .clear
            case .available: .controlAccentColor
            case .ready: MarginTheme.pomodoroGreen
            }
            settingsUpdateBadge.layer?.backgroundColor = fill.cgColor
            settingsUpdateBadge.layer?.borderColor = MarginTheme.canvasBackground(isDark: isDark).cgColor
        }
    }

    func setCalendarOpacity(_ opacity: CGFloat) {
        calendarContentView.alphaValue = opacity
        calendarContentView.isHidden = opacity == 0
        weekendToggleButton.alphaValue = opacity
        weekendToggleButton.isHidden = opacity == 0 || currentMode != .week
    }

    @objc private func handleToggleWeekend() { viewModel.toggleWeekend() }
    @objc private func handleToggleAnalytics() { onToggleAnalytics?() }
    @objc private func handleToggleAgentChat() { onToggleAgentChat?() }
    @objc private func handleOpenSettings() { onOpenSettings?() }

    func setAgentChatAvailable(_ available: Bool) {
        agentChatButton.isHidden = !available
    }

    func setAgentChatActive(_ active: Bool, animated: Bool = true) {
        guard active != isAgentChatActive else { return }
        isAgentChatActive = active
        let isDark = MarginTheme.isDark(view.effectiveAppearance)
        styleCircleIconButton(agentChatButton, isDark: isDark, active: active, animated: animated)
    }

    @objc private func handleSelectMode(_ sender: NSButton) {
        if let mode = WorkspaceCalendarMode(rawValue: sender.tag) {
            viewModel.setCalendarMode(mode)
        }
    }
}
