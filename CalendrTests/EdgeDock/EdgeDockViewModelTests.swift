import Foundation
import RxSwift
import Testing
@testable import Calendr

struct EdgeDockViewModelTests {
    @Test func taskProgressCountsOnlyRemindersDueToday() throws {
        let fixture = DashboardFixture(now: .make(year: 2026, month: 12, day: 12, hour: 9))
        fixture.service.m_events = [
            fixture.reminder(id: "old", date: .make(year: 2021, month: 1, day: 1), completed: false),
            fixture.reminder(id: "past-completed", date: .make(year: 2026, month: 12, day: 11), completed: true),
            fixture.reminder(id: "done", date: .make(year: 2026, month: 12, day: 12, hour: 8), completed: true),
            fixture.reminder(id: "pending", date: .make(year: 2026, month: 12, day: 12, hour: 8), completed: false),
            fixture.reminder(id: "future", date: .make(year: 2026, month: 12, day: 13), completed: false),
            .make(id: "event", start: .make(year: 2026, month: 12, day: 12, hour: 10), calendar: fixture.list)
        ]
        fixture.service.m_undatedReminders = [
            .make(id: "undated", start: fixture.dateProvider.now, type: .reminder(completed: false),
                  calendar: fixture.list, isUndated: true)
        ]

        fixture.subscribe()
        let snapshot = try #require(fixture.latest)
        #expect(snapshot.tasks.todayReminders.map(\.id) == ["done", "pending"])
        #expect(snapshot.tasks.overdueReminders.map(\.id) == ["old"])
        #expect(snapshot.tasks.undatedReminders == nil)
        #expect(snapshot.tasks.doneTodayCount == 1)
        #expect(snapshot.tasks.totalTodayCount == 2)
        #expect(snapshot.tasks.progress == 0.5)
        #expect(snapshot.events.todayEvents.map(\.id) == ["event"])

        fixture.storage.edgeDockShowUndatedReminders = true
        fixture.scheduler.advanceTo(fixture.scheduler.clock)
        #expect(fixture.latest?.tasks.undatedReminders?.map(\.id) == ["undated"])
        #expect(fixture.latest?.tasks.totalTodayCount == 2)

        fixture.enabledCalendarIDs.onNext([])
        fixture.scheduler.advanceTo(fixture.scheduler.clock)
        #expect(fixture.latest?.tasks.totalTodayCount == 0)
        #expect(fixture.latest?.tasks.undatedReminders == [])
        #expect(fixture.latest?.events.todayEvents == [])
    }

    @Test func countdownAndDateRollOverOnInjectedClockAcrossDST() throws {
        let zone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let now: Date = .make(year: 2026, month: 3, day: 8, hour: 23, minute: 58, timeZone: zone)
        let fixture = DashboardFixture(now: now, timeZone: zone)
        fixture.service.m_events = [
            .make(id: "ended", start: .make(year: 2026, month: 3, day: 8, hour: 21, timeZone: zone),
                  calendar: fixture.list),
            .make(id: "next", start: .make(year: 2026, month: 3, day: 8, hour: 23, minute: 59, second: 30, timeZone: zone),
                  calendar: fixture.list),
            .make(id: "tomorrow", start: .make(year: 2026, month: 3, day: 9, hour: 1, timeZone: zone),
                  calendar: fixture.list)
        ]
        var queries: [EventsArgs] = []
        fixture.service.spyEventsObservable.subscribe(onNext: { queries.append($0) }).disposed(by: fixture.bag)

        fixture.subscribe()
        let first = try #require(fixture.latest)
        #expect(first.date.weekdayText == "Sunday")
        #expect(first.date.monthText == "March")
        #expect(first.date.selectedDate == .make(year: 2026, month: 3, day: 8, timeZone: zone))
        #expect(first.events.remainingTodayCount == 1)
        #expect(first.events.nextEvent?.id == "next")
        #expect(first.events.nextEventCountdownText != nil)
        #expect(queries.count == 1)
        #expect(queries.first?.start == .make(year: 2026, month: 3, day: 8, timeZone: zone))
        #expect(queries.first?.end == .make(year: 2026, month: 3, day: 9, timeZone: zone))

        fixture.advance(to: .make(year: 2026, month: 3, day: 8, hour: 23, minute: 59, timeZone: zone))
        #expect(fixture.latest?.events.nextEventCountdownText != first.events.nextEventCountdownText)
        #expect(queries.count == 1)

        fixture.advance(to: .make(year: 2026, month: 3, day: 9, timeZone: zone))
        #expect(fixture.latest?.date.today == .make(year: 2026, month: 3, day: 9, timeZone: zone))
        #expect(fixture.latest?.events.todayEvents.map(\.id) == ["next", "tomorrow"])
        #expect(fixture.latest?.events.nextEvent?.id == "tomorrow")
        #expect(queries.count == 2)

        fixture.viewModel.selectDate(.make(year: 2026, month: 3, day: 14, hour: 16, timeZone: zone))
        fixture.scheduler.advanceTo(fixture.scheduler.clock)
        #expect(fixture.latest?.date.selectedDate == .make(year: 2026, month: 3, day: 14, timeZone: zone))
        #expect(queries.count == 2)
    }

