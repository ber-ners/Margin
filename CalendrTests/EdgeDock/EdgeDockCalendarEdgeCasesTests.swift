//
//  EdgeDockCalendarEdgeCasesTests.swift
//  CalendrTests
//

import Foundation
import RxSwift
import Testing
@testable import Calendr

struct EdgeDockCalendarEdgeCasesTests {

    // MARK: - Cross-day rollover

    @Test func calendarUpdatedRollsDayPastMidnightAndRequeries() throws {
        let now: Date = .make(year: 2026, month: 12, day: 12, hour: 9)
        let fixture = EdgeCaseDashboardFixture(now: now)
        fixture.service.m_events = [
            fixture.reminder(id: "today", date: .make(year: 2026, month: 12, day: 12, hour: 8), completed: false),
            fixture.reminder(id: "tomorrow", date: .make(year: 2026, month: 12, day: 13, hour: 10), completed: false),
            fixture.event(id: "today-event", start: .make(year: 2026, month: 12, day: 12, hour: 11)),
            fixture.event(id: "tomorrow-event", start: .make(year: 2026, month: 12, day: 13, hour: 12))
        ]

        fixture.subscribe()
        let first = try #require(fixture.latest)
        #expect(first.date.today == .make(year: 2026, month: 12, day: 12))
        #expect(first.date.selectedDate == .make(year: 2026, month: 12, day: 12))
        #expect(first.tasks.todayReminders.map(\.id) == ["today"])
        #expect(first.events.todayEvents.map(\.id) == ["today-event"])
        let queriesBefore = fixture.eventQueries.count

        // Only the calendar notification moves the clock; the refresh scheduler is untouched.
        fixture.move(to: .make(year: 2026, month: 12, day: 13, hour: 0, minute: 1), notifyCalendarUpdated: true)

        let second = try #require(fixture.latest)
        #expect(second.date.today == .make(year: 2026, month: 12, day: 13))
        #expect(second.date.selectedDate == .make(year: 2026, month: 12, day: 13))
        #expect(second.tasks.todayReminders.map(\.id) == ["tomorrow"])
        #expect(second.tasks.overdueReminders.map(\.id) == ["today"])
        #expect(second.events.todayEvents.map(\.id) == ["tomorrow-event"])
        #expect(fixture.eventQueries.count > queriesBefore)
        #expect(fixture.eventQueries.last?.start == .make(year: 2026, month: 12, day: 13))
        #expect(fixture.eventQueries.last?.end == .make(year: 2026, month: 12, day: 14))
    }

    // MARK: - DST boundaries

    @Test func springForwardDaySpanAllDayEventsAndCountdownAccuracy() throws {
        let zone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let now: Date = .make(year: 2026, month: 3, day: 8, hour: 23, minute: 30, timeZone: zone)
        let fixture = EdgeCaseDashboardFixture(now: now, timeZone: zone)
        fixture.service.m_events = [
            .make(id: "all-day",
                  start: .make(year: 2026, month: 3, day: 7, timeZone: zone),
                  end: .make(year: 2026, month: 3, day: 9, timeZone: zone),
                  isAllDay: true, calendar: fixture.list),
            fixture.event(id: "early",
                          start: .make(year: 2026, month: 3, day: 8, hour: 0, minute: 30, timeZone: zone),
                          end: .make(year: 2026, month: 3, day: 8, hour: 3, minute: 30, timeZone: zone)),
            fixture.event(id: "late",
                          start: .make(year: 2026, month: 3, day: 8, hour: 23, minute: 45, timeZone: zone),
                          end: .make(year: 2026, month: 3, day: 8, hour: 23, minute: 59, timeZone: zone)),
            fixture.event(id: "overnight", start: .make(year: 2026, month: 3, day: 9, hour: 1, timeZone: zone))
        ]

        fixture.subscribe()
        let first = try #require(fixture.latest)
        #expect(first.date.today == .make(year: 2026, month: 3, day: 8, timeZone: zone))
        #expect(first.events.todayEvents.map(\.id) == ["all-day", "early", "late"])
        #expect(first.events.remainingTodayCount == 2)
        #expect(first.events.nextEvent?.id == "late")
        #expect(first.events.nextEventCountdownText == "15m")
        let query = try #require(fixture.eventQueries.first)
        #expect(query.end.timeIntervalSince(query.start) == 23 * 60 * 60)

        fixture.advance(to: .make(year: 2026, month: 3, day: 9, hour: 0, minute: 15, timeZone: zone))
        #expect(fixture.latest?.date.today == .make(year: 2026, month: 3, day: 9, timeZone: zone))
        // The all-day event ends exactly at the new day start, so it no longer overlaps.
        #expect(fixture.latest?.events.todayEvents.map(\.id) == ["overnight"])
        #expect(fixture.latest?.events.nextEvent?.id == "overnight")
        #expect(fixture.latest?.events.nextEventCountdownText == "45m")
    }

