import Foundation
import RxSwift

struct EdgeDockDashboardSnapshot: Equatable {
    let date: EdgeDockDateState
    let tasks: EdgeDockTasksState
    let events: EdgeDockEventsState
    let authorization: EdgeDockAuthorizationState
    let inbox: EdgeDockInboxState
    let pomodoro: EdgeDockPomodoroState
    let focusStats: EdgeDockFocusStatsState

    init(
        date: EdgeDockDateState,
        tasks: EdgeDockTasksState,
        events: EdgeDockEventsState,
        authorization: EdgeDockAuthorizationState,
        inbox: EdgeDockInboxState = .empty,
        pomodoro: EdgeDockPomodoroState = .idle,
        focusStats: EdgeDockFocusStatsState = .empty
    ) {
        self.date = date
        self.tasks = tasks
        self.events = events
        self.authorization = authorization
        self.inbox = inbox
        self.pomodoro = pomodoro
        self.focusStats = focusStats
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
    let shortMonthText: String
    let shortWeekdayText: String
    let lunarDate: ChineseLunarDate?
    let solarTerm: ChineseSolarTerm?
    let selectedDate: Date
    /// List colors per day, mirroring the Workspace sidebar mini calendar.
    var markers: [Date: [String]] = [:]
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
    let currentEvent: EventModel?
    let currentEventRemainingText: String?
    let currentEventProgress: Double?
    let nextEventStartTimeText: String?

    init(
        todayEvents: [EventModel],
        remainingTodayCount: Int,
        nextEvent: EventModel?,
        nextEventCountdownText: String?,
        currentEvent: EventModel? = nil,
        currentEventRemainingText: String? = nil,
        currentEventProgress: Double? = nil,
        nextEventStartTimeText: String? = nil
    ) {
        self.todayEvents = todayEvents
        self.remainingTodayCount = remainingTodayCount
        self.nextEvent = nextEvent
        self.nextEventCountdownText = nextEventCountdownText
        self.currentEvent = currentEvent
        self.currentEventRemainingText = currentEventRemainingText
        self.currentEventProgress = currentEventProgress
        self.nextEventStartTimeText = nextEventStartTimeText
    }
}

struct EdgeDockAuthorizationState: Equatable {
    let hasCalendarAccess: Bool
    let hasReminderAccess: Bool
}

final class EdgeDockViewModel {
    let isEnabled: Observable<Bool>
    let snapshot: Observable<EdgeDockDashboardSnapshot>

    /// When wired by the controller, event opens reveal the event in the workspace
    /// instead of opening the event's URL directly.
    var onRevealEvent: ((EventModel) -> Void)?

    private let calendarService: CalendarServiceProviding
    private let dateProvider: DateProviding
    private let workspace: WorkspaceServiceProviding
    private let workspaceDataProvider: WorkspaceDataProviding?
    private let scheduler: SchedulerType
    private let captureStore: CaptureStoring?
    private let captureConverter: CaptureConverting?
    private let pomodoroTimer: PomodoroTimer?
    private let focusStore: FocusStoring?
    private let selectedDate = BehaviorSubject<Date?>(value: nil)
    private let selectedPomodoroTargetId = BehaviorSubject<String?>(value: nil)
    private let inboxSearchQuery = BehaviorSubject(value: "")
    private let refreshRequests = PublishSubject<Void>()
    private let disposeBag = DisposeBag()
    private var latestTimeBlocks: [WorkspaceTimeBlockItem] = []
    private var latestEvents: [WorkspaceCalendarEventItem] = []

