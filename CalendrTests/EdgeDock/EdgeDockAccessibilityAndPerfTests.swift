import AppKit
import RxSwift
import Testing
@testable import Calendr

struct EdgeDockAccessibilityAndPerfTests {
    @Test func disabledDashboardDisposesQueriesAndCountdownUntilReenabled() {
        let fixture = DashboardPerformanceFixture(enabled: false)
        fixture.subscribe()
        fixture.service.changeObserver.onNext(())
        fixture.viewModel.refresh()
        fixture.advance(by: 60)
        #expect(fixture.service.queries.isEmpty)
        #expect(fixture.refreshScheduler.activeCountdowns == 0)
        #expect(fixture.latest == nil)

        fixture.settings.enabled.onNext(true)
        fixture.sync()
        #expect(fixture.refreshScheduler.activeCountdowns == 1)
        #expect(fixture.service.queries == [.calendarEvents, .dueReminders, .undatedReminders])
        #expect(fixture.latest?.events.todayEvents.map(\.id) == ["meeting"])

        fixture.service.changeObserver.onNext(())
        fixture.settings.enabled.onNext(false)
        fixture.sync()
        #expect(fixture.service.queries == [.calendarEvents, .dueReminders, .undatedReminders])
        fixture.service.queries.removeAll()
        fixture.viewModel.refresh()
        fixture.advance(by: 60)
        #expect(fixture.service.queries.isEmpty)
        #expect(fixture.refreshScheduler.activeCountdowns == 0)

        // A new consumer while disabled must receive neither a query nor stale dashboard data.
        var lateSnapshot: EdgeDockDashboardSnapshot?
        fixture.viewModel.snapshot.subscribe(onNext: { lateSnapshot = $0 }).disposed(by: fixture.bag)
        fixture.sync()
        #expect(lateSnapshot == nil)

        fixture.settings.enabled.onNext(true)
        fixture.sync()
        #expect(fixture.refreshScheduler.activeCountdowns == 1)
        #expect(fixture.service.queries == [.calendarEvents, .dueReminders, .undatedReminders])
        #expect(lateSnapshot?.tasks.todayReminders.map(\.id) == ["due"])
    }

    @Test func calendarChangeBurstsCoalesceAndManualRefreshRunsImmediately() {
        let fixture = DashboardPerformanceFixture()
        fixture.subscribe()
        fixture.service.queries.removeAll()

        fixture.service.changeObserver.onNext(())
        fixture.advance(by: 0.1)
        fixture.service.changeObserver.onNext(())
        fixture.service.changeObserver.onNext(())
        fixture.advance(by: 0.1)
        #expect(fixture.service.queries.isEmpty)
        fixture.advance(by: 0.06)
        #expect(fixture.service.queries == [.calendarEvents, .dueReminders, .undatedReminders])

        fixture.service.queries.removeAll()
        fixture.service.changeObserver.onNext(())
        fixture.viewModel.refresh()
        fixture.sync()
        #expect(fixture.service.queries == [.calendarEvents, .dueReminders, .undatedReminders])
        fixture.advance(by: 0.2)
        #expect(fixture.service.queries == [.calendarEvents, .dueReminders, .undatedReminders])
    }

    @Test func manualRefreshAcrossMidnightFetchesOnlyTheNewDay() {
        let fixture = DashboardPerformanceFixture()
        fixture.subscribe()
        fixture.service.queries.removeAll()

        fixture.dateProvider.now = .make(year: 2026, month: 12, day: 13, timeZone: .utc)
        fixture.viewModel.refresh()
        fixture.sync()
        #expect(fixture.service.queries == [.calendarEvents, .dueReminders, .undatedReminders])
        #expect(fixture.latest?.date.today == .make(year: 2026, month: 12, day: 13, timeZone: .utc))
        #expect(fixture.latest?.events.todayEvents == [])
    }

