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
    let workspaceGlassOpacity: Observable<Int>

    // MARK: - Derived Streams

    let lists: Observable<[WorkspaceListItem]>
    let bucketCounts: Observable<WorkspaceBucketCounts>
    let sidebarTasks: Observable<[WorkspaceTaskItem]>
    let sidebarSchedules: Observable<[WorkspaceTaskSchedule]>
    let visibleDates: Observable<[Date]>
    let calendarHeaderTitle: Observable<String>
    struct CalendarPresentation: Equatable {
        let focus: Date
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

    private let disposeBag = DisposeBag()

    init(
        dataProvider: WorkspaceDataProviding,
        dateProvider: DateProviding,
        undoManager: UndoManager = UndoManager(),
        scheduler: SchedulerType = MainScheduler.instance,
        workspaceAppearance: Observable<WorkspaceAppearance> = .just(.glass),
        workspaceGlassOpacity: Observable<Int> = .just(35),
        focusStore: FocusStoring? = nil,
        pomodoroTimer: PomodoroTimer? = nil
    ) {
        self.dataProvider = dataProvider
        self.dateProvider = dateProvider
        self.undoManager = undoManager
        self.focusStore = focusStore
        self.workspaceAppearance = workspaceAppearance.share(replay: 1)
        self.workspaceGlassOpacity = workspaceGlassOpacity.share(replay: 1)
        self.undoManager.groupsByEvent = false
        self.undoManager.levelsOfUndo = Self.undoLevelLimit
        self.focusDate = BehaviorSubject(value: dateProvider.calendar.startOfDay(for: dateProvider.now))
        self.showWeekend = BehaviorSubject(value: dateProvider.calendar.isDateInWeekend(dateProvider.now))

        let calendarObs = dateProvider.calendarUpdated.startWith(dateProvider.calendar).share(replay: 1)

        lists = dataProvider.lists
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
            let todayStart = cal.startOfDay(for: dateProvider.now)
            guard let todayEnd = cal.date(byAdding: .day, value: 1, to: todayStart) else {
                return WorkspaceBucketCounts(inbox: 0, today: 0, scheduled: 0, completed: 0)
            }
            let activeTasks = tasks.filter { !$0.isCompleted }

            let inboxCount = activeTasks.count { $0.isUnscheduled }
            let scheduledTaskIds = Set(blocks.map(\.taskId))
            let todayBlockTaskIds = Set(
                blocks
                    .filter { $0.endDate > todayStart && $0.startDate < todayEnd }
                    .map(\.taskId)
            )
            let todayCount = activeTasks.count { task in
                Self.isTaskInToday(
                    task,
                    todayStart: todayStart,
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
                let formatter = DateFormatter(format: "MMMM yyyy", calendar: cal)
                formatter.locale = Locale(identifier: "en_US_POSIX")
                return formatter.string(from: focus)
            }
            .distinctUntilChanged()
            .observe(on: scheduler)
            .share(replay: 1)

        let focusingNote = Strings.focusNote

        let closedFocusObs: Observable<[FocusSession]> = focusStore?.sessions ?? .just([])
        let liveFocusObs: Observable<WorkspaceFocusBlockItem?> = pomodoroTimer?
            .state
            .map { state -> WorkspaceFocusBlockItem? in
                guard state.isRunning,
                      let start = state.segmentStartDate,
                      let end = state.plannedEndDate else { return nil }
                return WorkspaceFocusBlockItem(
                    id: state.sessionId ?? UUID(),
                    listId: state.listId,
                    taskId: state.taskId,
                    title: state.taskTitle ?? "",
                    startDate: start,
                    endDate: max(start.addingTimeInterval(60), end),
                    isActive: true,
                    notes: focusingNote
                )
            }
            .distinctUntilChanged()
            ?? .just(nil)
        // The recorder persists the live segment immediately. Hide that stored
        // row while the timer previews it; pause/completion restores it.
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
        .map { blocks, events, focusPair, focus, mode, weekend, listFilterId, cal -> CalendarPresentation in
            let dates = Self.computeVisibleDates(focus: focus, mode: mode, includeWeekend: weekend, calendar: cal)
            let padding = mode == .month ? 0 : 6
            let first = dates.first ?? focus
            let last = dates.last ?? focus
            let rangeStart = cal.date(byAdding: .day, value: -padding, to: first) ?? first
            let rangeEnd = cal.date(byAdding: .day, value: 1 + padding, to: last) ?? last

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
            let focusOrder = closedSessions
                .filter { session in
                    guard session.endDate.timeIntervalSince(session.startDate) >= TimeAnalyticsService.minimumFocusSeconds else {
                        return false
                    }
                    if let listFilterId, session.listId != listFilterId { return false }
                    return session.endDate > rangeStart && session.startDate < rangeEnd
                }
                .sorted { $0.startDate != $1.startDate ? $0.startDate < $1.startDate : $0.endDate < $1.endDate }
            var mappedFocus: [WorkspaceCalendarItem] = focusOrder
                .enumerated()
                .map { index, session in
                    .focusSession(WorkspaceFocusBlockItem(
                        id: session.id,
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
               listFilterId == nil || liveFocus.listId == listFilterId {
                // The live row was removed above, so it owns the next ordinal.
                if liveFocus.title.isEmpty { liveFocus.title = "\(mappedFocus.count + 1)" }
                mappedFocus.append(.focusSession(liveFocus))
            }

            let items = (mappedBlocks + mappedEvents + mappedFocus).sorted {
                if $0.startDate != $1.startDate { return $0.startDate < $1.startDate }
                return $0.endDate < $1.endDate
            }
            return CalendarPresentation(focus: focus, mode: mode, calendar: cal, dates: dates, items: items)
        }
        .distinctUntilChanged()
        .observe(on: scheduler)
        .share(replay: 1)

        calendarItems = calendarPresentation.map { state -> [WorkspaceCalendarItem] in
            guard let start = state.dates.first, let last = state.dates.last,
                  let end = state.calendar.date(byAdding: .day, value: 1, to: last) else { return [] }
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
            let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            func matches(_ title: String) -> Bool {
                needle.isEmpty || title.lowercased().contains(needle)
            }
            var results: [SearchResult] = []
            results += tasks.filter { matches($0.title) }.map(SearchResult.task)
            results += blocks.filter { matches($0.title) }.map { .calendarItem(.timeBlock($0)) }
            results += events.filter { matches($0.title) }.map { .calendarItem(.event($0)) }
            results += lists.filter { matches($0.title) }.map(SearchResult.list)
            return Array(results.prefix(30))
        }
        .distinctUntilChanged()
        .observe(on: scheduler)
        .share(replay: 1)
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
        let listId = try? selectedListFilterId.value()
        let bucket = (try? selectedBucket.value()) ?? .inbox
        let dueDate: Date? = bucket == .today ? dateProvider.calendar.startOfDay(for: dateProvider.now) : nil
        return dataProvider.createTask(title: trimmed, listId: listId, dueDate: dueDate)
    }

    func renameTask(id: UUID, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        dataProvider.updateTask(id: id, title: trimmed, notes: nil, listId: nil, dueDate: nil)
    }

    func toggleSessionCompleted(_ block: WorkspaceTimeBlockItem) {
        dataProvider.setTimeBlockCompleted(id: block.id, isCompleted: !block.isCompleted)
    }

    func toggleTaskCompleted(id: UUID, isCompleted: Bool) {
        dataProvider.setTaskCompleted(id: id, isCompleted: isCompleted)
    }

    func reorderVisibleTasks(movingIds: [UUID], beforeTargetId targetId: UUID?) {
        let tasks = (try? dataProvider.tasks.firstValue()) ?? []
        let blocks = (try? dataProvider.timeBlocks.firstValue()) ?? []
        let visible = Self.filterAndSortSidebarTasks(
            tasks: tasks,
            blocks: blocks,
            bucket: (try? selectedBucket.value()) ?? .inbox,
            listFilterId: try? selectedListFilterId.value(),
            showCompleted: (try? showCompletedTasks.value()) ?? false,
            now: dateProvider.now,
            calendar: dateProvider.calendar
        )
        var ids = visible.map(\.id)
        let movingSet = Set(movingIds)
        let moved = ids.filter { movingSet.contains($0) }
        ids.removeAll { movingSet.contains($0) }
        if let targetId, let targetIndex = ids.firstIndex(of: targetId) {
            ids.insert(contentsOf: moved, at: targetIndex)
        } else {
            ids.append(contentsOf: moved)
        }
        dataProvider.reorderTasks(orderedIds: ids)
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
        let todayStart = calendar.startOfDay(for: now)
        guard let todayEnd = calendar.date(byAdding: .day, value: 1, to: todayStart) else { return [] }
        let scheduledTaskIds = Set(blocks.map(\.taskId))
        let todayBlockTaskIds = Set(
            blocks
                .filter { $0.endDate > todayStart && $0.startDate < todayEnd }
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
                        todayStart: todayStart,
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
        dataProvider.createList(title: trimmed, colorHex: colorHex)
    }

    func updateList(id: UUID, title: String?, colorHex: String?) {
        dataProvider.updateList(id: id, title: title, colorHex: colorHex)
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
        if (try? selectedListFilterId.value()) == id {
            selectedListFilterId.onNext(nil)
        }
        dataProvider.deleteList(id: id)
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
        var created: [WorkspaceTimeBlockItem] = []
        for slot in plan {
            guard let block = dataProvider.createTimeBlock(
                taskId: slot.taskId, startDate: slot.startDate, endDate: slot.endDate, alertOffset: slot.alertOffset
            ) else {
                for previous in created { dataProvider.deleteTimeBlock(id: previous.id) }
                return []
            }
            created.append(block)
        }
        withUndoStep(named: Strings.Workspace.dropMode) {
            for block in created { registerUndoSchedule(block) }
        }
        if let last = created.last { selectedCalendarItemId.onNext("tb:\(last.id.uuidString)") }
        return created
    }

    @discardableResult
    func scheduleTask(taskId: UUID, startDate: Date, duration: TimeInterval = 3600, alertOffset: TimeInterval? = nil) -> WorkspaceTimeBlockItem? {
        let endDate = startDate.addingTimeInterval(max(300, duration))
        guard let created = dataProvider.createTimeBlock(
            taskId: taskId,
            startDate: startDate,
            endDate: endDate,
            alertOffset: alertOffset
        ) else {
            return nil
        }
        withUndoStep(named: Strings.undoScheduleTask) {
            registerUndoSchedule(created)
        }
        selectedCalendarItemId.onNext("tb:\(created.id.uuidString)")
        return created
    }

    func moveOrResize(item: WorkspaceCalendarItem, toStart startDate: Date, endDate: Date) {
        let prevStart = item.startDate
        let prevEnd = item.endDate
        guard prevStart != startDate || prevEnd != endDate else { return }

        switch item {
        case .timeBlock(let block):
            dataProvider.moveOrResizeTimeBlock(id: block.id, startDate: startDate, endDate: endDate)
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
                        alertOffset: block.alertOffset
                    )), toStart: prevStart, endDate: prevEnd)
                }
            }

        case .event(let event):
            dataProvider.updateEvent(id: event.id, title: nil, listId: nil, startDate: startDate, endDate: endDate, notes: nil, alertOffset: nil)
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

    func unscheduleTimeBlock(blockId: UUID) {
        guard let existing = dataProvider.timeBlock(id: blockId) else { return }
        dataProvider.deleteTimeBlock(id: blockId)
        withUndoStep(named: Strings.undoUnscheduleTask) {
            undoManager.registerUndo(withTarget: self) { target in
                target.restoreTimeBlockWithUndo(existing)
            }
        }
    }

    func createStandaloneEvent(
        title: String,
        listId: UUID?,
        startDate: Date,
        endDate: Date,
        notes: String? = nil,
        alertOffset: TimeInterval? = nil
    ) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let created = dataProvider.createEvent(
            title: trimmed,
            listId: listId ?? (try? selectedListFilterId.value()),
            startDate: startDate,
            endDate: endDate,
            isAllDay: false,
            notes: notes,
            alertOffset: alertOffset
        )
        withUndoStep(named: Strings.undoCreateEvent) {
            registerUndoCreateEvent(created)
        }
        selectedCalendarItemId.onNext("ev:\(created.id.uuidString)")
    }

    /// Resolves calendar item IDs including focus sessions, which the data
    /// provider intentionally does not own.
    func calendarItemForSelection(id: String) -> WorkspaceCalendarItem? {
        if let item = dataProvider.calendarItem(id: id) { return item }
        guard id.hasPrefix("fs:"),
              let uuid = UUID(uuidString: String(id.dropFirst(3))),
              let session = try? focusStore?.allSessions().first(where: { $0.id == uuid })
        else { return nil }
        return .focusSession(WorkspaceFocusBlockItem(
            id: session.id,
            listId: session.listId,
            taskId: session.taskId,
            title: session.taskTitle ?? Strings.focusDefaultTitle,
            startDate: session.startDate,
            endDate: session.endDate,
            isActive: false,
            notes: nil
        ))
    }

    func deleteCalendarItem(_ item: WorkspaceCalendarItem) {
        switch item {
        case .timeBlock(let block):
            unscheduleTimeBlock(blockId: block.id)
        case .event(let event):
            guard let files = try? dataProvider.noteFiles(for: item) else { return }
            dataProvider.deleteEvent(id: event.id)
            withUndoStep(named: Strings.undoDeleteEvent) {
                undoManager.registerUndo(withTarget: self) { target in
                    target.restoreEventWithUndo(event, files: files)
                }
            }
        case .focusSession(let focus):
            guard !focus.isActive,
                  let existing = try? focusStore?.allSessions().first(where: { $0.id == focus.id }) else { return }
            try? focusStore?.delete(id: focus.id)
            withUndoStep(named: Strings.focusDelete) {
                undoManager.registerUndo(withTarget: self) { target in
                    target.restoreFocusSessionWithUndo(existing)
                }
            }
        }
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

    func toggleCalendarItemCompletion(_ item: WorkspaceCalendarItem) {
        guard case .timeBlock(let block) = item else { return }
        dataProvider.setTimeBlockCompleted(id: block.id, isCompleted: !block.isCompleted)
    }

    func updateCalendarItemDetails(
        _ item: WorkspaceCalendarItem,
        title: String,
        listId: UUID,
        startDate: Date,
        endDate: Date,
        notes: String?,
        alertOffset: TimeInterval? = nil,
        files: [NoteFile]? = nil
    ) throws {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw LocalStoreError.unsupportedEdit }
        switch item {
        case .timeBlock, .event:
            let edit = CalendarItemEdit(title: trimmed, listId: listId, start: startDate, end: endDate,
                                        notes: notes, alert: alertOffset, files: files)
            try dataProvider.saveDetails(edit, for: item)
        case .focusSession(let focus):
            guard !focus.isActive,
                  var existing = try? focusStore?.allSessions().first(where: { $0.id == focus.id })
            else { return }
            existing.taskTitle = trimmed
            existing.listId = listId == AnalyticsCategory.uncategorized.id ? nil : listId
            existing.startDate = startDate
            existing.endDate = endDate
            existing.updatedAt = dateProvider.now
            try focusStore?.update(existing)
        }
    }

    private func registerUndoSchedule(_ block: WorkspaceTimeBlockItem) {
        undoManager.registerUndo(withTarget: self) { target in
            target.unscheduleTimeBlock(blockId: block.id)
        }
        undoManager.setActionName(Strings.undoScheduleTask)
    }

    private func restoreTimeBlockWithUndo(_ block: WorkspaceTimeBlockItem) {
        dataProvider.restoreTimeBlock(block)
        registerUndoSchedule(block)
    }

    private func registerUndoCreateEvent(_ event: WorkspaceCalendarEventItem) {
        undoManager.registerUndo(withTarget: self) { target in
            guard let files = try? target.dataProvider.noteFiles(for: .event(event)) else { return }
            target.dataProvider.deleteEvent(id: event.id)
            target.undoManager.registerUndo(withTarget: target) { inner in
                inner.restoreEventWithUndo(event, files: files)
            }
        }
        undoManager.setActionName(Strings.undoCreateEvent)
    }

    private func restoreEventWithUndo(_ event: WorkspaceCalendarEventItem, files: [NoteFile]) {
        dataProvider.restoreEvent(event, files: files)
        registerUndoCreateEvent(event)
    }

    private func restoreFocusSessionWithUndo(_ session: FocusSession) {
        _ = try? focusStore?.create(session)
        undoManager.registerUndo(withTarget: self) { target in
            try? target.focusStore?.delete(id: session.id)
            target.undoManager.registerUndo(withTarget: target) { inner in
                inner.restoreFocusSessionWithUndo(session)
            }
        }
        undoManager.setActionName(Strings.focusDelete)
    }

    // MARK: - Pure Date & Snap Helpers

    private static func hideStoredSegmentDuringLivePreview(
        closedSessions: [FocusSession],
        liveFocus: WorkspaceFocusBlockItem?
    ) -> ([FocusSession], WorkspaceFocusBlockItem?) {
        guard let liveFocus else { return (closedSessions, nil) }
        // FocusRecording.start persists the initial segment at the exact same
        // timestamp as the live preview. Match by that timestamp (and target)
        // so the stored row never paints a second card beside the running one.
        let deduped = closedSessions.filter { session in
            guard session.listId == liveFocus.listId,
                  session.taskId == liveFocus.taskId else { return true }
            return session.startDate != liveFocus.startDate
        }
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
                guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
                cursor = next
            }
            return dates
        }
    }

    static func snapMinutes(_ minutes: Int, interval: WorkspaceSnapInterval) -> Int {
        let step = interval.minutes
        guard step > 0 else { return max(0, min(24 * 60, minutes)) }
        let snapped = Int((Double(minutes) / Double(step)).rounded()) * step
        return max(0, min(24 * 60 - step, snapped))
    }

    static func formattedTimeRange(start: Date, end: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter(format: "HH:mm", calendar: calendar)
        return "\(formatter.string(from: start)) - \(formatter.string(from: end))"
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

private extension ObservableType {
    func firstValue() throws -> Element? {
        var result: Element?
        let disposable = take(1).subscribe(onNext: { result = $0 })
        disposable.dispose()
        return result
    }
}
