//
//  MainViewController.swift
//  Calendr
//
//  Created by Paker on 26/12/20.
//

import Cocoa
import RxSwift
import KeyboardShortcuts

class MainViewController: NSViewController {

    // ViewControllers
    private var settingsWindowController: SettingsWindowController?
    private var whatsNewWindowController: WhatsNewWindowController?
    private weak var edgeDockController: EdgeDockController?
    private let agentIntegration: AgentIntegrationControlling?
    private let agentChatCoordinator: AgentChatCoordinator?
    private let calendarMirror: CalendarMirrorControlling?

    // Views
    private let mainStatusItem: NSStatusItem
    private let eventStatusItem: NSStatusItem
    private let reminderStatusItem: NSStatusItem
    private let mainStackView = NSStackView()
    private let nextEventView: NextEventView
    private let nextReminderView: NextEventView
    private let calendarView: CalendarView
    private let eventListView: EventListView
    private let unscheduledListView: EventListView
    private let titleLabel: TitleButton
    private let searchInput = NSSearchField()
    private let searchInputSuggestionView = SearchSuggestionView()
    private let prevBtn = ImageButton()
    private let resetBtn = ImageButton()
    private let nextBtn = ImageButton()
    private let pinBtn = ImageButton()
    private let createBtn = ImageButton()
    private let invitesBtn = ImageButton()
    private let calendarBtn = ImageButton()

    // ViewModels
    private let mainViewModel: MainViewModel
    private let calendarViewModel: CalendarViewModel
    private let settingsViewModel: SettingsViewModel
    private let statusItemViewModel: StatusItemViewModel
    private let nextEventViewModel: NextEventViewModel
    private let nextReminderViewModel: NextEventViewModel
    private let calendarListViewModel: CalendarListViewModel
    private let eventListViewModel: EventListViewModel

    // Onboarding (Task-based interactive guide)
    private var onboarding: OnboardingWiring?
    private var isOnboardingWired = false
    /// Hook set by `AppDelegate` after the real controllers exist. Wires the
    /// onboarding targets and business events without the view model knowing.
    var onboardingWiring: OnboardingWiring? {
        didSet {
            guard onboardingWiring !== oldValue else { return }
            isOnboardingWired = false
            setUpOnboarding()
        }
    }

    // Reactive
    private let disposeBag = DisposeBag()
    private var popoverDisposeBag = DisposeBag()
    private let isPopoverVisible = BehaviorSubject<Bool>(value: false)
    private let hoveredDate = BehaviorSubject<Date?>(value: nil)
    private let deeplink: Observable<URL>

    // Properties
    private let keyboard = Keyboard()
    private let workspace: WorkspaceServiceProviding
    private let calendarService: CalendarServiceProviding
    private let dateProvider: DateProviding
    private let screenProvider: ScreenProviding
    private let launchServices: LaunchServiceProviding
    private let autoLauncher: AutoLaunching
    private let autoUpdater: AutoUpdating
    private let localStorage: LocalStorageProvider
    private let notificationCenter: NotificationCenter
    private var heightConstraint: NSLayoutConstraint?
    private let workspaceDataProvider: WorkspaceDataProviding
    private let focusStore: FocusStoring
    private let timeAnalyticsService: TimeAnalyticsProviding
    private let pomodoroTimer: PomodoroTimer
    private var focusStatusItemController: FocusStatusItemController?
    private var desktopStickyController: DesktopStickyController?
    private var retroactiveFocusSheetController: RetroactiveFocusSheetController?
    private let statusBarDesktopStickyItem = NSMenuItem(title: Strings.DesktopSticky.title, action: nil, keyEquivalent: "")
    private let dockPolicyManager = DockPolicyManager()
    private var isWorkspaceWindowLoaded = false
    private var latestUpdateStatus: UpdateStatus = .initial
    private let statusBarUpdateMenuItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let statusBarUpdateSeparator = NSMenuItem.separator()
    private lazy var workspaceViewModel = WorkspaceViewModel(
        dataProvider: workspaceDataProvider,
        dateProvider: dateProvider,
        workspaceAppearance: settingsViewModel.workspaceAppearance,
        workspaceGlassBlur: settingsViewModel.workspaceGlassBlur,
        workspaceGlassOpacity: settingsViewModel.workspaceGlassOpacity,
        focusStore: focusStore,
        pomodoroTimer: pomodoroTimer
    )
    private lazy var workspaceWindowController: WorkspaceWindowController = {
        isWorkspaceWindowLoaded = true
        let controller = WorkspaceWindowController(
            viewModel: workspaceViewModel,
            analyticsProvider: timeAnalyticsService,
            agentChatCoordinator: agentChatCoordinator
        )
        controller.onVisibilityChanged = { [weak self] isVisible in
            self?.dockPolicyManager.setMainWindowVisible(isVisible)
            if isVisible {
                self?.onboarding?.workspaceDidShow()
            }
        }
        controller.onOpenSettings = { [weak self] in
            self?.openSettingsFromWorkspace()
        }
        applyWorkspaceUpdateBadge(to: controller, status: latestUpdateStatus)
        if let wiring = onboarding {
            attachOnboarding(wiring, to: controller)
        }
        return controller
    }()

    // MARK: - Initalization