    @Test func accessChangesClearOnlyTheAffectedModuleAndActionsUseSharedProviders() throws {
        let now: Date = .make(year: 2026, month: 12, day: 12, hour: 9)
        let fixture = DashboardFixture(now: now)
        let event = EventModel.make(id: "meeting", start: now, calendar: fixture.list)
        fixture.service.m_events = [event, fixture.reminder(id: "due", date: now, completed: false)]
        fixture.subscribe()

        fixture.service.m_hasReminderAccess = false
        fixture.service.changeObserver.onNext(())
        fixture.advance(to: now.addingTimeInterval(0.15))
        #expect(fixture.latest?.authorization == .init(hasCalendarAccess: true, hasReminderAccess: false))
        #expect(fixture.latest?.tasks.totalTodayCount == 0)
        #expect(fixture.latest?.events.todayEvents == [event])

        var openedURL: URL?
        fixture.workspace.didOpenURL = { openedURL = $0 }
        fixture.viewModel.openEvent(event)
        #expect(fixture.viewModel.openPrivacySettings(for: .reminder))
        #expect(openedURL?.absoluteString.hasSuffix("?Privacy_Reminders") == true)

        var args: CreateEventArgs?
        fixture.service.spyCreateEventObservable.subscribe(onNext: { args = $0 }).disposed(by: fixture.bag)
        let end: Date = .make(year: 2026, month: 12, day: 12, hour: 10)
        let save = fixture.viewModel.quickCreateEvent(title: "Meeting", calendarId: fixture.list.id, start: now, end: end, isAllDay: false)
        #expect(args == nil)
        save.subscribe().disposed(by: fixture.bag)
        fixture.scheduler.advanceTo(fixture.scheduler.clock)
        #expect(args?.title == "Meeting")
        #expect(args?.calendar == fixture.list.id)
        #expect(args?.end == end)
        #expect(args?.timeZone == .utc)
    }

