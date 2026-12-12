import Foundation
import RxSwift

struct EdgeDockDashboardSnapshot: Equatable {
    let date: EdgeDockDateState
    let tasks: EdgeDockTasksState
    let events: EdgeDockEventsState
    let authorization: EdgeDockAuthorizationState
    let inbox: EdgeDockInboxState

    init(
        date: EdgeDockDateState,
        tasks: EdgeDockTasksState,
        events: EdgeDockEventsState,
        authorization: EdgeDockAuthorizationState,
        inbox: EdgeDockInboxState = .empty
    ) {
        self.date = date
        self.tasks = tasks
        self.events = events
        self.authorization = authorization
        self.inbox = inbox
    }
}

struct EdgeDockInboxState: Equatable {
    let pendingItems: [CaptureItem]
    let archivedItems: [CaptureItem]
    let pendingCount: Int
    let searchQuery: String

    var visibleItems: [CaptureItem] {
        guard !searchQuery.isEmpty else { return pendingItems }
        return pendingItems.filter { $0.matches(query: searchQuery) }
    }

    static let empty = Self(pendingItems: [], archivedItems: [], pendingCount: 0, searchQuery: "")
}

struct EdgeDockDateState: Equatable {
    let today: Date
    let weekdayText: String
    let monthText: String
    let lunarDate: ChineseLunarDate?
    let solarTerm: ChineseSolarTerm?
    let selectedDate: Date
}

struct EdgeDockTasksState: Equatable {
    let todayReminders: [EventModel]
    let overdueReminders: [EventModel]
    /// Nil when the group is disabled or Reminders access is unavailable.
    let undatedReminders: [EventModel]?

    var doneTodayCount: Int { todayReminders.count { $0.type == .reminder(completed: true) } }
    var totalTodayCount: Int { todayReminders.count }
    var progress: Double { totalTodayCount == 0 ? 0 : Double(doneTodayCount) / Double(totalTodayCount) }
}

struct EdgeDockEventsState: Equatable {
    let todayEvents: [EventModel]
    let remainingTodayCount: Int
    let nextEvent: EventModel?
    let nextEventCountdownText: String?
}

struct EdgeDockAuthorizationState: Equatable {
    let hasCalendarAccess: Bool
    let hasReminderAccess: Bool
}

final class EdgeDockViewModel {
    let isEnabled: Observable<Bool>
    let snapshot: Observable<EdgeDockDashboardSnapshot>

    private let calendarService: CalendarServiceProviding
    private let dateProvider: DateProviding
    private let workspace: WorkspaceServiceProviding
    private let scheduler: SchedulerType
    private let captureStore: CaptureStoring?
    private let captureConverter: CaptureConverting?
    private let selectedDate = BehaviorSubject<Date?>(value: nil)
    private let inboxSearchQuery = BehaviorSubject(value: "")
    private let refreshRequests = PublishSubject<Void>()

    init(
        calendarService: CalendarServiceProviding,
        dateProvider: DateProviding,
        settings: EdgeDockSettings,
        enabledCalendarIDs: Observable<[String]>,
        workspace: WorkspaceServiceProviding,
        scheduler: SchedulerType,
        refreshScheduler: SchedulerType,
        captureStore: CaptureStoring? = nil,
        captureConverter: CaptureConverting? = nil
    ) {
        self.calendarService = calendarService
        self.dateProvider = dateProvider
        self.workspace = workspace
        self.scheduler = scheduler
        self.captureStore = captureStore
        self.captureConverter = captureConverter
        isEnabled = settings.edgeDockEnabled.distinctUntilChanged().observe(on: scheduler)

        let refresh = Observable.merge(
            calendarService.changeObservable.map { false },
            refreshRequests.map { true }
        )
        .flatMapLatest { immediate -> Observable<Void> in
            if immediate { return .just(()) }
            return Observable<Int>.timer(.milliseconds(150), scheduler: refreshScheduler).void()
        }

        let clock = Observable.merge(
            Observable<Int>.interval(.seconds(30), scheduler: refreshScheduler).map { _ in false },
            dateProvider.calendarUpdated.map { _ in false },
            refresh.map { true }
        )
        .startWith(true)
        .observe(on: scheduler)
        .map { refresh -> (now: Date, day: DockDay, refresh: Bool) in
            let now = dateProvider.now
            return (now, DockDay(now: now, calendar: dateProvider.calendar), refresh)
        }
        .share(replay: 1)

        let days = clock.map(\.day).distinctUntilChanged()
        // One clock emission can both cross midnight and request a refresh.
        let queryDays = clock.distinctUntilChanged { previous, current in
            previous.day == current.day && !current.refresh
        }.map(\.day)
        let queries = Observable.combineLatest(
            queryDays,
            enabledCalendarIDs.map { $0.sorted() }.distinctUntilChanged(),
            settings.edgeDockShowUndatedReminders.distinctUntilChanged()
        )
        .observe(on: scheduler)
        .map { day, ids, showUndated in
            DashboardQuery(
                day: day,
                calendarIDs: ids,
                showUndated: showUndated,
                authorization: EdgeDockAuthorizationState(
                    hasCalendarAccess: calendarService.hasAccess(to: .event),
                    hasReminderAccess: calendarService.hasAccess(to: .reminder)
                )
            )
        }
        .share(replay: 1)

        let data = queries
            .flatMapLatest { query in
                loadDashboard(for: query, calendarService: calendarService)
                    .observe(on: scheduler)
                    .asObservable()
                    .map { (query, $0) }
            }
            .map(Optional.some)
            .startWith(nil)

        let dates = Observable.combineLatest(
            days,
            selectedDate.asObservable(),
            settings.edgeDockShowLunar.distinctUntilChanged()
        )
        .observe(on: scheduler)
        .map { day, selection, showLunar in (day, dateState(for: day, selected: selection, showLunar: showLunar)) }

        let inbox = Observable.combineLatest(captureStore?.items ?? .just([]), inboxSearchQuery.distinctUntilChanged())
            .observe(on: scheduler)
            .map { items, query in
                let pending = items.filter { $0.status == .pending }
                return EdgeDockInboxState(
                    pendingItems: pending,
                    archivedItems: items.filter { $0.status == .archived },
                    pendingCount: pending.count,
                    searchQuery: query
                )
            }

        let dashboard = Observable.combineLatest(clock, dates, queries, data, inbox)
            .compactMap { time, date, query, response, inbox -> EdgeDockDashboardSnapshot? in
                guard time.day == date.0, time.day == query.day else { return nil }
                let data = response.flatMap { $0.0 == query ? $0.1 : nil }
                    ?? DashboardData.empty(showUndated: query.canShowUndated)
                return EdgeDockDashboardSnapshot(
                    date: date.1,
                    tasks: data.tasks,
                    events: eventsState(for: data.events, now: time.now, calendar: time.day.calendar),
                    authorization: query.authorization,
                    inbox: inbox
                )
            }
            .distinctUntilChanged()
            .share(replay: 1)

        snapshot = isEnabled
            .flatMapLatest { $0 ? dashboard : .empty() }
    }