    init(
        deeplink: Observable<URL>,
        launchServices: LaunchServiceProviding,
        autoLauncher: AutoLaunching,
        autoUpdater: AutoUpdating,
        workspace: WorkspaceServiceProviding,
        calendarService: CalendarServiceProviding,
        workspaceDataProvider: WorkspaceDataProviding,
        focusStore: FocusStoring,
        timeAnalyticsService: TimeAnalyticsProviding,
        pomodoroTimer: PomodoroTimer,
        geocoder: GeocodeServiceProviding,
        weatherService: WeatherServiceProviding,
        dateProvider: DateProviding,
        screenProvider: ScreenProviding,
        notificationProvider: LocalNotificationProviding,
        networkProvider: NetworkServiceProviding,
        localStorage: LocalStorageProvider,
        notificationCenter: NotificationCenter,
        fileProvider: FileProviding,
        agentIntegration: AgentIntegrationControlling? = nil,
        agentChatCoordinator: AgentChatCoordinator? = nil,
        calendarMirror: CalendarMirrorControlling? = nil
    ) {

        self.deeplink = deeplink
        self.launchServices = launchServices
        self.autoLauncher = autoLauncher
        self.autoUpdater = autoUpdater
        self.workspace = workspace
        self.calendarService = calendarService
        self.workspaceDataProvider = workspaceDataProvider
        self.focusStore = focusStore
        self.timeAnalyticsService = timeAnalyticsService
        self.pomodoroTimer = pomodoroTimer
        self.dateProvider = dateProvider
        self.screenProvider = screenProvider
        self.localStorage = localStorage
        self.notificationCenter = notificationCenter
        self.agentIntegration = agentIntegration
        self.agentChatCoordinator = agentChatCoordinator
        self.calendarMirror = calendarMirror

        mainStatusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        mainStatusItem.autosaveName = StatusItemName.main

        eventStatusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        eventStatusItem.autosaveName = StatusItemName.event
        eventStatusItem.isVisible = false

        reminderStatusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        reminderStatusItem.autosaveName = StatusItemName.reminder
        reminderStatusItem.isVisible = false

        settingsViewModel = SettingsViewModel(
            autoLauncher: autoLauncher,
            autoUpdater: autoUpdater,
            dateProvider: dateProvider,
            workspace: workspace,
            localStorage: localStorage,
            notificationCenter: notificationCenter,
            scheduler: MainScheduler.instance
        )

        calendarListViewModel = CalendarListViewModel(
            calendarService: calendarService,
            workspace: workspace,
            localStorage: localStorage
        )

        let hasPendingInvites = BehaviorSubject(value: false)

        defer {
            calendarViewModel.hasPendingInvites
                .bind(to: hasPendingInvites)
                .disposed(by: disposeBag)
        }

        mainViewModel = MainViewModel(
            dateProvider: dateProvider,
            settings: settingsViewModel,
            autoUpdater: autoUpdater,
            isAppActive: NSApp.rx.observe(\.isActive),
            hasPendingInvites: hasPendingInvites,
            notificationCenter: notificationCenter,
            workspace: workspace,
            launchServices: launchServices
        )

        let nextEventCalendars = Observable
            .combineLatest(
                calendarListViewModel.enabledCalendars,
                calendarListViewModel.nextEventCalendars
            )
            .map { $0.filter($1.contains) }
            .share(replay: 1)

        statusItemViewModel = StatusItemViewModel(
            dateChanged: mainViewModel.refreshDate,
            nextEventCalendars: nextEventCalendars,
            settings: settingsViewModel,
            dateProvider: dateProvider,
            screenProvider: screenProvider,
            calendarService: calendarService,
            localStorage: localStorage,
            notificationCenter: notificationCenter,
            scheduler: MainScheduler.instance
        )

        calendarViewModel = CalendarViewModel(
            showInvitesObservable: mainViewModel.showInvites,
            searchObservable: mainViewModel.searchInputText,
            dateObservable: mainViewModel.selectedDate,
            hoverObservable: hoveredDate,
            keyboardModifiers: mainViewModel.keyboardModifiers,
            enabledCalendars: calendarListViewModel.enabledCalendars,
            calendarService: calendarService,
            dateProvider: dateProvider,
            settings: settingsViewModel,
            scheduler: MainScheduler.instance
        )

        calendarView = CalendarView(
            viewModel: calendarViewModel,
            hoverObserver: hoveredDate.asObserver(),
            clickObserver: mainViewModel.selectDateObserver,
            doubleClickObserver: mainViewModel.openCalendarDateObserver
        )

        titleLabel = HeaderTitleButton(scaling: calendarViewModel.textScaling)

        let rawEventList = calendarViewModel.eventListObservable.share(replay: 1)
        let eventListEventsObservable = Observable.concat(
            rawEventList.take(1),
            rawEventList.skip(1).debounce(.milliseconds(35), scheduler: MainScheduler.instance)
        )
        .share(replay: 1)

        let viewDidAppear = PublishSubject<Void>()

        defer {
            rx.viewDidAppear
                .bind(to: viewDidAppear)
                .disposed(by: disposeBag)
        }

        eventListViewModel = EventListViewModel(
            source: .calendar,
            eventsObservable: eventListEventsObservable,
            isShowingDetailsModal: mainViewModel.isShowingDetailsModal,
            callback: .dummy(),
            dateProvider: dateProvider,
            calendarService: calendarService,
            geocoder: geocoder,
            weatherService: weatherService,
            workspace: workspace,
            networkProvider: networkProvider,
            localStorage: localStorage,
            clipboard: .shared,
            settings: settingsViewModel,
            viewDidAppear: viewDidAppear,
            scheduler: MainScheduler.instance,
            refreshScheduler: WallTimeScheduler.instance,
            eventsScheduler: WallTimeScheduler.instance
        )

        eventListView = EventListView(
            viewModel: eventListViewModel,
            padding: Constants.EventListView.padding,
            isVisible: isPopoverVisible
        )

        unscheduledListView = EventListView(
            viewModel: eventListViewModel,
            items: eventListViewModel.unscheduledItems,
            padding: Constants.UnscheduledListView.padding,
            isVisible: isPopoverVisible
        )

        nextEventViewModel = NextEventViewModel(
            type: .event,
            localStorage: localStorage,
            clipboard: .shared,
            soundPlayer: .shared,
            settings: settingsViewModel,
            nextEventCalendars: nextEventCalendars,
            dateProvider: dateProvider,
            calendarService: calendarService,
            geocoder: geocoder,
            weatherService: weatherService,
            workspace: workspace,
            networkProvider: networkProvider,
            screenProvider: screenProvider,
            isShowingDetailsModal: mainViewModel.isShowingDetailsModal.asObserver(),
            scheduler: MainScheduler.instance
        )

        nextReminderViewModel = NextEventViewModel(
            type: .reminder,
            localStorage: localStorage,
            clipboard: .shared,
            soundPlayer: .shared,
            settings: settingsViewModel,
            nextEventCalendars: nextEventCalendars,
            dateProvider: dateProvider,
            calendarService: calendarService,
            geocoder: geocoder,
            weatherService: weatherService,
            workspace: workspace,
            networkProvider: networkProvider,
            screenProvider: screenProvider,
            isShowingDetailsModal: mainViewModel.isShowingDetailsModal.asObserver(),
            scheduler: MainScheduler.instance
        )

        nextEventView = NextEventView(viewModel: nextEventViewModel)

        nextReminderView = NextEventView(viewModel: nextReminderViewModel)

        super.init(nibName: nil, bundle: nil)

        setUpBindings()

        setUpSettings()

        setUpMainStatusItem()

        setUpEventStatusItems()

        setUpKeyboard()

        setUpDeeplink()

        setUpAutoUpdater()

        setUpOnboarding()

        calendarService.requestAccess()

        // Analytics date selection drives the calendar focus so the two
        // workspaces stay in sync without either owning the other's state.
        // Skip the initial seed so launch stays lazy until the user selects a date.
        timeAnalyticsService.selectedDate
            .distinctUntilChanged()
            .skip(1)
            .subscribe(onNext: { [weak self] date in
                self?.workspaceViewModel.navigate(date: date)
            })
            .disposed(by: disposeBag)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func makeEdgeDockController(
        scheduler: SchedulerType,
        refreshScheduler: SchedulerType,
        captureStore: CaptureStoring,
        captureConverter: CaptureConverting? = nil
    ) -> EdgeDockController {
        let captureConverter = captureConverter ?? CaptureConverter(
            calendarService: calendarService, store: captureStore, dateProvider: dateProvider
        )
        let viewModel = EdgeDockViewModel(
            calendarService: calendarService,
            dateProvider: dateProvider,
            settings: settingsViewModel,
            enabledCalendarIDs: calendarListViewModel.enabledCalendars,
            workspace: workspace,
            scheduler: scheduler,
            refreshScheduler: refreshScheduler,
            captureStore: captureStore,
            captureConverter: captureConverter,
            workspaceDataProvider: workspaceDataProvider,
            pomodoroTimer: pomodoroTimer,
            focusStore: focusStore,
            alwaysIncludeUnscheduled: true
        )
        let controller = EdgeDockController(
            viewModel: viewModel,
            settingsViewModel: settingsViewModel,
            calendarService: calendarService,
            dateProvider: dateProvider,
            placementStore: .init(localStorage: localStorage)
        )
        controller.onOpenCalendar = { [weak self] date in
            self?.workspaceWindowController.navigate(date: date, mode: .day)
        }
        controller.onOpenAnalytics = { [weak self] period in
            self?.workspaceWindowController.showAnalytics(period: period)
        }
        func workspaceItemId(for event: EventModel) -> String? {
            if event.id.hasPrefix("timeblock:") {
                return "tb:" + String(event.id.dropFirst("timeblock:".count))
            }
            if event.id.hasPrefix("tb:") || event.id.hasPrefix("ev:") { return event.id }
            return UUID(uuidString: event.id) == nil ? nil : "ev:" + event.id
        }
        controller.onRevealEvent = { [weak self] event in
            guard let self else { return }
            self.workspaceWindowController.navigate(date: event.start, mode: .week, itemId: workspaceItemId(for: event))
        }
        controller.onEditItem = { [weak self] item in
            guard let self else { return }
            if item.type.isReminder {
                openReminderEditor(at: dateProvider.now, editingEvent: item)
            } else {
                openEventEditor(at: item.start, editingEvent: item)
            }
        }
        controller.onOpenRetroactiveLog = { [weak self] in
            self?.openRetroactiveFocusSheet()
        }

        KeyboardShortcuts.onKeyUp(for: .toggleEdgeDock) { [weak controller] in controller?.toggleDock() }
        KeyboardShortcuts.onKeyUp(for: .edgeDockQuickAdd) { [weak controller] in controller?.openQuickAdd() }
        KeyboardShortcuts.onKeyUp(for: .quickCapture) { [weak controller] in controller?.openQuickCapture() }

        edgeDockController = controller
        return controller
    }

    // MARK: - Lifecycle

    override func viewDidLoad() {

        super.viewDidLoad()

        let header = makeHeader()
        let toolBar = makeToolBar()
        let eventListSummary = makeEventListSummary()
        let unscheduledListScroll = makeUnscheduledListScroll()
        let eventListScroll = makeEventListScroll()

        mainStackView.setHuggingPriority(.required, for: .horizontal)

        [header, searchInput, calendarView, toolBar, eventListSummary].forEach { (view: NSView) in
            let container = NSView()
            container.addSubview(view)

            view.rx.observe(\.isHidden).bind(to: container.rx.isHidden).disposed(by: disposeBag)
            view.edges(equalTo: container, margins: .init(horizontal: Constants.MainStackView.margin))

            mainStackView.addArrangedSubview(container)
        }

        mainStackView.addArrangedSubview(unscheduledListScroll)
        mainStackView.addArrangedSubview(eventListScroll)

        mainStackView.orientation = .vertical
        let mainStackSpacing: CGFloat = 4
        mainStackView.spacing = mainStackSpacing

        mainStackView.setCustomSpacing(mainStackSpacing + 2, after: eventListSummary.superview!)
        mainStackView.setCustomSpacing(0, after: unscheduledListScroll)

        searchInput.isHidden = true
        searchInput.focusRingType = .none

        searchInput.rx.observe(\.isHidden)
            .bind { [mainStackView] in
                mainStackView.setCustomSpacing($0 ? 0 : mainStackSpacing, after: header.superview!)
            }
            .disposed(by: disposeBag)

        view.addSubview(mainStackView)
        view.addSubview(searchInputSuggestionView)

        searchInputSuggestionView.top(equalTo: searchInput.bottomAnchor)
        searchInputSuggestionView.leading(equalTo: searchInput, constant: 20)
        searchInputSuggestionView.isHidden = true

        mainStackView.top(equalTo: view, constant: Constants.MainStackView.margin)
        mainStackView.leading(equalTo: view)
        mainStackView.trailing(equalTo: view)

        heightConstraint = view.height(equalTo: 0)

        let maxHeightConstraint = mainStackView.height(lessThanOrEqualTo: 0)

        screenProvider.screenObservable
            .map { $0.visibleFrame.height - 30 }
            .bind(to: maxHeightConstraint.rx.constant)
            .disposed(by: disposeBag)

        let popoverView = view.rx.observe(\.superview)
            .compactMap { $0 as? NSVisualEffectView }

        Observable.combineLatest(
            popoverView, settingsViewModel.popoverMaterial
        )
        .bind { $0.material = $1 }
        .disposed(by: disposeBag)
    }

    override func viewWillAppear() {

        super.viewWillAppear()

        isPopoverVisible.onNext(true)
    }

    override func viewDidDisappear() {

        super.viewDidDisappear()

        isPopoverVisible.onNext(false)

        mainViewModel.viewDidDisappearObserver.onNext(())

        hoveredDate.onNext(nil)
    }

    // MARK: - Setup

    private func setUpBindings() {

        settingsViewModel.appearanceMode
            .map(\.appearance)
            .bind(to: NSApp.rx.appearance)
            .disposed(by: disposeBag)

        resetBtn.rx.tap.bind(to: mainViewModel.resetObserver).disposed(by: disposeBag)
        prevBtn.rx.tap.bind(to: mainViewModel.prevMonthObserver).disposed(by: disposeBag)
        nextBtn.rx.tap.bind(to: mainViewModel.nextMonthObserver).disposed(by: disposeBag)

        calendarBtn.rx.tap
            .bind { [weak self] in
                guard let self else { return }
                Popover.closeAll()
                workspaceWindowController.navigate(date: mainViewModel.currentSelectedDate)
            }
            .disposed(by: disposeBag)

        calendarViewModel.title
            .bind(to: titleLabel.rx.title)
            .disposed(by: disposeBag)

        settingsViewModel.dockVisibilityMode
            .bind { [weak self] mode in
                self?.dockPolicyManager.setMode(mode)
            }
            .disposed(by: disposeBag)

        mainViewModel.pinnedObservable
            .map { $0 ? .on : .off }
            .bind(to: pinBtn.rx.state)
            .disposed(by: disposeBag)

        pinBtn.rx.state.skip(1).void()
            .bind(to: mainViewModel.togglePinObserver)
            .disposed(by: disposeBag)

        setUpSearchInput()

        setUpInvitesButton()

        setUpCreateButton()

        setUpDateSuggestion()

        setUpFullScreenAlerts()

        setUpFocusEngineAndDesktopSticky()
    }

    private func setUpFocusEngineAndDesktopSticky() {
        // Keep PomodoroTimer engine settings synced live with SettingsViewModel prefs.
        Observable.combineLatest(
            settingsViewModel.pomodoroShortBreakMinutes,
            settingsViewModel.pomodoroLongBreakMinutes,
            settingsViewModel.pomodoroLongBreakInterval,
            settingsViewModel.pomodoroAutoStartBreak,
            settingsViewModel.pomodoroOverflowEnabled
        )
        .observe(on: MainScheduler.instance)
        .subscribe(onNext: { [weak pomodoroTimer] shortM, longM, interval, autoBreak, overflow in
            pomodoroTimer?.updateEngineSettings { settings in
                settings.shortBreakMinutes = shortM
                settings.longBreakMinutes = longM
                settings.longBreakInterval = interval
                settings.autoStartBreak = autoBreak
                settings.overflowEnabled = overflow
            }
        })
        .disposed(by: disposeBag)

        let focusCapsule = FocusStatusItemController(
            pomodoroTimer: pomodoroTimer,
            localStorage: localStorage,
            isEnabled: settingsViewModel.pomodoroShowMenuBarCapsule
        )
        focusCapsule.onOpenWorkspace = { [weak self] in self?.openWorkspaceWindow() }
        focusCapsule.onOpenRetroactiveLog = { [weak self] in self?.openRetroactiveFocusSheet() }
        focusCapsule.onToggleDesktopSticky = { [weak self] in self?.toggleDesktopStickyFromMenu() }
        focusCapsule.isDesktopStickyEnabled = { [weak self] in self?.localStorage.desktopStickyEnabled ?? false }
        focusStatusItemController = focusCapsule

        let sticky = DesktopStickyController(
            dataProvider: workspaceDataProvider,
            focusStore: focusStore,
            pomodoroTimer: pomodoroTimer,
            dateProvider: dateProvider,
            settingsViewModel: settingsViewModel,
            localStorage: localStorage,
            notificationCenter: notificationCenter
        )
        sticky.onOpenWorkspace = { [weak self] in self?.openWorkspaceWindow() }
        sticky.onOpenSettings = { [weak self] in self?.openSettingsWindow(tab: .edgeDock) }
        sticky.onOpenRetroactiveLog = { [weak self] in self?.openRetroactiveFocusSheet() }
        desktopStickyController = sticky

        settingsViewModel.desktopStickyEnabled
            .observe(on: MainScheduler.instance)
            .bind { [weak self] enabled in
                self?.statusBarDesktopStickyItem.state = enabled ? .on : .off
            }
            .disposed(by: disposeBag)
    }

    @objc private func toggleDesktopStickyFromMenu() {
        settingsViewModel.toggleDesktopStickyEnabled.onNext(!localStorage.desktopStickyEnabled)
    }

    @objc func openRetroactiveFocusSheet() {
        guard let recorder = focusStore as? FocusRecording else { return }
        if retroactiveFocusSheetController == nil {
            retroactiveFocusSheetController = RetroactiveFocusSheetController(
                focusRecorder: recorder,
                tasksProvider: { [weak self] in
                    self?.workspaceViewModel.currentTasksSnapshot ?? []
                },
                listsProvider: { [weak self] in
                    self?.workspaceViewModel.currentListsSnapshot ?? []
                },
                now: { [dateProvider] in dateProvider.now }
            )
        }
        retroactiveFocusSheetController?.present()
    }

    func stopDesktopSticky() {
        desktopStickyController?.stop()
    }

    private func setUpFullScreenAlerts() {
        setUpFullScreenAlert(for: nextEventViewModel)
        setUpFullScreenAlert(for: nextReminderViewModel)
    }

    private func setUpFullScreenAlert(for viewModel: NextEventViewModel) {

        viewModel.fullScreenViewModel
            .observe(on: MainScheduler.instance)
            .flatMapLatest { vm -> Observable<Void> in
                guard let vm, let screen = NSScreen.main else { return .empty() }

                let window = EventFullScreenWindow(viewModel: vm)
                var closed = false

                let close: () -> Void = { [weak window] in
                    guard !closed else { return }
                    closed = true
                    window?.close()
                }

                let dismiss = vm.onDismiss.subscribe(onNext: close)

                window.present(on: screen)

                return window.rx.deallocated.do(onDispose: {
                    dismiss.dispose()
                    close()
                })
            }
            .subscribe()
            .disposed(by: disposeBag)
    }

    private func setUpSearchInput() {

        searchInput.rx.text
            .skipNil()
            .bind(to: mainViewModel.searchInputTextObserver)
            .disposed(by: disposeBag)

        mainViewModel.searchInputText
            .bind(to: searchInput.rx.stringValue)
            .disposed(by: disposeBag)

        mainViewModel.isSearchInputVisible
            .bind(to: searchInput.rx.hasFocus)
            .disposed(by: disposeBag)
    }

    private func setUpInvitesButton() {

        mainViewModel.isInvitesButtonVisible
            .map(!)
            .bind(to: invitesBtn.rx.isHidden)
            .disposed(by: disposeBag)

        invitesBtn.rx.state
            .map { $0 == .on }
            .bind(to: mainViewModel.showInvitesObserver)
            .disposed(by: disposeBag)

        mainViewModel
            .showInvites
            .map { $0 ? .on : .off }
            .bind(to: invitesBtn.rx.state)
            .disposed(by: disposeBag)
    }

    private func setUpCreateButton() {

        mainViewModel.isCreateButtonVisible
            .map(!)
            .bind(to: createBtn.rx.isHidden)
            .disposed(by: disposeBag)

        createBtn.rx.tap.bind { [weak self] in
            self?.openReminderEditor()
        }
        .disposed(by: disposeBag)
    }

    private func setUpDateSuggestion() {

        searchInput.rx.hasFocus
            .bind(to: mainViewModel.searchInputFocusObserver)
            .disposed(by: disposeBag)

        mainViewModel.isSearchInputVisible
            .map(!)
            .bind(to: searchInput.rx.isHidden)
            .disposed(by: disposeBag)

        mainViewModel.isSearchInputSuggestionVisible
            .map(!)
            .bind(to: searchInputSuggestionView.rx.isHidden)
            .disposed(by: disposeBag)

        mainViewModel.searchInputSuggestionText
            .bind(to: searchInputSuggestionView.textField.rx.text)
            .disposed(by: disposeBag)
    }

    private func setUpAutoUpdater() {

        autoUpdater.status
            .observe(on: MainScheduler.instance)
            .bind { [weak self] status in
                self?.handleUpdateStatusChange(status)
            }
            .disposed(by: disposeBag)

        mainViewModel.updateError.observe(on: MainScheduler.instance).bind { [weak self] error in
            guard let self else { return }

            let alert = NSAlert()
            alert.alertStyle = error.style
            alert.messageText = error.title
            alert.informativeText = error.message

            if let window = settingsWindowController?.visibleWindow {
                alert.beginSheetModal(for: window)
            } else {
                alert.runModal()
            }
        }
        .disposed(by: disposeBag)

        mainViewModel.updateAction.bind { [weak self] action in
            guard let self else { return }

            switch action {
                case .openSettings(let tab):
                    mainViewModel.openSettingsObserver.onNext(tab)

                case .installUpdate:
                    mainViewModel.openSettingsObserver.onNext(.about)
                    if case .readyToInstall = latestUpdateStatus {
                        // Never interrupt an active focus session without confirmation in Settings -> About.
                        if !pomodoroTimer.hasActiveSession {
                            autoUpdater.installReadyUpdate()
                        }
                    } else if pomodoroTimer.hasActiveSession {
                        autoUpdater.downloadUpdate()
                    } else {
                        autoUpdater.downloadAndInstall()
                    }

                case .openReleasePage:
                    openWhatsNew()
            }

        }
        .disposed(by: disposeBag)
    }

    /// Evaluates whether the user just upgraded Margin and presents the native
    /// What's New window once without competing with First-Run Onboarding.
    @MainActor
    func presentWhatsNewIfNeeded(isFreshWorkspace: Bool) {
        let decision = WhatsNewPolicy.evaluateLaunch(
            currentVersion: BuildConfig.shortVersion,
            lastSeenVersion: localStorage.lastSeenWhatsNewVersion,
            justUpdatedVersion: autoUpdater.justUpdatedVersion,
            isFreshWorkspace: isFreshWorkspace,
            isTesting: BuildConfig.isTesting,
            isUITesting: BuildConfig.isUITesting,
            isPreview: BuildConfig.isPreview
        )
        switch decision {
        case .skip:
            break
        case .seedCurrentVersionWithoutPresenting(let version):
            localStorage.lastSeenWhatsNewVersion = version
        case .present(let version):
            // Wait briefly for the previous app instance to finish terminating
            // after an in-app update relaunch before ordering the window front.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self else { return }
                self.localStorage.lastSeenWhatsNewVersion = version
                self.showWhatsNew(preferredVersion: version)
            }
        }
    }

