//
//  WorkspaceViewModel.swift
//  Calendr
//
//  Single-source-of-truth RxSwift ViewModel for Margin's 2-column Workspace.
//  Manages Capture/Tasks state, Calendar visible range, Time-Blocking mutations,
//  and NSUndoManager undo/redo without duplicating storage state.
//

import AppKit
import RxSwift

final class WorkspaceViewModel {

    private static let fiveDaySpan = 5
    private static let undoLevelLimit = 50

    // MARK: - Navigation & Filter State

    let selectedBucket = BehaviorSubject<WorkspaceBucket>(value: .inbox)
    let selectedListFilterId = BehaviorSubject<UUID?>(value: nil)
    let showCompletedTasks = BehaviorSubject<Bool>(value: false)
    let calendarMode = BehaviorSubject<WorkspaceCalendarMode>(value: .week)
    let focusDate: BehaviorSubject<Date>
    let showWeekend: BehaviorSubject<Bool>
    let snapInterval = BehaviorSubject<WorkspaceSnapInterval>(value: .fifteenMinutes)
    // A task highlight does not make a calendar item a keyboard deletion target.
    let linkedTaskID = BehaviorSubject<UUID?>(value: nil)
    let selectedCalendarItemId = BehaviorSubject<String?>(value: nil)
    let searchQuery = BehaviorSubject<String>(value: "")
    let workspaceAppearance: Observable<WorkspaceAppearance>
    let workspaceGlassBlur: Observable<Int>
    let workspaceGlassOpacity: Observable<Int>

    // MARK: - Derived Streams

    let lists: Observable<[WorkspaceListItem]>
    let eventCalendars: Observable<[WorkspaceListItem]>
    let bucketCounts: Observable<WorkspaceBucketCounts>
    let sidebarTasks: Observable<[WorkspaceTaskItem]>
    let sidebarSchedules: Observable<[WorkspaceTaskSchedule]>
    let visibleDates: Observable<[Date]>
    let calendarHeaderTitle: Observable<String>
    struct CalendarPresentation: Equatable {
        let focus: Date
        let today: Date
        let mode: WorkspaceCalendarMode
        let calendar: Calendar
        let dates: [Date]
        let items: [WorkspaceCalendarItem]
    }

    let calendarPresentation: Observable<CalendarPresentation>
    let calendarItems: Observable<[WorkspaceCalendarItem]>

    enum SearchResult: Equatable {
        case task(WorkspaceTaskItem)
        case calendarItem(WorkspaceCalendarItem)
        case list(WorkspaceListItem)
    }
    let searchResults: Observable<[SearchResult]>

    let dataProvider: WorkspaceDataProviding
    let dateProvider: DateProviding
    let undoManager: UndoManager
    private let focusStore: FocusStoring?
    private let pomodoroTimer: PomodoroTimer?

    private let persistenceErrorSubject = PublishSubject<Error>()
    let persistenceErrors: Observable<Error>
    private let disposeBag = DisposeBag()

    /// Synchronous snapshots of provider streams. The provider may deliver on a
    /// different scheduler, so reordering never subscribes to a cold observable
    /// and silently reads `nil`.
    private var cachedTasks: [WorkspaceTaskItem] = []
    private var cachedTimeBlocks: [WorkspaceTimeBlockItem] = []
    private var cachedEvents: [WorkspaceCalendarEventItem] = []
    private var cachedLists: [WorkspaceListItem] = []

    var currentTasksSnapshot: [WorkspaceTaskItem] { cachedTasks }
    var currentListsSnapshot: [WorkspaceListItem] { cachedLists }

    /// Workspace-only callback for creating a scheduled block, emitted after
    /// persistence succeeds. Moving, resizing or restoring never emits it.
    var onTimeBlocksScheduled: (([WorkspaceTimeBlockItem]) -> Void)?
    var onTimeBlockDurationChanged: ((UUID) -> Void)?
    var onWorkspaceGuideTargetsChanged: (() -> Void)?

    func hasWorkspaceGuideTask(_ id: UUID) -> Bool { cachedTasks.contains { $0.id == id } }
    func hasWorkspaceGuideBlock(_ id: UUID) -> Bool { cachedTimeBlocks.contains { $0.id == id } }

    func cachedCalendarItem(id: String) -> WorkspaceCalendarItem? {
        if id.hasPrefix("tb:"), let uuid = UUID(uuidString: String(id.dropFirst(3))),
           let block = cachedTimeBlocks.first(where: { $0.id == uuid }) {
            return .timeBlock(block)
        }
        if id.hasPrefix("ev:"), let uuid = UUID(uuidString: String(id.dropFirst(3))),
           let event = cachedEvents.first(where: { $0.id == uuid }) {
            return .event(event)
        }
        return nil
    }