    @Test func eventCountdownBecomesCurrentWithoutRequeryingCalendar() {
        let fixture = DashboardPerformanceFixture()
        fixture.subscribe()
        let initialQueries = fixture.service.queries

        #expect(fixture.latest?.events.nextEvent?.id == "meeting")
        #expect(fixture.latest?.events.nextEventCountdownText == "1h")
        #expect(fixture.latest?.events.currentEvent == nil)

        fixture.advance(by: 60)
        #expect(fixture.latest?.events.nextEventCountdownText == "59m")

        fixture.advance(by: 59 * 60)
        #expect(fixture.latest?.events.currentEvent?.id == "meeting")
        #expect(fixture.latest?.events.currentEventProgress == 0)
        #expect(fixture.latest?.events.nextEvent == nil)
        #expect(fixture.service.queries == initialQueries)
    }

    enum AnimationStop: CaseIterable {
        case hide, reset, reduceMotion
    }

    @MainActor @Test func activeSpringStopsImmediately() {
        _ = NSApplication.shared
        let animator = EdgeDockAnimator()
        let panel = BubblePanel()
        defer { animator.reset(panel) }
        let start = EdgeDockSpring.Frame(y: 100, height: 120, tailY: 40)
        let target = EdgeDockSpring.Frame(y: 200, height: 180, tailY: 60)

        for action in AnimationStop.allCases {
            animator.setReduceMotion(false)
            if action == .hide {
                animator.show(panel, at: CGRect(x: -1024, y: 100, width: 300, height: 120), animated: false)
                #expect(panel.isVisible)
            }
            animator.animateBubble(panel, to: start) { _ in }
            var latest: EdgeDockSpring.Sample?
            animator.animateBubble(panel, to: target) { latest = $0 }
            #expect(animator.isAnimating)
            #expect(latest?.settled == false)

            switch action {
            case .hide:
                animator.hide(panel)
                #expect(panel.alphaValue == 0)
            case .reset:
                animator.reset(panel)
            case .reduceMotion:
                animator.setReduceMotion(true)
                #expect(latest?.frame == target)
                #expect(latest?.settled == true)
                animator.animateBubble(panel, to: start) { latest = $0 }
                #expect(latest?.frame == start)
            }
            #expect(!animator.isAnimating, "Timer kept running after \(action)")
        }
    }

    @MainActor @Test func fullScreenPollingStopsOutsideFullScreenAwareMode() {
        let monitor = FullScreenMonitor()
        for mode in [EdgeDockMode.autoHide, .always] {
            monitor.setMode(mode)
            #expect(!monitor.isPolling)
            monitor.setMode(.alwaysExceptFullScreen)
            #expect(monitor.isPolling)
            monitor.setMode(mode)
            #expect(!monitor.isPolling)
        }
        monitor.setMode(.alwaysExceptFullScreen)
        monitor.stop()
        #expect(!monitor.isPolling)
    }

    @Test(arguments: [false, true], [false, true])
    func permissionsGateOnlyTheAffectedQueries(calendarAccess: Bool, reminderAccess: Bool) throws {
        let fixture = DashboardPerformanceFixture()
        fixture.service.m_hasCalendarAccess = calendarAccess
        fixture.service.m_hasReminderAccess = reminderAccess
        fixture.subscribe()

        let snapshot = try #require(fixture.latest)
        #expect(snapshot.authorization == .init(hasCalendarAccess: calendarAccess, hasReminderAccess: reminderAccess))
        #expect(snapshot.events.todayEvents.map(\.id) == (calendarAccess ? ["meeting"] : []))
        #expect(snapshot.tasks.todayReminders.map(\.id) == (reminderAccess ? ["due"] : []))
        #expect(snapshot.tasks.undatedReminders?.map(\.id) == (reminderAccess ? ["undated"] : nil))
        #expect(fixture.service.queries.contains(.calendarEvents) == calendarAccess)
        #expect(fixture.service.queries.contains(.dueReminders) == reminderAccess)
        #expect(fixture.service.queries.contains(.undatedReminders) == reminderAccess)
        #expect(!fixture.service.queries.contains(.events))
    }