    @Test func inboxSearchTracksPendingEditsWithoutFilteringTheRailCount() throws {
        let now: Date = .make(year: 2026, month: 12, day: 12, hour: 9, timeZone: .utc)
        let directory = FileManager.default.temporaryDirectory.appending(path: "EdgeDockInboxTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = DashboardFixture(now: now, inboxURL: directory.appending(path: "inbox.json"))
        let travel = try #require(fixture.viewModel.addCapture(text: "Book a train #travel"))
        let groceries = try #require(fixture.viewModel.addCapture(text: "Buy groceries"))
        fixture.subscribe()

        fixture.viewModel.searchCaptures(query: "  TRAIN #Travel  ")
        fixture.scheduler.advanceTo(now)
        let filtered = try #require(fixture.latest)
        #expect(filtered.inbox.visibleItems.map(\.id) == [travel.id])
        #expect(EdgeDockMockModule.modules(from: filtered, enabledModules: [.inbox]).first?.badgeText == "2")

        fixture.viewModel.updateCapture(id: groceries.id, text: "Buy groceries for the train #travel")
        fixture.viewModel.archiveCapture(id: travel.id)
        fixture.scheduler.advanceTo(now)
        #expect(fixture.latest?.inbox.visibleItems.map(\.id) == [groceries.id])
        #expect(fixture.latest?.inbox.pendingCount == 1)

        fixture.viewModel.searchCaptures(query: "no match")
        fixture.scheduler.advanceTo(now)
        #expect(fixture.latest?.inbox.visibleItems.isEmpty == true)
        #expect(fixture.latest?.inbox.pendingCount == 1)

        fixture.viewModel.searchCaptures(query: " ")
        fixture.scheduler.advanceTo(now)
        #expect(fixture.latest?.inbox.visibleItems.map(\.id) == [groceries.id])
    }

    @Test func inboxActionsUpdateDashboardWithoutQueryingCalendarUntilExplicitConversion() throws {
        let now: Date = .make(year: 2026, month: 12, day: 12, hour: 9, timeZone: .utc)
        let directory = FileManager.default.temporaryDirectory.appending(path: "EdgeDockInboxTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = DashboardFixture(now: now, inboxURL: directory.appending(path: "inbox.json"))
        var calendarQueries = 0
        var reminderWrites = 0
        fixture.service.spyEventsObservable.subscribe(onNext: { _ in calendarQueries += 1 }).disposed(by: fixture.bag)
        fixture.service.spyCreateReminderObservable.subscribe(onNext: { _ in reminderWrites += 1 }).disposed(by: fixture.bag)
        fixture.subscribe()
        #expect(fixture.latest?.inbox == .empty)

        let item = try #require(fixture.viewModel.addCapture(text: "New capture"))
        fixture.viewModel.updateCapture(id: item.id, text: "Updated capture")
        fixture.viewModel.archiveCapture(id: item.id)
        fixture.scheduler.advanceTo(now)
        #expect(fixture.latest?.inbox.pendingCount == 0)
        #expect(fixture.latest?.inbox.archivedItems.map(\.text) == ["Updated capture"])

        fixture.viewModel.restoreCapture(id: item.id)
        fixture.scheduler.advanceTo(now)
        #expect(fixture.latest?.inbox.pendingCount == 1)
        #expect(fixture.latest?.inbox.pendingItems.map(\.id) == [item.id])
        #expect(calendarQueries == 1)
        #expect(reminderWrites == 0)

        fixture.viewModel.convertCaptureToReminder(id: item.id, calendarId: fixture.list.id, date: now, isAllDay: true)
            .subscribe()
            .disposed(by: fixture.bag)
        fixture.scheduler.advanceTo(now)
        #expect(reminderWrites == 1)
        #expect(calendarQueries == 2)
        #expect(fixture.latest?.inbox.pendingCount == 0)
        #expect(fixture.latest?.inbox.archivedItems.first?.convertedKind == .reminder)

        fixture.viewModel.deleteCapture(id: item.id)
        fixture.scheduler.advanceTo(now)
        #expect(fixture.latest?.inbox == .empty)
    }

    @Test func rescheduleReminderPreservesCompletionAndAlarms() throws {
        let now: Date = .make(year: 2026, month: 12, day: 11, hour: 9, timeZone: .utc)
        let target: Date = .make(year: 2026, month: 12, day: 12, hour: 9, timeZone: .utc)
        let fixture = DashboardFixture(now: now)
        var rescheduled: RescheduleReminderArgs?
        fixture.service.spyRescheduleReminderObservable.subscribe(onNext: { rescheduled = $0 }).disposed(by: fixture.bag)

        fixture.viewModel.rescheduleReminder(id: "rem-1", to: target, isAllDay: true)
            .subscribe()
            .disposed(by: fixture.bag)
        fixture.scheduler.advanceTo(now)

        let args = try #require(rescheduled)
        #expect(args.date == target)
        #expect(args.isAllDay == true)
        #expect(args.preserveCompletion == true)
        #expect(args.preserveAlarms == true)
    }
}

private final class DashboardFixture {
    let list = CalendarModel.make(id: "enabled")
    let dateProvider: MockDateProvider
    let storage = MockLocalStorageProvider()
    let enabledCalendarIDs = BehaviorSubject(value: ["enabled"])
    let service: MockCalendarServiceProvider
    let workspace: MockWorkspaceServiceProvider
    let scheduler: HistoricalScheduler
    let refreshScheduler: HistoricalScheduler
    let viewModel: EdgeDockViewModel
    let bag = DisposeBag()

    private(set) var latest: EdgeDockDashboardSnapshot?

    init(now: Date, timeZone: TimeZone = .utc, inboxURL: URL? = nil) {
        let calendar = Calendar.gregorian.with(locale: Locale(identifier: "en_US")).with(timeZone: timeZone)
        dateProvider = MockDateProvider(calendar: calendar, now: now)
        service = MockCalendarServiceProvider(calendars: [list], dateProvider: dateProvider)
        workspace = MockWorkspaceServiceProvider(localStorage: storage, dateProvider: dateProvider)
        scheduler = HistoricalScheduler(initialClock: now)
        refreshScheduler = HistoricalScheduler(initialClock: now)
        registerDefaultPrefs(in: storage, calendar: calendar, preferredLocalizations: ["en"])

        let settings = SettingsViewModel(
            autoLauncher: MockAutoLauncher(), autoUpdater: MockAutoUpdater(), dateProvider: dateProvider,
            workspace: workspace, localStorage: storage, notificationCenter: NotificationCenter(), scheduler: scheduler
        )
        let captureStore: CaptureStore?
        let captureConverter: CaptureConverter?
        if let inboxURL {
            let store = CaptureStore(storageURL: inboxURL, dateProvider: dateProvider)
            captureStore = store
            captureConverter = CaptureConverter(calendarService: service, store: store, dateProvider: dateProvider)
        } else {
            captureStore = nil
            captureConverter = nil
        }
        viewModel = EdgeDockViewModel(
            calendarService: service, dateProvider: dateProvider, settings: settings,
            enabledCalendarIDs: enabledCalendarIDs.asObservable(), workspace: workspace,
            scheduler: scheduler, refreshScheduler: refreshScheduler, captureStore: captureStore, captureConverter: captureConverter
        )
    }

    func subscribe() {
        viewModel.snapshot.subscribe(onNext: { [weak self] in self?.latest = $0 }).disposed(by: bag)
        scheduler.advanceTo(scheduler.clock)
    }

    func advance(to date: Date) {
        dateProvider.now = date
        refreshScheduler.advanceTo(date)
        scheduler.advanceTo(date)
    }

    func reminder(id: String, date: Date, completed: Bool) -> EventModel {
        .make(id: id, start: date, type: .reminder(completed: completed), calendar: list)
    }
}
