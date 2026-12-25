import AppKit
import QuartzCore
import RxSwift

/// Runs the live dock alongside Calendr’s menu bar UI.
final class EdgeDockController: NSObject {
    private let viewModel: EdgeDockViewModel
    private let settingsViewModel: SettingsViewModel
    private let calendarService: CalendarServiceProviding
    private let dateProvider: DateProviding
    private let disposeBag = DisposeBag()
    private var dashboardDisposeBag = DisposeBag()
    /// One-shot operations are removed as they finish instead of accumulating in `disposeBag`.
    private let operationDisposables = CompositeDisposable()

    var onOpenCalendar: ((Date) -> Void)?
    var onOpenAnalytics: ((AnalyticsPeriod) -> Void)?
    var onRevealEvent: ((EventModel) -> Void)?
    var onEditItem: ((EventModel) -> Void)?
    var onOpenFullEditor: ((CalendarEntityType, Date, String) -> Void)?
    var onOpenRetroactiveLog: (() -> Void)?

    // MARK: - Interactive onboarding hooks (read-only observers)

    /// The real Edge Dock rail view, used by the interactive guide to highlight it.
    var onboardingRailView: NSView? { railPanel.railView }
    /// The live Quick Capture panel, when it is on screen.
    var onboardingQuickCaptureView: NSView? { capturePanel?.isVisible == true ? capturePanel?.contentView : nil }
    /// The live Pomodoro module view, when its bubble is on screen.
    var onboardingPomodoroView: NSView? { bubbleView.onboardingPomodoroView }
    /// Called whenever the real rail becomes visible (reveal effect completes).
    var onOnboardingReveal: ((NSView?) -> Void)?
    /// Called after a real Quick Capture submit was accepted.
    var onOnboardingQuickCaptureSaved: (() -> Void)?
    /// Called after the Pomodoro module started a real focus session.
    var onOnboardingPomodoroStarted: (() -> Void)?
    /// Bound only to the real panel explicitly opened by this guide.
    private var guidePomodoroStarted: (() -> Void)?
    var onboardingHasPomodoroSession: Bool { viewModel.hasPomodoroSession }
    /// Called when the Quick Capture panel appears/disappears (nil when hidden).
    var onOnboardingQuickCaptureShown: ((NSView?) -> Void)?
    /// Called when the Pomodoro module view is on screen (nil when hidden).
    var onOnboardingPomodoroShown: ((NSView?) -> Void)?

    private struct Drag {
        let grabFraction: CGPoint
    }

    private struct RailAppearance: Equatable {
        let size: CGSize
        let side: EdgeDockSide
        let metrics: EdgeDockMetrics
        let backingScale: CGFloat
        let floatingProgress: CGFloat
        let revealProgress: CGFloat
        let style: EdgeDockStyle
    }

    private struct PeekShapeKey: Hashable {
        let size: CGSize
        let handleRect: CGRect
        let side: EdgeDockSide
        let backingScale: CGFloat
    }

    private struct CachedPeekShape {
        let fillPath: CGPath
        let strokePath: CGPath
        let maskImage: NSImage
    }

    private struct BubbleShapeKey: Equatable {
        let size: CGSize
        let tailY: CGFloat
        let side: EdgeDockSide
        let backingScale: CGFloat
        let metrics: EdgeDockMetrics
        let style: EdgeDockStyle
    }

    /// The slice of the dashboard that a visible bubble actually renders. A
    /// Pomodoro tick changes only `pomodoro`, so bubbles showing other modules
    /// must not be reconfigured or re-laid out every second.
    private struct BubbleConfigurationKey: Equatable {
        let kind: EdgeDockModuleKind
        let cellIndex: Int
        let date: EdgeDockDateState?
        let tasks: EdgeDockTasksState?
        let events: EdgeDockEventsState?
        let authorization: EdgeDockAuthorizationState?
        let pomodoro: EdgeDockPomodoroState?
        let focusStats: EdgeDockFocusStatsState?
    }

    /// Layout-affecting part of the Pomodoro slice; the countdown text itself
    /// does not change the bubble's measured height.
    private enum BubbleLayoutMarker: Equatable {
        case other
        case pomodoro(isRunning: Bool, hasSession: Bool, hasTask: Bool, showsTargetPicker: Bool)
    }

    private struct BubbleHeightKey: Equatable {
        let kind: EdgeDockModuleKind
        let cellIndex: Int
        let width: CGFloat
        let maxHeight: CGFloat
        let marker: BubbleLayoutMarker
    }

    private var modules: [EdgeDockModuleKind] = []
    private var dashboard: EdgeDockDashboardSnapshot?
    private let peekPanel = PeekPanel()
    private let railPanel = RailPanel(railView: RailView(modules: []))
    private let bubblePanel = BubblePanel(allowsKeyFocus: false)
    private let bubbleView = EdgeDockBubbleHostView()
    private var capturePanel: CapturePanel?
    private let focusManager = FocusManager()
    private let animator = EdgeDockAnimator()
    private let fullScreenMonitor = FullScreenMonitor()
    private let placementStore: EdgeDockPlacementStore
    private let railContentMask = CAShapeLayer()
    private lazy var pointerTracker = PointerTracker(peekPanel: peekPanel, railPanel: railPanel, bubblePanel: bubblePanel)

    private var intent = HoverIntent()
    private var settings: EdgeDockPlacementStore.Settings
    private var placement = EdgeDockPlacementStore.Placement()
    private var metrics = EdgeDockMetrics()
    private var isRunning = false
    private var isCollapsedByShortcut = false
    private var currentEdgeDockStyle: EdgeDockStyle = .frosted
    private var currentGlassBlur = 100
    private var currentGlassOpacity = 78
    private var screens: [NSScreen] = []
    private var activeScreen: NSScreen?
    private var workArea = CGRect.zero
    private var layout: PointerTracker.Layout?
    private var railAppearance: RailAppearance?
    private var railPath = CGMutablePath() as CGPath
    private var peekShape: (key: PeekShapeKey, path: CGPath)?
    private var peekShapeCache: [PeekShapeKey: CachedPeekShape] = [:]
    private var bubbleShape: (key: BubbleShapeKey, path: CGPath)?
    private var lastBubbleWindowFrame: CGRect?
    private var bubble: PointerTracker.Bubble?
    private var railNeedsDashboardSync = false
    private var bubbleInset: NSLayoutConstraint!
    private var bubbleWidth: NSLayoutConstraint!
    private var bubbleHeight: NSLayoutConstraint!
    private var dismissedCell: Int?
    private var lastPointerPoint: CGPoint?
    private var drag: Drag?
    private var lastBubbleConfiguration: BubbleConfigurationKey?
    private var lastBubbleHeightKey: BubbleHeightKey?
    private var lastBubbleHeight: CGFloat = 200
    private var isPresentingBubbleMenu = false
    /// Edge detector for the real Pomodoro running state (onboarding).
    private var lastPomodoroRunning = false