    @Test func fallBackDaySpanAndAllDayEventAcrossRepeatedHour() throws {
        let zone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let now: Date = .make(year: 2026, month: 11, day: 1, hour: 23, minute: 30, timeZone: zone)
        let fixture = EdgeCaseDashboardFixture(now: now, timeZone: zone)
        fixture.service.m_events = [
            .make(id: "all-day",
                  start: .make(year: 2026, month: 10, day: 31, timeZone: zone),
                  end: .make(year: 2026, month: 11, day: 2, timeZone: zone),
                  isAllDay: true, calendar: fixture.list),
            fixture.event(id: "late",
                          start: .make(year: 2026, month: 11, day: 1, hour: 23, minute: 45, timeZone: zone),
                          end: .make(year: 2026, month: 11, day: 1, hour: 23, minute: 59, timeZone: zone)),
            fixture.event(id: "next-day", start: .make(year: 2026, month: 11, day: 2, hour: 0, minute: 30, timeZone: zone))
        ]

        fixture.subscribe()
        let first = try #require(fixture.latest)
        #expect(first.date.today == .make(year: 2026, month: 11, day: 1, timeZone: zone))
        #expect(first.events.todayEvents.map(\.id) == ["all-day", "late"])
        #expect(first.events.nextEvent?.id == "late")
        #expect(first.events.nextEventCountdownText == "15m")
        let query = try #require(fixture.eventQueries.first)
        #expect(query.end.timeIntervalSince(query.start) == 25 * 60 * 60)

        fixture.advance(to: .make(year: 2026, month: 11, day: 2, hour: 0, minute: 15, timeZone: zone))
        #expect(fixture.latest?.events.todayEvents.map(\.id) == ["next-day"])
        #expect(fixture.latest?.events.nextEventCountdownText == "15m")
    }

    // MARK: - Multi-day and recurring events

    @Test func currentAndNextTimedEventsAdvanceAtStartAndEndBoundaries() throws {
        let start: Date = .make(year: 2026, month: 12, day: 12, hour: 9)
        let handoff: Date = .make(year: 2026, month: 12, day: 12, hour: 10)
        let end: Date = .make(year: 2026, month: 12, day: 12, hour: 11)
        let fixture = EdgeCaseDashboardFixture(now: start)
        fixture.service.m_events = [
            fixture.event(id: "next", start: handoff, end: end),
            fixture.event(id: "current", start: start, end: handoff),
            fixture.event(id: "all-day", start: .make(year: 2026, month: 12, day: 12),
                          end: .make(year: 2026, month: 12, day: 13), isAllDay: true)
        ]

        fixture.subscribe()
        let first = try #require(fixture.latest?.events)
        #expect(first.todayEvents.map(\.id) == ["all-day", "current", "next"])
        #expect(first.currentEvent?.id == "current")
        #expect(first.currentEventProgress == 0)
        #expect(first.currentEventRemainingText == "1h left")
        #expect(first.nextEvent?.id == "next")
        #expect(first.nextEventCountdownText == "1h")
        #expect(first.nextEventStartTimeText == "10:00")

        fixture.advance(to: .make(year: 2026, month: 12, day: 12, hour: 9, minute: 30))
        #expect(fixture.latest?.events.currentEventProgress == 0.5)
        #expect(fixture.latest?.events.currentEventRemainingText == "30m left")
        #expect(fixture.latest?.events.nextEventCountdownText == "30m")

        fixture.advance(to: handoff)
        #expect(fixture.latest?.events.currentEvent?.id == "next")
        #expect(fixture.latest?.events.currentEventProgress == 0)
        #expect(fixture.latest?.events.nextEvent == nil)
        #expect(fixture.latest?.events.nextEventCountdownText == nil)
        #expect(fixture.latest?.events.nextEventStartTimeText == nil)

        fixture.advance(to: end)
        #expect(fixture.latest?.events.currentEvent == nil)
        #expect(fixture.latest?.events.currentEventProgress == nil)
        #expect(fixture.latest?.events.currentEventRemainingText == nil)
        #expect(fixture.latest?.events.remainingTodayCount == 1)
    }