    func selectDate(_ date: Date) {
        selectedDate.onNext(date)
    }

    func toggleReminderCompletion(id: String, complete: Bool) -> Completable {
        mutate { [calendarService] in
            calendarService.completeReminder(id: id, complete: complete, allowLegacyRecovery: false)
        }
    }

    func rescheduleReminder(id: String, to date: Date, isAllDay: Bool) -> Completable {
        mutate { [calendarService] in
            calendarService.rescheduleReminder(
                id: id, to: date, isAllDay: isAllDay, preserveCompletion: true, preserveAlarms: true
            )
        }
    }

    func quickCreateReminder(title: String, calendarId: String, date: Date, isAllDay: Bool, notes: String?) -> Completable {
        mutate { [calendarService] in
            calendarService.createReminder(title: title, calendar: calendarId, date: date, isAllDay: isAllDay, notes: notes)
        }
    }

    func quickCreateEvent(title: String, calendarId: String, start: Date, end: Date, isAllDay: Bool) -> Completable {
        mutate { [calendarService, dateProvider] in
            calendarService.createEvent(
                title: title,
                calendar: calendarId,
                start: start,
                end: end,
                isAllDay: isAllDay,
                location: nil,
                url: nil,
                notes: nil,
                alertOffset: nil,
                timeZone: dateProvider.calendar.timeZone
            )
        }
    }

    func openEvent(_ event: EventModel) {
        workspace.open(event)
    }

    @discardableResult
    func addCapture(text: String) -> CaptureItem? {
        captureStore?.add(text: text)
    }