    init(
        viewModel: EdgeDockViewModel,
        settingsViewModel: SettingsViewModel,
        calendarService: CalendarServiceProviding,
        dateProvider: DateProviding,
        placementStore: EdgeDockPlacementStore
    ) {
        self.viewModel = viewModel
        self.settingsViewModel = settingsViewModel
        self.calendarService = calendarService
        self.dateProvider = dateProvider
        self.placementStore = placementStore
        settings = placementStore.settings
        super.init()

        // Reveal requests from the view model (including the bubble's open-event
        // route) dismiss the bubble and hand the event to the owning controller.
        viewModel.onRevealEvent = { [weak self] event in
            guard let self else { return }
            self.dismissBubble(restorePreviousApp: false)
            self.onRevealEvent?(event)
        }

        railPanel.contentContainerView.wantsLayer = true
        bubblePanel.becomesKeyOnlyIfNeeded = true

        let container = bubblePanel.contentContainerView
        container.clipsToBounds = true
        container.addSubview(bubbleView)
        bubbleView.forAutoLayout()
        bubbleInset = bubbleView.leftAnchor.constraint(equalTo: container.leftAnchor)
        bubbleWidth = bubbleView.widthAnchor.constraint(equalToConstant: metrics.bubbleWidth)
        bubbleHeight = bubbleView.heightAnchor.constraint(equalToConstant: 200)
        bubbleHeight.priority = .defaultHigh
        NSLayoutConstraint.activate([
            bubbleView.topAnchor.constraint(equalTo: container.topAnchor),
            bubbleInset,
            bubbleWidth,
            bubbleHeight
        ])

        for panel in [peekPanel, railPanel, bubblePanel] as [EdgeDockPanel] {
            panel.acceptsMouseMovedEvents = true
            panel.setMousePassthrough(true)
        }

        pointerTracker.screenFrame = { [weak self] point, isPrimaryMouseDown in
            self?.screenFrame(for: point, isPrimaryMouseDown: isPrimaryMouseDown)
        }
        pointerTracker.onSample = { [weak self] sample in self?.pointerDidMove(sample) }
        pointerTracker.onPeekClick = { [weak self] in self?.revealFromPeek() }
        pointerTracker.onRailClick = { [weak self] point in self?.clickRail(at: point) }
        pointerTracker.onRailDrag = { [weak self] start, point, ended in self?.dragRail(from: start, to: point, ended: ended) }
        railPanel.railView.onSelectModule = { [weak self] index in self?.selectCell(index) }
        railPanel.railView.onSelectStat = { [weak self] kind in self?.selectStat(kind) }

        fullScreenMonitor.screen = { [weak self] in self?.activeScreen }
        fullScreenMonitor.onSample = { [weak self] isFullScreen in self?.fullScreenDidChange(isFullScreen) }

        wireBubbleIntents()
        bindSettings()
    }

    deinit {
        stop()
        operationDisposables.dispose()
    }

    private func wireBubbleIntents() {
        bubbleView.onFocusRequest = { [weak self] responder in self?.focusBubbleInput(responder) }
        bubbleView.onEscape = { [weak self] in self?.dismissBubble() }
        bubbleView.onQuickAddEndFocus = { [weak self] in self?.releaseBubbleInputFocus() }
        bubblePanel.onEscapePressed = { [weak self] in self?.dismissBubble() }
        bubbleView.onSelectDate = { [weak self] in self?.viewModel.selectDate($0) }
        bubbleView.bindPomodoroControl(
            toggle: { [weak self] in self?.viewModel.togglePomodoro() ?? false },
            didStartNew: { [weak self] in self?.guidePomodoroStarted?() }
        )
        bubbleView.onPomodoroReset = { [weak self] in self?.viewModel.resetPomodoro() }
        bubbleView.onPomodoroStepDuration = { [weak self] in self?.viewModel.stepPomodoroDuration($0) }
        bubbleView.onPomodoroSelectTarget = { [weak self] in self?.viewModel.selectPomodoroTarget($0) }
        bubbleView.onPomodoroMenuVisibilityChange = { [weak self] isVisible in
            guard let self else { return }
            self.isPresentingBubbleMenu = isVisible
            if !isVisible {
                self.pointerTracker.scheduleSample(at: ProcessInfo.processInfo.systemUptime)
            }
        }
        bubbleView.onPomodoroStartOrSkipBreak = { [weak self] in
            guard let self else { return }
            if self.dashboard?.pomodoro.phase.isBreak == true {
                self.viewModel.skipPomodoroBreak()
            } else {
                self.viewModel.startPomodoroBreak()
            }
        }
        bubbleView.onPomodoroToggleOverflow = { [weak self] in
            self?.viewModel.togglePomodoroOverflow()
        }
        bubbleView.onPomodoroOpenRetroactiveLog = { [weak self] in
            self?.dismissBubble(restorePreviousApp: false)
            self?.onOpenRetroactiveLog?()
        }
        bubbleView.onOpenCalendarApp = { [weak self] in
            guard let self, let date = dashboard?.date.selectedDate else { return }
            onOpenCalendar?(date)
        }
        bubbleView.onToggleReminder = { [weak self] id, complete in
            guard let self else { return }
            perform(viewModel.toggleReminderCompletion(id: id, complete: complete))
        }
        bubbleView.onQuickCreateReminder = { [weak self] title, date in
            guard let self else { return }
            perform(creationCalendar(for: .reminder).flatMapCompletable { [viewModel] calendar in
                viewModel.quickCreateReminder(title: title, calendarId: calendar.id, date: date, isAllDay: true, notes: nil)
            })
        }
        bubbleView.onQuickCreateUnscheduledTask = { [weak self] title in
            self?.createUnscheduledTask(title: title)
        }
        bubbleView.onUpdateTaskTitle = { [weak self] task, title in
            guard let self else { return }
            perform(viewModel.updateTaskTitle(id: task.id, title: title, calendarId: task.calendar.id, notes: task.notes))
        }
        bubbleView.onDeleteTask = { [weak self] id in
            guard let self else { return }
            perform(viewModel.deleteTask(id: id))
        }
        bubbleView.onQuickCreateEvent = { [weak self] title, date in
            guard let self else { return }
            let start = timedEntryDate(on: date)
            perform(creationCalendar(for: .event).flatMapCompletable { [viewModel] calendar in
                viewModel.quickCreateEvent(
                    title: title, calendarId: calendar.id, start: start, end: start.addingTimeInterval(3600), isAllDay: false
                )
            })
        }
        bubbleView.onEditItem = { [weak self] item in
            self?.dismissBubble(restorePreviousApp: false)
            self?.onEditItem?(item)
        }
        bubbleView.onOpenEvent = { [weak self] event in
            guard let self else { return }
            self.dismissBubble(restorePreviousApp: false)
            self.viewModel.openEvent(event)
        }
        bubbleView.onRevealEvent = { [weak self] event in
            guard let self else { return }
            dismissBubble(restorePreviousApp: false)
            onRevealEvent?(event)
        }
        bubbleView.onOpenPrivacySettings = { [weak self] in _ = self?.viewModel.openPrivacySettings(for: $0) }
        bubbleView.onOpenFullEditor = { [weak self] entity, date, title in
            guard let self else { return }
            dismissBubble(restorePreviousApp: false)
            onOpenFullEditor?(entity, timedEntryDate(on: date), title)
        }
    }

    private func focusBubbleInput(_ responder: NSResponder) {
        guard bubble != nil, capturePanel?.isVisible != true,
              let view = responder as? NSView, view.window === bubblePanel, !view.isHiddenOrHasHiddenAncestor else { return }
        focusManager.requestBubbleFocus(panel: bubblePanel, responder: responder)
    }

    private func releaseBubbleInputFocus() {
        let wasVisible = bubble != nil && bubblePanel.isVisible
        focusManager.resignBubbleFocus(panel: bubblePanel, restorePreviousApp: true)
        if wasVisible {
            bubblePanel.orderFrontRegardless()
            pointerTracker.scheduleSample(at: ProcessInfo.processInfo.systemUptime)
        }
    }