    @Test func recurringAndMultiDayAllDayEventsRemainInTodayCounts() throws {
        let now: Date = .make(year: 2026, month: 12, day: 12, hour: 9)
        let fixture = EdgeCaseDashboardFixture(now: now)
        fixture.service.m_events = [
            fixture.event(id: "multi-day",
                          start: .make(year: 2026, month: 12, day: 10),
                          end: .make(year: 2026, month: 12, day: 14),
                          isAllDay: true, hasRecurrenceRules: true),
            fixture.event(id: "past",
                          start: .make(year: 2026, month: 12, day: 12, hour: 8),
                          end: .make(year: 2026, month: 12, day: 12, hour: 8, minute: 30)),
            fixture.event(id: "recurring",
                          start: .make(year: 2026, month: 12, day: 12, hour: 10),
                          hasRecurrenceRules: true),
            fixture.event(id: "single", start: .make(year: 2026, month: 12, day: 12, hour: 11))
        ]

        fixture.subscribe()
        let snapshot = try #require(fixture.latest)
        #expect(snapshot.events.todayEvents.map(\.id) == ["multi-day", "past", "recurring", "single"])
        #expect(snapshot.events.todayEvents.first { $0.id == "multi-day" }?.hasRecurrenceRules == true)
        #expect(snapshot.events.todayEvents.first { $0.id == "recurring" }?.hasRecurrenceRules == true)
        #expect(snapshot.events.remainingTodayCount == 3)
        #expect(snapshot.events.nextEvent?.id == "recurring")
        #expect(snapshot.events.nextEventCountdownText == "1h")
        let multiDay = try #require(snapshot.events.todayEvents.first { $0.id == "multi-day" })
        #expect(multiDay.end.timeIntervalSince(multiDay.start) == 4 * 24 * 60 * 60)
    }

    // MARK: - Task progress

    @Test func taskRatioIgnoresOverdueAndUndatedAndUpdatesOnToggleAndServiceChange() throws {
        let now: Date = .make(year: 2026, month: 12, day: 12, hour: 9)
        let fixture = EdgeCaseDashboardFixture(now: now, showUndated: true)
        let done = fixture.reminder(id: "done", date: .make(year: 2026, month: 12, day: 12, hour: 8), completed: true)
        let pending = fixture.reminder(id: "pending", date: .make(year: 2026, month: 12, day: 12, hour: 8, minute: 30), completed: false)
        let overdue = fixture.reminder(id: "overdue", date: .make(year: 2026, month: 12, day: 11, hour: 10), completed: false)
        let overdueCompleted = fixture.reminder(id: "overdue-completed", date: .make(year: 2026, month: 12, day: 11, hour: 11), completed: true)
        let future = fixture.reminder(id: "future", date: .make(year: 2026, month: 12, day: 13, hour: 10), completed: false)
        fixture.service.m_events = [
            done, pending, overdue, overdueCompleted, future,
            fixture.event(id: "meeting", start: .make(year: 2026, month: 12, day: 12, hour: 10))
        ]
        fixture.service.m_undatedReminders = [
            fixture.undatedReminder(id: "undated", completed: false),
            fixture.undatedReminder(id: "undated-done", completed: true)
        ]

        fixture.subscribe()
        let initial = try #require(fixture.latest)
        #expect(initial.tasks.todayReminders.map(\.id) == ["done", "pending"])
        #expect(initial.tasks.overdueReminders.map(\.id) == ["overdue"])
        #expect(initial.tasks.undatedReminders?.map(\.id) == ["undated"])
        #expect(initial.tasks.doneTodayCount == 1)
        #expect(initial.tasks.totalTodayCount == 2)
        #expect(initial.tasks.progress == 0.5)

        // The service reflects the toggle before completion fires the dashboard refresh.
        fixture.service.m_events = [
            done,
            fixture.reminder(id: "pending", date: .make(year: 2026, month: 12, day: 12, hour: 8, minute: 30), completed: true),
            overdue, overdueCompleted, future,
            fixture.event(id: "meeting", start: .make(year: 2026, month: 12, day: 12, hour: 10))
        ]
        var didComplete = false
        fixture.viewModel.toggleReminderCompletion(id: "pending", complete: true)
            .subscribe(onCompleted: { didComplete = true })
            .disposed(by: fixture.bag)
        fixture.sync()
        #expect(didComplete)

        #expect(fixture.latest?.tasks.todayReminders.map(\.id) == ["done", "pending"])
        #expect(fixture.latest?.tasks.doneTodayCount == 2)
        #expect(fixture.latest?.tasks.totalTodayCount == 2)
        #expect(fixture.latest?.tasks.progress == 1)

        fixture.service.m_events = [done, pending, overdue, overdueCompleted, future]
        fixture.service.changeObserver.onNext(())
        fixture.advance(to: fixture.refreshScheduler.now.addingTimeInterval(0.15))
        #expect(fixture.latest?.tasks.doneTodayCount == 1)
        #expect(fixture.latest?.tasks.progress == 0.5)
        #expect(fixture.latest?.events.todayEvents == [])
    }