    init(
        calendarService: CalendarServiceProviding,
        dateProvider: DateProviding,
        settings: EdgeDockSettings,
        enabledCalendarIDs: Observable<[String]>,
        workspace: WorkspaceServiceProviding,
        scheduler: SchedulerType,
        refreshScheduler: SchedulerType,
        captureStore: CaptureStoring? = nil,
        captureConverter: CaptureConverting? = nil,
        workspaceDataProvider: WorkspaceDataProviding? = nil,
        pomodoroTimer: PomodoroTimer? = nil,
        focusStore: FocusStoring? = nil,
        alwaysIncludeUnscheduled: Bool = false
    ) {
        self.calendarService = calendarService
        self.dateProvider = dateProvider
        self.workspace = workspace
        self.workspaceDataProvider = workspaceDataProvider
        self.scheduler = scheduler
        self.captureStore = captureStore
        self.captureConverter = captureConverter
        self.pomodoroTimer = pomodoroTimer
        self.focusStore = focusStore
        isEnabled = settings.edgeDockEnabled.distinctUntilChanged().observe(on: scheduler)

        let workspaceChanges: Observable<Void>
        if let workspaceDataProvider, !(calendarService is LocalCalendarServiceProvider) {
            workspaceChanges = Observable.merge(
                workspaceDataProvider.tasks.skip(1).void().catch { _ in .empty() },
                workspaceDataProvider.timeBlocks.skip(1).void().catch { _ in .empty() },
                workspaceDataProvider.events.skip(1).void().catch { _ in .empty() }
            )
        } else {
            // The local calendar service already observes the shared store's writes.
            workspaceChanges = .empty()
        }

        let refresh = Observable.merge(
            calendarService.changeObservable.map { false },
            workspaceChanges.map { false },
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
        let showUndatedReminders = alwaysIncludeUnscheduled
            ? Observable.just(true)
            : settings.edgeDockShowUndatedReminders.distinctUntilChanged()
        let queries = Observable.combineLatest(
            queryDays,
            enabledCalendarIDs.map { $0.sorted() }.distinctUntilChanged(),
            showUndatedReminders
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

        let markers: Observable<[Date: [String]]>
        if let workspaceDataProvider {
            markers = Observable.combineLatest(
                // A checkmark doesn't change which list colors appear on a day.
                workspaceDataProvider.timeBlocks.distinctUntilChanged { previous, current in
                    previous.elementsEqual(current) {
                        $0.listId == $1.listId && $0.startDate == $1.startDate && $0.endDate == $1.endDate
                    }
                },
                workspaceDataProvider.events.distinctUntilChanged { previous, current in
                    previous.elementsEqual(current) {
                        $0.listId == $1.listId && $0.startDate == $1.startDate && $0.endDate == $1.endDate
                    }
                },
                workspaceDataProvider.lists,
                workspaceDataProvider.eventCalendars,
                dateProvider.calendarUpdated.startWith(dateProvider.calendar)
            )
            .observe(on: scheduler)
            .map { blocks, events, taskLists, calendars, cal -> [Date: [String]] in
                // Some providers use the same collections for tasks and events.
                var seen = Set<UUID>()
                let lists = (taskLists + calendars).filter { seen.insert($0.id).inserted }
                let order = Dictionary(uniqueKeysWithValues: lists.enumerated().map { ($1.id, $0) })
                let colors = Dictionary(uniqueKeysWithValues: lists.map { ($0.id, $0.colorHex) })
                var perDay: [Date: Set<UUID>] = [:]
                func add(listId: UUID, start: Date, end: Date) {
                    var day = cal.startOfDay(for: start)
                    var guardCount = 0
                    while day < end, guardCount < 62 {
                        perDay[day, default: []].insert(listId)
                        guard let next = cal.dateInterval(of: .day, for: day)?.end, next > day else { break }
                        day = next
                        guardCount += 1
                    }
                }
                blocks.forEach { add(listId: $0.listId, start: $0.startDate, end: $0.endDate) }
                events.forEach { add(listId: $0.listId, start: $0.startDate, end: $0.endDate) }
                return perDay.mapValues { ids in
                    ids.filter { colors[$0] != nil }
                        .sorted { (order[$0] ?? .max) < (order[$1] ?? .max) }
                        .prefix(3)
                        .compactMap { colors[$0] }
                }
            }
            .catch { _ in .just([:]) }
            .share(replay: 1)
        } else {
            markers = .just([:])
        }

        let dates = Observable.combineLatest(
            days,
            selectedDate.asObservable(),
            settings.edgeDockShowLunar.distinctUntilChanged(),
            markers
        )
        .observe(on: scheduler)
        .map { day, selection, showLunar, markers in
            (day, dateState(for: day, selected: selection, showLunar: showLunar, markers: markers))
        }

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

        let sharedWorkspaceBlocks = workspaceDataProvider?.timeBlocks
            .catch { _ in .just([]) }
            .share(replay: 1) ?? .just([])
        let sharedWorkspaceEvents = workspaceDataProvider?.events
            .catch { _ in .just([]) }
            .share(replay: 1) ?? .just([])
        let selectedTargetStream = selectedPomodoroTargetId.asObservable().distinctUntilChanged().observe(on: scheduler)

        let pomodoroState: Observable<EdgeDockPomodoroState> = pomodoroTimer.map { timer in
            Observable.combineLatest(
                timer.state,
                clock,
                sharedWorkspaceBlocks,
                sharedWorkspaceEvents,
                selectedTargetStream
            )
            .map { state, time, blocks, events, preferredTargetId in
                let targets: [EdgeDockPomodoroTarget]
                let selectedTargetId: String?
                let resolvedTitle: String?
                if state.hasSession {
                    targets = []
                    selectedTargetId = nil
                    resolvedTitle = state.taskTitle
                } else {
                    let resolved = Self.resolvePomodoroSelection(
                        at: time.now,
                        blocks: blocks,
                        events: events,
                        preferredTargetId: preferredTargetId,
                        calendar: time.day.calendar
                    )
                    targets = resolved.targets
                    selectedTargetId = resolved.selectedTarget?.id
                    resolvedTitle = resolved.selectedTarget?.title
                }
                return EdgeDockPomodoroState(
                    isRunning: state.isRunning,
                    hasSession: state.hasSession,
                    hasPendingSave: state.hasPendingSave,
                    remainingSeconds: state.displaySeconds,
                    totalSeconds: state.totalSeconds,
                    durationMinutes: state.durationMinutes,
                    remainingText: state.formattedClockText,
                    progress: state.progress,
                    phaseTitle: state.phaseTitle,
                    statusText: state.statusText,
                    taskTitle: resolvedTitle,
                    targets: targets,
                    selectedTargetId: selectedTargetId,
                    phase: state.phase,
                    isOverflowing: state.isOverflowing,
                    overflowSeconds: state.overflowSeconds,
                    completedFocusRounds: state.completedFocusRounds,
                    longBreakInterval: state.longBreakInterval,
                    overflowEnabled: state.overflowEnabled,
                    ambientSound: state.ambientSound
                )
            }
            .distinctUntilChanged()
            .share(replay: 1)
        } ?? .just(.idle)

        let focusStatsState: Observable<EdgeDockFocusStatsState> = focusStore.map { store in
            Observable.combineLatest(store.sessions, clock)
                .map { sessions, time -> EdgeDockFocusStatsState in
                    let calendar = time.day.calendar
                    let day = TimeAnalyticsService.range(for: .day, selected: time.now, calendar: calendar)
                    let week = TimeAnalyticsService.range(for: .week, selected: time.now, calendar: calendar)
                    let month = TimeAnalyticsService.range(for: .month, selected: time.now, calendar: calendar)
                    let window = DateInterval(start: min(day.start, week.start, month.start),
                                              end: max(day.end, week.end, month.end))
                    let recorded = FocusTimeAccounting.recorded(sessions, before: time.now, in: window)
                    let pieces = FocusTimeAccounting.slices(recorded: recorded)
                    func total(in period: DateInterval) -> String {
                        AnalyticsFormat.duration(pieces.reduce(0) { $0 + $1.seconds(from: period.start, to: period.end) })
                    }
                    return EdgeDockFocusStatsState(todayText: total(in: day),
                                                  weekText: total(in: week),
                                                  monthText: total(in: month))
                }
                .distinctUntilChanged()
                .share(replay: 1)
        } ?? .just(.empty)

        // Compute events/tasks/date slice upstream of 1 Hz Pomodoro ticks so counting
        // down never re-runs eventsState or allocates formatters every second.
        let baseDashboard = Observable.combineLatest(clock, dates, queries, data, inbox, focusStatsState)
            .compactMap { time, date, query, response, inbox, focusStats -> (EdgeDockDateState, EdgeDockTasksState, EdgeDockEventsState, EdgeDockAuthorizationState, EdgeDockInboxState, EdgeDockFocusStatsState)? in
                guard time.day == date.0, time.day == query.day else { return nil }
                let resolved = response.flatMap { $0.0 == query ? $0.1 : nil }
                    ?? DashboardData.empty(showUndated: query.canShowUndated)
                return (
                    date.1,
                    resolved.tasks,
                    eventsState(for: resolved.events, now: time.now, calendar: time.day.calendar),
                    query.authorization,
                    inbox,
                    focusStats
                )
            }

        let dashboard = Observable.combineLatest(baseDashboard, pomodoroState)
            .map { base, pomodoro -> EdgeDockDashboardSnapshot in
                EdgeDockDashboardSnapshot(
                    date: base.0,
                    tasks: base.1,
                    events: base.2,
                    authorization: base.3,
                    inbox: base.4,
                    pomodoro: pomodoro,
                    focusStats: base.5
                )
            }
            .distinctUntilChanged()
            .share(replay: 1)

        snapshot = isEnabled
            .flatMapLatest { $0 ? dashboard : .empty() }

        // Pomodoro controls only need live workspace blocks/events while the dock
        // is enabled; reuse the shared streams instead of opening duplicate subscriptions.
        isEnabled
            .flatMapLatest { enabled -> Observable<[WorkspaceTimeBlockItem]> in
                enabled ? sharedWorkspaceBlocks : .empty()
            }
            .observe(on: scheduler)
            .subscribe(onNext: { [weak self] blocks in
                self?.latestTimeBlocks = blocks
            })
            .disposed(by: disposeBag)

        isEnabled
            .flatMapLatest { enabled -> Observable<[WorkspaceCalendarEventItem]> in
                enabled ? sharedWorkspaceEvents : .empty()
            }
            .observe(on: scheduler)
            .subscribe(onNext: { [weak self] events in
                self?.latestEvents = events
            })
            .disposed(by: disposeBag)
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

    func quickCreateUnscheduledTask(title: String, calendarId: String) -> Completable {
        mutate { [calendarService, workspaceDataProvider, dateProvider] in
            let raw = title.trimmingCharacters(in: .whitespacesAndNewlines)
            let parsed = QuickCaptureParser.parse(
                raw,
                referenceDate: dateProvider.now,
                calendar: dateProvider.calendar
            )

            // When NLP extracts a schedule or `/list` and we have the workspace provider,
            // create the task with its cleaned title, list match, and time block / due date.
            if let workspaceDataProvider, (parsed.hasSchedule || parsed.listQuery != nil) {
                return workspaceDataProvider.lists
                    .take(1)
                    .asSingle()
                    .flatMapCompletable { lists in
                        Completable.deferred {
                            let matchedList = QuickCaptureParser.matchListId(query: parsed.listQuery, in: lists)
                            let targetList = matchedList ?? UUID(uuidString: calendarId)
                            let task = try workspaceDataProvider.tryCreateTask(
                                title: parsed.cleanedTitle,
                                listId: targetList,
                                dueDate: parsed.timeBlockStart == nil ? parsed.dueDate : nil
                            )
                            if let start = parsed.timeBlockStart, let end = parsed.timeBlockEnd, end > start {
                                _ = try workspaceDataProvider.tryCreateTimeBlock(
                                    taskId: task.id,
                                    startDate: start,
                                    endDate: end,
                                    alertOffset: nil
                                )
                            }
                            return .empty()
                        }
                    }
            }

            if let localService = calendarService as? LocalCalendarServiceProvider {
                return localService.createUnscheduledTask(title: raw, calendar: calendarId)
            }
            guard let workspaceDataProvider else { return .error(LocalStoreError.unsupportedEdit) }
            guard let listID = UUID(uuidString: calendarId) else { return .error(LocalStoreError.invalidCollection) }
            return Completable.deferred {
                try workspaceDataProvider.tryCreateTask(title: raw, listId: listID, dueDate: nil)
                return .empty()
            }
        }
    }

    func updateTaskTitle(id: String, title: String, calendarId: String, notes: String?) -> Completable {
        mutate { [calendarService, workspaceDataProvider] in
            if let workspaceDataProvider, !(calendarService is LocalCalendarServiceProvider) {
                guard let taskID = UUID(uuidString: id) else { return .error(LocalStoreError.missingRecord) }
                guard let listID = UUID(uuidString: calendarId) else { return .error(LocalStoreError.invalidCollection) }
                return Completable.deferred {
                    try workspaceDataProvider.tryUpdateTask(
                        id: taskID, title: title, notes: notes, listId: listID, dueDate: nil
                    )
                    return .empty()
                }
            }
            return calendarService.updateReminder(
                id: id, title: title, calendar: calendarId, date: nil, isAllDay: false, notes: notes, updateDueDate: false
            )
        }
    }

    func deleteTask(id: String) -> Completable {
        mutate { [calendarService, dateProvider, workspaceDataProvider] in
            if let localService = calendarService as? LocalCalendarServiceProvider {
                return localService.deleteTask(id: id)
            }
            if let workspaceDataProvider {
                guard let taskID = UUID(uuidString: id) else { return .error(LocalStoreError.missingRecord) }
                return Completable.deferred {
                    try workspaceDataProvider.tryDeleteTask(id: taskID)
                    return .empty()
                }
            }
            return calendarService.deleteEvent(id: id, date: dateProvider.now, scope: .thisEvent)
        }
    }

    func unscheduleTask(id: String) -> Completable {
        mutate { [calendarService, dateProvider, workspaceDataProvider] in
            if let localService = calendarService as? LocalCalendarServiceProvider {
                return localService.unscheduleTask(id: id)
            }
            if let workspaceDataProvider {
                guard let taskID = UUID(uuidString: id) else { return .error(LocalStoreError.missingRecord) }
                return workspaceDataProvider.timeBlocks.take(1).asSingle().flatMapCompletable { blocks in
                    Completable.deferred {
                        try workspaceDataProvider.tryUpdateTask(
                            id: taskID, title: nil, notes: nil, listId: nil, dueDate: .some(nil)
                        )
                        for block in blocks where block.taskId == taskID {
                            try workspaceDataProvider.tryDeleteTimeBlock(id: block.id)
                        }
                        return .empty()
                    }
                }
            }
            // CalendarServiceProviding needs the existing title, calendar, and notes to clear the due date.
            let today = dateProvider.now
            return calendarService.calendars().flatMap { calendars in
                let ids = calendars.map(\.id)
                return Single.zip(
                    calendarService.dueAndOverdueReminders(on: today, calendars: ids),
                    calendarService.undatedIncompleteReminders(calendars: ids)
                )
            }.flatMapCompletable { due, undated in
                guard let task = due.first(where: { $0.id == id }) ?? undated.first(where: { $0.id == id })
                else { return .error(LocalStoreError.missingRecord) }
                return calendarService.updateReminder(
                    id: id, title: task.title, calendar: task.calendar.id, date: nil,
                    isAllDay: true, notes: task.notes, updateDueDate: true
                )
            }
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
        if let onRevealEvent {
            onRevealEvent(event)
            return
        }
        guard let url = event.url, CaptureLink.isSafe(url) else { return }
        _ = workspace.open(url)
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

    // MARK: - Pomodoro controls

    static let freeFocusTargetId = "free"

    func selectPomodoroTarget(_ targetId: String?) {
        selectedPomodoroTargetId.onNext(targetId)
    }

    var hasPomodoroSession: Bool { pomodoroTimer?.hasActiveSession == true }

    /// Returns true only for a brand-new session the recorder actually accepted.
    @discardableResult
    func togglePomodoro() -> Bool {
        guard let pomodoroTimer else { return false }
        if pomodoroTimer.hasActiveSession || pomodoroTimer.isBreakActive {
            pomodoroTimer.toggle()
            return false
        }
        let now = dateProvider.now
        let resolved = Self.resolvePomodoroSelection(
            at: now,
            blocks: latestTimeBlocks,
            events: latestEvents,
            preferredTargetId: try? selectedPomodoroTargetId.value(),
            calendar: dateProvider.calendar
        )
        if let target = resolved.selectedTarget, !target.isFreeFocus {
            pomodoroTimer.start(taskId: target.taskId, listId: target.listId, taskTitle: target.title)
        } else {
            pomodoroTimer.start()
        }
        return pomodoroTimer.hasActiveSession
    }

    static func activePomodoroTargets(
        at now: Date,
        blocks: [WorkspaceTimeBlockItem],
        events: [WorkspaceCalendarEventItem],
        calendar: Calendar
    ) -> [EdgeDockPomodoroTarget] {
        func timeRange(start: Date, end: Date) -> String {
            let startText = EdgeDockFormatterCache.shared.formatHourMinute(start, calendar: calendar)
            let endText = EdgeDockFormatterCache.shared.formatHourMinute(end, calendar: calendar)
            return "\(startText)–\(endText)"
        }

        enum Bucket: Int, Comparable {
            case uncompletedBlock = 0
            case event = 1
            case completedBlock = 2

            static func < (lhs: Bucket, rhs: Bucket) -> Bool { lhs.rawValue < rhs.rawValue }
        }

        struct Candidate {
            let bucket: Bucket
            let duration: TimeInterval
            let startDate: Date
            let target: EdgeDockPomodoroTarget
        }

        var candidates: [Candidate] = blocks
            .filter { $0.startDate <= now && $0.endDate > now }
            .map { block in
                Candidate(
                    bucket: block.isCompleted ? .completedBlock : .uncompletedBlock,
                    duration: block.endDate.timeIntervalSince(block.startDate),
                    startDate: block.startDate,
                    target: EdgeDockPomodoroTarget(
                        id: "tb:\(block.id.uuidString)",
                        taskId: block.taskId,
                        listId: block.listId,
                        title: block.title,
                        subtitle: timeRange(start: block.startDate, end: block.endDate),
                        isFreeFocus: false
                    )
                )
            }

        candidates += events
            .filter { !$0.isAllDay && $0.startDate <= now && $0.endDate > now }
            .map { event in
                Candidate(
                    bucket: .event,
                    duration: event.endDate.timeIntervalSince(event.startDate),
                    startDate: event.startDate,
                    target: EdgeDockPomodoroTarget(
                        id: "ev:\(event.id.uuidString)",
                        taskId: nil,
                        listId: event.listId,
                        title: event.title,
                        subtitle: timeRange(start: event.startDate, end: event.endDate),
                        isFreeFocus: false
                    )
                )
            }

        candidates.sort {
            if $0.bucket != $1.bucket { return $0.bucket < $1.bucket }
            if $0.duration != $1.duration { return $0.duration < $1.duration }
            if $0.startDate != $1.startDate { return $0.startDate > $1.startDate }
            return $0.target.id < $1.target.id
        }

        return candidates.map(\.target)
    }

    static func resolvePomodoroSelection(
        at now: Date,
        blocks: [WorkspaceTimeBlockItem],
        events: [WorkspaceCalendarEventItem],
        preferredTargetId: String?,
        calendar: Calendar
    ) -> (targets: [EdgeDockPomodoroTarget], selectedTarget: EdgeDockPomodoroTarget?) {
        let planTargets = activePomodoroTargets(at: now, blocks: blocks, events: events, calendar: calendar)
        guard !planTargets.isEmpty else { return ([], nil) }

        let freeTarget = EdgeDockPomodoroTarget(
            id: freeFocusTargetId,
            taskId: nil,
            listId: nil,
            title: Strings.edgeDockPomodoroFreeFocus,
            subtitle: nil,
            isFreeFocus: true
        )
        let allTargets = planTargets + [freeTarget]
        let completed = Set(blocks.lazy.filter(\.isCompleted).map { "tb:\($0.id.uuidString)" })
        let suggested = planTargets.first { !completed.contains($0.id) } ?? freeTarget
        let selected = preferredTargetId.flatMap { id in allTargets.first(where: { $0.id == id }) } ?? suggested
        return (allTargets, selected)
    }

    func stepPomodoroDuration(_ deltaMinutes: Int) {
        pomodoroTimer?.stepDuration(deltaMinutes: deltaMinutes)
    }

    func resetPomodoro() { pomodoroTimer?.reset() }

    func startPomodoroBreak(isLong: Bool? = nil) {
        pomodoroTimer?.startBreak(isLong: isLong)
    }

    func skipPomodoroBreak() {
        pomodoroTimer?.skipBreak()
    }

    func togglePomodoroOverflow() {
        guard let pomodoroTimer else { return }
        pomodoroTimer.setOverflowEnabled(!pomodoroTimer.currentSettings.overflowEnabled)
    }

    func setPomodoroAmbientSound(_ sound: FocusAmbientSound) {
        pomodoroTimer?.setAmbientSound(sound)
    }

    func startPomodoro(taskId: UUID?, listId: UUID?, taskTitle: String?) {
        pomodoroTimer?.start(taskId: taskId, listId: listId, taskTitle: taskTitle)
    }

    private static func clockText(_ seconds: Int) -> String {
        String(format: "%02d:%02d", seconds / 60, seconds % 60)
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
        // Some calendars can return nil for a degenerate day interval. Keep the
        // dock alive with a start-of-day fallback instead of crashing the model.
        let interval = calendar.dateInterval(of: .day, for: now)
        let dayStart = interval?.start ?? calendar.startOfDay(for: now)
        start = dayStart
        end = interval?.end ?? calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart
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
        let isToday = { (reminder: EventModel) in
            reminder.start < day.end && (reminder.start >= day.start || (!reminder.isAllDay && reminder.end > day.start))
        }
        return DashboardData(
            tasks: EdgeDockTasksState(
                todayReminders: dated.filter(isToday),
                overdueReminders: dated.filter { $0.start < day.start && !isToday($0) && $0.type == .reminder(completed: false) },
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

private func dateState(
    for day: DockDay,
    selected: Date?,
    showLunar: Bool,
    markers: [Date: [String]] = [:]
) -> EdgeDockDateState {
    let calendar = day.calendar
    var posixCalendar = calendar
    posixCalendar.locale = Locale(identifier: "en_US_POSIX")
    return EdgeDockDateState(
        today: day.start,
        weekdayText: DateFormatter(template: "EEEE", calendar: calendar).string(from: day.start),
        monthText: DateFormatter(template: "LLLL", calendar: calendar).string(from: day.start),
        shortMonthText: DateFormatter(format: "MMM", calendar: posixCalendar).string(from: day.start).uppercased(),
        shortWeekdayText: DateFormatter(template: "EEE", calendar: calendar).string(from: day.start),
        lunarDate: showLunar ? ChineseLunarDate(from: day.start, timeZone: calendar.timeZone) : nil,
        solarTerm: showLunar ? solarTerm(on: day) : nil,
        selectedDate: selected.map(calendar.startOfDay(for:)) ?? day.start,
        markers: markers
    )
}

private func solarTerm(on day: DockDay) -> ChineseSolarTerm? {
    let localCalendar = Calendar(identifier: .gregorian).with(timeZone: day.calendar.timeZone)
    let shanghaiCalendar = localCalendar.with(timeZone: .shanghai)
    let localDate = localCalendar.dateComponents([.year, .month, .day], from: day.start)
    return shanghaiCalendar.date(from: localDate).flatMap(ChineseSolarTerm.init(from:))
}

private final class EdgeDockFormatterCache {
    static let shared = EdgeDockFormatterCache()

    private struct Key: Hashable {
        let identifier: Calendar.Identifier
        let timeZoneID: String
        let localeID: String
    }

    private let lock = NSLock()
    private var hmFormatters: [Key: DateFormatter] = [:]
    private var countdownFormatters: [Key: DateComponentsFormatter] = [:]

    private func key(for calendar: Calendar) -> Key {
        Key(
            identifier: calendar.identifier,
            timeZoneID: calendar.timeZone.identifier,
            localeID: (calendar.locale ?? .autoupdatingCurrent).identifier
        )
    }

    func formatHourMinute(_ date: Date, calendar: Calendar) -> String {
        let k = key(for: calendar)
        return lock.withLock {
            if let cached = hmFormatters[k] {
                return cached.string(from: date)
            }
            if hmFormatters.count >= 8 { hmFormatters.removeAll(keepingCapacity: true) }
            let formatter = DateFormatter(format: "HH:mm", calendar: calendar)
            hmFormatters[k] = formatter
            return formatter.string(from: date)
        }
    }

    func formatCountdown(_ interval: TimeInterval, calendar: Calendar) -> String? {
        let k = key(for: calendar)
        return lock.withLock {
            let formatter: DateComponentsFormatter
            if let cached = countdownFormatters[k] {
                formatter = cached
            } else {
                if countdownFormatters.count >= 8 { countdownFormatters.removeAll(keepingCapacity: true) }
                let created = DateComponentsFormatter()
                created.calendar = calendar
                created.unitsStyle = .abbreviated
                created.allowedUnits = [.hour, .minute]
                countdownFormatters[k] = created
                formatter = created
            }
            return formatter.string(from: interval)
        }
    }
}

private func eventsState(for events: [EventModel], now: Date, calendar: Calendar) -> EdgeDockEventsState {
    let nextEvent = events.first { !$0.isAllDay && $0.start > now }
    let currentEvent = events.first { !$0.isAllDay && $0.start <= now && $0.end > now }
    return EdgeDockEventsState(
        todayEvents: events,
        remainingTodayCount: events.count { $0.end > now || $0.start > now },
        nextEvent: nextEvent,
        nextEventCountdownText: nextEvent.flatMap { event in
            let roundedMinutes = ceil(event.start.timeIntervalSince(now) / 60)
            return EdgeDockFormatterCache.shared.formatCountdown(roundedMinutes * 60, calendar: calendar)
        },
        currentEvent: currentEvent,
        currentEventRemainingText: currentEvent.map { remainingEventText(until: $0.end, now: now, locale: calendar.locale) },
        currentEventProgress: currentEvent.map { event in
            let duration = max(1, event.end.timeIntervalSince(event.start))
            return min(max(now.timeIntervalSince(event.start) / duration, 0), 1)
        },
        nextEventStartTimeText: nextEvent.map { EdgeDockFormatterCache.shared.formatHourMinute($0.start, calendar: calendar) }
    )
}

private func remainingEventText(until end: Date, now: Date, locale: Locale?) -> String {
    let remainingMinutes = max(1, Int(ceil(end.timeIntervalSince(now) / 60)))
    let (hours, minutes) = remainingMinutes.quotientAndRemainder(dividingBy: 60)
    let duration = switch (hours, minutes) {
    case (0, _): "\(minutes)m"
    case (_, 0): "\(hours)h"
    default: "\(hours)h \(minutes)m"
    }
    return locale?.language.languageCode?.identifier == "zh"
        ? Strings.edgeDockEventsRemainingZh(duration)
        : Strings.edgeDockEventsRemainingLeft(duration)
}