    private func creationCalendar(for entity: CalendarEntityType) -> Single<CalendarModel> {
        if calendarService.hasAccess(to: entity),
           let calendar = calendarService.defaultCalendar(forNew: entity, includeAccountEmail: false),
           calendar.allowsContentModifications {
            return .just(calendar)
        }
        return calendarService.calendars(forNew: entity, includeAccountEmail: false).map { calendars in
            guard let calendar = calendars.first else { throw .unexpected(Strings.Settings.EdgeDock.noWritableCalendar) }
            return calendar
        }
    }

    private func createUnscheduledTask(title: String, onSuccess: (() -> Void)? = nil, onFailure: ((Error) -> Void)? = nil) {
        perform(creationCalendar(for: .reminder).flatMapCompletable { [viewModel] calendar in
            viewModel.quickCreateUnscheduledTask(title: title, calendarId: calendar.id)
        }, onSuccess: onSuccess, onFailure: onFailure)
    }

    /// Subscribes to a one-shot write and releases its disposable on completion.
    /// `onFailure` is used by Quick Capture so errors surface even when the dock is disabled.
    private func perform(_ operation: Completable, onSuccess: (() -> Void)? = nil, onFailure: ((Error) -> Void)? = nil) {
        let slot = SingleAssignmentDisposable()
        guard let key = operationDisposables.insert(slot) else { return }
        let finish = { [weak self] in
            guard let self else { return }
            self.operationDisposables.remove(for: key)
            slot.dispose()
        }
        slot.setDisposable(
            operation
                .observe(on: MainScheduler.asyncInstance)
                .subscribe(
                    onCompleted: {
                        onSuccess?()
                        finish()
                    },
                    onError: { [weak self] error in
                        if let onFailure {
                            onFailure(error)
                        } else if let self, self.isRunning {
                            self.dismissBubble(restorePreviousApp: false)
                            NSAlert(error: error).runModal()
                        }
                        finish()
                    }
                )
        )
    }

    private func timedEntryDate(on date: Date) -> Date {
        let now = dateProvider.now
        let calendar = dateProvider.calendar
        if calendar.isDate(date, inSameDayAs: now) {
            let rounded = now.rounded(toNext: .hour, using: dateProvider)
            // Keep a Quick Add item on the chosen day during its final hour.
            return calendar.isDate(rounded, inSameDayAs: date) ? rounded : now
        }
        return calendar.date(bySettingHour: 8, minute: 0, second: 0, of: date) ?? date
    }

    private func bindSettings() {
        Observable.merge(
            settingsViewModel.edgeDockMode.void(),
            settingsViewModel.edgeDockSize.void()
        )
        .observe(on: MainScheduler.asyncInstance)
        .subscribe(onNext: { [weak self] in self?.settingsDidChange() })
        .disposed(by: disposeBag)

        settingsViewModel.edgeDockSide
            .skip(1)
            .observe(on: MainScheduler.asyncInstance)
            .subscribe(onNext: { [weak self] _ in
                guard let self else { return }
                placementStore.dockSavedPlacements(on: placementStore.settings.placement.side)
                applyPlacementSettings(placementChanged: true)
            })
            .disposed(by: disposeBag)

        settingsViewModel.appearanceMode
            .observe(on: MainScheduler.asyncInstance)
            .subscribe(onNext: { [weak self] _ in
                self?.refreshAllAppearances()
            })
            .disposed(by: disposeBag)

        settingsViewModel.edgeDockStyle
            .distinctUntilChanged()
            .observe(on: MainScheduler.asyncInstance)
            .subscribe(onNext: { [weak self] style in
                self?.applyEdgeDockStyle(style)
            })
            .disposed(by: disposeBag)

        settingsViewModel.edgeDockGlassBlur
            .distinctUntilChanged()
            .observe(on: MainScheduler.asyncInstance)
            .subscribe(onNext: { [weak self] blur in
                self?.applyGlassBlur(blur)
            })
            .disposed(by: disposeBag)

        settingsViewModel.edgeDockGlassOpacity
            .distinctUntilChanged()
            .observe(on: MainScheduler.asyncInstance)
            .subscribe(onNext: { [weak self] opacity in
                self?.applyGlassOpacity(opacity)
            })
            .disposed(by: disposeBag)

        viewModel.isEnabled
            .observe(on: MainScheduler.asyncInstance)
            .subscribe(onNext: { [weak self] enabled in
                if enabled { self?.start() } else { self?.stop() }
            })
            .disposed(by: disposeBag)
    }