    @objc func openWhatsNew() {
        showWhatsNew(preferredVersion: nil)
    }

    func showWhatsNew(preferredVersion: String? = nil) {
        Popover.closeAll()
        let resolved = WhatsNewReleaseResolver.resolve(
            currentVersion: preferredVersion ?? BuildConfig.shortVersion,
            cachedReleaseData: localStorage.cachedReleaseData
        )
        let selected = preferredVersion.flatMap { version in
            resolved.releases.first(where: { $0.version == WhatsNewSemVer.normalized(version) })?.version
        } ?? resolved.selectedVersion

        if let controller = whatsNewWindowController {
            controller.showOrFocus(releases: resolved.releases, selectVersion: selected)
            return
        }

        let controller = WhatsNewWindowController(
            releases: resolved.releases,
            initialVersion: selected,
            appearanceSettings: settingsViewModel
        )
        controller.onAction = { [weak self] action in
            self?.handleWhatsNewAction(action)
        }
        controller.onClose = { [weak self, weak controller] in
            DispatchQueue.main.async {
                guard let self, let controller, self.whatsNewWindowController === controller,
                      controller.window?.isVisible != true else { return }
                self.whatsNewWindowController = nil
            }
        }
        whatsNewWindowController = controller
        controller.showOrFocus(releases: resolved.releases, selectVersion: selected)
    }