    func searchCaptures(query: String) {
        inboxSearchQuery.onNext(query.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    @discardableResult
    func updateCapture(id: UUID, text: String) -> Bool {
        captureStore?.update(id: id, text: text) ?? false
    }

    @discardableResult
    func deleteCapture(id: UUID) -> Bool {
        captureStore?.delete(id: id) ?? false
    }

    @discardableResult
    func archiveCapture(id: UUID) -> Bool {
        captureStore?.archive(id: id) ?? false
    }

    @discardableResult
    func restoreCapture(id: UUID) -> Bool {
        captureStore?.restore(id: id) ?? false
    }

    func convertCaptureToReminder(id: UUID, calendarId: String, date: Date, isAllDay: Bool) -> Completable {
        mutate { [captureConverter] in
            captureConverter?.convertToReminder(id: id, calendarId: calendarId, date: date, isAllDay: isAllDay, archive: true)
                ?? .error(CaptureConversionError.captureUnavailable)
        }
    }

    func convertCaptureToEvent(id: UUID, calendarId: String, start: Date, end: Date, isAllDay: Bool) -> Completable {
        mutate { [captureConverter] in
            captureConverter?.convertToEvent(id: id, calendarId: calendarId, start: start, end: end, isAllDay: isAllDay, archive: true)
                ?? .error(CaptureConversionError.captureUnavailable)
        }
    }

    /// Opens the system privacy pane from the optional permission card. This is a
    /// user-initiated, non-blocking action: local-first data stays available and the
    /// dashboard never depends on it. `hasAccess(to:)` continues to gate only the
    /// matching system query (it returns `true` for the local store).
    @discardableResult
    func openPrivacySettings(for entity: CalendarEntityType) -> Bool {
        workspace.open(.privacySettings(for: entity == .event ? .calendars : .reminders))
    }

    func refresh() {
        refreshRequests.onNext(())
    }

    private func mutate(_ operation: @escaping () -> Completable) -> Completable {
        Completable.deferred(operation)
            .subscribe(on: scheduler)
            .observe(on: scheduler)
            .do(onCompleted: { [refreshRequests] in refreshRequests.onNext(()) })
    }
}

private struct DockDay: Equatable {
    let start: Date
    let end: Date
    let calendar: Calendar

    init(now: Date, calendar: Calendar) {
        self.calendar = calendar
        let interval = calendar.dateInterval(of: .day, for: now)!
        start = interval.start
        end = interval.end
    }
}

private struct DashboardQuery: Equatable {
    let day: DockDay
    let calendarIDs: [String]
    let showUndated: Bool
    let authorization: EdgeDockAuthorizationState

    var canShowUndated: Bool { showUndated && authorization.hasReminderAccess }
}

private struct DashboardData {
    let tasks: EdgeDockTasksState
    let events: [EventModel]

    static func empty(showUndated: Bool) -> Self {
        .init(tasks: .init(todayReminders: [], overdueReminders: [], undatedReminders: showUndated ? [] : nil), events: [])
    }
}

private func loadDashboard(for query: DashboardQuery, calendarService: CalendarServiceProviding) -> Single<DashboardData> {
    guard !query.calendarIDs.isEmpty else { return .just(.empty(showUndated: query.canShowUndated)) }

    let day = query.day
    let events = query.authorization.hasCalendarAccess
        ? calendarService.calendarEvents(from: day.start, to: day.end, calendars: query.calendarIDs).catchAndReturn([])
        : .just([])
    let reminders = query.authorization.hasReminderAccess
        ? calendarService.dueAndOverdueReminders(on: day.start, calendars: query.calendarIDs).catchAndReturn([])
        : .just([])
    let undated = query.canShowUndated
        ? calendarService.undatedIncompleteReminders(calendars: query.calendarIDs).catchAndReturn([])
        : .just([])

    return Single.zip(events, reminders, undated).map { events, reminders, undated in
        let dated = reminders.filter { $0.type.isReminder && !$0.isUndated }.sorted(by: eventOrder)
        return DashboardData(
            tasks: EdgeDockTasksState(
                todayReminders: dated.filter { $0.start >= day.start && $0.start < day.end },
                overdueReminders: dated.filter { $0.start < day.start && $0.type == .reminder(completed: false) },
                undatedReminders: query.canShowUndated ? undated : nil
            ),
            events: events.filter {
                !$0.type.isReminder && $0.start < day.end && ($0.end > day.start || $0.start >= day.start)
            }.sorted(by: eventOrder)
        )
    }
}

private func eventOrder(_ first: EventModel, _ second: EventModel) -> Bool {
    (first.start, first.id) < (second.start, second.id)
}

private func dateState(for day: DockDay, selected: Date?, showLunar: Bool) -> EdgeDockDateState {
    let calendar = day.calendar
    return EdgeDockDateState(
        today: day.start,
        weekdayText: DateFormatter(template: "EEEE", calendar: calendar).string(from: day.start),
        monthText: DateFormatter(template: "LLLL", calendar: calendar).string(from: day.start),
        lunarDate: showLunar ? ChineseLunarDate(from: day.start, timeZone: calendar.timeZone) : nil,
        solarTerm: showLunar ? solarTerm(on: day) : nil,
        selectedDate: selected.map(calendar.startOfDay(for:)) ?? day.start
    )
}

private func solarTerm(on day: DockDay) -> ChineseSolarTerm? {
    let localCalendar = Calendar(identifier: .gregorian).with(timeZone: day.calendar.timeZone)
    let shanghaiCalendar = localCalendar.with(timeZone: .shanghai)
    let localDate = localCalendar.dateComponents([.year, .month, .day], from: day.start)
    return shanghaiCalendar.date(from: localDate).flatMap(ChineseSolarTerm.init(from:))
}

private func eventsState(for events: [EventModel], now: Date, calendar: Calendar) -> EdgeDockEventsState {
    let nextEvent = events.first { !$0.isAllDay && $0.start > now }
    return EdgeDockEventsState(
        todayEvents: events,
        remainingTodayCount: events.count { $0.end > now || $0.start > now },
        nextEvent: nextEvent,
        nextEventCountdownText: nextEvent.flatMap { event in
            let formatter = DateComponentsFormatter()
            formatter.calendar = calendar
            formatter.unitsStyle = .abbreviated
            formatter.allowedUnits = [.hour, .minute]
            let roundedMinutes = ceil(event.start.timeIntervalSince(now) / 60)
            return formatter.string(from: roundedMinutes * 60)
        }
    )
}