    init(
        dataProvider: WorkspaceDataProviding,
        dateProvider: DateProviding,
        undoManager: UndoManager = UndoManager(),
        scheduler: SchedulerType = MainScheduler.instance,
        workspaceAppearance: Observable<WorkspaceAppearance> = .just(.glass),
        workspaceGlassBlur: Observable<Int> = .just(80),
        workspaceGlassOpacity: Observable<Int> = .just(35),
        focusStore: FocusStoring? = nil,
        pomodoroTimer: PomodoroTimer? = nil
    ) {
        self.dataProvider = dataProvider
        self.dateProvider = dateProvider
        self.undoManager = undoManager
        self.focusStore = focusStore
        self.pomodoroTimer = pomodoroTimer
        self.persistenceErrors = Observable.merge(
            dataProvider.persistenceErrors,
            persistenceErrorSubject.asObservable()
        )
        self.workspaceAppearance = workspaceAppearance.share(replay: 1)
        self.workspaceGlassBlur = workspaceGlassBlur.share(replay: 1)
        self.workspaceGlassOpacity = workspaceGlassOpacity.share(replay: 1)
        self.undoManager.groupsByEvent = false
        self.undoManager.levelsOfUndo = Self.undoLevelLimit
        self.focusDate = BehaviorSubject(value: dateProvider.calendar.startOfDay(for: dateProvider.now))
        self.showWeekend = BehaviorSubject(value: dateProvider.calendar.isDateInWeekend(dateProvider.now))

        let calendarObs = dateProvider.calendarUpdated.startWith(dateProvider.calendar).share(replay: 1)

        self.eventCalendars = dataProvider.eventCalendars.observe(on: scheduler)
        self.lists = dataProvider.lists
            .map { lists in
                lists.sorted { $0.isPinned != $1.isPinned ? $0.isPinned : $0.sortOrder < $1.sortOrder }
            }
            .distinctUntilChanged()
            .observe(on: scheduler)
            .share(replay: 1)

        bucketCounts = Observable.combineLatest(
            dataProvider.tasks,
            dataProvider.timeBlocks,
            calendarObs
        )
        .map { [dateProvider] tasks, blocks, cal in
            guard let day = cal.dateInterval(of: .day, for: dateProvider.now) else {
                return WorkspaceBucketCounts(inbox: 0, today: 0, scheduled: 0, completed: 0)
            }
            let activeTasks = tasks.filter { !$0.isCompleted }

            let inboxCount = activeTasks.count { $0.isUnscheduled }
            let scheduledTaskIds = Set(blocks.map(\.taskId))
            let todayBlockTaskIds = Set(
                blocks
                    .filter { $0.endDate > day.start && $0.startDate < day.end }
                    .map(\.taskId)
            )
            let todayCount = activeTasks.count { task in
                Self.isTaskInToday(
                    task,
                    todayStart: day.start,
                    todayBlockTaskIds: todayBlockTaskIds,
                    scheduledTaskIds: scheduledTaskIds,
                    calendar: cal
                )
            }
            let scheduledCount = activeTasks.count { task in
                task.dueDate != nil || scheduledTaskIds.contains(task.id)
            }
            return WorkspaceBucketCounts(inbox: inboxCount, today: todayCount, scheduled: scheduledCount,
                                         completed: tasks.count - activeTasks.count)
        }
        .distinctUntilChanged()
        .observe(on: scheduler)
        .share(replay: 1)

        sidebarSchedules = Observable.combineLatest(
            dataProvider.tasks,
            dataProvider.timeBlocks,
            selectedBucket,
            selectedListFilterId,
            showCompletedTasks,
            calendarObs
        )
        .map { [dateProvider] tasks, blocks, bucket, listFilterId, showCompleted, cal in
            let visible = Self.filterAndSortSidebarTasks(
                tasks: tasks,
                blocks: blocks,
                bucket: bucket,
                listFilterId: listFilterId,
                showCompleted: showCompleted,
                now: dateProvider.now,
                calendar: cal
            )
            return WorkspaceTaskSchedule.group(tasks: visible, blocks: bucket == .scheduled || bucket == .completed ? blocks : [])
        }
        .distinctUntilChanged()
        .observe(on: scheduler)
        .share(replay: 1)

        sidebarTasks = sidebarSchedules.map { $0.map(\.task) }.distinctUntilChanged()

        visibleDates = Observable.combineLatest(
            focusDate,
            calendarMode,
            showWeekend,
            calendarObs
        )
        .map { focus, mode, includeWeekend, cal in
            Self.computeVisibleDates(focus: focus, mode: mode, includeWeekend: includeWeekend, calendar: cal)
        }
        .distinctUntilChanged()
        .observe(on: scheduler)
        .share(replay: 1)

        calendarHeaderTitle = Observable.combineLatest(focusDate, calendarObs)
            .map { focus, cal in
                Self.formattedHeaderTitle(for: focus, calendar: cal)
            }
            .distinctUntilChanged()
            .observe(on: scheduler)
            .share(replay: 1)

        let focusingNote = Strings.focusNote

        let closedFocusObs: Observable<[FocusSession]> = focusStore?.sessions ?? .just([])
        let liveFocusObs: Observable<WorkspaceFocusBlockItem?> = pomodoroTimer?
            .state
            .map { (state: PomodoroSnapshot) -> WorkspaceFocusBlockItem? in
                guard state.isRunning,
                      state.phase == .focus,
                      let start = state.segmentStartDate else { return nil }
                let end: Date
                if let plannedEnd = state.plannedEndDate {
                    end = plannedEnd
                } else if state.isOverflowing {
                    let rawElapsed = max(60, state.totalSeconds + state.overflowSeconds)
                    // Quantize overflow card growth to 30s (0.5 pt at 60 pt/h) so 1 Hz Pomodoro
                    // ticks don't trigger full calendar layout/redraw storms every second; the live
                    // clock text repaints independently in TimelineCanvasView.refreshCurrentTimeIndicator.
                    let quantizedElapsed = TimeInterval((rawElapsed / 30) * 30)
                    end = start.addingTimeInterval(quantizedElapsed)
                } else {
                    return nil
                }
                return WorkspaceFocusBlockItem(
                    id: state.sessionId ?? UUID(),
                    listId: state.listId,
                    taskId: state.taskId,
                    title: state.taskTitle ?? "",
                    startDate: start,
                    endDate: end,
                    isActive: true,
                    notes: focusingNote
                )
            }
            .distinctUntilChanged()
            ?? .just(nil)
        // The recorder may notify its write before the timer notifies pause
        // or completion. Show only one representation through that handoff.
        let combinedFocus: Observable<([FocusSession], WorkspaceFocusBlockItem?)> =
            Observable.combineLatest(closedFocusObs, liveFocusObs)
        let focusStream: Observable<([FocusSession], WorkspaceFocusBlockItem?)> = combinedFocus
            .map(Self.hideStoredSegmentDuringLivePreview)
            .distinctUntilChanged { lhs, rhs in
                let sessionsMatch = lhs.0 == rhs.0
                let previewMatch = lhs.1 == rhs.1
                return sessionsMatch && previewMatch
            }
            .share(replay: 1)

        // Publish one coherent frame, including adjacent dates while a column closes.
        calendarPresentation = Observable.combineLatest(
            dataProvider.timeBlocks, dataProvider.events, focusStream, focusDate, calendarMode,
            showWeekend, selectedListFilterId, calendarObs
        )
        .map { [dateProvider] blocks, events, focusPair, focus, mode, weekend, listFilterId, cal -> CalendarPresentation in
            let dates = Self.computeVisibleDates(focus: focus, mode: mode, includeWeekend: weekend, calendar: cal)
            let padding = mode == .month ? 0 : 6
            let first = dates.first ?? focus
            let last = dates.last ?? focus
            let rangeStart = cal.startOfDay(for: cal.date(byAdding: .day, value: -padding, to: first) ?? first)
            let finalDay = cal.date(byAdding: .day, value: padding, to: last) ?? last
            let rangeEnd = cal.dateInterval(of: .day, for: finalDay)?.end ?? finalDay

            let mappedBlocks: [WorkspaceCalendarItem] = blocks
                .filter { block in
                    if let listFilterId, block.listId != listFilterId { return false }
                    return block.endDate > rangeStart && block.startDate < rangeEnd
                }
                .map { .timeBlock($0) }

            let mappedEvents: [WorkspaceCalendarItem] = events
                .filter { event in
                    if let listFilterId, event.listId != listFilterId { return false }
                    return event.endDate > rangeStart && event.startDate < rangeEnd
                }
                .map { .event($0) }

            let (closedSessions, liveFocus) = focusPair
            let now = dateProvider.now
            let qualified = Set(FocusTimeAccounting.recorded(
                closedSessions, before: now, in: DateInterval(start: rangeStart, end: rangeEnd)
            ).map(\.id))
            let focusOrder = closedSessions
                .filter { session in
                    if let listFilterId, (session.listId ?? AnalyticsCategory.uncategorized.id) != listFilterId {
                        return false
                    }
                    return qualified.contains(session.id)
                }
                .sorted { $0.startDate != $1.startDate ? $0.startDate < $1.startDate : $0.endDate < $1.endDate }
            var mappedFocus: [WorkspaceCalendarItem] = focusOrder
                .enumerated()
                .map { index, session in
                    .focusSession(WorkspaceFocusBlockItem(
                        id: session.id,
                        groupId: session.groupId,
                        listId: session.listId,
                        taskId: session.taskId,
                        title: session.taskTitle ?? "\(index + 1)",
                        startDate: session.startDate,
                        endDate: session.endDate,
                        isActive: false,
                        notes: nil
                    ))
                }
            if var liveFocus,
               liveFocus.endDate > rangeStart && liveFocus.startDate < rangeEnd,
               listFilterId == nil || (liveFocus.listId ?? AnalyticsCategory.uncategorized.id) == listFilterId {
                // The live row was removed above, so it owns the next ordinal.
                if liveFocus.title.isEmpty { liveFocus.title = "\(mappedFocus.count + 1)" }
                mappedFocus.append(.focusSession(liveFocus))
            }

            let items = (mappedBlocks + mappedEvents + mappedFocus).sorted {
                if $0.startDate != $1.startDate { return $0.startDate < $1.startDate }
                return $0.endDate < $1.endDate
            }
            // Day rollover can change the highlight without changing any items or columns.
            return CalendarPresentation(focus: focus, today: cal.startOfDay(for: now), mode: mode,
                                        calendar: cal, dates: dates, items: items)
        }
        .distinctUntilChanged()
        .observe(on: scheduler)
        .share(replay: 1)

        calendarItems = calendarPresentation.map { state -> [WorkspaceCalendarItem] in
            guard let start = state.dates.first, let last = state.dates.last,
                  let end = state.calendar.dateInterval(of: .day, for: last)?.end else { return [] }
            return state.items.filter { $0.endDate > start && $0.startDate < end }
        }
        .distinctUntilChanged()
        .observe(on: scheduler)
        .share(replay: 1)

        searchResults = Observable.combineLatest(
            searchQuery.distinctUntilChanged(),
            dataProvider.tasks,
            dataProvider.timeBlocks,
            dataProvider.events,
            lists
        )
        .map { query, tasks, blocks, events, lists in
            let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
            var results: [SearchResult] = []
            func appendMatches<Item>(_ items: [Item], title: (Item) -> String, result: (Item) -> SearchResult) {
                for item in items {
                    guard results.count < 30 else { return }
                    if needle.isEmpty || title(item).localizedCaseInsensitiveContains(needle) {
                        results.append(result(item))
                    }
                }
            }
            appendMatches(tasks, title: \.title, result: SearchResult.task)
            appendMatches(blocks, title: \.title) { .calendarItem(.timeBlock($0)) }
            appendMatches(events, title: \.title) { .calendarItem(.event($0)) }
            appendMatches(lists, title: \.title, result: SearchResult.list)
            return results
        }
        .distinctUntilChanged()
        .observe(on: scheduler)
        .share(replay: 1)

        dataProvider.tasks
            .subscribe(onNext: { [weak self] tasks in
                self?.cachedTasks = tasks
                self?.onWorkspaceGuideTargetsChanged?()
            })
            .disposed(by: disposeBag)
        dataProvider.timeBlocks
            .subscribe(onNext: { [weak self] blocks in
                self?.cachedTimeBlocks = blocks
                self?.onWorkspaceGuideTargetsChanged?()
            })
            .disposed(by: disposeBag)
        dataProvider.events
            .subscribe(onNext: { [weak self] events in
                self?.cachedEvents = events
            })
            .disposed(by: disposeBag)
        dataProvider.lists
            .subscribe(onNext: { [weak self] lists in
                self?.cachedLists = lists
            })
            .disposed(by: disposeBag)
    }

