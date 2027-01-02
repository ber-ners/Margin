//
//  AppKitLoopPreventionTests.swift
//  CalendrTests
//
//  Focused regression tests for AppKit layout oscillation prevention,
//  MotionRunner non-finite duration & display clock pruning,
//  WallTimeScheduler periodic timer reuse, NextEventViewModel event-driven
//  scheduling, UpdateProgressView occlusion/miniaturization pausing,
//  Workspace overflow quantization & visibility gating, EventViewModel
//  visibility gating, DesktopSticky occlusion deferral, and AppResignFocus.
//

import AppKit
import Foundation
import RxSwift
import Testing
@testable import Calendr

@Suite(.serialized)
struct AppKitLoopPreventionTests {

    // MARK: - 1. EventDetailsViewController layout convergence

    private final class CountingEventDetailsViewController: EventDetailsViewController {
        var layoutPassCount = 0
        var recordedWidths: [CGFloat] = []

        override func viewDidLayout() {
            layoutPassCount += 1
            super.viewDidLayout()
            recordedWidths.append(view.bounds.width)
        }
    }

    @Test @MainActor func eventDetailsViewController_tallMultiLineNotes_convergesWithoutWidthHeightOscillation() {
        let dateProvider = MockDateProvider()
        let longNotes = (1...30).map {
            "Agenda item \($0): Discuss architecture boundaries, AppKit layout convergence, and deterministic popover sizing."
        }.joined(separator: "\n")

        let event = EventModel.make(
            title: "Architecture Review",
            notes: longNotes
        )
        let vm = EventDetailsViewModel(
            source: .calendar,
            event: event,
            dateProvider: dateProvider,
            calendarService: MockCalendarServiceProvider(),
            geocoder: MockGeocodeServiceProvider(),
            weatherService: MockWeatherServiceProvider(),
            workspace: MockWorkspaceServiceProvider(),
            networkProvider: MockNetworkServiceProvider(),
            localStorage: MockLocalStorageProvider(),
            clipboard: MockClipboardProvider(),
            settings: MockEventSettings(),
            isShowingObserver: .dummy(),
            callback: .dummy(),
            scheduler: MainScheduler.instance
        )

        let vc = CountingEventDetailsViewController(viewModel: vm, textScale: 1.0)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 250, height: 100),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        let container = NSView()
        container.addSubview(vc.view.forAutoLayout())
        container.edges(equalTo: vc.view)
        window.contentView = container
        window.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        window.orderBack(nil)
        defer { window.orderOut(nil) }

        for _ in 0..<8 {
            window.layoutIfNeeded()
        }

        // Must converge in a small finite number of layout passes (never oscillating).
        #expect(vc.layoutPassCount > 0)
        #expect(vc.layoutPassCount <= 5)

        // Width progression must be monotonically non-decreasing (no width<->height bounce).
        for idx in 1..<vc.recordedWidths.count {
            #expect(vc.recordedWidths[idx] + 0.5 >= vc.recordedWidths[idx - 1])
        }