    @Test func privacySettingsLinksOpenTheMatchingPane() {
        let fixture = DashboardPerformanceFixture()
        var opened: [URL] = []
        fixture.workspace.didOpenURL = { opened.append($0) }
        #expect(fixture.viewModel.openPrivacySettings(for: .event))
        #expect(fixture.viewModel.openPrivacySettings(for: .reminder))
        #expect(opened.map(\.absoluteString) == [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders"
        ])
    }

    @MainActor @Test func themeAndPanelsAlignWithTokenMonitorPalette() throws {
        _ = NSApplication.shared

        let darkGlass = try #require(EdgeDockTheme.glassFillColor(isDark: true).usingColorSpace(.sRGB))
        #expect(abs(darkGlass.redComponent - 48.0 / 255.0) < 0.002)
        #expect(abs(darkGlass.greenComponent - 52.0 / 255.0) < 0.002)
        #expect(abs(darkGlass.blueComponent - 56.0 / 255.0) < 0.002)
        #expect(EdgeDockTheme.panelMaterial(isDark: true) == .hudWindow)
        #expect(EdgeDockTheme.panelMaterial(isDark: false) == .popover)

        let rail = RailPanel(railView: RailView(modules: []))
        let bubble = BubblePanel(allowsKeyFocus: false)
        let peek = PeekPanel()
        #expect(rail.railView.shoulderPadding == 32)
        #expect(EdgeDockCellMetrics.standardRingSize == 42)
        #expect(EdgeDockCellMetrics.compactRingSize == 34)
        for panel in [rail, bubble, peek] as [EdgeDockPanel] {
            #expect(panel.contentView === panel.visualEffectView)
            #expect(!panel.hasShadow)

            panel.appearance = NSAppearance(named: .darkAqua)
            panel.refreshAppearance()
            #expect(panel.effectMaterial == .hudWindow)

            panel.appearance = NSAppearance(named: .aqua)
            panel.refreshAppearance()
            #expect(panel.effectMaterial == .popover)
        }

        let host = EdgeDockBubbleHostView(frame: NSRect(x: 0, y: 0, width: 280, height: 400))
        host.widthAnchor.constraint(equalToConstant: 280).isActive = true
        let fixture = DashboardPerformanceFixture()
        fixture.subscribe()
        let snapshot = try #require(fixture.latest)

        host.configure(kind: .date, snapshot: snapshot)
        let dateHeight = host.preferredContentHeight(maxHeight: 600)
        host.configure(kind: .events, snapshot: snapshot)
        let eventsHeight = host.preferredContentHeight(maxHeight: 600)
        #expect(dateHeight > eventsHeight)
        host.layoutSubtreeIfNeeded()
        #expect(ceil(host.fittingSize.height) <= eventsHeight + 1)
        host.refreshAppearance()
    }
}

private struct PerformanceSettings: EdgeDockSettings {
    let enabled: BehaviorSubject<Bool>
    var edgeDockEnabled: Observable<Bool> { enabled.asObservable() }
    let edgeDockShowLunar = Observable.just(false)
    let edgeDockShowUndatedReminders = Observable.just(true)
}

private final class DashboardPerformanceFixture {
    let service: QueryCountingCalendarService
    let dateProvider: MockDateProvider
    let settings: PerformanceSettings
    let workspace: MockWorkspaceServiceProvider
    let refreshScheduler: CountdownCountingScheduler
    let viewModel: EdgeDockViewModel
    let bag = DisposeBag()

    private let scheduler: HistoricalScheduler
    private(set) var latest: EdgeDockDashboardSnapshot?