    /// Records a failed mutation without touching undo state or selection.
    func reportPersistenceError(_ error: Error) {
        persistenceErrorSubject.onNext(error)
    }

    private func reportWriteFailure(_ error: Error) {
        NSLog("Margin workspace write failed: %@", error.localizedDescription)
        persistenceErrorSubject.onNext(error)
    }

    private func performWrite(_ write: () throws -> Void) {
        do { try write() }
        catch { reportWriteFailure(error) }
    }

    // MARK: - Navigation

    func previousPeriod() {
        shiftPeriod(by: -1)
    }

    func nextPeriod() {
        shiftPeriod(by: 1)
    }

    func goToToday() {
        let today = dateProvider.calendar.startOfDay(for: dateProvider.now)
        focusDate.onNext(today)
    }

    func setCalendarMode(_ mode: WorkspaceCalendarMode) {
        calendarMode.onNext(mode)
    }

    func toggleWeekend() {
        let current = (try? showWeekend.value()) ?? false
        showWeekend.onNext(!current)
    }

    func setSnapInterval(_ interval: WorkspaceSnapInterval) {
        snapInterval.onNext(interval)
    }

    func toggleListFilter(_ listId: UUID) {
        let current = try? selectedListFilterId.value()
        selectedListFilterId.onNext(current == listId ? nil : listId)
    }