    // MARK: - Authorization degradation

    @Test func deniedAuthorizationProducesEmptyModulesAndPrivacyURLs() throws {
        let now: Date = .make(year: 2026, month: 12, day: 12, hour: 9)
        let fixture = EdgeCaseDashboardFixture(now: now, showUndated: true)
        fixture.service.m_hasCalendarAccess = false
        fixture.service.m_hasReminderAccess = false
        fixture.service.m_events = [
            fixture.event(id: "meeting", start: now),
            fixture.reminder(id: "due", date: now, completed: false)
        ]
        fixture.service.m_undatedReminders = [fixture.undatedReminder(id: "undated", completed: false)]

        fixture.subscribe()
        let denied = try #require(fixture.latest)
        #expect(denied.authorization == .init(hasCalendarAccess: false, hasReminderAccess: false))
        #expect(denied.events.todayEvents == [])
        #expect(denied.events.nextEvent == nil)
        #expect(denied.events.nextEventCountdownText == nil)
        #expect(denied.tasks.todayReminders == [])
        #expect(denied.tasks.overdueReminders == [])
        #expect(denied.tasks.undatedReminders == nil)
        #expect(fixture.eventQueries.isEmpty)

        var openedURLs: [URL] = []
        fixture.workspace.didOpenURL = { openedURLs.append($0) }
        #expect(fixture.viewModel.openPrivacySettings(for: .event))
        #expect(fixture.viewModel.openPrivacySettings(for: .reminder))
        #expect(openedURLs.map(\.absoluteString) == [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders"
        ])

        fixture.service.m_hasReminderAccess = true
        fixture.service.changeObserver.onNext(())
        fixture.advance(to: fixture.refreshScheduler.now.addingTimeInterval(0.15))
        let partial = try #require(fixture.latest)
        #expect(partial.authorization == .init(hasCalendarAccess: false, hasReminderAccess: true))
        #expect(partial.tasks.todayReminders.map(\.id) == ["due"])
        #expect(partial.tasks.undatedReminders?.map(\.id) == ["undated"])
        #expect(partial.events.todayEvents == [])
        #expect(fixture.eventQueries.isEmpty)
    }

    // MARK: - Quick actions

    @Test func quickActionsForwardExactArgumentsAndTriggerDashboardRefresh() throws {
        let zone = try #require(TimeZone(identifier: "America/New_York"))
        let now: Date = .make(year: 2026, month: 12, day: 12, hour: 9, timeZone: zone)
        let fixture = EdgeCaseDashboardFixture(now: now, timeZone: zone)
        fixture.service.m_events = [fixture.event(id: "old", start: .make(year: 2026, month: 12, day: 12, hour: 10, timeZone: zone))]
        fixture.subscribe()

        var reminderArgs: CreateReminderArgs?
        var eventArgs: CreateEventArgs?
        var rescheduleArgs: RescheduleReminderArgs?
        fixture.service.spyCreateReminderObservable.subscribe(onNext: { reminderArgs = $0 }).disposed(by: fixture.bag)
        fixture.service.spyCreateEventObservable.subscribe(onNext: { eventArgs = $0 }).disposed(by: fixture.bag)
        fixture.service.spyRescheduleReminderObservable.subscribe(onNext: { rescheduleArgs = $0 }).disposed(by: fixture.bag)

        // A service-side change paired with the mutation proves the mutation refreshes the dashboard.
        fixture.service.m_events = [fixture.event(id: "fresh", start: .make(year: 2026, month: 12, day: 12, hour: 11, timeZone: zone))]

        let reminderDate: Date = .make(year: 2026, month: 12, day: 12, hour: 14, timeZone: zone)
        fixture.viewModel.quickCreateReminder(
            title: "Buy milk",
            calendarId: fixture.list.id,
            date: reminderDate,
            isAllDay: false,
            notes: "from store"
        )
        .subscribe()
        .disposed(by: fixture.bag)
        fixture.sync()

        #expect(reminderArgs?.title == "Buy milk")
        #expect(reminderArgs?.calendar == fixture.list.id)
        #expect(reminderArgs?.date == reminderDate)
        #expect(reminderArgs?.isAllDay == false)
        #expect(reminderArgs?.notes == "from store")
        #expect(fixture.latest?.events.todayEvents.map(\.id) == ["fresh"])

        let start: Date = .make(year: 2026, month: 12, day: 12, hour: 15, timeZone: zone)
        let end: Date = .make(year: 2026, month: 12, day: 12, hour: 16, timeZone: zone)
        fixture.viewModel.quickCreateEvent(
            title: "Standup",
            calendarId: fixture.list.id,
            start: start,
            end: end,
            isAllDay: false
        )
        .subscribe()
        .disposed(by: fixture.bag)
        fixture.sync()

        #expect(eventArgs?.title == "Standup")
        #expect(eventArgs?.calendar == fixture.list.id)
        #expect(eventArgs?.start == start)
        #expect(eventArgs?.end == end)
        #expect(eventArgs?.isAllDay == false)
        #expect(eventArgs?.location == nil)
        #expect(eventArgs?.url == nil)
        #expect(eventArgs?.notes == nil)
        #expect(eventArgs?.alertOffset == nil)
        #expect(eventArgs?.timeZone == zone)

        let rescheduleDate: Date = .make(year: 2026, month: 12, day: 13, hour: 9, timeZone: zone)
        fixture.viewModel.rescheduleReminder(id: "buy-milk", to: rescheduleDate, isAllDay: true)
            .subscribe()
            .disposed(by: fixture.bag)
        fixture.sync()

        #expect(rescheduleArgs?.date == rescheduleDate)
        #expect(rescheduleArgs?.isAllDay == true)
    }
}