    private func handleWhatsNewAction(_ action: WhatsNewAction) {
        switch action {
        case .openAppearanceSettings:
            openSettingsWindow(tab: .appearance)
        case .openEdgeDockSettings:
            openSettingsWindow(tab: .edgeDock)
        case .openCalendarSettings:
            openSettingsWindow(tab: .calendars)
        case .openAgentSettings:
            openSettingsWindow(tab: .agentIntegration)
        case .openAboutSettings:
            openSettingsWindow(tab: .about)
        case .openWorkspace:
            whatsNewWindowController?.dismiss()
            openWorkspaceWindow()
        case .openQuickCapture:
            whatsNewWindowController?.dismiss()
            edgeDockController?.openQuickCapture()
        case .openReleaseURL(let url):
            workspace.open(url)
        }
    }

    private func setUpSettings() {

        mainViewModel.openSettings
            .bind { [weak self] tab, _ in
                // Settings is a real window of its own. Close any transient
                // calendar/popover before it appears so it never lingers on top
                // of (or behind) the Settings window.
                Popover.closeAll()
                self?.openSettingsWindow(tab: tab)
            }
            .disposed(by: disposeBag)
    }

    private func openSettingsWindow(tab: SettingsTab) {
        let controller = settingsWindowController ?? makeSettingsWindowController()
        controller.show(tab: tab)
    }