    private func start() {
        guard !isRunning else { return }
        settingsDidChange()
        isRunning = true
        fullScreenMonitor.setActive(true)
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensDidChange),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(settingsDidChange),
            name: UserDefaults.didChangeNotification, object: placementStore.defaults
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(bubbleDidResignKey), name: NSWindow.didResignKeyNotification, object: bubblePanel
        )
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        workspaceCenter.addObserver(
            self, selector: #selector(reduceMotionDidChange),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil
        )
        workspaceCenter.addObserver(
            self, selector: #selector(activeSpaceDidChange),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil
        )
        reduceMotionDidChange()
        Observable.combineLatest(viewModel.snapshot, settingsViewModel.edgeDockEnabledModules)
            .observe(on: MainScheduler.instance)
            .subscribe(onNext: { [weak self] snapshot, modules in
                self?.applyDashboard(snapshot, enabledModuleIDs: modules)
            })
            .disposed(by: dashboardDisposeBag)
        screensDidChange()
    }

    func stop() {
        capturePanel?.dismiss()
        guard isRunning else { return }
        isRunning = false
        dashboardDisposeBag = DisposeBag()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        pointerTracker.stop()
        fullScreenMonitor.setActive(false)
        fullScreenMonitor.stop()
        resetDock(restorePreviousApp: true)
        screens = []
    }

    func toggleDock() {
        guard isRunning, layout != nil, drag == nil else { return }
        if intent.snapshot.revealed {
            isCollapsedByShortcut = true
            fullScreenMonitor.stop()
            apply(intent.setAlways(false))
            apply(intent.retract())
        } else {
            apply(intent.reveal(pinned: true))
        }
    }

    /// Present the existing timer, holding its bubble while the user moves over
    /// from the Workspace. This does not pin the rail or start/reset a session.
    func openPomodoroForGuide(onStarted: @escaping () -> Void) -> Bool {
        guard isRunning, layout != nil, drag == nil, let index = modules.firstIndex(of: .pomodoro) else {
            return false
        }
        isCollapsedByShortcut = false
        if !intent.snapshot.revealed { apply(intent.reveal()) }
        dismissedCell = nil
        intent.focusCell(index)
        intent.holdCurrentBubbleForGuide()
        guidePomodoroStarted = onStarted
        pointerTracker.scheduleSample(at: nil)
        showBubble(for: index)
        guard bubbleView.currentKind == .pomodoro, bubble != nil, bubblePanel.isVisible else {
            closePomodoroForGuide()
            return false
        }
        bubblePanel.orderFrontRegardless()
        refreshHitTesting()
        return true
    }

    func closePomodoroForGuide() {
        guard guidePomodoroStarted != nil else { return }
        dismissBubble(restorePreviousApp: false)
    }

    func openQuickAdd() {
        guard isRunning, layout != nil, drag == nil else { return }
        closePomodoroForGuide()
        apply(intent.reveal())
        let index = modules.firstIndex(of: .tasks) ?? 0
        // Keep the shortcut available with Tasks hidden, anchored to the first row.
        let cell = modules[safe: index] == .tasks ? index : modules.count
        dismissedCell = nil
        intent.focusCell(cell)
        showBubble(for: cell)
        bubbleView.beginTasksQuickAdd()
    }

    func openQuickCapture() {
        guard let screen = activeScreen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        if bubble != nil { dismissBubble() }

        let panel: CapturePanel
        if let capturePanel {
            panel = capturePanel
        } else {
            panel = CapturePanel()
            panel.surfaceStyle = currentEdgeDockStyle
            panel.glassBlur = currentGlassBlur
            panel.glassOpacity = currentGlassOpacity
            panel.onSubmit = { [weak self] text in
                let title = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let self, !title.isEmpty else { return false }
                // The save is async; report failures even when Edge Dock is not running.
                createUnscheduledTask(title: title, onSuccess: { [weak self] in
                    self?.onOnboardingQuickCaptureSaved?()
                }, onFailure: { error in
                    NSAlert(error: error).runModal()
                })
                return true
            }
            panel.onClose = { [weak self] in
                self?.pointerTracker.sample()
                self?.onOnboardingQuickCaptureShown?(nil)
            }
            capturePanel = panel
        }
        panel.presentCentered(on: screen)
        onOnboardingQuickCaptureShown?(panel.contentView)
    }

    private func applyDashboard(_ snapshot: EdgeDockDashboardSnapshot, enabledModuleIDs: [String]) {
        let enabled = EdgeDockModuleKind.activeDockCases.filter { enabledModuleIDs.contains($0.rawValue) }
        let previousModule = intent.snapshot.cell.flatMap { modules[safe: $0] }
        let tasksWithoutTile = intent.snapshot.cell == modules.count
        let modulesChanged = modules != enabled
        modules = enabled
        dashboard = snapshot
        if intent.snapshot.revealed || modulesChanged {
            railNeedsDashboardSync = false
            railPanel.railView.apply(snapshot: snapshot, enabledModules: enabled, calendar: dateProvider.calendar)
        } else {
            railNeedsDashboardSync = true
        }

        // Real Pomodoro focus session started (edge-triggered).
        if snapshot.pomodoro.isRunning, !lastPomodoroRunning {
            onOnboardingPomodoroStarted?()
        }
        lastPomodoroRunning = snapshot.pomodoro.isRunning

        if modulesChanged {
            let index = previousModule.flatMap { enabled.firstIndex(of: $0) }
                ?? (tasksWithoutTile ? enabled.firstIndex(of: .tasks) ?? enabled.count : nil)
            intent.focusCell(index)
            dismissedCell = nil
            setHoveredCell(nil)
            invalidateBubbleConfiguration()
            if index == nil, bubble != nil { closeBubble(restorePreviousApp: true) }
            relayoutDock()
        } else if let index = intent.snapshot.cell {
            showBubble(for: index)
        }
    }

    @objc private func screensDidChange() {
        let previousID = activeScreen.flatMap(displayID)
        screens = NSScreen.screens
        resetDock(restorePreviousApp: true)
        lastPointerPoint = NSEvent.mouseLocation
        let preferredID = placementStore.preferredDisplayID ?? previousID
        guard let screen = screens.first(where: { preferredID != nil && displayID($0) == preferredID })
            ?? screen(at: NSEvent.mouseLocation) ?? screens.first else {
            pointerTracker.stop()
            fullScreenMonitor.stop()
            return
        }
        placeDock(on: screen)
        pointerTracker.start()
        syncMode()
        pointerTracker.sample()
    }

    @objc private func settingsDidChange() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.settingsDidChange() }
            return
        }
        applyPlacementSettings(placementChanged: false)
    }

    private func applyPlacementSettings(placementChanged: Bool) {
        let updated = placementStore.settings
        guard settings != updated || placementChanged else { return }
        let needsLayout = placementChanged || settings.placement != updated.placement || settings.scale != updated.scale
        let modeChanged = settings.mode != updated.mode
        settings = updated
        guard isRunning else { return }
        if modeChanged { isCollapsedByShortcut = false }
        if needsLayout { relayoutDock() }
        syncMode()
        pointerTracker.sample()
    }

    @objc private func activeSpaceDidChange() {
        guard let screen = activeScreen, drag == nil else { return }
        if workArea != screen.edgeDockGeometry.localWorkArea {
            relayoutForWorkAreaChange(on: screen)
        } else {
            syncMode()
            pointerTracker.sample()
        }
    }

    /// Re-measures against a changed work area without resetting a shortcut collapse
    /// or teleporting a floating rail back to `preferredDisplayID`.
    private func relayoutForWorkAreaChange(on screen: NSScreen) {
        let wasCollapsed = isCollapsedByShortcut
        resetDock(restorePreviousApp: true)
        isCollapsedByShortcut = wasCollapsed
        placeDock(on: screen)
        pointerTracker.start()
        syncMode()
        pointerTracker.sample()
    }

    @objc private func reduceMotionDidChange() {
        animator.setReduceMotion(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    @objc private func bubbleDidResignKey() {
        focusManager.bubbleDidResignKey(panel: bubblePanel)
        if bubble != nil {
            pointerTracker.scheduleSample(at: ProcessInfo.processInfo.systemUptime)
        }
    }

    private func resetDock(restorePreviousApp: Bool) {
        pointerTracker.scheduleSample(at: nil)
        pointerTracker.cancelRailPress()
        intent.reset()
        guidePomodoroStarted = nil
        drag = nil
        isCollapsedByShortcut = false
        bubble = nil
        layout = nil
        activeScreen = nil
        dismissedCell = nil
        invalidateBubbleConfiguration()
        railPanel.railView.selectedIndex = nil
        setHoveredCell(nil)
        focusManager.resignBubbleFocus(panel: bubblePanel, restorePreviousApp: restorePreviousApp)
        animator.reset(peekPanel)
        animator.reset(railPanel)
        animator.reset(bubblePanel)
    }

    private func screen(at point: CGPoint) -> NSScreen? {
        screens.first { EdgeDockGeometry.containsInclusive($0.frame, point) }
    }

    private func screenFrame(for point: CGPoint, isPrimaryMouseDown: Bool) -> CGRect? {
        let moved = point != lastPointerPoint
        lastPointerPoint = point
        if moved, !intent.snapshot.revealed, !isPrimaryMouseDown,
           let screen = screen(at: point), screen !== activeScreen {
            resetDock(restorePreviousApp: true)
            placeDock(on: screen)
            syncMode()
        }
        return activeScreen?.frame
    }

    private func placeDock(on screen: NSScreen) {
        let placement = placementStore.placement(for: displayID(screen))
        layoutDock(on: screen, placement: placement)
        if !intent.snapshot.revealed { showPeek(animated: false) }
    }

    private func relayoutDock() {
        guard let screen = activeScreen else { return }
        drag = nil
        pointerTracker.cancelRailPress()
        animator.finishUnfurl(railPanel)
        layoutDock(on: screen, placement: placementStore.placement(for: displayID(screen)))
        if intent.snapshot.revealed, let layout {
            syncRailDashboardIfNeeded()
            animator.show(railPanel, at: globalFrame(layout.rail.frame, on: screen), animated: false)
            configureRailView()
        } else {
            showPeek(animated: false)
        }
        if let index = intent.snapshot.cell {
            animator.invalidateBubbleGeometry(bubblePanel)
            bubble = nil
            invalidateBubbleConfiguration()
            showBubble(for: index)
        }
        refreshHitTesting()
    }

    private func syncMode() {
        guard activeScreen != nil, !isCollapsedByShortcut else {
            fullScreenMonitor.stop()
            return
        }
        fullScreenMonitor.setMode(settings.mode)
        switch settings.mode {
        case .autoHide:
            // A floating rail has no physical edge to wake from.
            setAlways(placement.floatingX != nil)
        case .always:
            setAlways(true)
        case .alwaysExceptFullScreen:
            fullScreenMonitor.refresh()
        }
    }

    private func fullScreenDidChange(_ isFullScreen: Bool) {
        guard !isCollapsedByShortcut, drag == nil, let screen = activeScreen else { return }
        if workArea != screen.edgeDockGeometry.localWorkArea {
            relayoutForWorkAreaChange(on: screen)
            return
        }
        let targetAlways = !isFullScreen
        guard intent.snapshot.always != targetAlways else { return }
        setAlways(targetAlways)
        refreshHitTesting()
    }

    private func setAlways(_ always: Bool) {
        guard intent.snapshot.always != always else { return }
        apply(intent.setAlways(always))
        if !always && guidePomodoroStarted == nil {
            apply(intent.retract())
        }
    }

    private func layoutDock(
        on screen: NSScreen, placement: EdgeDockPlacementStore.Placement, previewX: CGFloat? = nil, floatingProgress: CGFloat? = nil, transient: Bool = false
    ) {
        activeScreen = screen
        self.placement = placement
        let display = screen.edgeDockGeometry
        workArea = display.localWorkArea
        metrics = metrics(for: workArea)
        let side = placement.side
        let isFloatingIsland = currentEdgeDockStyle == .liquidGlass
        railPanel.railView.isFloating = placement.floatingX != nil || isFloatingIsland
        let placedRail = EdgeDockGeometry.railBounds(
            workArea: workArea, side: side, offset: placement.offset, floatingX: placement.floatingX,
            cellKinds: cellKinds, metrics: metrics
        )
        let defaultRailX: CGFloat
        if isFloatingIsland, placement.floatingX == nil {
            defaultRailX = side == .left
                ? workArea.minX + metrics.screenMargin
                : workArea.maxX - metrics.railWidth - metrics.screenMargin
        } else {
            defaultRailX = placedRail.frame.minX
        }
        let rail = EdgeDockRailBounds(
            frame: CGRect(x: previewX ?? defaultRailX, y: placedRail.frame.minY,
                          width: placedRail.frame.width, height: placedRail.frame.height),
            cells: placedRail.cells
        )
        let peek = EdgeDockGeometry.peekBounds(workArea: workArea, side: side, railBounds: rail, metrics: metrics)
        let zones = EdgeDockGeometry.handleZones(side: side, peekBounds: peek, metrics: metrics)
        let trigger = EdgeDockGeometry.triggerBounds(
            workArea: workArea, displayBounds: display.localBounds, side: side, railBounds: rail, metrics: metrics
        )
        var overshoot = EdgeDockGeometry.overshootBounds(side: side, triggerBounds: trigger, metrics: metrics)
        if isFloatingIsland, placement.floatingX == nil {
            // Bridge the 8pt breathing gap between the screen bezel and floating Liquid Glass rail.
            let minX = min(overshoot.minX, rail.frame.minX)
            let maxX = max(overshoot.maxX, rail.frame.maxX)
            overshoot = CGRect(x: minX, y: overshoot.minY, width: maxX - minX, height: overshoot.height)
        }

        let effectiveTail: CGFloat = isFloatingIsland ? 0 : metrics.bubbleTail
        bubbleInset.constant = side == .left ? effectiveTail : 0
        bubbleWidth.constant = metrics.bubbleWidth
        layout = PointerTracker.Layout(
            rail: rail, railPath: railPath, peek: peek, peekPath: CGMutablePath(), wake: zones.wake, approach: zones.approach,
            trigger: trigger, overshoot: overshoot
        )
        let resolvedFloatingProgress = floatingProgress ?? ((placement.floatingX != nil || isFloatingIsland) ? 1 : 0)
        renderRail(floatingProgress: resolvedFloatingProgress, transient: transient)
    }

    private var cellKinds: [EdgeDockCellKind] {
        Array(repeating: .module, count: modules.count) + Array(repeating: .stat, count: EdgeDockStatKind.allCases.count)
    }

    private func metrics(for workArea: CGRect) -> EdgeDockMetrics {
        let scale = EdgeDockGeometry.fittingScale(workArea: workArea, cellKinds: cellKinds, requestedScale: settings.scale)
        return EdgeDockMetrics().scaled(by: scale)
    }

    private func syncRailDashboardIfNeeded() {
        guard railNeedsDashboardSync, let dashboard else { return }
        railNeedsDashboardSync = false
        railPanel.railView.apply(snapshot: dashboard, enabledModules: modules, calendar: dateProvider.calendar)
    }

    private func renderRail(floatingProgress: CGFloat, revealProgress: CGFloat = 1, transient: Bool = false) {
        guard let screen = activeScreen, let layout else { return }
        let size = layout.rail.frame.size
        // During active morph/drag frames rasterize the mask at 1x (4x less bandwidth),
        // then sharpen to full Retina backingScale upon settling.
        let maskScale: CGFloat = transient ? 1 : screen.backingScaleFactor
        let isLiquid = currentEdgeDockStyle == .liquidGlass
        let effectiveFloating: CGFloat = isLiquid ? 1 : floatingProgress
        let appearance = RailAppearance(
            size: size, side: placement.side, metrics: metrics, backingScale: maskScale,
            floatingProgress: effectiveFloating, revealProgress: revealProgress, style: currentEdgeDockStyle
        )
        if railAppearance != appearance {
            railAppearance = appearance
            let seed = min(size.height, 2 * (metrics.shoulder + metrics.railRadius))
            let length = seed + (size.height - seed) * revealProgress
            let transform = CGAffineTransform(translationX: 0, y: (size.height - length) / 2)
            func path(open: Bool) -> CGPath {
                var transform = transform
                let path = EdgeDockShapes.railPath(
                    width: size.width, height: length, side: placement.side,
                    shoulder: metrics.shoulder, radius: metrics.railRadius,
                    open: open, floatingProgress: effectiveFloating
                )
                return path.copy(using: &transform) ?? path
            }

            railPath = path(open: false)
            if isLiquid {
                let verticalMargin = (size.height - length) / 2
                let shoulderInset = min(metrics.shoulder, length / 2)
                let topInset = max(0, verticalMargin + shoulderInset)
                let bodyHeight = max(0, length - 2 * shoulderInset)
                railPanel.liquidGlassCornerRadius = min(size.width / 2, bodyHeight / 2)
                railPanel.liquidGlassInsets = NSEdgeInsets(top: topInset, left: 0, bottom: topInset, right: 0)
            } else {
                railPanel.liquidGlassInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
            }
            railPanel.applyShape(path: railPath, strokePath: path(open: true), size: size, scale: appearance.backingScale)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            railContentMask.frame = CGRect(origin: .zero, size: size)
            railContentMask.path = railPath
            let shouldMaskContent = isLiquid ? (revealProgress < 1) : (revealProgress < 1 || effectiveFloating > 0)
            railPanel.contentContainerView.layer?.mask = shouldMaskContent ? railContentMask : nil
            CATransaction.commit()
        }
        self.layout?.railPath = railPath
    }

    private func configureRailView() {
        guard let layout else { return }
        let railView = railPanel.railView
        let compact = layout.rail.cells.compact
        let base = EdgeDockMetrics()
        let verticalScale = compact ? metrics.minCellHeight / base.minCellHeight : metrics.cellHeight / base.cellHeight
        let horizontalScale = metrics.railWidth / base.railWidth
        let padding = (metrics.shoulder + metrics.padding) / verticalScale
        let gap = metrics.cellGap / verticalScale
        if railView.isCompact != compact { railView.isCompact = compact }
        if railView.shoulderPadding != padding { railView.shoulderPadding = padding }
        if railView.cellGap != gap { railView.cellGap = gap }
        let boundsSize = CGSize(
            width: layout.rail.frame.width / horizontalScale, height: layout.rail.frame.height / verticalScale
        )
        if horizontalScale == 1 && verticalScale == 1 {
            if railView.bounds.size != railView.frame.size {
                railView.setBoundsSize(railView.frame.size)
            }
        } else if railView.bounds.size != boundsSize {
            railPanel.contentView?.layoutSubtreeIfNeeded()
            railView.setBoundsSize(boundsSize)
        }
    }

    private func refreshAllAppearances() {
        for panel in [peekPanel, railPanel, bubblePanel] as [EdgeDockPanel] {
            panel.refreshAppearance()
        }
        capturePanel?.refreshAppearance()
        railPanel.railView.refreshAppearance()
        bubbleView.refreshAppearance()
    }

    private func applyEdgeDockStyle(_ style: EdgeDockStyle) {
        let changed = currentEdgeDockStyle != style
        currentEdgeDockStyle = style
        for panel in [peekPanel, railPanel, bubblePanel] as [EdgeDockPanel] {
            panel.surfaceStyle = style
        }
        capturePanel?.surfaceStyle = style
        guard changed else { return }
        railAppearance = nil
        bubbleShape = nil
        if isRunning {
            relayoutDock()
        }
    }

    private func applyGlassBlur(_ blur: Int) {
        currentGlassBlur = max(0, min(100, blur))
        for panel in [peekPanel, railPanel, bubblePanel] as [EdgeDockPanel] {
            panel.glassBlur = currentGlassBlur
        }
        capturePanel?.glassBlur = currentGlassBlur
    }

    private func applyGlassOpacity(_ opacity: Int) {
        currentGlassOpacity = max(0, min(100, opacity))
        for panel in [peekPanel, railPanel, bubblePanel] as [EdgeDockPanel] {
            panel.glassOpacity = currentGlassOpacity
        }
        capturePanel?.glassOpacity = currentGlassOpacity
    }

    private func renderPeek(progress: CGFloat) {
        guard let screen = activeScreen, let layout else { return }
        let peek = layout.peek
        let scale = max(1, screen.backingScaleFactor)
        // Quantize handle dimensions to backing-pixel steps so hover reuses cached masks.
        let rawWidth = metrics.handleWidth + (metrics.handleNearWidth - metrics.handleWidth) * progress
        let rawHeight = metrics.handleLength + (metrics.handleNearLength - metrics.handleLength) * progress
        let handleSize = CGSize(
            width: (rawWidth * scale).rounded() / scale,
            height: (rawHeight * scale).rounded() / scale
        )
        let handle = EdgeDockGeometry.handleBounds(side: placement.side, peekBounds: peek, handleSize: handleSize, metrics: metrics)
        let handleRect = CGRect(
            x: ((handle.minX - peek.minX) * scale).rounded() / scale,
            y: ((handle.minY - peek.minY) * scale).rounded() / scale,
            width: handle.width,
            height: handle.height
        )
        let key = PeekShapeKey(
            size: peek.size, handleRect: handleRect,
            side: placement.side, backingScale: scale
        )
        if peekShape?.key != key {
            let cached: CachedPeekShape
            if let hit = peekShapeCache[key] {
                cached = hit
            } else {
                func makePath(open: Bool) -> CGPath {
                    EdgeDockShapes.peekPath(
                        width: key.size.width, height: key.size.height, side: key.side, open: open,
                        handleWidth: key.handleRect.width, handleLength: key.handleRect.height
                    )
                }
                let fillPath = makePath(open: false)
                let strokePath = makePath(open: true)
                let maskImage = peekPanel.flippedMaskImage(from: fillPath, size: key.size, scale: key.backingScale)
                let entry = CachedPeekShape(fillPath: fillPath, strokePath: strokePath, maskImage: maskImage)
                if peekShapeCache.count >= 32 {
                    peekShapeCache.removeAll(keepingCapacity: true)
                }
                peekShapeCache[key] = entry
                cached = entry
            }
            peekPanel.updateHandleShape(
                path: cached.fillPath, strokePath: cached.strokePath, handleRectInWindow: key.handleRect,
                size: key.size, scale: key.backingScale, maskImage: cached.maskImage
            )
            peekShape = (key, cached.fillPath)
        }
        if let peekShape { self.layout?.peekPath = peekShape.path }
        refreshHitTesting()
    }

    private func showPeek(animated: Bool) {
        guard let screen = activeScreen, let layout else { return }
        renderPeek(progress: animator.peekProgress)
        animator.show(peekPanel, at: globalFrame(layout.peek, on: screen), animated: animated)
    }

    private func pointerDidMove(_ sample: PointerTracker.Sample) {
        guard drag == nil, let layout else { return }
        var input = pointerTracker.evaluate(sample, layout: layout, bubble: bubble, revealed: intent.snapshot.revealed, metrics: metrics)
        if let index = input.cellIndex, !modules.indices.contains(index) {
            input.cellIndex = nil
        }
        setHoveredCell(input.cellIndex)
        if dismissedCell == input.cellIndex {
            input.cellIndex = nil
        } else {
            dismissedCell = nil
        }
        if bubblePanel.isKeyWindow || isPresentingBubbleMenu {
            input.inBubble = true
            input.cellIndex = nil
        }

        let effects = intent.update(input, now: ProcessInfo.processInfo.systemUptime)
        if !effects.isEmpty {
            let willRecurse = effects.contains(.reveal) || effects.contains(.retract)
            apply(effects, refreshHitTest: !willRecurse)
            if willRecurse {
                // A position that woke the dock can already be over a rail cell.
                pointerDidMove(sample)
                return
            }
        }

        if !intent.snapshot.revealed {
            animator.animatePeek(peekPanel, near: !input.dragging && layout.approach.contains(sample.localTopLeftPoint)) { [weak self] in
                self?.renderPeek(progress: $0)
            }
        }
        pointerTracker.scheduleSample(at: intent.nextDeadline(for: input))
    }

    private func apply(_ effects: [EdgeDockState.Effect], refreshHitTest: Bool = true) {
        guard let screen = activeScreen, let layout else { return }
        for effect in effects {
            switch effect {
            case .reveal:
                if isCollapsedByShortcut {
                    isCollapsedByShortcut = false
                    syncMode()
                }
                syncRailDashboardIfNeeded()
                pointerTracker.scheduleSample(at: nil)
                let frame = globalFrame(layout.rail.frame, on: screen)
                let floatingProgress: CGFloat = (placement.floatingX != nil || currentEdgeDockStyle == .liquidGlass) ? 1 : 0
                if intent.snapshot.always {
                    animator.reset(peekPanel)
                    animator.unfurl(railPanel, at: frame) { [weak self] progress in
                        guard let self else { return }
                        self.renderRail(floatingProgress: floatingProgress, revealProgress: progress, transient: progress < 1)
                        self.refreshHitTesting()
                        if progress == 1 {
                            self.pointerTracker.scheduleSample(at: ProcessInfo.processInfo.systemUptime)
                        }
                    }
                } else {
                    animator.hide(peekPanel, animated: true)
                    renderRail(floatingProgress: floatingProgress)
                    let slideOffset: CGFloat = placement.floatingX == nil
                        ? (placement.side == .right ? 14 : -14)
                        : 0
                    animator.show(railPanel, at: frame, slideFromOffset: slideOffset)
                }
                configureRailView()
                onOnboardingReveal?(railPanel.railView)
            case .retract:
                pointerTracker.scheduleSample(at: nil)
                animator.hide(railPanel, animated: true)
                showPeek(animated: true)
                setHoveredCell(nil)
                dismissedCell = nil
            case .bubble(let index):
                if let index { showBubble(for: index) } else { closeBubble(restorePreviousApp: true) }
            }
        }
        if refreshHitTest {
            refreshHitTesting()
        }
    }

    private func refreshHitTesting() {
        guard let screen = activeScreen, let layout else { return }
        let point = ScreenPlacement.convertToTopLeft(NSEvent.mouseLocation, relativeTo: screen.frame)
        pointerTracker.updateHitTesting(at: point, layout: layout, bubble: bubble, revealed: intent.snapshot.revealed)
    }

    private func revealFromPeek() {
        apply(intent.reveal())
    }

    private func clickRail(at point: CGPoint) {
        guard intent.snapshot.revealed, let screen = activeScreen, let layout else { return }
        let local = ScreenPlacement.convertToTopLeft(point, relativeTo: screen.frame)
        let relative = CGPoint(x: local.x - layout.rail.frame.minX, y: local.y - layout.rail.frame.minY)
        guard layout.railPath.contains(relative),
              let index = EdgeDockGeometry.cellAt(
                  point: local, railBounds: layout.rail,
                  cellCount: layout.rail.cells.kinds.count, metrics: metrics
              ) else { return }
        if modules.indices.contains(index) {
            selectCell(index)
        } else if let kind = statKind(at: index) {
            selectStat(kind)
        }
    }

    /// Maps a rail cell index past the module cells to its focus stat kind.
    private func statKind(at index: Int) -> EdgeDockStatKind? {
        EdgeDockStatKind.at(railIndex: index, moduleCount: modules.count)
    }

    private func selectStat(_ kind: EdgeDockStatKind) {
        let period: AnalyticsPeriod
        switch kind {
        case .todayFocus: period = .day
        case .weekFocus: period = .week
        case .monthFocus: period = .month
        }
        onOpenAnalytics?(period)
    }

    private func dragRail(from start: CGPoint, to point: CGPoint, ended: Bool) {
        guard intent.snapshot.revealed, let screen = activeScreen, let layout else { return }
        if drag == nil {
            let rail = layout.rail.frame
            guard rail.width > 0, rail.height > 0 else { return }
            let local = ScreenPlacement.convertToTopLeft(start, relativeTo: screen.frame)
            drag = Drag(grabFraction: CGPoint(x: (local.x - rail.minX) / rail.width, y: (local.y - rail.minY) / rail.height))
            animator.finishUnfurl(railPanel)
            pointerTracker.scheduleSample(at: nil)
            intent.focusCell(nil)
            closeBubble(restorePreviousApp: true)
            setHoveredCell(nil)
        }
        guard let drag else { return }
        let destination = self.screen(at: point) ?? screen
        let area = destination.edgeDockGeometry.localWorkArea
        let metrics = metrics(for: area)
        let local = ScreenPlacement.convertToTopLeft(point, relativeTo: destination.frame)
        let railHeight = min(
            EdgeDockGeometry.cellLayout(workArea: area, cellKinds: cellKinds, metrics: metrics).length,
            max(0, area.height - 2 * metrics.screenMargin)
        )
        let grabX = drag.grabFraction.x * metrics.railWidth
        let dropped = EdgeDockGeometry.placementForDrop(
            workArea: area, pointer: local, metrics: metrics, grabOffsetX: grabX,
            grabOffsetY: drag.grabFraction.y * railHeight, cellKinds: cellKinds
        )
        let placement = EdgeDockPlacementStore.Placement(side: dropped.side, offset: dropped.offset, floatingX: dropped.floatingX)
        if ended {
            self.drag = nil
            if let id = displayID(destination) {
                placementStore.savePlacement(placement, for: id)
            }
            // The Settings side control observes global prefs, not per-display overrides.
            if placement.side != settings.placement.side {
                settingsViewModel.edgeDockSideObserver.onNext(placement.side.rawValue)
            }
            layoutDock(on: destination, placement: placement)
        } else {
            let maxX = max(area.minX, area.maxX - metrics.railWidth)
            let x = min(maxX, max(area.minX, local.x - grabX))
            let distanceFromEdge = min(x - area.minX, maxX - x)
            layoutDock(on: destination, placement: placement, previewX: x, floatingProgress: min(1, distanceFromEdge / 24), transient: true)
        }
        if let layout = self.layout {
            animator.show(railPanel, at: globalFrame(layout.rail.frame, on: destination), animated: false)
            configureRailView()
        }
        if ended { syncMode() }
        refreshHitTesting()
    }

    private func setHoveredCell(_ index: Int?) {
        if index != railPanel.railView.hoveredIndex {
            railPanel.railView.hoveredIndex = index
        }
    }

    private func selectCell(_ index: Int) {
        guard drag == nil, intent.snapshot.revealed, modules.indices.contains(index) else { return }
        if modules[index] != .pomodoro { closePomodoroForGuide() }
        dismissedCell = nil
        intent.focusCell(index)
        showBubble(for: index)
    }

    /// Projects the dashboard onto only the fields the selected bubble renders.
    private func bubbleConfigurationKey(for index: Int, snapshot: EdgeDockDashboardSnapshot?) -> BubbleConfigurationKey? {
        guard let kind = index == modules.count ? .tasks : modules[safe: index] else { return nil }
        switch kind {
        case .date:
            return BubbleConfigurationKey(kind: kind, cellIndex: index, date: snapshot?.date,
                                          tasks: nil, events: nil, authorization: nil, pomodoro: nil, focusStats: nil)
        case .tasks:
            return BubbleConfigurationKey(kind: kind, cellIndex: index, date: nil,
                                          tasks: snapshot?.tasks, events: nil,
                                          authorization: snapshot?.authorization, pomodoro: nil, focusStats: nil)
        case .events:
            return BubbleConfigurationKey(kind: kind, cellIndex: index, date: nil,
                                          tasks: nil, events: snapshot?.events,
                                          authorization: snapshot?.authorization, pomodoro: nil, focusStats: nil)
        case .pomodoro:
            return BubbleConfigurationKey(kind: kind, cellIndex: index, date: nil,
                                          tasks: nil, events: nil, authorization: nil,
                                          pomodoro: snapshot?.pomodoro, focusStats: snapshot?.focusStats)
        case .inbox, .quickAdd:
            return BubbleConfigurationKey(kind: kind, cellIndex: index, date: nil,
                                          tasks: nil, events: nil, authorization: nil, pomodoro: nil, focusStats: nil)
        }
    }

    private func invalidateBubbleConfiguration() {
        lastBubbleConfiguration = nil
        lastBubbleHeightKey = nil
    }

    private func showBubble(for index: Int) {
        guard let key = bubbleConfigurationKey(for: index, snapshot: dashboard) else { return }
        railPanel.railView.selectedIndex = modules.indices.contains(index) ? index : nil
        guard key != lastBubbleConfiguration else { return }
        let switchingModules = key.kind != bubbleView.currentKind
        let wasShowingBubble = bubble != nil
        if switchingModules {
            let hadKeyFocus = bubblePanel.isKeyWindow
            focusManager.resignBubbleFocus(panel: bubblePanel, restorePreviousApp: true)
            // Keep the bubble panel ordered in across a key-resign when switching modules so
            // the spring morph continues smoothly instead of fading out and back in.
            if hadKeyFocus, wasShowingBubble {
                bubblePanel.orderFrontRegardless()
            }
        }
        if key.kind != .pomodoro {
            // Non-Pomodoro bubbles only enter here on actual data changes (not 1 Hz ticks);
            // re-measure height so added tasks, 5/6-week months, or Up Next changes never clip.
            lastBubbleHeightKey = nil
        }
        bubbleView.configure(kind: key.kind, snapshot: dashboard, calendar: dateProvider.calendar)
        if key.kind == .pomodoro {
            onOnboardingPomodoroShown?(bubbleView.onboardingPomodoroView)
        }
        lastBubbleConfiguration = key
        refreshBubble()
    }

    private func refreshBubble() {
        guard let screen = activeScreen, let layout, let index = intent.snapshot.cell else { return }
        let isLiquid = currentEdgeDockStyle == .liquidGlass
        let effectiveTail: CGFloat = isLiquid ? 0 : metrics.bubbleTail
        let effectiveGap: CGFloat = isLiquid ? max(metrics.bubbleGap, 10) : metrics.bubbleGap
        let preferredWidth = metrics.bubbleWidth + effectiveTail + effectiveGap
        let rightSpace = workArea.maxX - layout.rail.frame.maxX
        let leftSpace = layout.rail.frame.minX - workArea.minX
        let side = placement.side == .left
            ? (rightSpace >= preferredWidth || rightSpace >= leftSpace ? EdgeDockSide.left : .right)
            : (leftSpace >= preferredWidth || leftSpace >= rightSpace ? EdgeDockSide.right : .left)
        let cardSpace = side == .left ? rightSpace : leftSpace
        let clampedBubbleWidth = max(180, min(metrics.bubbleWidth, cardSpace - effectiveGap - effectiveTail - metrics.screenMargin))
        let inset = side == .left ? effectiveTail : 0
        if bubbleInset.constant != inset || bubbleWidth.constant != clampedBubbleWidth {
            bubbleInset.constant = inset
            bubbleWidth.constant = clampedBubbleWidth
            bubblePanel.contentView?.layoutSubtreeIfNeeded()
        }
        let maxHeight = workArea.height - 2 * metrics.screenMargin
        let marker: BubbleLayoutMarker
        if let pomodoro = dashboard?.pomodoro, bubbleView.currentKind == .pomodoro {
            marker = .pomodoro(
                isRunning: pomodoro.isRunning,
                hasSession: pomodoro.hasSession,
                hasTask: !(pomodoro.taskTitle?.isEmpty ?? true),
                showsTargetPicker: !pomodoro.hasSession && pomodoro.targets.count >= 2
            )
        } else {
            marker = .other
        }
        let heightKey = BubbleHeightKey(
            kind: bubbleView.currentKind, cellIndex: index, width: clampedBubbleWidth,
            maxHeight: maxHeight, marker: marker
        )
        let height: CGFloat
        if heightKey == lastBubbleHeightKey {
            height = lastBubbleHeight
        } else {
            height = bubbleView.preferredContentHeight(maxHeight: maxHeight)
            lastBubbleHeightKey = heightKey
            lastBubbleHeight = height
        }
        if bubbleHeight.constant != height {
            bubbleHeight.constant = height
            bubbleView.layoutSubtreeIfNeeded()
        }
        let rawFrame = EdgeDockGeometry.bubbleBounds(
            railBounds: layout.rail, cellIndex: index == modules.count ? 0 : index,
            height: height, workArea: workArea, side: side, metrics: metrics
        )
        let cardTotalWidth = clampedBubbleWidth + effectiveTail
        let frameX = side == .left
            ? layout.rail.frame.maxX + effectiveGap
            : layout.rail.frame.minX - effectiveGap - cardTotalWidth
        let frame = CGRect(
            x: (frameX + 0.5).rounded(.down),
            y: rawFrame.frame.minY,
            width: cardTotalWidth,
            height: rawFrame.frame.height
        )
        let tailY = rawFrame.tailY
        let backingScale = screen.backingScaleFactor
        let wasVisible = bubble != nil && bubblePanel.isVisible
        animator.animateBubble(bubblePanel, to: .init(y: frame.minY, height: frame.height, tailY: tailY)) { [weak self] sample in
            guard let self else { return }
            self.renderBubble(sample.frame, x: frame.minX, width: frame.width, side: side, scale: backingScale, settled: sample.settled)
            if sample.settled {
                self.pointerTracker.scheduleSample(at: ProcessInfo.processInfo.systemUptime)
            }
        }
        if !wasVisible, let bubble {
            animator.show(bubblePanel, at: globalFrame(bubble.frame, on: screen))
            refreshHitTesting()
        }
    }

    private func renderBubble(_ sample: EdgeDockSpring.Frame, x: CGFloat, width: CGFloat, side: EdgeDockSide, scale: CGFloat, settled: Bool) {
        guard let screen = activeScreen, let layout else { return }
        // Quantize origin and mask dimensions to backing pixels so converged tail frames are no-ops.
        let y = (sample.y * scale).rounded() / scale
        let height = max(40, (sample.height * scale).rounded() / scale)
        let tailY = (sample.tailY * scale).rounded() / scale
        let frame = CGRect(x: x, y: y, width: width, height: height)
        let windowFrame = globalFrame(frame, on: screen)
        // Use 1x transient mask during active spring frames (4x less pixel work & upload),
        // then sharpen to full Retina backingScale on settle.
        let maskScale: CGFloat = settled ? scale : 1
        let isLiquid = currentEdgeDockStyle == .liquidGlass
        let key = BubbleShapeKey(
            size: frame.size, tailY: isLiquid ? 0 : tailY, side: side,
            backingScale: maskScale, metrics: metrics, style: currentEdgeDockStyle
        )

        let frameChanged = lastBubbleWindowFrame != windowFrame || bubblePanel.frame != windowFrame
        let shapeChanged = bubbleShape?.key != key
        guard frameChanged || shapeChanged || bubble == nil else { return }

        if frameChanged {
            lastBubbleWindowFrame = windowFrame
            bubblePanel.setFrame(windowFrame, display: false)
        }
        let path: CGPath
        if let bubbleShape, !shapeChanged {
            path = bubbleShape.path
        } else {
            if isLiquid {
                let radius = max(18, metrics.bubbleRadius + 4)
                bubblePanel.liquidGlassCornerRadius = radius
                path = EdgeDockShapes.cardPath(width: width, height: height, radius: radius)
            } else {
                path = EdgeDockShapes.bubblePath(
                    width: width, height: height, side: side,
                    tail: metrics.bubbleTail, tailY: tailY, neck: metrics.bubbleNeck, radius: metrics.bubbleRadius
                )
            }
            bubblePanel.applyShape(path: path, size: frame.size, scale: maskScale)
            bubbleShape = (key, path)
        }
        bubble = PointerTracker.Bubble(
            frame: frame, path: path, corridor: EdgeDockGeometry.corridorBounds(railBounds: layout.rail, bubbleBounds: frame)
        )
        refreshHitTesting()
    }

    private func dismissBubble(restorePreviousApp: Bool = true) {
        dismissedCell = railPanel.railView.hoveredIndex
        intent.focusCell(nil)
        closeBubble(restorePreviousApp: restorePreviousApp)
        pointerTracker.scheduleSample(at: ProcessInfo.processInfo.systemUptime)
    }

    private func closeBubble(restorePreviousApp: Bool) {
        guidePomodoroStarted = nil
        bubbleView.endTasksQuickAdd()
        bubble = nil
        lastBubbleWindowFrame = nil
        onOnboardingPomodoroShown?(nil)
        invalidateBubbleConfiguration()
        railPanel.railView.selectedIndex = nil
        focusManager.resignBubbleFocus(panel: bubblePanel, restorePreviousApp: restorePreviousApp)
        animator.hide(bubblePanel, animated: true)
    }
}

private func displayID(_ screen: NSScreen) -> CGDirectDisplayID? {
    (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
}

private func globalFrame(_ frame: CGRect, on screen: NSScreen) -> CGRect {
    ScreenPlacement.convertFromTopLeft(frame, relativeTo: screen.frame)
}