private final class EdgeCaseDashboardFixture {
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
    private(set) var eventQueries: [EventsArgs] = []

    init(now: Date, timeZone: TimeZone = .utc, showUndated: Bool = false) {
        let calendar = Calendar.gregorian.with(locale: Locale(identifier: "en_US")).with(timeZone: timeZone)
        dateProvider = MockDateProvider(calendar: calendar, now: now)
        service = MockCalendarServiceProvider(calendars: [list], dateProvider: dateProvider)
        workspace = MockWorkspaceServiceProvider(localStorage: storage, dateProvider: dateProvider)
        scheduler = HistoricalScheduler(initialClock: now)
        refreshScheduler = HistoricalScheduler(initialClock: now)
        registerDefaultPrefs(in: storage, calendar: calendar, preferredLocalizations: ["en"])
        if showUndated {
            storage.edgeDockShowUndatedReminders = true
        }

        let settings = SettingsViewModel(
            autoLauncher: MockAutoLauncher(),
            autoUpdater: MockAutoUpdater(),
            dateProvider: dateProvider,
            workspace: workspace,
            localStorage: storage,
            notificationCenter: NotificationCenter(),
            scheduler: scheduler
        )
        viewModel = EdgeDockViewModel(
            calendarService: service,
            dateProvider: dateProvider,
            settings: settings,
            enabledCalendarIDs: enabledCalendarIDs.asObservable(),
            workspace: workspace,
            scheduler: scheduler,
            refreshScheduler: refreshScheduler
        )

        service.spyEventsObservable
            .subscribe(onNext: { [weak self] in self?.eventQueries.append($0) })
            .disposed(by: bag)
    }

    func subscribe() {
        viewModel.snapshot
            .subscribe(onNext: { [weak self] in self?.latest = $0 })
            .disposed(by: bag)
        sync()
    }

    func sync() {
        scheduler.advanceTo(scheduler.clock)
    }

    func advance(to date: Date) {
        dateProvider.now = date
        refreshScheduler.advanceTo(date)
        scheduler.advanceTo(date)
    }

    /// Changes `now` without advancing the refresh clock; only the injected calendar notification drives the update.
    func move(to date: Date, notifyCalendarUpdated: Bool) {
        dateProvider.now = date
        if notifyCalendarUpdated {
            dateProvider.notifyCalendarUpdated()
        }
        sync()
    }

    func event(
        id: String,
        start: Date,
        end: Date? = nil,
        isAllDay: Bool = false,
        hasRecurrenceRules: Bool = false
    ) -> EventModel {
        .make(
            id: id,
            start: start,
            end: end,
            isAllDay: isAllDay,
            calendar: list,
            hasRecurrenceRules: hasRecurrenceRules
        )
    }

    func reminder(id: String, date: Date, completed: Bool) -> EventModel {
        .make(id: id, start: date, type: .reminder(completed: completed), calendar: list)
    }

    func undatedReminder(id: String, completed: Bool) -> EventModel {
        .make(
            id: id,
            start: dateProvider.now,
            type: .reminder(completed: completed),
            calendar: list,
            isUndated: true
        )
    }
}