    init(enabled: Bool = true) {
        let now: Date = .make(year: 2026, month: 12, day: 12, hour: 9, timeZone: .utc)
        let calendar = Calendar.gregorian.with(locale: Locale(identifier: "en_US")).with(timeZone: .utc)
        dateProvider = MockDateProvider(calendar: calendar, now: now)
        let list = CalendarModel.make(id: "selected")
        service = QueryCountingCalendarService(calendars: [list], dateProvider: dateProvider)
        service.m_events = [
            .make(id: "meeting", start: .make(year: 2026, month: 12, day: 12, hour: 10, timeZone: .utc), calendar: list),
            .make(id: "due", start: now, type: .reminder(completed: false), calendar: list)
        ]
        service.m_undatedReminders = [
            .make(id: "undated", start: now, type: .reminder(completed: false), calendar: list, isUndated: true)
        ]
        settings = PerformanceSettings(enabled: BehaviorSubject(value: enabled))
        workspace = MockWorkspaceServiceProvider(dateProvider: dateProvider)
        refreshScheduler = CountdownCountingScheduler(now: now)
        scheduler = HistoricalScheduler(initialClock: now)
        viewModel = EdgeDockViewModel(
            calendarService: service, dateProvider: dateProvider, settings: settings,
            enabledCalendarIDs: .just([list.id]), workspace: workspace, scheduler: scheduler, refreshScheduler: refreshScheduler
        )
    }

    func subscribe() {
        viewModel.snapshot.subscribe(onNext: { [weak self] in self?.latest = $0 }).disposed(by: bag)
        sync()
    }

    func sync() {
        scheduler.advanceTo(scheduler.clock)
    }

    func advance(by seconds: TimeInterval) {
        let time = refreshScheduler.now.addingTimeInterval(seconds)
        dateProvider.now = time
        refreshScheduler.clock.advanceTo(time)
        scheduler.advanceTo(time)
    }
}

private final class QueryCountingCalendarService: MockCalendarServiceProvider {
    enum Query {
        case events, calendarEvents, dueReminders, undatedReminders
    }

    var queries: [Query] = []

    override func events(from start: Date, to end: Date, calendars: [String]) -> Single<[EventModel]> {
        queries.append(.events)
        return super.events(from: start, to: end, calendars: calendars)
    }

    override func calendarEvents(from start: Date, to end: Date, calendars: [String]) -> Single<[EventModel]> {
        queries.append(.calendarEvents)
        return super.calendarEvents(from: start, to: end, calendars: calendars)
    }

    override func dueAndOverdueReminders(on date: Date, calendars: [String]) -> Single<[EventModel]> {
        queries.append(.dueReminders)
        return super.dueAndOverdueReminders(on: date, calendars: calendars)
    }

    override func undatedIncompleteReminders(calendars: [String]) -> Single<[EventModel]> {
        queries.append(.undatedReminders)
        return super.undatedIncompleteReminders(calendars: calendars)
    }
}

private final class CountdownCountingScheduler: SchedulerType {
    let clock: HistoricalScheduler
    private(set) var activeCountdowns = 0
    var now: Date { clock.now }

    init(now: Date) {
        clock = HistoricalScheduler(initialClock: now)
    }

    func schedule<State>(_ state: State, action: @escaping (State) -> Disposable) -> Disposable {
        clock.schedule(state, action: action)
    }

    func scheduleRelative<State>(_ state: State, dueTime: RxTimeInterval, action: @escaping (State) -> Disposable) -> Disposable {
        clock.scheduleRelative(state, dueTime: dueTime, action: action)
    }

    func schedulePeriodic<State>(
        _ state: State, startAfter: RxTimeInterval, period: RxTimeInterval, action: @escaping (State) -> State
    ) -> Disposable {
        activeCountdowns += 1
        let timer = clock.schedulePeriodic(state, startAfter: startAfter, period: period, action: action)
        return Disposables.create { [weak self] in
            timer.dispose()
            self?.activeCountdowns -= 1
        }
    }
}