    func navigate(bucket: WorkspaceBucket? = nil, date: Date? = nil, mode: WorkspaceCalendarMode? = nil, itemId: String? = nil) {
        if let bucket { selectedBucket.onNext(bucket) }
        if let date {
            let day = dateProvider.calendar.startOfDay(for: date)
            focusDate.onNext(day)
        }
        if let mode { calendarMode.onNext(mode) }
        if let itemId { selectedCalendarItemId.onNext(itemId) }
    }

    private func shiftPeriod(by direction: Int) {
        let cal = dateProvider.calendar
        let current = (try? focusDate.value()) ?? dateProvider.now
        let mode = (try? calendarMode.value()) ?? .week
        let component: Calendar.Component
        let value: Int
        switch mode {
        case .day:
            component = .day
            value = direction
        case .week:
            let fullWeek = (try? showWeekend.value()) ?? true
            component = fullWeek ? .weekOfYear : .day
            value = fullWeek ? direction : direction * Self.fiveDaySpan
        case .month:
            component = .month
            value = direction
        }
        if let next = cal.date(byAdding: component, value: value, to: current) {
            focusDate.onNext(cal.startOfDay(for: next))
        }
    }

    // MARK: - Task & List Actions

    @discardableResult
    func quickCaptureTask(title: String) -> WorkspaceTaskItem? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let parsed = QuickCaptureParser.parse(
            trimmed,
            referenceDate: dateProvider.now,
            calendar: dateProvider.calendar
        )
        let matchedListId = QuickCaptureParser.matchListId(query: parsed.listQuery, in: cachedLists)
        let listId = matchedListId ?? (try? selectedListFilterId.value())
        let bucket = (try? selectedBucket.value()) ?? .inbox
        let fallbackDueDate: Date? = bucket == .today ? dateProvider.calendar.startOfDay(for: dateProvider.now) : nil
        let effectiveDueDate: Date? = parsed.timeBlockStart != nil ? nil : (parsed.dueDate ?? fallbackDueDate)