        // Subsequent explicit layout passes should not trigger additional constraint churn.
        let settledCount = vc.layoutPassCount
        window.layoutIfNeeded()
        window.layoutIfNeeded()
        #expect(vc.layoutPassCount == settledCount)
    }

    @Test @MainActor func eventDetailsViewController_emptyNotes_doesNotActivateDetachedTextViewConstraints() {
        let vm = EventDetailsViewModel(
            source: .calendar,
            event: EventModel.make(title: "Quick Sync", notes: nil),
            dateProvider: MockDateProvider(),
            calendarService: MockCalendarServiceProvider(),
            geocoder: MockGeocodeServiceProvider(),
            weatherService: MockWeatherServiceProvider(),
            workspace: MockWorkspaceServiceProvider(),
            networkProvider: MockNetworkServiceProvider(),
            localStorage: MockLocalStorageProvider(),
            clipboard: MockClipboardProvider(),
            settings: MockEventSettings(),
            isShowingObserver: .dummy(),
            callback: .dummy(),
            scheduler: MainScheduler.instance
        )

        let vc = CountingEventDetailsViewController(viewModel: vm, textScale: 1.0)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 250, height: 100),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = vc.view
        window.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        window.orderBack(nil)
        defer { window.orderOut(nil) }

        window.layoutIfNeeded()
        window.layoutIfNeeded()

        #expect(vc.layoutPassCount <= 3)
        // Detached NSTextViews must not be mounted in the hierarchy.
        func findTextViews(in view: NSView) -> [NSTextView] {
            var found: [NSTextView] = []
            if let tv = view as? NSTextView { found.append(tv) }
            for sub in view.subviews { found.append(contentsOf: findTextViews(in: sub)) }
            return found
        }
        #expect(findTextViews(in: vc.view).isEmpty)
    }

    // MARK: - 2. MotionRunner non-finite duration & MotionDisplayClock safety

    @Test @MainActor func motionRunner_nonFiniteDurations_completeImmediatelyAndKeepClockIdle() {
        let clock = MotionDisplayClock()
        let runner = MotionRunner(clock: clock, reduceMotionProvider: { false })
        defer { runner.cancelAll() }

        for badDuration in [TimeInterval.nan, .infinity, -.infinity, 0, -0.5] {
            var finalValue: CGFloat = -1
            var completions = 0

            runner.run(
                "bad",
                timing: .init(duration: badDuration, curve: .linear),
                update: { finalValue = $0 },
                completion: { completions += 1 }
            )

            #expect(finalValue == 1)
            #expect(completions == 1)
            #expect(!runner.isAnimating("bad"))
            #expect(!clock.isRunning)
            #expect(clock.activeClientCount == 0)
        }
    }

    @Test @MainActor func motionDisplayClock_prunesDeadClientsAndSupportsOffMainUnregister() async throws {
        let clock = MotionDisplayClock()
        let deadOwner = NSObject()
        let deadID = ObjectIdentifier(deadOwner)
        clock.register(id: deadID) { _ in
            false
        }
        #expect(clock.isRunning)
        #expect(clock.activeClientCount == 1)

        clock.tickOnceForTesting()
        #expect(!clock.isRunning)
        #expect(clock.activeClientCount == 0)

        // Verify off-main-thread unregister safely bounces to main and stops the clock.
        let bgOwner = NSObject()
        let bgID = ObjectIdentifier(bgOwner)
        let token = clock.register(id: bgID) { _ in true }
        #expect(clock.isRunning)

        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                clock.unregister(id: bgID, token: token)
                DispatchQueue.main.async {
                    continuation.resume()
                }
            }
        }

        #expect(!clock.isRunning)
        #expect(clock.activeClientCount == 0)
    }

    // MARK: - 3. WallTimeScheduler repeating DispatchSourceTimer

    private final class SpyWallTimeScheduler: WallTimeScheduler {
        var scheduleRelativeCalls = 0
        var schedulePeriodicCalls = 0

        override func scheduleRelative<StateType>(
            _ state: StateType,
            dueTime: RxTimeInterval,
            action: @escaping (StateType) -> Disposable
        ) -> Disposable {
            scheduleRelativeCalls += 1
            return super.scheduleRelative(state, dueTime: dueTime, action: action)
        }

        override func schedulePeriodic<StateType>(
            _ state: StateType,
            startAfter: RxTimeInterval,
            period: RxTimeInterval,
            action: @escaping (StateType) -> StateType
        ) -> Disposable {
            schedulePeriodicCalls += 1
            return super.schedulePeriodic(state, startAfter: startAfter, period: period, action: action)
        }
    }

    @Test @MainActor func wallTimeScheduler_repeatsWithSinglePeriodicTimerWithoutRecursiveScheduleRelative() async {
        let spy = SpyWallTimeScheduler()
        var ticks: [Int] = []
        let done = expectation(description: "Three periodic WallTimeScheduler ticks")

        let disposable = Observable<Int>
            .interval(.milliseconds(15), scheduler: spy)
            .take(3)
            .subscribe(onNext: { value in
                ticks.append(value)
                if ticks.count == 3 {
                    done.fulfill()
                }
            })
        defer { disposable.dispose() }

        await fulfillment(of: [done])

        #expect(ticks == [0, 1, 2])
        #expect(spy.schedulePeriodicCalls == 1)
        #expect(spy.scheduleRelativeCalls == 0)
    }

    // MARK: - 4. NextEventViewModel event-driven scheduling (no 1 Hz idle polling)

    private final class CountingScheduler: SchedulerType {
        private let base: HistoricalScheduler
        var scheduleRelativeCalls = 0
        var schedulePeriodicCalls = 0

        init(base: HistoricalScheduler) {
            self.base = base
        }

        var now: RxTime { base.now }

        func schedule<StateType>(_ state: StateType, action: @escaping (StateType) -> Disposable) -> Disposable {
            base.schedule(state, action: action)
        }

        func scheduleRelative<StateType>(
            _ state: StateType,
            dueTime: RxTimeInterval,
            action: @escaping (StateType) -> Disposable
        ) -> Disposable {
            scheduleRelativeCalls += 1
            return base.scheduleRelative(state, dueTime: dueTime, action: action)
        }

        func schedulePeriodic<StateType>(
            _ state: StateType,
            startAfter: RxTimeInterval,
            period: RxTimeInterval,
            action: @escaping (StateType) -> StateType
        ) -> Disposable {
            schedulePeriodicCalls += 1
            return base.schedulePeriodic(state, startAfter: startAfter, period: period, action: action)
        }
    }

    @Test func nextEventViewModel_doesNotPollEverySecondWhenNoTransitionIsImminent() {
        let bag = DisposeBag()
        let dateProvider = MockDateProvider()
        dateProvider.m_calendar.locale = Locale(identifier: "en_US")
        let baseScheduler = HistoricalScheduler(initialClock: dateProvider.now)
        let countingScheduler = CountingScheduler(base: baseScheduler)
        let calendarService = MockCalendarServiceProvider()
        let settings = MockNextEventSettings()
        settings.eventStatusItemCheckRangeObserver.onNext(1) // 1 hour window
        settings.toggleEventStatusItemFlashing.onNext(false)
        settings.toggleEventStatusItemSound.onNext(false)

        let vm = NextEventViewModel(
            type: .event,
            localStorage: MockLocalStorageProvider(),
            clipboard: .shared,
            soundPlayer: MockSoundProvider(),
            settings: settings,
            nextEventCalendars: BehaviorSubject(value: []),
            dateProvider: dateProvider,
            calendarService: calendarService,
            geocoder: MockGeocodeServiceProvider(),
            weatherService: MockWeatherServiceProvider(),
            workspace: MockWorkspaceServiceProvider(),
            networkProvider: MockNetworkServiceProvider(),
            screenProvider: MockScreenProvider(),
            isShowingDetailsModal: BehaviorSubject(value: false),
            scheduler: countingScheduler
        )

        var hasEvent: Bool?
        vm.hasEvent.bind { hasEvent = $0 }.disposed(by: bag)

        let eventStart = dateProvider.now.addingTimeInterval(3 * 3600) // 3 hours away (2 hours until checkRange)
        calendarService.changeEvents([
            .make(start: eventStart, end: eventStart.addingTimeInterval(3600), title: "Later Meeting")
        ])

        #expect(hasEvent == false)
        let callsAfterSetup = countingScheduler.scheduleRelativeCalls

        // Advance 30 minutes while event is still outside hoursToCheck -> ZERO 1 Hz polling!
        dateProvider.now.addTimeInterval(1800)
        baseScheduler.advance(.seconds(1800))

        #expect(hasEvent == false)
        #expect(countingScheduler.schedulePeriodicCalls == 0)
        #expect(countingScheduler.scheduleRelativeCalls == callsAfterSetup)

        // Advance the remaining 90 minutes to enter the 1-hour check window -> transitions cleanly!
        dateProvider.now.addTimeInterval(5400)
        baseScheduler.advance(.seconds(5400))

        #expect(hasEvent == true)
        #expect(countingScheduler.schedulePeriodicCalls == 0)
    }

    // MARK: - 5. EventViewModel visibility gating & progress quantization

    @Test func eventViewModel_visibilityGatingStopsTimersWhenHiddenAndQuantizesProgress() {
        let bag = DisposeBag()
        let dateProvider = MockDateProvider()
        dateProvider.now = .make(year: 2021, month: 1, day: 1, hour: 10, minute: 0, second: 0)
        let baseScheduler = HistoricalScheduler(initialClock: dateProvider.now)
        let countingScheduler = CountingScheduler(base: baseScheduler)
        let visibility = BehaviorSubject<Bool>(value: false)

        let vm = EventViewModel(
            source: .calendar,
            event: .make(
                start: .make(year: 2021, month: 1, day: 1, hour: 10, minute: 0, second: 0),
                end: .make(year: 2021, month: 1, day: 1, hour: 11, minute: 0, second: 0)
            ),
            dateProvider: dateProvider,
            calendarService: MockCalendarServiceProvider(),
            geocoder: MockGeocodeServiceProvider(),
            weatherService: MockWeatherServiceProvider(),
            workspace: MockWorkspaceServiceProvider(),
            networkProvider: MockNetworkServiceProvider(),
            localStorage: MockLocalStorageProvider(),
            clipboard: .shared,
            settings: MockEventSettings(),
            isShowingDetailsModal: .dummy(),
            callback: .dummy(),
            isTodaySelected: true,
            scheduler: countingScheduler,
            isVisible: visibility
        )

        var emissions: [CGFloat?] = []
        vm.progress.bind { emissions.append($0) }.disposed(by: bag)

        // While hidden, ZERO timers are scheduled!
        dateProvider.now.addTimeInterval(10)
        baseScheduler.advance(.seconds(10))
        #expect(countingScheduler.scheduleRelativeCalls == 0)
        #expect(countingScheduler.schedulePeriodicCalls == 0)

        // Becoming visible emits fresh progress immediately and starts ticking.
        visibility.onNext(true)
        #expect(emissions.last??.isFinite == true)
        let countAfterVisible = emissions.count

        // Small 1s..10s increments (< 0.005 of a 3600s event) are suppressed by quantization.
        for _ in 0..<10 {
            dateProvider.now.addTimeInterval(1)
            baseScheduler.advance(.seconds(1))
        }
        #expect(emissions.count == countAfterVisible)

        // Crossing >= 0.005 (18s of a 3600s event) emits a fresh progress update.
        dateProvider.now.addTimeInterval(20)
        baseScheduler.advance(.seconds(20))
        #expect(emissions.count > countAfterVisible)

        // Closing again cancels timers cleanly.
        let countBeforeHide = emissions.count
        visibility.onNext(false)
        dateProvider.now.addTimeInterval(300)
        baseScheduler.advance(.seconds(300))
        #expect(emissions.count == countBeforeHide)
    }

    // MARK: - 6. UpdateProgressView miniaturization & occlusion pausing

    private final class SimulatedStateWindow: NSWindow {
        var simulatedMiniaturized = false
        var simulatedOcclusionState: NSWindow.OcclusionState = .visible

        override var isMiniaturized: Bool { simulatedMiniaturized }
        override var occlusionState: NSWindow.OcclusionState { simulatedOcclusionState }
    }

    @Test @MainActor func updateProgressViews_pauseLoopAnimationsWhenMiniaturizedOrOccluded() {
        let banner = UpdateProgressBannerView(reduceMotionProvider: { false })
        let indicator = UpdateSidebarIndicatorView(reduceMotionProvider: { false })

        let window = SimulatedStateWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 140),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 460, height: 140))
        banner.translatesAutoresizingMaskIntoConstraints = false
        indicator.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(banner)
        container.addSubview(indicator)
        NSLayoutConstraint.activate([
            banner.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            banner.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            banner.topAnchor.constraint(equalTo: container.topAnchor),
            indicator.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            indicator.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
        window.contentView = container
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        container.layoutSubtreeIfNeeded()

        banner.update(state: .checking, animated: false)
        indicator.update(state: .checking, animated: false)
        container.layoutSubtreeIfNeeded()

        #expect(banner.hasActiveLoopAnimations)
        #expect(indicator.hasActiveLoopAnimation)

        // Miniaturizing pauses both infinite Core Animation loops.
        window.simulatedMiniaturized = true
        NotificationCenter.default.post(name: NSWindow.didMiniaturizeNotification, object: window)
        #expect(!banner.hasActiveLoopAnimations)
        #expect(!indicator.hasActiveLoopAnimation)

        // Deminiaturizing resumes both loops.
        window.simulatedMiniaturized = false
        NotificationCenter.default.post(name: NSWindow.didDeminiaturizeNotification, object: window)
        #expect(banner.hasActiveLoopAnimations)
        #expect(indicator.hasActiveLoopAnimation)

        // Occluding (e.g. ⌘H or Space switch) pauses both loops.
        window.simulatedOcclusionState = []
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
        #expect(!banner.hasActiveLoopAnimations)
        #expect(!indicator.hasActiveLoopAnimation)

        // Becoming visible again resumes both loops.
        window.simulatedOcclusionState = .visible
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
        #expect(banner.hasActiveLoopAnimations)
        #expect(indicator.hasActiveLoopAnimation)
    }

    // MARK: - 7. Workspace overflow quantization & calendar visibility gating

    private final class ManualPomodoroScheduler: PomodoroScheduling {
        func schedule(interval: TimeInterval, repeats: Bool, with fire: @escaping (Timer) -> Void) -> Timer {
            Timer(timeInterval: interval, repeats: repeats, block: fire)
        }
    }

    @Test @MainActor func workspaceViewModel_quantizesPomodoroOverflowTo30SecondSteps() throws {
        let baseNow = Date.make(year: 2026, month: 12, day: 25, hour: 10, minute: 0, timeZone: .utc)
        let dateProvider = MockDateProvider(calendar: .gregorian.with(timeZone: .utc), now: baseNow)
        let store = try LocalWorkspaceStore(database: LocalDatabase(path: ":memory:"), now: { dateProvider.now })
        let focus = FocusStore(store: store, scheduler: ConcurrentMainScheduler.instance)
        let suite = "AppKitLoopPreventionTests.overflow.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let notifications = NotificationCenter()

        let timer = PomodoroTimer(
            recorder: focus,
            focusDuration: 300,
            engineSettings: PomodoroEngineSettings(autoStartBreak: false, overflowEnabled: true),
            now: { dateProvider.now },
            defaults: defaults,
            notificationCenter: notifications,
            workspaceNotificationCenter: notifications,
            timerScheduler: ManualPomodoroScheduler()
        )
        let vm = WorkspaceViewModel(
            dataProvider: InMemoryWorkspaceDataProvider(),
            dateProvider: dateProvider,
            scheduler: ConcurrentMainScheduler.instance,
            focusStore: focus,
            pomodoroTimer: timer
        )

        var presentationCount = 0
        let bag = DisposeBag()
        vm.calendarPresentation.subscribe(onNext: { _ in presentationCount += 1 }).disposed(by: bag)

        timer.start(taskTitle: "Deep Work")
        // Enter overflow right at 300s (0s overflow).
        dateProvider.now = baseNow.addingTimeInterval(300)
        timer.tick()
        let countAtOverflowStart = presentationCount

        // Intermediate 1s..29s overflow ticks must NOT emit calendarPresentation redraws.
        for offset in 1...29 {
            dateProvider.now = baseNow.addingTimeInterval(TimeInterval(300 + offset))
            timer.tick()
        }
        #expect(presentationCount == countAtOverflowStart)

        // Crossing 30s overflow emits exactly ONE quantized update.
        dateProvider.now = baseNow.addingTimeInterval(330)
        timer.tick()
        #expect(presentationCount == countAtOverflowStart + 1)
    }

    @Test @MainActor func workspaceCalendarViewController_defersPresentationsWhileHiddenAndFlushesOnVisible() {
        let dateProvider = MockDateProvider(calendar: .gregorian.with(timeZone: .utc))
        let vm = WorkspaceViewModel(
            dataProvider: InMemoryWorkspaceDataProvider(),
            dateProvider: dateProvider,
            scheduler: ConcurrentMainScheduler.instance
        )
        let vc = WorkspaceCalendarViewController(viewModel: vm)
        _ = vc.view

        let initialApplied = vc.appliedPresentationCountForTesting
        #expect(initialApplied >= 1)

        // Hide via pane switch -> navigation mutations are deferred.
        vc.setPaneVisible(false)
        vm.nextPeriod()
        vm.nextPeriod()
        #expect(vc.appliedPresentationCountForTesting == initialApplied)

        // Becoming visible flushes the latest pending presentation once.
        vc.setPaneVisible(true)
        #expect(vc.appliedPresentationCountForTesting == initialApplied + 1)

        // Hide via host window occlusion -> navigation mutations are deferred.
        let beforeOcclude = vc.appliedPresentationCountForTesting
        vc.setHostWindowVisible(false)
        vm.previousPeriod()
        #expect(vc.appliedPresentationCountForTesting == beforeOcclude)

        vc.setHostWindowVisible(true)
        #expect(vc.appliedPresentationCountForTesting == beforeOcclude + 1)
    }

    // MARK: - 8. DesktopStickyController occlusion deferral

    @Test @MainActor func desktopStickyController_defersSnapshotWhileOccludedAndFlushesWhenVisible() throws {
        let baseNow = Date.make(year: 2026, month: 12, day: 25, hour: 10, minute: 30, timeZone: .utc)
        let dateProvider = MockDateProvider(calendar: .gregorian.with(timeZone: .utc), now: baseNow)
        let store = try LocalWorkspaceStore(database: LocalDatabase(path: ":memory:"), now: { dateProvider.now })
        let focus = FocusStore(store: store, scheduler: ConcurrentMainScheduler.instance)
        let provider = InMemoryWorkspaceDataProvider()
        let localStorage = MockLocalStorageProvider()
        localStorage.desktopStickyEnabled = true
        let notifications = NotificationCenter()

        let suite = "AppKitLoopPreventionTests.sticky.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let timer = PomodoroTimer(
            recorder: focus,
            focusDuration: 1500,
            now: { dateProvider.now },
            defaults: defaults,
            notificationCenter: notifications,
            workspaceNotificationCenter: notifications,
            timerScheduler: ManualPomodoroScheduler()
        )
        let settingsVM = SettingsViewModel(
            autoLauncher: MockAutoLauncher(),
            autoUpdater: MockAutoUpdater(),
            dateProvider: dateProvider,
            workspace: MockWorkspaceServiceProvider(),
            localStorage: localStorage,
            notificationCenter: notifications,
            scheduler: ConcurrentMainScheduler.instance
        )

        var simulatedVisible = true
        let controller = DesktopStickyController(
            dataProvider: provider,
            focusStore: focus,
            pomodoroTimer: timer,
            dateProvider: dateProvider,
            settingsViewModel: settingsVM,
            localStorage: localStorage,
            notificationCenter: notifications,
            scheduler: ConcurrentMainScheduler.instance,
            isPanelVisibleProvider: { _ in simulatedVisible }
        )
        defer { controller.stop() }

        let panel = try #require(controller.stickyPanelForTesting)
        let contentView = try #require(controller.stickyContentViewForTesting)
        let initialApplyCount = contentView.appliedSnapshotCountForTesting
        #expect(initialApplyCount >= 1)

        // Simulate window becoming occluded.
        simulatedVisible = false
        notifications.post(name: NSWindow.didChangeOcclusionStateNotification, object: panel)
        #expect(controller.isOccludedForTesting)

        // Mutate workspace data while occluded -> snapshot must be deferred, NOT applied.
        _ = try provider.tryCreateTask(title: "Deferred while occluded", listId: nil, dueDate: baseNow)
        #expect(controller.hasPendingSnapshotForTesting)
        #expect(contentView.appliedSnapshotCountForTesting == initialApplyCount)

        // Restore visibility -> deferred snapshot flushes immediately.
        simulatedVisible = true
        notifications.post(name: NSWindow.didChangeOcclusionStateNotification, object: panel)
        #expect(!controller.isOccludedForTesting)
        #expect(!controller.hasPendingSnapshotForTesting)
        #expect(contentView.appliedSnapshotCountForTesting == initialApplyCount + 1)
    }

    // MARK: - 9. AppResignFocus own-app short-circuit

    @Test @MainActor func appResignFocus_shortCircuitsOwnAppClicksBeforeCGWindowListQuery() {
        let ownWindow = NSWindow()
        #expect(!AppDelegate.shouldInspectWindowForDesktopClick(
            windowNumber: 42,
            eventWindow: ownWindow,
            hasOwnWindow: { _ in false }
        ))
        #expect(!AppDelegate.shouldInspectWindowForDesktopClick(
            windowNumber: 42,
            eventWindow: nil,
            hasOwnWindow: { $0 == 42 }
        ))
        #expect(!AppDelegate.shouldInspectWindowForDesktopClick(
            windowNumber: 0,
            eventWindow: nil,
            hasOwnWindow: { _ in false }
        ))
        #expect(AppDelegate.shouldInspectWindowForDesktopClick(
            windowNumber: 99,
            eventWindow: nil,
            hasOwnWindow: { $0 == 42 }
        ))
    }
}
