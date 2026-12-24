import AppKit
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

    @Test(arguments: [("en_US", "1h 10m left", "1m left"), ("zh_CN", "剩 1h 10m", "剩 1m")])
    func eventsStateProjectsOngoingProgressAndUpcomingStart(locale: String, remaining: String, lastMinute: String) throws {
        let now: Date = .make(year: 2026, month: 12, day: 12, hour: 14)
        let fixture = DashboardFixture(now: now, locale: Locale(identifier: locale))
        fixture.service.m_events = [
            .make(id: "all-day", start: .make(year: 2026, month: 12, day: 12),
                  end: .make(year: 2026, month: 12, day: 13), isAllDay: true, calendar: fixture.list),
            .make(id: "already-ended", start: .make(year: 2026, month: 12, day: 12, hour: 12),
                  end: now, calendar: fixture.list),
            .make(id: "current", start: .make(year: 2026, month: 12, day: 12, hour: 12, minute: 50),
                  end: .make(year: 2026, month: 12, day: 12, hour: 15, minute: 10), calendar: fixture.list),
            .make(id: "overlapping", start: .make(year: 2026, month: 12, day: 12, hour: 13),
                  end: .make(year: 2026, month: 12, day: 12, hour: 14, minute: 30), calendar: fixture.list),
            .make(id: "next", start: .make(year: 2026, month: 12, day: 12, hour: 15, minute: 45),
                  calendar: fixture.list)
        ]

        fixture.subscribe()
        let snapshot = try #require(fixture.latest)
        #expect(snapshot.date.shortMonthText == "DEC")
        if locale == "en_US" {
            #expect(snapshot.date.shortWeekdayText == "Sat")
        }
        #expect(snapshot.events.currentEvent?.id == "current")
        #expect(snapshot.events.currentEventRemainingText == remaining)
        #expect(snapshot.events.currentEventProgress == 0.5)
        #expect(snapshot.events.nextEvent?.id == "next")
        #expect(snapshot.events.nextEventStartTimeText == "15:45")
        #expect(snapshot.pomodoro == .idle)
        #expect(snapshot.focusStats == .empty)

        fixture.advance(to: .make(year: 2026, month: 12, day: 12, hour: 15, minute: 9, second: 30))
        #expect(fixture.latest?.events.currentEventRemainingText == lastMinute)
        fixture.advance(to: .make(year: 2026, month: 12, day: 12, hour: 15, minute: 10))
        #expect(fixture.latest?.events.currentEvent == nil)
        #expect(fixture.latest?.events.currentEventRemainingText == nil)
        #expect(fixture.latest?.events.currentEventProgress == nil)
    }

    @Test func alwaysIncludesUnscheduledOnlyWithReminderAccess() {
        let now: Date = .make(year: 2026, month: 12, day: 12, hour: 9)
        let fixture = DashboardFixture(now: now, alwaysIncludeUnscheduled: true)
        fixture.service.m_undatedReminders = [
            .make(id: "idea", start: now, type: .reminder(completed: false), calendar: fixture.list, isUndated: true)
        ]

        fixture.subscribe()
        #expect(!fixture.storage.edgeDockShowUndatedReminders)
        #expect(fixture.latest?.tasks.undatedReminders?.map(\.id) == ["idea"])

        fixture.service.m_hasReminderAccess = false
        fixture.service.changeObserver.onNext(())
        fixture.advance(to: now.addingTimeInterval(0.15))
        #expect(fixture.latest?.authorization.hasReminderAccess == false)
        #expect(fixture.latest?.tasks.undatedReminders == nil)
    }

    @MainActor
    @Test func unifiedTaskActionsPersistAndMoveBetweenDashboardBuckets() throws {
        let now: Date = .make(year: 2026, month: 12, day: 12, hour: 9)
        let calendar = Calendar.gregorian.with(locale: Locale(identifier: "en_US")).with(timeZone: .utc)
        let dateProvider = MockDateProvider(calendar: calendar, now: now)
        let scheduler = HistoricalScheduler(initialClock: now)
        let refreshScheduler = HistoricalScheduler(initialClock: now)
        let storage = MockLocalStorageProvider()
        let workspace = MockWorkspaceServiceProvider(localStorage: storage, dateProvider: dateProvider)
        let store = try LocalWorkspaceStore(database: LocalDatabase(path: ":memory:"), now: { now })
        let service = LocalCalendarServiceProvider(
            store: store, dateProvider: dateProvider, scheduler: scheduler, queryScheduler: scheduler
        )
        let list = try #require(service.defaultCalendar(forNew: .reminder))
        registerDefaultPrefs(in: storage, calendar: calendar, preferredLocalizations: ["en"])
        let settings = SettingsViewModel(
            autoLauncher: MockAutoLauncher(), autoUpdater: MockAutoUpdater(), dateProvider: dateProvider,
            workspace: workspace, localStorage: storage, notificationCenter: NotificationCenter(), scheduler: scheduler
        )
        let viewModel = EdgeDockViewModel(
            calendarService: service, dateProvider: dateProvider, settings: settings, enabledCalendarIDs: .just([list.id]),
            workspace: workspace, scheduler: scheduler, refreshScheduler: refreshScheduler,
            workspaceDataProvider: LocalWorkspaceDataAdapter(store: store, scheduler: scheduler), alwaysIncludeUnscheduled: true
        )
        let bag = DisposeBag()
        var latest: EdgeDockDashboardSnapshot?
        viewModel.snapshot.subscribe(onNext: { latest = $0 }).disposed(by: bag)
        scheduler.advanceTo(now)

        viewModel.quickCreateUnscheduledTask(title: "  First idea  ", calendarId: list.id)
            .subscribe(onError: { Issue.record($0) }).disposed(by: bag)
        scheduler.advanceTo(now)
        let task = try #require(store.taskSnapshot().first)
        #expect(task.title == "First idea")
        #expect(task.dueDate == nil)
        #expect(latest?.tasks.undatedReminders?.map(\.id) == [task.id.uuidString])

        let due: Date = .make(year: 2026, month: 12, day: 12, hour: 10)
        try store.setTaskCompleted(id: task.id, completed: true, at: now)
        viewModel.rescheduleReminder(id: task.id.uuidString, to: due, isAllDay: false)
            .subscribe(onError: { Issue.record($0) }).disposed(by: bag)
        scheduler.advanceTo(now)
        let firstBlock = try store.createTimeBlock(
            taskId: task.id, startDate: .make(year: 2026, month: 12, day: 11, hour: 23),
            endDate: .make(year: 2026, month: 12, day: 12, hour: 1)
        )
        _ = try store.createTimeBlock(
            taskId: task.id, startDate: .make(year: 2026, month: 12, day: 13, hour: 14),
            endDate: .make(year: 2026, month: 12, day: 13, hour: 15)
        )
        viewModel.updateTaskTitle(id: task.id.uuidString, title: "Renamed", calendarId: list.id, notes: "Keep")
            .subscribe(onError: { Issue.record($0) }).disposed(by: bag)
        scheduler.advanceTo(now)
        let renamed = try store.record(LocalTask.self, task.id)
        #expect(renamed.title == "Renamed")
        #expect(renamed.dueDate == due)
        #expect(renamed.isCompleted)
        #expect(latest?.tasks.todayReminders.map(\.start) == [firstBlock.startDate])
        #expect(latest?.tasks.doneTodayCount == 1)
        #expect(latest?.tasks.overdueReminders == [])

        try store.setTaskCompleted(id: task.id, completed: false, at: now)
        viewModel.unscheduleTask(id: task.id.uuidString).subscribe(onError: { Issue.record($0) }).disposed(by: bag)
        scheduler.advanceTo(now)
        let unscheduled = try store.record(LocalTask.self, task.id)
        #expect(unscheduled.dueDate == nil)
        #expect(unscheduled.title == "Renamed")
        #expect(unscheduled.notes == "Keep")
        #expect(try store.all(LocalTimeBlock.self).isEmpty)
        #expect(latest?.tasks.todayReminders == [])
        #expect(latest?.tasks.undatedReminders?.map(\.id) == [task.id.uuidString])

        viewModel.deleteTask(id: task.id.uuidString).subscribe(onError: { Issue.record($0) }).disposed(by: bag)
        scheduler.advanceTo(now)
        #expect(try store.taskSnapshot().isEmpty)
        #expect(latest?.tasks.undatedReminders == [])
    }

    @Test @MainActor func calendarEventsUseTheirOwnColorsInDateMarkers() throws {
        let start = Date.make(year: 2026, month: 12, day: 12, timeZone: .utc)
        let store = try LocalWorkspaceStore(database: LocalDatabase(path: ":memory:"), now: { start })
        let calendar = try store.createCollection(kind: .calendar, title: "Meetings", colorHex: "#FF1133")
        _ = try store.createEvent(LocalEvent(collectionId: calendar.id, title: "Meeting",
                                             startDate: start, endDate: start + 3600))
        let provider = LocalWorkspaceDataAdapter(store: store, scheduler: ConcurrentMainScheduler.instance)
        let fixture = DashboardFixture(now: start, workspaceDataProvider: provider)
        fixture.subscribe()
        #expect(fixture.latest?.date.markers[start] == [calendar.colorHex])
    }

    @Test func workspaceWritesTriggerRefreshWithoutACalendarServiceNotification() throws {
        let now: Date = .make(year: 2026, month: 12, day: 12, hour: 9)
        let workspaceData = InMemoryWorkspaceDataProvider()
        let fixture = DashboardFixture(now: now, workspaceDataProvider: workspaceData)
        fixture.subscribe()
        #expect(fixture.latest?.tasks.totalTodayCount == 0)

        fixture.service.m_events = [fixture.reminder(id: "due", date: now, completed: false)]
        try workspaceData.tryCreateTask(title: "External write", listId: nil, dueDate: now)
        fixture.advance(to: now.addingTimeInterval(0.15))
        #expect(fixture.latest?.tasks.todayReminders.map(\.id) == ["due"])
    }

    @Test func calendarOnlyUnschedulePreservesTheReminderMetadata() throws {
        let now: Date = .make(year: 2026, month: 12, day: 12, hour: 9)
        let fixture = DashboardFixture(now: now)
        fixture.service.m_events = [
            .make(id: "due", start: now, title: "Keep this title", notes: "Keep these notes",
                  type: .reminder(completed: false), calendar: fixture.list)
        ]
        var update: UpdateReminderArgs?
        fixture.service.spyUpdateReminderObservable.subscribe(onNext: { update = $0 }).disposed(by: fixture.bag)

        fixture.viewModel.unscheduleTask(id: "due").subscribe(onError: { Issue.record($0) }).disposed(by: fixture.bag)
        fixture.scheduler.advanceTo(now)

        let args = try #require(update)
        #expect(args.id == "due")
        #expect(args.title == "Keep this title")
        #expect(args.notes == "Keep these notes")
        #expect(args.calendar == fixture.list.id)
        #expect(args.date == nil)
        #expect(args.updateDueDate)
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

    @Test func openEventRevealsWhenWiredAndOnlyOpensSafeURLsOtherwise() throws {
        let now: Date = .make(year: 2026, month: 12, day: 12, hour: 9)
        let fixture = DashboardFixture(now: now)
        let safeURL = URL(string: "https://example.com/meeting")!
        let safe = EventModel.make(id: "safe", start: now, url: safeURL, calendar: fixture.list)
        var openedURLs: [URL] = []
        fixture.workspace.didOpenURL = { openedURLs.append($0) }

        var revealed: EventModel?
        fixture.viewModel.onRevealEvent = { revealed = $0 }
        fixture.viewModel.openEvent(safe)
        #expect(revealed == safe)
        #expect(openedURLs.isEmpty)

        fixture.viewModel.onRevealEvent = nil
        fixture.viewModel.openEvent(safe)
        #expect(openedURLs == [safeURL])

        let file = EventModel.make(id: "file", start: now, url: URL(string: "file:///etc/passwd")!, calendar: fixture.list)
        let script = EventModel.make(id: "script", start: now, url: URL(string: "javascript:alert(1)")!, calendar: fixture.list)
        fixture.viewModel.openEvent(file)
        fixture.viewModel.openEvent(script)
        #expect(openedURLs == [safeURL])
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

    @MainActor
    @Test func focusStatsClipCrossMidnightSessionsAndIgnoreMisTaps() async throws {
        let now: Date = .make(year: 2026, month: 12, day: 12, hour: 9, timeZone: .utc)
        let workspaceStore = try LocalWorkspaceStore(database: LocalDatabase(path: ":memory:"), now: { now })
        let focusStore = FocusStore(store: workspaceStore)
        let timer = PomodoroTimer(recorder: focusStore, focusDuration: 25 * 60, now: { now })
        let fixture = DashboardFixture(now: now, focusStore: focusStore, pomodoroTimer: timer)

        // Crosses midnight: only the 30 minutes after 00:00 belong to today.
        try focusStore.create(.make(
            start: .make(year: 2026, month: 12, day: 11, hour: 23, minute: 30),
            end: .make(year: 2026, month: 12, day: 12, minute: 30), now: now
        ))
        // A full hour earlier in the same Monday-first week.
        try focusStore.create(.make(
            start: .make(year: 2026, month: 12, day: 11, hour: 14),
            end: .make(year: 2026, month: 12, day: 11, hour: 15), now: now
        ))
        // Sub-minute mis-tap must not appear in any total.
        try focusStore.create(.make(
            start: .make(year: 2026, month: 12, day: 12, hour: 10),
            end: .make(year: 2026, month: 12, day: 12, hour: 10, second: 30), now: now
        ))

        fixture.subscribe()
        await Task.yield()
        let snapshot = try #require(fixture.latest)
        #expect(snapshot.focusStats.todayText == "30m")
        // Both hour-long sessions fall inside the same week/month; only the day is clipped.
        #expect(snapshot.focusStats.weekText == "2h 0m")
        #expect(snapshot.focusStats.monthText == "2h 0m")
        #expect(snapshot.pomodoro.hasSession == false)
    }

    @MainActor
    @Test func singleActivePlanIsSuggestedButCanOptOut() async throws {
        let now: Date = .make(year: 2026, month: 12, day: 12, hour: 9, minute: 30, timeZone: .utc)
        let listId = UUID()
        let taskId = UUID()
        let block = WorkspaceTimeBlockItem(
            id: UUID(),
            taskId: taskId,
            listId: listId,
            title: "Deep Work",
            startDate: .make(year: 2026, month: 12, day: 12, hour: 9, timeZone: .utc),
            endDate: .make(year: 2026, month: 12, day: 12, hour: 10, timeZone: .utc),
            isCompleted: false
        )
        let workspaceData = InMemoryWorkspaceDataProvider(timeBlocks: [block])
        let workspaceStore = try LocalWorkspaceStore(database: LocalDatabase(path: ":memory:"), now: { now })
        let focusStore = FocusStore(store: workspaceStore)
        let timer = PomodoroTimer(recorder: focusStore, focusDuration: 25 * 60, now: { now })
        let fixture = DashboardFixture(
            now: now,
            workspaceDataProvider: workspaceData,
            focusStore: focusStore,
            pomodoroTimer: timer
        )

        fixture.subscribe()
        await Task.yield()
        let pomodoro = try #require(fixture.latest?.pomodoro)
        #expect(pomodoro.targets.count == 2)
        #expect(pomodoro.targets.last?.isFreeFocus == true)
        #expect(pomodoro.selectedTargetId == "tb:\(block.id.uuidString)")
        #expect(pomodoro.taskTitle == "Deep Work")

        let didStartNew = fixture.viewModel.togglePomodoro()
        #expect(didStartNew)
        fixture.scheduler.advanceTo(fixture.scheduler.clock)
        await Task.yield()
        let started = try #require(fixture.latest?.pomodoro)
        #expect(started.hasSession)
        #expect(started.isRunning)
        #expect(started.taskTitle == "Deep Work")
        #expect(started.targets.isEmpty)
        #expect(started.selectedTargetId == nil)
        let pauseWasNew = fixture.viewModel.togglePomodoro()
        let resumeWasNew = fixture.viewModel.togglePomodoro()
        #expect(!pauseWasNew && !resumeWasNew)
        timer.reset()
        fixture.viewModel.selectPomodoroTarget(EdgeDockViewModel.freeFocusTargetId)
        fixture.viewModel.togglePomodoro()
        #expect(timer.state.lastValue()?.isRunning == true)
        #expect(timer.state.lastValue()?.taskId == nil)
        timer.reset()
    }

    @MainActor
    @Test func guidedPlayButtonStartsFreeFocusForATomorrowPlanAndPublishesOnlyTheMatchingStart() async throws {
        let now: Date = .make(year: 2026, month: 12, day: 16, hour: 9, timeZone: .utc)
        let provider = InMemoryWorkspaceDataProvider()
        let model = WorkspaceViewModel(dataProvider: provider, dateProvider: MockDateProvider(now: now))
        let store = try LocalWorkspaceStore(database: LocalDatabase(path: ":memory:"), now: { now })
        let recorder = FocusStore(store: store)
        let timer = PomodoroTimer(recorder: recorder, focusDuration: 25 * 60, now: { now })
        defer { timer.reset() }
        let fixture = DashboardFixture(now: now, workspaceDataProvider: provider, focusStore: recorder, pomodoroTimer: timer)
        fixture.subscribe()

        let onboardingStore = InMemoryOnboardingStore()
        let wiring = OnboardingWiring(store: onboardingStore)
        var visibleStep: OnboardingWorkspaceStarter.Step?
        var boundGuideStart: (() -> Void)?
        var closed = 0
        wiring.renderWorkspaceStarter = { visibleStep = $0 }
        wiring.showWorkspaceStarter = { _ in }
        wiring.openPomodoroGuideTarget = { boundGuideStart = $0; return true }
        wiring.closePomodoroGuideTarget = { closed += 1; boundGuideStart = nil }
        model.onTimeBlocksScheduled = { wiring.timeBlocksWereSaved($0) }
        model.onTimeBlockDurationChanged = { wiring.timeBlockDurationDidChange($0) }
        wiring.start()
        let task = try #require(model.quickCaptureTask(title: "Tomorrow's task"))
        wiring.taskWasCreated(task)
        let plan = try #require(model.scheduleTask(taskId: task.id, startDate: now.addingTimeInterval(86_400)))
        model.moveOrResize(item: .timeBlock(plan), toStart: plan.startDate, endDate: plan.endDate.addingTimeInterval(600))
        #expect(visibleStep == .focus)

        let card = EdgeDockBubbleHostView(frame: .zero)
        card.configure(kind: .pomodoro, snapshot: nil)
        func playButton(in view: NSView) -> NSButton? {
            if view.accessibilityIdentifier() == "edgeDock.pomodoro.pauseResume" { return view as? NSButton }
            return view.subviews.lazy.compactMap { playButton(in: $0) }.first
        }
        let play = try #require(playButton(in: card))
        card.bindPomodoroControl(toggle: fixture.viewModel.togglePomodoro, didStartNew: { boundGuideStart?() })

        // An unbound new session and a paused/resumed old one are not evidence.
        play.performClick(nil)
        #expect(timer.hasActiveSession && visibleStep == .focus)
        play.performClick(nil)
        #expect(wiring.openFocusForWorkspaceGuide())
        play.performClick(nil)
        #expect(visibleStep == .focus && closed == 0)
        timer.reset()

        // Exercise a rejected write through the same actual button path.
        final class RejectingRecorder: FocusRecording {
            func start(taskId: UUID?, listId: UUID?, taskTitle: String?, at date: Date) throws -> UUID {
                throw CocoaError(.fileWriteUnknown)
            }
            func pause(sessionId: UUID, at date: Date) throws {}
            func resume(sessionId: UUID, at date: Date, target: FocusRecordingTarget?) throws {}
            func stop(sessionId: UUID, at date: Date) throws {}
            func recordManual(taskId: UUID?, listId: UUID?, taskTitle: String?, from start: Date, to end: Date) throws -> UUID {
                throw CocoaError(.fileWriteUnknown)
            }
        }
        let rejectedTimer = PomodoroTimer(recorder: RejectingRecorder(), focusDuration: 25 * 60, now: { now })
        let failing = DashboardFixture(now: now, pomodoroTimer: rejectedTimer)
        card.bindPomodoroControl(toggle: failing.viewModel.togglePomodoro, didStartNew: { boundGuideStart?() })
        play.performClick(nil)
        #expect(visibleStep == .focus && closed == 0 && !rejectedTimer.hasActiveSession)
        card.bindPomodoroControl(toggle: fixture.viewModel.togglePomodoro, didStartNew: { boundGuideStart?() })
        play.performClick(nil)
        #expect(visibleStep == .statistics && closed == 1 && timer.hasActiveSession)
        let persistedSession = try #require(try store.allFocusSessions().last)
        #expect(persistedSession.taskId == nil)
        #expect(onboardingStore.markCompletedCount == 0)
    }

    @MainActor
    @Test func concurrentPlansExposePickerPrioritizeTargetsAndRespectUserChoice() async throws {
        let now: Date = .make(year: 2026, month: 12, day: 12, hour: 21, minute: 15, timeZone: .utc)
        let listA = UUID()
        let listB = UUID()
        let taskA = UUID()
        let taskB = UUID()
        let completedBlock = WorkspaceTimeBlockItem(
            id: UUID(),
            taskId: UUID(),
            listId: listA,
            title: "Finished Block",
            startDate: .make(year: 2026, month: 12, day: 12, hour: 21, timeZone: .utc),
            endDate: .make(year: 2026, month: 12, day: 12, hour: 21, minute: 30, timeZone: .utc),
            isCompleted: true
        )
        let longBlock = WorkspaceTimeBlockItem(
            id: UUID(),
            taskId: taskA,
            listId: listA,
            title: "Long Plan",
            startDate: .make(year: 2026, month: 12, day: 12, hour: 20, timeZone: .utc),
            endDate: .make(year: 2026, month: 12, day: 12, hour: 22, timeZone: .utc),
            isCompleted: false
        )
        let shortBlock = WorkspaceTimeBlockItem(
            id: UUID(),
            taskId: taskB,
            listId: listB,
            title: "Focused Sprint",
            startDate: .make(year: 2026, month: 12, day: 12, hour: 21, timeZone: .utc),
            endDate: .make(year: 2026, month: 12, day: 12, hour: 21, minute: 45, timeZone: .utc),
            isCompleted: false
        )
        let activeEvent = WorkspaceCalendarEventItem(
            id: UUID(),
            listId: listA,
            title: "Team Sync",
            startDate: .make(year: 2026, month: 12, day: 12, hour: 21, timeZone: .utc),
            endDate: .make(year: 2026, month: 12, day: 12, hour: 22, timeZone: .utc),
            isAllDay: false
        )
        let workspaceData = InMemoryWorkspaceDataProvider(
            timeBlocks: [completedBlock, longBlock, shortBlock],
            events: [activeEvent]
        )
        let workspaceStore = try LocalWorkspaceStore(database: LocalDatabase(path: ":memory:"), now: { now })
        let focusStore = FocusStore(store: workspaceStore)
        let timer = PomodoroTimer(recorder: focusStore, focusDuration: 25 * 60, now: { now })
        let fixture = DashboardFixture(
            now: now,
            workspaceDataProvider: workspaceData,
            focusStore: focusStore,
            pomodoroTimer: timer
        )

        fixture.subscribe()
        await Task.yield()
        let initial = try #require(fixture.latest?.pomodoro)
        #expect(initial.targets.map(\.title) == [
            "Focused Sprint",
            "Long Plan",
            "Team Sync",
            "Finished Block",
            Strings.edgeDockPomodoroFreeFocus
        ])
        #expect(initial.selectedTargetId == "tb:\(shortBlock.id.uuidString)")
        #expect(initial.taskTitle == "Focused Sprint")

        // Switch to Team Sync (event) and start.
        let eventTargetId = "ev:\(activeEvent.id.uuidString)"
        fixture.viewModel.selectPomodoroTarget(eventTargetId)
        fixture.scheduler.advanceTo(fixture.scheduler.clock)
        await Task.yield()
        #expect(fixture.latest?.pomodoro.selectedTargetId == eventTargetId)
        #expect(fixture.latest?.pomodoro.taskTitle == "Team Sync")

        fixture.viewModel.togglePomodoro()
        fixture.scheduler.advanceTo(fixture.scheduler.clock)
        await Task.yield()
        #expect(fixture.latest?.pomodoro.hasSession == true)
        #expect(fixture.latest?.pomodoro.taskTitle == "Team Sync")
        timer.reset()
        fixture.scheduler.advanceTo(fixture.scheduler.clock)
        await Task.yield()

        // Switch to Free focus and verify it starts unlinked.
        fixture.viewModel.selectPomodoroTarget(EdgeDockViewModel.freeFocusTargetId)
        fixture.scheduler.advanceTo(fixture.scheduler.clock)
        await Task.yield()
        #expect(fixture.latest?.pomodoro.selectedTargetId == EdgeDockViewModel.freeFocusTargetId)

        fixture.viewModel.togglePomodoro()
        fixture.scheduler.advanceTo(fixture.scheduler.clock)
        await Task.yield()
        #expect(fixture.latest?.pomodoro.hasSession == true)
        #expect(fixture.latest?.pomodoro.taskTitle == nil)
        timer.reset()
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

    init(
        now: Date,
        timeZone: TimeZone = .utc,
        inboxURL: URL? = nil,
        locale: Locale = Locale(identifier: "en_US"),
        workspaceDataProvider: WorkspaceDataProviding? = nil,
        alwaysIncludeUnscheduled: Bool = false,
        focusStore: FocusStoring? = nil,
        pomodoroTimer: PomodoroTimer? = nil
    ) {
        let calendar = Calendar.gregorian.with(locale: locale).with(timeZone: timeZone)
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
            scheduler: scheduler, refreshScheduler: refreshScheduler, captureStore: captureStore, captureConverter: captureConverter,
            workspaceDataProvider: workspaceDataProvider, pomodoroTimer: pomodoroTimer,
            focusStore: focusStore, alwaysIncludeUnscheduled: alwaysIncludeUnscheduled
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