    private func makeSettingsWindowController() -> SettingsWindowController {
        let viewController = SettingsViewController(
            settingsViewModel: settingsViewModel,
            calendarsViewModel: calendarListViewModel,
            notificationCenter: notificationCenter,
            autoUpdater: autoUpdater,
            agentIntegration: agentIntegration,
            agentChatCoordinator: agentChatCoordinator,
            calendarMirror: calendarMirror,
            onboarding: onboardingWiring,
            isFocusSessionActive: pomodoroTimer.state.map(\.hasSession).distinctUntilChanged(),
            additionalRevealWindows: { [weak self] in
                guard let self, self.isWorkspaceWindowLoaded,
                      let window = self.workspaceWindowController.window, window.isVisible else { return [] }
                return [window]
            },
            onOpenWorkspaceGuide: { [weak self] in self?.openWorkspaceGuideFromSettings() },
            onOpenRetroactiveLog: { [weak self] in self?.openRetroactiveFocusSheet() },
            onShowWhatsNew: { [weak self] in self?.openWhatsNew() }
        )
        let controller = SettingsWindowController(contentViewController: viewController)
        controller.onClose = { [weak self, weak controller] in
            DispatchQueue.main.async {
                guard let self, let controller, self.settingsWindowController === controller,
                      controller.visibleWindow == nil else { return }
                self.settingsWindowController = nil
            }
        }
        settingsWindowController = controller
        return controller
    }

    private func openWorkspaceGuideFromSettings() {
        guard let wiring = onboardingWiring else { return }
        settingsWindowController?.dismissForWorkspaceGuide()
        // The Settings button has finished tracking its click and AppKit has
        // processed the window's order-out before focus moves to Workspace.
        DispatchQueue.main.async { [weak wiring] in wiring?.start() }
    }

    @objc func terminate() {
        launchServices.terminate()
    }

    func terminateFromMenu() {
        terminate()
    }

    @objc func openSettings() {
        mainViewModel.openSettingsObserver.onNext(.general)
    }

    @objc private func openAboutSettings() {
        mainViewModel.openSettingsObserver.onNext(.about)
    }

    private func openSettingsFromWorkspace() {
        switch latestUpdateStatus {
        case .newVersion, .downloading, .readyToInstall:
            mainViewModel.openSettingsObserver.onNext(.about)
        case .initial, .fetching:
            mainViewModel.openSettingsObserver.onNext(.general)
        }
    }

    private func handleUpdateStatusChange(_ status: UpdateStatus) {
        latestUpdateStatus = status

        switch status {
        case .newVersion(let version):
            statusBarUpdateMenuItem.title = Strings.AutoUpdate.menuUpdateAvailable(version)
            statusBarUpdateMenuItem.isHidden = false
            statusBarUpdateSeparator.isHidden = false
        case .readyToInstall(let version):
            statusBarUpdateMenuItem.title = Strings.AutoUpdate.menuRestartToUpdate(version)
            statusBarUpdateMenuItem.isHidden = false
            statusBarUpdateSeparator.isHidden = false
        case .initial, .fetching, .downloading:
            statusBarUpdateMenuItem.isHidden = true
            statusBarUpdateSeparator.isHidden = true
        }

        if isWorkspaceWindowLoaded {
            applyWorkspaceUpdateBadge(to: workspaceWindowController, status: status)
        }
    }

    private func applyWorkspaceUpdateBadge(to controller: WorkspaceWindowController, status: UpdateStatus) {
        switch status {
        case .newVersion(let version):
            controller.setUpdateBadge(style: .available, tooltip: Strings.AutoUpdate.newVersion(version))
        case .downloading(let version):
            controller.setUpdateBadge(style: .available, tooltip: Strings.AutoUpdate.downloading(version))
        case .readyToInstall(let version):
            controller.setUpdateBadge(style: .ready, tooltip: Strings.AutoUpdate.readyToRestart(version))
        case .initial, .fetching:
            controller.setUpdateBadge(style: .none)
        }
    }

    private func openEventEditor(at startDate: Date, editingEvent: EventModel? = nil, title: String? = nil) {

        let viewModel = EventEditorViewModel(
            startDate: startDate,
            dateProvider: dateProvider,
            calendarService: calendarService,
            settings: settingsViewModel,
            scheduler: MainScheduler.instance,
            editingEvent: editingEvent
        )
        if let title { viewModel.title = title }
        let viewController = EventEditorViewController(viewModel: viewModel)

        viewController.isResizable = false
        viewController.delegate = viewModel

        viewModel.onCloseConfirmed = { [weak viewController] in
            viewController?.closeWindow()
        }

        viewController.presentWindow()
    }

    @objc private func openReminderEditor(_ sender: NSMenuItem? = nil) {

        let dateComponents = sender?.representedObject as? DateComponents
        let dueDate = mainViewModel.dateForNewReminder(adding: dateComponents)

        openReminderEditor(at: dueDate)
    }

    private func openReminderEditor(at dueDate: Date, editingEvent: EventModel? = nil, title: String? = nil) {

        let viewModel = ReminderEditorViewModel(
            dueDate: dueDate,
            calendarService: calendarService,
            scheduler: MainScheduler.instance,
            editingEvent: editingEvent
        )
        if let title { viewModel.title = title }
        let viewController = ReminderEditorViewController(viewModel: viewModel)

        viewController.isResizable = false
        viewController.delegate = viewModel

        viewModel.onCloseConfirmed = { [weak viewController] in
            viewController?.closeWindow()
        }

        viewController.presentWindow()
    }

    private func setUpAndShow(_ popover: Popover, from button: NSStatusBarButton) {

        popover.contentViewController = self
        popover.delegate = self

        mainViewModel.pinnedObservable
            .map { $0 ? .permanent : .transient }
            .bind(to: popover.rx.behavior)
            .disposed(by: popoverDisposeBag)

        popover.show(
            from: button,
            // make sure the popover is anchored correctly when clicking
            // the menu bar button on an inactive screen (macOS < 26)
            delay: .milliseconds(1)
        )
    }