        do {
            let task = try dataProvider.tryCreateTask(
                title: parsed.cleanedTitle,
                listId: listId,
                dueDate: effectiveDueDate
            )
            if let start = parsed.timeBlockStart, let end = parsed.timeBlockEnd, end > start {
                _ = try dataProvider.tryCreateTimeBlock(
                    taskId: task.id,
                    startDate: start,
                    endDate: end,
                    alertOffset: nil
                )
            }
            return task
        } catch {
            reportWriteFailure(error)
            return nil
        }
    }

    func renameTask(id: UUID, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        performWrite {
            try dataProvider.tryUpdateTask(id: id, title: trimmed, notes: nil, listId: nil, dueDate: nil)
        }
    }

    @discardableResult
    func toggleSessionCompleted(_ block: WorkspaceTimeBlockItem) -> Bool? {
        toggleCalendarItemCompletion(.timeBlock(block))
    }

    func toggleTaskCompleted(id: UUID, isCompleted: Bool) {
        performWrite {
            try dataProvider.trySetTaskCompleted(id: id, isCompleted: isCompleted)
        }
    }

    func setTaskRecurrence(id: UUID, rule: LocalRecurrenceRule?) {
        performWrite {
            try dataProvider.trySetTaskRecurrence(id: id, rule: rule)
        }
    }

    func applyRoutineRecurrence(blockId: UUID, rule: LocalRecurrenceRule?) {
        performWrite {
            try dataProvider.tryApplyRoutineRecurrence(blockId: blockId, rule: rule)
        }
    }

    @discardableResult
    func deleteRoutineTimeBlock(id: UUID, scope: RecurrenceEditScope) -> Bool {
        if scope == .thisOnly {
            if let block = dataProvider.timeBlock(id: id) {
                return deleteCalendarItem(.timeBlock(block))
            }
        }
        do {
            try dataProvider.tryDeleteRoutineTimeBlock(id: id, scope: scope)
            return true
        } catch {
            reportWriteFailure(error)
            return false
        }
    }

    func reorderVisibleTasks(movingIds: [UUID], beforeTargetId targetId: UUID?) {
        let tasks = cachedTasks
        let blocks = cachedTimeBlocks
        let visible = Self.filterAndSortSidebarTasks(
            tasks: tasks,
            blocks: blocks,
            bucket: (try? selectedBucket.value()) ?? .inbox,
            listFilterId: try? selectedListFilterId.value(),
            showCompleted: (try? showCompletedTasks.value()) ?? false,
            now: dateProvider.now,
            calendar: dateProvider.calendar
        )
        let original = visible.map(\.id)
        let movingSet = Set(movingIds)
        let moved = original.filter { movingSet.contains($0) }
        guard !moved.isEmpty, moved.count == movingSet.count else { return }
        // The insertion boundary belongs to the original list, even inside a selection.
        let boundary = targetId.flatMap { original.firstIndex(of: $0) } ?? original.endIndex
        guard targetId == nil || boundary != original.endIndex else { return }
        let insertion = original[..<boundary].filter { !movingSet.contains($0) }.count
        var ids = original.filter { !movingSet.contains($0) }
        ids.insert(contentsOf: moved, at: insertion)
        guard ids != original else { return }
        performWrite { try dataProvider.tryReorderTasks(orderedIds: ids) }
    }

    static func filterAndSortSidebarTasks(
        tasks: [WorkspaceTaskItem],
        blocks: [WorkspaceTimeBlockItem],
        bucket: WorkspaceBucket,
        listFilterId: UUID?,
        showCompleted: Bool,
        now: Date,
        calendar: Calendar
    ) -> [WorkspaceTaskItem] {
        guard let day = calendar.dateInterval(of: .day, for: now) else { return [] }
        let scheduledTaskIds = Set(blocks.map(\.taskId))
        let todayBlockTaskIds = Set(
            blocks
                .filter { $0.endDate > day.start && $0.startDate < day.end }
                .map(\.taskId)
        )

        return tasks
            .filter { task in
                if let listFilterId, task.listId != listFilterId { return false }

                if bucket != .completed && !showCompleted && task.isCompleted { return false }
                switch bucket {
                case .completed:
                    return task.isCompleted
                case .inbox:
                    return task.isUnscheduled
                case .today:
                    return isTaskInToday(
                        task,
                        todayStart: day.start,
                        todayBlockTaskIds: todayBlockTaskIds,
                        scheduledTaskIds: scheduledTaskIds,
                        calendar: calendar
                    )
                case .scheduled:
                    return !task.isUnscheduled
                }
            }
            .sorted { lhs, rhs in
                if lhs.isCompleted != rhs.isCompleted {
                    return !lhs.isCompleted
                }
                if lhs.sortOrder != rhs.sortOrder {
                    return lhs.sortOrder < rhs.sortOrder
                }
                return lhs.createdAt > rhs.createdAt
            }
    }

    private static func isTaskInToday(
        _ task: WorkspaceTaskItem,
        todayStart: Date,
        todayBlockTaskIds: Set<UUID>,
        scheduledTaskIds: Set<UUID>,
        calendar: Calendar
    ) -> Bool {
        if scheduledTaskIds.contains(task.id) {
            return todayBlockTaskIds.contains(task.id)
        }
        guard let due = task.dueDate else { return false }
        return calendar.isDate(due, inSameDayAs: todayStart)
    }

    func createList(title: String, colorHex: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        performWrite { _ = try dataProvider.tryCreateList(title: trimmed, colorHex: colorHex) }
    }

    func updateList(id: UUID, title: String?, colorHex: String?) {
        performWrite { try dataProvider.tryUpdateList(id: id, title: title, colorHex: colorHex) }
    }

    // A nil insertion index toggles the pin. Dragging only reorders within a section.
    func moveList(id: UUID, to insertion: Int?, in lists: [WorkspaceListItem]) throws {
        guard let from = lists.firstIndex(where: { $0.id == id }) else { return }
        var ordered = lists
        var list = ordered.remove(at: from)
        let boundary = ordered.prefix(while: { $0.isPinned }).count
        let target: Int
        if let insertion {
            guard (0...lists.count).contains(insertion) else { return }
            target = insertion > from ? insertion - 1 : insertion
            guard target != from, list.isPinned ? target <= boundary : target >= boundary else { return }
        } else {
            list.isPinned.toggle()
            target = list.isPinned ? 0 : boundary
        }
        ordered.insert(list, at: target)
        try dataProvider.arrangeLists(ids: ordered.map(\.id), pinned: Set(ordered.filter(\.isPinned).map(\.id)))
    }

    func deleteList(id: UUID) {
        do {
            try dataProvider.tryDeleteList(id: id)
        } catch {
            reportWriteFailure(error)
            return
        }
        // Only clear selection after the list is actually gone.
        if (try? selectedListFilterId.value()) == id {
            selectedListFilterId.onNext(nil)
        }
    }

    // MARK: - Time Blocking & Undoable Calendar Actions

    static func sessionPlan(
        task: WorkspaceTaskItem, sessions: [(start: Date, minutes: Int)]
    ) -> [WorkspaceTimeBlockItem]? {
        guard !sessions.isEmpty else { return nil }
        var seen = Set<DateInterval>()
        var plan: [WorkspaceTimeBlockItem] = []
        for (start, minutes) in sessions {
            guard (5...1440).contains(minutes) else { return nil }
            let interval = DateInterval(start: start, duration: TimeInterval(minutes * 60))
            guard seen.insert(interval).inserted else { return nil }
            plan.append(WorkspaceTimeBlockItem(
                id: UUID(), taskId: task.id, listId: task.listId, title: task.title,
                startDate: start, endDate: interval.end, isCompleted: task.isCompleted, notes: task.notes
            ))
        }
        return plan
    }

    func scheduleTasks(_ plan: [WorkspaceTimeBlockItem]) -> Bool {
        !scheduleBlocks(plan).isEmpty
    }

    func scheduleBlocks(_ plan: [WorkspaceTimeBlockItem]) -> [WorkspaceTimeBlockItem] {
        guard !plan.isEmpty else { return [] }
        // Drafts carry no fabricated identity: the provider persists the whole
        // batch atomically and returns the real rows.
        let drafts = plan.map {
            WorkspaceTimeBlockDraft(
                taskId: $0.taskId, startDate: $0.startDate,
                endDate: $0.endDate, alertOffset: $0.alertOffset
            )
        }
        let created: [WorkspaceTimeBlockItem]
        do {
            created = try dataProvider.tryCreateTimeBlocks(drafts)
        } catch {
            reportWriteFailure(error)
            return []
        }
        guard created.count == plan.count else { return [] }
        withUndoStep(named: Strings.Workspace.dropMode) {
            for block in created { registerUndoSchedule(block) }
        }
        if let last = created.last { selectedCalendarItemId.onNext("tb:\(last.id.uuidString)") }
        onTimeBlocksScheduled?(created)
        return created
    }

    @discardableResult
    func scheduleTask(taskId: UUID, startDate: Date, duration: TimeInterval = 3600, alertOffset: TimeInterval? = nil) -> WorkspaceTimeBlockItem? {
        let endDate = startDate.addingTimeInterval(max(300, duration))
        let created: WorkspaceTimeBlockItem
        do {
            created = try dataProvider.tryCreateTimeBlock(
                taskId: taskId,
                startDate: startDate,
                endDate: endDate,
                alertOffset: alertOffset
            )
        } catch {
            reportWriteFailure(error)
            return nil
        }
        didSchedule(created)
        return created
    }

    @discardableResult
    func createScheduledTask(title: String, listId: UUID?, startDate: Date, endDate: Date,
                             alertOffset: TimeInterval?) -> WorkspaceTimeBlockItem? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, endDate > startDate else { return nil }
        do {
            let created = try dataProvider.tryCreateScheduledTask(
                title: trimmed, listId: listId, startDate: startDate,
                endDate: max(startDate.addingTimeInterval(300), endDate), alertOffset: alertOffset
            )
            if let filter = try? selectedListFilterId.value(), filter != created.listId {
                selectedListFilterId.onNext(nil)
            }
            didSchedule(created)
            return created
        } catch {
            reportWriteFailure(error)
            return nil
        }
    }

    private func didSchedule(_ created: WorkspaceTimeBlockItem) {
        withUndoStep(named: Strings.undoScheduleTask) {
            registerUndoSchedule(created)
        }
        selectedCalendarItemId.onNext("tb:\(created.id.uuidString)")
        onTimeBlocksScheduled?([created])
    }

    func moveOrResize(item: WorkspaceCalendarItem, toStart startDate: Date, endDate: Date) {
        let prevStart = item.startDate
        let prevEnd = item.endDate
        guard prevStart != startDate || prevEnd != endDate else { return }

        switch item {
        case .timeBlock(let block):
            do { try dataProvider.tryMoveOrResizeTimeBlock(id: block.id, startDate: startDate, endDate: endDate) }
            catch { reportWriteFailure(error); return }
            withUndoStep(named: Strings.undoAdjustTimeBlock) {
                undoManager.registerUndo(withTarget: self) { target in
                    target.moveOrResize(item: .timeBlock(WorkspaceTimeBlockItem(
                        id: block.id,
                        taskId: block.taskId,
                        listId: block.listId,
                        title: block.title,
                        startDate: startDate,
                        endDate: endDate,
                        isCompleted: block.isCompleted,
                        notes: block.notes,
                        alertOffset: block.alertOffset,
                        routineSeriesId: block.routineSeriesId,
                        recurrenceRule: block.recurrenceRule
                    )), toStart: prevStart, endDate: prevEnd)
                }
            }
            // A moved block, no-op, failed save and undo/redo are not a learner resize.
            if endDate.timeIntervalSince(startDate) != prevEnd.timeIntervalSince(prevStart),
               !undoManager.isUndoing, !undoManager.isRedoing {
                onTimeBlockDurationChanged?(block.id)
            }

        case .event(let event):
            do {
                try dataProvider.tryUpdateEvent(id: event.id, title: nil, listId: nil, startDate: startDate,
                                                endDate: endDate, notes: nil, alertOffset: nil)
            } catch { reportWriteFailure(error); return }
            withUndoStep(named: Strings.undoAdjustEvent) {
                undoManager.registerUndo(withTarget: self) { target in
                    target.moveOrResize(item: .event(WorkspaceCalendarEventItem(
                        id: event.id,
                        listId: event.listId,
                        title: event.title,
                        startDate: startDate,
                        endDate: endDate,
                        isAllDay: event.isAllDay,
                        location: event.location,
                        url: event.url,
                        notes: event.notes,
                        alertOffset: event.alertOffset
                    )), toStart: prevStart, endDate: prevEnd)
                }
            }

        case .focusSession:
            break
        }
    }

    @discardableResult
    func unscheduleTimeBlock(blockId: UUID) -> Bool {
        let existing: DeletedWorkspaceTimeBlock
        do { existing = try dataProvider.tryTakeTimeBlockForUndo(id: blockId) }
        catch { reportWriteFailure(error); return false }
        withUndoStep(named: Strings.undoUnscheduleTask) {
            undoManager.registerUndo(withTarget: self) { target in
                target.restoreTimeBlockWithUndo(existing)
            }
        }
        return true
    }

    @discardableResult
    func createStandaloneEvent(
        title: String,
        listId: UUID?,
        startDate: Date,
        endDate: Date,
        notes: String? = nil,
        alertOffset: TimeInterval? = nil
    ) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let created: WorkspaceCalendarEventItem
        do {
            created = try dataProvider.tryCreateEvent(
                title: trimmed,
                listId: listId ?? (try? selectedListFilterId.value()),
                startDate: startDate,
                endDate: endDate,
                isAllDay: false,
                notes: notes,
                alertOffset: alertOffset
            )
        } catch {
            reportWriteFailure(error)
            return false
        }
        withUndoStep(named: Strings.undoCreateEvent) {
            registerUndoCreateEvent(created)
        }
        if let filter = try? selectedListFilterId.value(), filter != created.listId {
            selectedListFilterId.onNext(nil)
        }
        selectedCalendarItemId.onNext("ev:\(created.id.uuidString)")
        return true
    }

    /// Resolves calendar item IDs including focus sessions, which the data
    /// provider intentionally does not own.
    func calendarItemForSelection(id: String) -> WorkspaceCalendarItem? {
        if let item = dataProvider.calendarItem(id: id) { return item }
        guard id.hasPrefix("fs:"),
              let uuid = UUID(uuidString: String(id.dropFirst(3))),
              let session = try? focusStore?.session(id: uuid)
        else { return nil }
        return .focusSession(WorkspaceFocusBlockItem(
            id: session.id,
            groupId: session.groupId,
            listId: session.listId,
            taskId: session.taskId,
            title: session.taskTitle ?? Strings.focusDefaultTitle,
            startDate: session.startDate,
            endDate: session.endDate,
            isActive: false,
            notes: nil
        ))
    }

    @discardableResult
    func deleteCalendarItem(_ item: WorkspaceCalendarItem) -> Bool {
        switch item {
        case .timeBlock(let block):
            return unscheduleTimeBlock(blockId: block.id)
        case .event(let event):
            let deleted: DeletedWorkspaceEvent
            do {
                deleted = try dataProvider.tryDeleteEvent(id: event.id)
            } catch {
                reportWriteFailure(error)
                return false
            }
            withUndoStep(named: Strings.undoDeleteEvent) {
                undoManager.registerUndo(withTarget: self) { target in
                    target.restoreEventWithUndo(deleted)
                }
            }
        case .focusSession(let focus):
            guard !focus.isActive else { return false }
            let existing: FocusSession?
            do { existing = try focusStore?.session(id: focus.id) }
            catch {
                reportWriteFailure(error)
                return false
            }
            guard let existing else { return false }
            guard pomodoroTimer?.contains(groupId: existing.groupId) != true else {
                reportWriteFailure(FocusRecordingError.activeSession)
                return false
            }
            do { try focusStore?.delete(id: focus.id) }
            catch {
                reportWriteFailure(error)
                return false
            }
            withUndoStep(named: Strings.focusDelete) {
                undoManager.registerUndo(withTarget: self) { target in
                    target.restoreFocusSessionWithUndo(existing)
                }
            }
        }
        return true
    }

    deinit {
        // Undo actions retain their target. Clear them so attachments and the
        // data provider are not pinned after the view model is released.
        undoManager.removeAllActions()
    }

    private func withUndoStep(named name: String, _ work: () -> Void) {
        let shouldGroup = !undoManager.isUndoing && !undoManager.isRedoing
        if shouldGroup { undoManager.beginUndoGrouping() }
        work()
        undoManager.setActionName(name)
        if shouldGroup { undoManager.endUndoGrouping() }
    }

    /// Return the committed value so a second click can reverse it before the
    /// next scheduled workspace snapshot arrives.
    func toggleCalendarItemCompletion(_ item: WorkspaceCalendarItem) -> Bool? {
        guard case .timeBlock(let block) = item else { return nil }
        let done = !block.isCompleted
        do {
            try dataProvider.trySetTimeBlockCompleted(id: block.id, isCompleted: done)
            return done
        } catch {
            reportWriteFailure(error)
            return nil
        }
    }

    func canInspect(_ item: WorkspaceCalendarItem) -> Bool {
        guard case .focusSession(let focus) = item else { return true }
        return !focus.isActive && pomodoroTimer?.contains(groupId: focus.groupId) != true
    }

    func updateCalendarItemDetails(
        _ item: WorkspaceCalendarItem,
        title: String,
        listId: UUID,
        startDate: Date,
        endDate: Date,
        notes: String?,
        alertOffset: TimeInterval? = nil,
        files: [NoteFile]? = nil,
        originalFiles: [NoteFile]? = nil
    ) throws {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw LocalStoreError.unsupportedEdit }
        switch item {
        case .timeBlock, .event:
            let edit = CalendarItemEdit(title: trimmed, listId: listId, start: startDate, end: endDate,
                                        notes: notes, alert: alertOffset, files: files, originalFiles: originalFiles)
            try dataProvider.saveDetails(edit, for: item)
        case .focusSession(let focus):
            guard !focus.isActive else { return }
            guard let previous = try focusStore?.session(id: focus.id)
            else { return }
            guard pomodoroTimer?.contains(groupId: previous.groupId) != true else {
                throw FocusRecordingError.activeSession
            }
            guard startDate < endDate, endDate <= dateProvider.now else {
                throw FocusRecordingError.invalidTimeRange
            }
            var updated = previous
            updated.taskTitle = trimmed
            updated.listId = listId == AnalyticsCategory.uncategorized.id ? nil : listId
            updated.startDate = startDate
            updated.endDate = endDate
            guard updated != previous else { return }
            // Throwing from the inspector keeps it open when a write fails.
            try applyFocusEdit(updated, restoring: previous)
        }
    }

    private func registerUndoSchedule(_ block: WorkspaceTimeBlockItem) {
        undoManager.registerUndo(withTarget: self) { target in
            target.unscheduleTimeBlock(blockId: block.id)
        }
        undoManager.setActionName(Strings.undoScheduleTask)
    }

    private func restoreTimeBlockWithUndo(_ deleted: DeletedWorkspaceTimeBlock) {
        do { try dataProvider.tryRestoreTimeBlock(deleted) }
        catch { reportWriteFailure(error); return }
        registerUndoSchedule(deleted.block)
    }

    private func registerUndoCreateEvent(_ event: WorkspaceCalendarEventItem) {
        undoManager.registerUndo(withTarget: self) { target in
            do {
                let deleted = try target.dataProvider.tryDeleteEvent(id: event.id)
                target.undoManager.registerUndo(withTarget: target) { inner in
                    inner.restoreEventWithUndo(deleted)
                }
            } catch { target.reportWriteFailure(error) }
        }
        undoManager.setActionName(Strings.undoCreateEvent)
    }

    private func restoreEventWithUndo(_ deleted: DeletedWorkspaceEvent) {
        do { try dataProvider.tryRestoreEvent(deleted) }
        catch { reportWriteFailure(error); return }
        registerUndoCreateEvent(deleted.event)
    }

    private func applyFocusEdit(_ session: FocusSession, restoring previous: FocusSession) throws {
        guard let focusStore else { return }
        guard pomodoroTimer?.contains(groupId: session.groupId) != true else {
            throw FocusRecordingError.activeSession
        }
        var update = session
        update.updatedAt = dateProvider.now
        try focusStore.update(update)
        withUndoStep(named: Strings.undoEditFocus) {
            undoManager.registerUndo(withTarget: self) { target in
                do { try target.applyFocusEdit(previous, restoring: update) }
                catch { target.reportWriteFailure(error) }
            }
        }
    }

    private func restoreFocusSessionWithUndo(_ session: FocusSession) {
        do { _ = try focusStore?.create(session) }
        catch { reportWriteFailure(error); return }
        undoManager.registerUndo(withTarget: self) { target in
            do {
                try target.focusStore?.delete(id: session.id)
                target.undoManager.registerUndo(withTarget: target) { inner in
                    inner.restoreFocusSessionWithUndo(session)
                }
            } catch { target.reportWriteFailure(error) }
        }
        undoManager.setActionName(Strings.focusDelete)
    }

    // MARK: - Pure Date & Snap Helpers

    private static func hideStoredSegmentDuringLivePreview(
        closedSessions: [FocusSession],
        liveFocus: WorkspaceFocusBlockItem?
    ) -> ([FocusSession], WorkspaceFocusBlockItem?) {
        guard let liveFocus else { return (closedSessions, nil) }
        let matching = closedSessions.indices.filter { index in
            let session = closedSessions[index]
            return session.source == .pomodoro && session.groupId == liveFocus.id
                && session.startDate == liveFocus.startDate
        }
        // Prefer the open row; a previous closed segment can share its exact
        // timestamp if the system clock was adjusted between pauses.
        let represented = matching.first { closedSessions[$0].duration == 0 }
            ?? matching.max { closedSessions[$0].updatedAt < closedSessions[$1].updatedAt }
        guard let represented else { return (closedSessions, liveFocus) }
        var deduped = closedSessions
        deduped.remove(at: represented)
        return (deduped, liveFocus)
    }

    static func computeVisibleDates(
        focus: Date,
        mode: WorkspaceCalendarMode,
        includeWeekend: Bool,
        calendar: Calendar
    ) -> [Date] {
        let dayStart = calendar.startOfDay(for: focus)
        switch mode {
        case .day:
            return [dayStart]
        case .week:
            let start = includeWeekend
                ? calendar.dateInterval(of: .weekOfYear, for: dayStart)?.start ?? dayStart
                : dayStart
            let count = includeWeekend ? 7 : fiveDaySpan
            return (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
                .map { calendar.startOfDay(for: $0) }
        case .month:
            guard let monthInterval = calendar.dateInterval(of: .month, for: dayStart),
                  let firstWeek = calendar.dateInterval(of: .weekOfYear, for: monthInterval.start),
                  let lastDay = calendar.date(byAdding: .day, value: -1, to: monthInterval.end),
                  let lastWeek = calendar.dateInterval(of: .weekOfYear, for: lastDay) else {
                return [dayStart]
            }
            var dates: [Date] = []
            var cursor = firstWeek.start
            while cursor < lastWeek.end {
                dates.append(cursor)
                guard let next = calendar.dateInterval(of: .day, for: cursor)?.end, next > cursor else { break }
                cursor = next
            }
            return dates
        }
    }

    static func snapMinutes(_ minutes: Int, interval: WorkspaceSnapInterval) -> Int {
        let step = interval.minutes
        guard step > 0 else { return max(0, min(24 * 60 - 1, minutes)) }
        let snapped = Int((Double(minutes) / Double(step)).rounded()) * step
        return max(0, min(24 * 60 - step, snapped))
    }

    private static let formatterLock = NSLock()
    private static var cachedHeaderFormatter: (calendar: Calendar, formatter: DateFormatter)?
    private static var cachedTimeRangeFormatter: (calendar: Calendar, formatter: DateFormatter)?

    private static func formattedHeaderTitle(for date: Date, calendar: Calendar) -> String {
        formatterLock.withLock {
            let formatter: DateFormatter
            if let cached = cachedHeaderFormatter, cached.calendar == calendar {
                formatter = cached.formatter
            } else {
                formatter = DateFormatter(format: "MMMM yyyy", calendar: calendar)
                formatter.locale = Locale(identifier: "en_US_POSIX")
                cachedHeaderFormatter = (calendar, formatter)
            }
            return formatter.string(from: date)
        }
    }

    static func formattedTimeRange(start: Date, end: Date, calendar: Calendar) -> String {
        formatterLock.withLock {
            let formatter: DateFormatter
            if let cached = cachedTimeRangeFormatter, cached.calendar == calendar {
                formatter = cached.formatter
            } else {
                formatter = DateFormatter(format: "HH:mm", calendar: calendar)
                cachedTimeRangeFormatter = (calendar, formatter)
            }
            return "\(formatter.string(from: start)) - \(formatter.string(from: end))"
        }
    }

    static func formattedRecordedFocusDuration(_ duration: TimeInterval) -> String {
        if duration > 0 && duration < 1 { return "<1s" }
        let seconds = max(0, Int(duration))
        let hours = seconds / 3600, minutes = (seconds / 60) % 60, remainder = seconds % 60
        return [
            hours > 0 ? "\(hours)h" : "",
            minutes > 0 ? "\(minutes)m" : "",
            remainder > 0 || seconds == 0 ? "\(remainder)s" : "",
        ].joined()
    }

    static func formattedDuration(_ duration: TimeInterval) -> String {
        let totalMinutes = Int(round(duration / 60))
        if totalMinutes < 60 {
            return "\(totalMinutes)m"
        }
        let hours = totalMinutes / 60
        let mins = totalMinutes % 60
        return mins == 0 ? "\(hours)h" : "\(hours)h\(mins)m"
    }
}