    override func viewDidLayout() {
        super.viewDidLayout()

        heightConstraint?.constant = contentSize.height
    }

    private var contentSize: CGSize {
        var size = view.frame.size
        size.height = ceil(mainStackView.frame.height + Constants.MainStackView.margin)
        return size
    }

    private let mainStatusItemClickHandler = StatusItemClickHandler()

    private func setUpMainStatusItem() {

        guard let statusBarButton = mainStatusItem.button else { return }

        let clickHandler = mainStatusItemClickHandler

        let trackingView = TrackingView()
        trackingView.add(to: statusBarButton)

        let mouseEntered = trackingView.mouseEntered.withLatestFrom(settingsViewModel.openOnHover).matching(true).void()

        Observable.merge(clickHandler.leftClick, mouseEntered)
            .flatMapFirst { [weak self] _ -> Observable<Void> in
                guard let self else { return .empty() }

                let popover = Popover()
                setUpAndShow(popover, from: statusBarButton)

                let close = clickHandler.leftClick.bind {
                    Popover.closeAll()
                }

                return popover.rx.deallocated.do(onDispose: { close.dispose() })
            }
            .bind { [weak self] in
                self?.popoverDisposeBag = DisposeBag()
            }
            .disposed(by: disposeBag)

        let menu = TrackedMenu()

        statusBarUpdateMenuItem.target = self
        statusBarUpdateMenuItem.action = #selector(openAboutSettings)
        statusBarUpdateMenuItem.isHidden = true
        statusBarUpdateSeparator.isHidden = true
        menu.addItem(statusBarUpdateMenuItem)
        menu.addItem(statusBarUpdateSeparator)
        statusBarDesktopStickyItem.target = self
        statusBarDesktopStickyItem.action = #selector(toggleDesktopStickyFromMenu)
        statusBarDesktopStickyItem.state = localStorage.desktopStickyEnabled ? .on : .off
        menu.addItem(statusBarDesktopStickyItem)
        let logFocusItem = NSMenuItem(
            title: Strings.FocusEngine.retroactiveLogTitle,
            action: #selector(openRetroactiveFocusSheet),
            keyEquivalent: ""
        )
        logFocusItem.target = self
        menu.addItem(logFocusItem)
        menu.addItem(.separator())
        menu.addItem(withTitle: Strings.WhatsNew.menuTitle, action: #selector(openWhatsNew), keyEquivalent: "").target = self
        menu.addItem(withTitle: Strings.Settings.title, action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: Strings.quit, action: #selector(terminate), keyEquivalent: "q").target = self

        clickHandler.rightClick.bind {
            menu.show(in: statusBarButton)
        }
        .disposed(by: disposeBag)

        clickHandler.add(to: statusBarButton)

        statusItemViewModel.image
            .bind(to: statusBarButton.rx.image)
            .disposed(by: disposeBag)

        statusItemViewModel.isVisible
            .bind(to: mainStatusItem.rx.isVisible)
            .disposed(by: disposeBag)
    }

    private let eventStatusItemClickHandler = StatusItemClickHandler()
    private let reminderStatusItemClickHandler = StatusItemClickHandler()

    private func setUpEventStatusItems() {
        setUpEventStatusItem(item: eventStatusItem, view: nextEventView, viewModel: nextEventViewModel, clickHandler: eventStatusItemClickHandler)
        setUpEventStatusItem(item: reminderStatusItem, view: nextReminderView, viewModel: nextReminderViewModel, clickHandler: reminderStatusItemClickHandler)
    }

    private func setUpEventStatusItem(item: NSStatusItem, view: NextEventView, viewModel: NextEventViewModel, clickHandler: StatusItemClickHandler) {
        guard
            let statusBarButton = item.button
        else { return }

        let visibleViewUpdated = viewModel.isVisible
            .distinctUntilChanged()
            .flatMapLatest { visible -> Observable<Void> in
                visible ? view.viewUpdated : .empty()
            }
            .share()

        visibleViewUpdated
            .map(true)
            .bind(to: statusBarButton.rx.needsDisplay)
            .disposed(by: disposeBag)

        visibleViewUpdated
            .flatMapLatest {
                // this will produce a value for each screen
                statusBarButton.rx.observe(\.effectiveAppearance)
            }
            .map(view.asImage)
            .bind(to: statusBarButton.rx.image)
            .disposed(by: disposeBag)

        viewModel.isVisible
            .startWith(false)
            .distinctUntilChanged()
            .observe(on: MainScheduler.asyncInstance)
            .bind { showEvent in
                if showEvent {
                    viewModel.restorePreferredPosition()
                    item.isVisible = true
                } else {
                    item.isVisible = false
                }
            }
            .disposed(by: disposeBag)

        clickHandler.leftClick
            .flatMapFirst { _ -> Observable<Void> in
                let vc: NSViewController
                var optimisticLoadTime: DispatchTimeInterval?

                if let vm = viewModel.makeEventListViewModel() {
                    let eventList = EventListView(viewModel: vm)
                    vc = NSViewController()
                    vc.view.addSubview(eventList)
                    eventList.edges(equalTo: vc.view, margins: Constants.NextEvent.EventList.margins)
                    eventList.width(equalTo: Constants.NextEvent.EventList.width)

                } else if let vm = viewModel.makeDetailsViewModel() {
                    vc = EventDetailsViewController(viewModel: vm)
                    optimisticLoadTime = vm.optimisticLoadTime
                } else {
                    return .void()
                }

                let popover = Popover()
                popover.behavior = .transient
                popover.contentViewController = vc

                if let vc = vc as? PopoverDelegate {
                    popover.delegate = vc
                }

                if let optimisticLoadTime {
                    popover.show(from: statusBarButton, delay: optimisticLoadTime)
                } else {
                    popover.show(from: statusBarButton)
                }

                let close = clickHandler.leftClick.bind {
                    vc.view.window?.performClose(nil)
                }

                return popover.rx.deallocated.do(onDispose: { close.dispose() })
            }
            .subscribe()
            .disposed(by: disposeBag)

        clickHandler.rightClick
            .flatMapFirst { _ -> Observable<Void> in
                guard let vm = viewModel.makeContextMenuViewModel() else { return .void() }
                let menu = makeContextMenu(vm)
                menu.show(in: statusBarButton)
                return menu.rx.deallocated
            }
            .subscribe()
            .disposed(by: disposeBag)

        clickHandler.add(to: statusBarButton)
    }

    private func setUpKeyboard() {
        setUpLocalShortcuts()
        setUpGlobalShortcuts()
    }

    private func setUpLocalShortcuts() {

        keyboard.listen(in: self) { [mainViewModel] event, key in

            mainViewModel.keyboardModifiersObserver.onNext(event.modifierFlags)

            if let key, mainViewModel.handleLocalShortcut(key) {
                return .none
            }

            return event
        }
    }

    private func closeModals(completion: @escaping () -> Void) {
        Popover.closeAll()
        TrackedMenu.closeAll {
            completion()
        }
    }

    func openWorkspaceWindow() {
        closeModals { [weak self] in
            self?.workspaceWindowController.showOrFocus()
        }
    }

    func openWorkspaceWindowIfNeeded() {
        guard !isWorkspaceWindowLoaded || !workspaceWindowController.isVisible else { return }
        openWorkspaceWindow()
    }

    /// Dock click / `open -a Margin`: always bring the workspace window to the
    /// front, even when it already exists, minimized, or behind other windows.
    func reopenWorkspaceWindow() {
        closeModals { [weak self] in
            self?.workspaceWindowController.showOrFocus()
        }
    }

    private func setUpGlobalShortcuts() {

        KeyboardShortcuts.onKeyUp(for: .showMainPopover) { [weak self] in
            self?.closeModals {
                self?.workspaceWindowController.toggleWindow()
            }
        }

        KeyboardShortcuts.onKeyUp(for: .newEvent) { [weak self] in
            guard let self else { return }
            openEventEditor(at: dateProvider.now.rounded(toNext: .hour, using: dateProvider))
        }

        KeyboardShortcuts.onKeyUp(for: .newReminder) { [weak self] in
            guard let self else { return }
            openReminderEditor(at: dateProvider.now.rounded(toNext: .hour, using: dateProvider))
        }

        KeyboardShortcuts.onKeyUp(for: .showNextEventPopover) { [weak self] in
            self?.closeModals {
                self?.eventStatusItemClickHandler.leftClick.onNext(())
            }
        }

        KeyboardShortcuts.onKeyUp(for: .showNextEventOptions) { [weak self] in
            self?.closeModals {
                self?.eventStatusItemClickHandler.rightClick.onNext(())
            }
        }

        KeyboardShortcuts.onKeyUp(for: .showNextReminderPopover) { [weak self] in
            self?.closeModals {
                self?.reminderStatusItemClickHandler.leftClick.onNext(())
            }
        }

        KeyboardShortcuts.onKeyUp(for: .showNextReminderOptions) { [weak self] in
            self?.closeModals {
                self?.reminderStatusItemClickHandler.rightClick.onNext(())
            }
        }

        KeyboardShortcuts.onKeyUp(for: .joinNextEvent) { [weak self] in
            self?.nextEventViewModel.openNextEventLink()
        }
    }

    private func setUpDeeplink() {

        let handleColdStart = mainStatusItem.rx.observe(\.button)
            .skipNil()
            .flatMapLatest { $0.rx.observe(\.frame) }
            .debounce(.milliseconds(100), scheduler: MainScheduler.instance)
            .take(1)
            .ignoreElements()
            .asCompletable()

        handleColdStart
            .andThen(deeplink)
            .bind(to: mainViewModel.deeplinkObserver)
            .disposed(by: disposeBag)

        mainViewModel.showMainPopover
            .filter { [weak self] in
                guard let self else { return false }
                return viewIfLoaded?.window == nil && (!isWorkspaceWindowLoaded || !workspaceWindowController.isVisible)
            }
            .bind(to: mainStatusItemClickHandler.leftClick)
            .disposed(by: disposeBag)

    }

    private func setUpYearMonthPicker() {

        let titleMenu = NSMenu()

        let monthPicker = MonthPickerViewController(dateProvider: dateProvider)
        addChild(monthPicker)

        let menuItem = NSMenuItem()
        menuItem.view = monthPicker.view.forAutoLayout()
        titleMenu.items = [menuItem]

        titleLabel.rx.tap
            .withLatestFrom(mainViewModel.selectedDate)
            .bind { [titleLabel] selectedDate in

                titleLabel.isHighlighted = false

                monthPicker.update(with: selectedDate)
                monthPicker.view.layoutSubtreeIfNeeded()

                let centerX = titleLabel.bounds.midX - monthPicker.view.bounds.midX
                let point = CGPoint(x: centerX, y: 0)

                titleMenu.popUp(positioning: nil, at: point, in: titleLabel)
            }
            .disposed(by: disposeBag)

        monthPicker.onSelect = { [mainViewModel] selected in
            mainViewModel.select(year: selected.year, month: selected.month)
        }
    }

    // MARK: - Factories

    private func makeEventListSummary() -> NSView {

        let gatedSummary = isPopoverVisible
            .distinctUntilChanged()
            .flatMapLatest { [eventListViewModel] visible -> Observable<EventListSummary> in
                visible ? eventListViewModel.summary : .empty()
            }

        return EventListSummaryView(summary: gatedSummary, showSummary: settingsViewModel.showEventListSummary)
    }

    private class EventListScrollView: NSScrollView {

        override var scrollerStyle: NSScroller.Style {
            set { super.scrollerStyle = .overlay }
            get { .overlay }
        }

        override var verticalScroller: NSScroller? {
            didSet {
                verticalScroller?.controlSize = .mini
            }
        }
    }

    private func makeUnscheduledListScroll() -> NSScrollView {

        let scrollView = EventListScrollView()

        scrollView.drawsBackground = false
        scrollView.documentView = unscheduledListView
        scrollView.scrollerStyle = .overlay
        scrollView.hasVerticalScroller = true
        scrollView.scrollerInsets.right = -2

        scrollView.contentView.edges(equalTo: scrollView)
        scrollView.contentView.edges(equalTo: unscheduledListView).bottom.priority = .defaultHigh
        scrollView.height(lessThanOrEqualTo: Constants.UnscheduledListView.maxHeight)

        isPopoverVisible
            .distinctUntilChanged()
            .flatMapLatest { [eventListViewModel] visible -> Observable<[EventListItem]> in
                visible ? eventListViewModel.unscheduledItems : .empty()
            }
            .observe(on: MainScheduler.instance)
            .bind { [weak scrollView, unscheduledListView] items in
                scrollView?.isHidden = items.isEmpty
                guard !items.isEmpty else { return }
                unscheduledListView.layoutSubtreeIfNeeded()
                unscheduledListView.scrollTop()
            }
            .disposed(by: disposeBag)

        return scrollView
    }

    private func makeEventListScroll() -> NSScrollView {

        let scrollView = EventListScrollView()

        scrollView.drawsBackground = false
        scrollView.documentView = eventListView
        scrollView.scrollerStyle = .overlay
        scrollView.hasVerticalScroller = true
        scrollView.scrollerInsets.right = -2

        scrollView.contentView.edges(equalTo: scrollView)
        scrollView.contentView.edges(equalTo: eventListView).bottom.priority = .dragThatCanResizeWindow

        isPopoverVisible
            .distinctUntilChanged()
            .flatMapLatest { [eventListViewModel] visible -> Observable<Int> in
                visible ? eventListViewModel.indexToScroll : .empty()
            }
            .bind { [eventListView] index in

            guard scrollView.bounds != .zero else {
                return
            }

            guard index > 0 else {
                eventListView.scrollTop()
                return
            }

            guard let rect = eventListView.childRect(at: index) else { return }

            let desiredY = rect.midY - eventListView.bounds.height + scrollView.bounds.height / 2
            let constrainedOrigin = scrollView.contentView.constrainBoundsRect(
                NSRect(origin: NSPoint(x: 0, y: desiredY), size: scrollView.contentView.bounds.size)
            ).origin

            NSAnimationContext.runAnimationGroup({ context in
                context.duration = MarginMotion.canAnimate(in: scrollView) ? MarginMotion.reflow.duration : 0
                context.timingFunction = MarginMotion.reflow.mediaTiming
                scrollView.contentView.animator().setBoundsOrigin(constrainedOrigin)
            }, completionHandler: { [weak scrollView, weak eventListView] in
                guard let scrollView else { return }
                scrollView.reflectScrolledClipView(scrollView.contentView)
                eventListView?.showVerticalScroller()
            })
        }
        .disposed(by: disposeBag)

        return scrollView
    }

    private func makeHeader() -> NSView {

        titleLabel.font = .systemFont(ofSize: 14, weight: .medium)
        titleLabel.contentTintColor = .headerTextColor
        titleLabel.showsBorderOnlyWhileMouseInside = true
        titleLabel.bezelStyle = .flexiblePush
        titleLabel.cell?.wraps = false

        [prevBtn, resetBtn, nextBtn].forEach { $0.size(equalTo: 22) }

        prevBtn.image = Icons.Calendar.prev
        prevBtn.toolTip = Strings.Tooltips.Navigation.prevMonth

        resetBtn.image = Icons.Calendar.reset.with(scale: .small)
        resetBtn.toolTip = Strings.Tooltips.Navigation.today

        nextBtn.image = Icons.Calendar.next
        nextBtn.toolTip = Strings.Tooltips.Navigation.nextMonth

        setUpYearMonthPicker()

        return NSStackView(views: [
            titleLabel, .spacer, prevBtn, resetBtn, nextBtn
        ])
        .with(spacing: 0)
    }

    private func invitesBtnImage(_ state: NSControl.StateValue) -> NSImage? {

        let sizeConfig = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
        let closedColor = NSImage.SymbolConfiguration(paletteColors: [.systemRed, .textColor])
        let openColor = NSImage.SymbolConfiguration(paletteColors: [.textColor])

        return switch state {
            case .off: Icons.Calendar.invitesClosed.withSymbolConfiguration(sizeConfig.applying(closedColor))
            case .on: Icons.Calendar.invitesOpen.withSymbolConfiguration(sizeConfig.applying(openColor))
            default: nil
        }
    }

    private func makeToolBar() -> NSView {

        [pinBtn, calendarBtn].forEach { $0.size(equalTo: 22) }

        pinBtn.setButtonType(.toggle)
        pinBtn.image = Icons.Calendar.unpinned
        pinBtn.alternateImage = Icons.Calendar.pinned
        pinBtn.toolTip = Strings.Tooltips.Toolbar.stayOpen

        createBtn.image = Icons.Calendar.create.with(scale: .large)
        createBtn.toolTip = Strings.Tooltips.Toolbar.create

        invitesBtn.setButtonType(.toggle)
        invitesBtn.image = invitesBtnImage(.off)
        invitesBtn.alternateImage = invitesBtnImage(.on)
        invitesBtn.toolTip = Strings.Tooltips.Toolbar.invites

        calendarBtn.image = Icons.Calendar.calendar.with(scale: .large)
        calendarBtn.toolTip = Strings.Tooltips.Toolbar.openCalendar

        return NSStackView(views: [pinBtn, createBtn, .spacer, invitesBtn, calendarBtn])
    }

}

private func makeContextMenu(_ viewModel: some ContextMenuViewModel) -> NSMenu {
    ContextMenu(viewModel: viewModel)
}

private enum Constants {

    enum MainStackView {
        static let margin: CGFloat = 8
    }

    enum EventListView {

        static let padding = NSEdgeInsets(
            left: MainStackView.margin / 2,
            bottom: MainStackView.margin / 2,
            right: MainStackView.margin / 2
        )
    }

    enum UnscheduledListView {

        static let maxHeight: CGFloat = 120

        static let padding = NSEdgeInsets(
            left: MainStackView.margin / 2,
            bottom: 0,
            right: MainStackView.margin / 2
        )
    }

    enum NextEvent {

        enum EventList {

            static let width: CGFloat = 200

            static let margins: NSEdgeInsets = .init(
                horizontal: MainStackView.margin / 2,
                vertical: MainStackView.margin
            )
        }
    }
}

// MARK: - Interactive onboarding wiring

extension MainViewController {

    /// Wires the real controls and real business events to the onboarding coordinator.
    /// Called once `onboardingWiring` is set by `AppDelegate`; also safe to call
    /// during `init` (it is a no-op until the wiring exists). Keeps the Workspace
    /// window lazy at launch and attaches hooks when it first materializes.
    func setUpOnboarding() {
        guard let wiring = onboardingWiring, !isOnboardingWired else { return }
        isOnboardingWired = true
        onboarding = wiring

        wiring.renderWorkspaceStarter = { [weak self, weak wiring] step in
            guard let self else { return }
            if step == nil && !self.isWorkspaceWindowLoaded { return }
            let workspace = self.workspaceWindowController
            workspace.onboardingSidebarViewController.showWorkspaceStarterStep(
                step, canContinue: wiring?.workspaceStarterCanContinue ?? false,
                focusHasSession: wiring?.pomodoroGuideHasSession?() ?? false
            )
            workspace.showWorkspaceStarterTarget(step, reviewing: wiring?.workspaceStarterCanContinue ?? false)
        }
        wiring.showWorkspaceStarter = { [weak self, weak wiring] step in
            self?.workspaceWindowController.showWorkspaceStarter(
                step, reviewing: wiring?.workspaceStarterCanContinue ?? false
            )
        }
        wiring.workspaceStarterTaskExists = { [weak self] id in
            guard let self, self.isWorkspaceWindowLoaded else { return true }
            return self.workspaceWindowController.viewModel.hasWorkspaceGuideTask(id)
        }
        wiring.workspaceStarterBlockExists = { [weak self] id in
            guard let self, self.isWorkspaceWindowLoaded else { return true }
            return self.workspaceWindowController.viewModel.hasWorkspaceGuideBlock(id)
        }

        if isWorkspaceWindowLoaded {
            attachOnboarding(wiring, to: workspaceWindowController)
        }
    }

    private func attachOnboarding(_ wiring: OnboardingWiring, to workspace: WorkspaceWindowController) {
        workspace.onWorkspaceStarterHidden = { [weak wiring] in wiring?.workspaceDidHide() }
        workspace.onAnalyticsVisibilityChanged = { [weak wiring] visible in
            if visible { wiring?.timeAnalyticsDidOpen() }
        }

        // Real Workspace writes, independent of how the user commits the plan.
        workspace.viewModel.onTimeBlocksScheduled = { [weak wiring] blocks in
            wiring?.timeBlocksWereSaved(blocks)
        }
        workspace.viewModel.onTimeBlockDurationChanged = { [weak wiring] id in
            wiring?.timeBlockDurationDidChange(id)
        }
        workspace.viewModel.onWorkspaceGuideTargetsChanged = { [weak wiring] in wiring?.workspaceStarterTargetsDidChange() }
        let sidebar = workspace.onboardingSidebarViewController
        sidebar.onTaskCaptured = { [weak wiring] task in
            wiring?.taskWasCreated(task)
        }
        sidebar.onBackWorkspaceStarter = { [weak wiring] in wiring?.goBackInWorkspaceStarter() }
        sidebar.onContinueWorkspaceStarter = { [weak wiring] in wiring?.continueWorkspaceStarterReview() }
        sidebar.onExitWorkspaceStarter = { [weak wiring] in wiring?.skipWorkspaceStarter() }
        sidebar.onOpenWorkspaceStarterFocus = { [weak wiring] in wiring?.openFocusForWorkspaceGuide() ?? false }
    }
}

extension MainViewController: PopoverDelegate {

    func popoverWillShow() {
        isPopoverVisible.onNext(true)
    }

    func popoverDidShow() {
        isPopoverVisible.onNext(true)
    }

    func popoverDidClose() {
        isPopoverVisible.onNext(false)
    }
}

private extension NSMenu {

    func show(in view: NSView) {

        Popover.closeAll()

        guard let screen = view.window?.screen else { return }

        let offsetY = !screen.hasNotch ? view.frame.height + 7 : 0

        DispatchQueue.main.async {
            // this is a blocking operation
            self.popUp(positioning: nil, at: .init(x: 0, y: offsetY), in: view)
        }
    }
}

private class HeaderTitleButton: TitleButton {

    override var intrinsicContentSize: NSSize {
        var size = super.intrinsicContentSize
        size.width -= 12 // remove default padding
        return size
    }
}
