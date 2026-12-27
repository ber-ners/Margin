//
//  InMemoryWorkspaceDataProvider.swift
//  Calendr
//
//  Deterministic in-memory implementation of WorkspaceDataProviding for
//  previews, tests, and standalone UI runs.
//

#if DEBUG

import AppKit
import RxSwift

/// Deterministic in-memory data provider for previews, tests, and standalone UI runs.
final class InMemoryWorkspaceDataProvider: WorkspaceDataProviding {

    private let listsSubject: BehaviorSubject<[WorkspaceListItem]>
    private let tasksSubject: BehaviorSubject<[WorkspaceTaskItem]>
    private let timeBlocksSubject: BehaviorSubject<[WorkspaceTimeBlockItem]>
    private let eventsSubject: BehaviorSubject<[WorkspaceCalendarEventItem]>
    private let persistenceErrorSubject = PublishSubject<Error>()
    private let lock = NSLock()
    // A synchronous calendar subscriber can request attachments while the
    // schedule lock is held by the publisher. File access never publishes.
    private let filesLock = NSLock()
    private var taskFiles: [UUID: [NoteFile]] = [:]
    private var eventFiles: [UUID: [NoteFile]] = [:]

    var persistenceErrors: Observable<Error> { persistenceErrorSubject.asObservable() }

    func reportPersistenceError(_ error: Error) { persistenceErrorSubject.onNext(error) }

    func noteFiles(for item: WorkspaceCalendarItem) throws -> [NoteFile] {
        filesLock.withLock {
            switch item {
            case .timeBlock(let block): return taskFiles[block.taskId] ?? []
            case .event(let event): return eventFiles[event.id] ?? []
            case .focusSession: return []
            }
        }
    }

    func saveDetails(_ edit: CalendarItemEdit, for item: WorkspaceCalendarItem) throws {
        switch item {
        case .timeBlock(let block):
            if let files = edit.files { filesLock.withLock { taskFiles[block.taskId] = files } }
            try tryUpdateTask(id: block.taskId, title: edit.title, notes: edit.notes ?? "", listId: edit.listId, dueDate: nil)
            try tryMoveOrResizeTimeBlock(id: block.id, startDate: edit.start, endDate: edit.end)
            try tryUpdateTimeBlockAlert(id: block.id, alertOffset: edit.alert)
        case .event(let event):
            if let files = edit.files { filesLock.withLock { eventFiles[event.id] = files } }
            try tryUpdateEvent(id: event.id, title: edit.title, listId: edit.listId, startDate: edit.start,
                               endDate: edit.end, notes: edit.notes ?? "", alertOffset: .some(edit.alert))
        case .focusSession: throw LocalStoreError.unsupportedEdit
        }
    }

    var lists: Observable<[WorkspaceListItem]> { listsSubject.asObservable() }
    var tasks: Observable<[WorkspaceTaskItem]> { tasksSubject.asObservable() }
    var timeBlocks: Observable<[WorkspaceTimeBlockItem]> { timeBlocksSubject.asObservable() }
    var events: Observable<[WorkspaceCalendarEventItem]> { eventsSubject.asObservable() }

    init(
        lists: [WorkspaceListItem]? = nil,
        tasks: [WorkspaceTaskItem] = [],
        timeBlocks: [WorkspaceTimeBlockItem] = [],
        events: [WorkspaceCalendarEventItem] = []
    ) {
        let initialLists = lists ?? Self.defaultLists()
        self.listsSubject = BehaviorSubject(value: initialLists)
        self.timeBlocksSubject = BehaviorSubject(value: timeBlocks)
        self.eventsSubject = BehaviorSubject(value: events)
        self.tasksSubject = BehaviorSubject(value: Self.recomputeSummaries(tasks: tasks, blocks: timeBlocks))
    }

    static func defaultLists() -> [WorkspaceListItem] {
        [
            WorkspaceListItem(id: UUID(), title: Strings.Workspace.defaultListStudy, colorHex: "#4285f4", sortOrder: 0, isDefault: true),
            WorkspaceListItem(id: UUID(), title: Strings.Workspace.defaultListPersonal, colorHex: "#49a3b0", sortOrder: 1, isDefault: false),
            WorkspaceListItem(id: UUID(), title: Strings.Workspace.defaultListDev, colorHex: "#9b7ede", sortOrder: 2, isDefault: false)
        ]
    }

    // MARK: - Lists

    @discardableResult
    func tryCreateList(title: String, colorHex: String) throws -> WorkspaceListItem {
        try lock.withLock {
            var current = try listsSubject.value()
            let item = WorkspaceListItem(
                id: UUID(),
                title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                colorHex: colorHex,
                sortOrder: (current.map(\.sortOrder).max() ?? -1) + 1,
                isDefault: current.isEmpty
            )
            current.append(item)
            listsSubject.onNext(current)
            return item
        }
    }

    func tryUpdateList(id: UUID, title: String?, colorHex: String?) throws {
        try lock.withLock {
            var current = try listsSubject.value()
            guard let idx = current.firstIndex(where: { $0.id == id }) else { throw LocalStoreError.missingRecord }
            if let title { current[idx].title = title }
            if let colorHex { current[idx].colorHex = colorHex }
            listsSubject.onNext(current)
        }
    }

    func arrangeLists(ids: [UUID], pinned: Set<UUID>) throws {
        try lock.withLock {
            let current = try listsSubject.value()
            let byID = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
            guard ids.count == current.count, Set(ids) == Set(byID.keys) else { throw LocalStoreError.invalidOrder }
            let ordered = try ids.enumerated().map { index, id -> WorkspaceListItem in
                guard var list = byID[id] else { throw LocalStoreError.invalidOrder }
                list.sortOrder = index
                list.isPinned = pinned.contains(id)
                return list
            }
            listsSubject.onNext(ordered)
        }
    }

    func tryDeleteList(id: UUID) throws {
        try lock.withLock {
            var currentLists = try listsSubject.value()
            guard currentLists.count > 1, let fallback = currentLists.first(where: { $0.id != id }) else {
                throw LocalStoreError.invalidCollection
            }
            currentLists.removeAll { $0.id == id }
            listsSubject.onNext(currentLists)

            var currentTasks = try tasksSubject.value()
            for i in currentTasks.indices where currentTasks[i].listId == id {
                currentTasks[i].listId = fallback.id
            }
            tasksSubject.onNext(currentTasks)
        }
    }

    // MARK: - Tasks

    private func newTask(title: String, listId: UUID?, dueDate: Date?, tasks: [WorkspaceTaskItem]) throws -> WorkspaceTaskItem {
        let currentLists = try listsSubject.value()
        let resolvedListId = try Self.resolveListId(listId, in: currentLists)
        let minOrder = tasks.map(\.sortOrder).min() ?? 1
        return WorkspaceTaskItem(
            id: UUID(),
            listId: resolvedListId,
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            notes: nil,
            isCompleted: false,
            dueDate: dueDate,
            sortOrder: minOrder - 1,
            scheduledBlockCount: 0,
            scheduledDuration: 0,
            createdAt: Date()
        )
    }

    @discardableResult
    func tryCreateTask(title: String, listId: UUID?, dueDate: Date?) throws -> WorkspaceTaskItem {
        try lock.withLock {
            var currentTasks = try tasksSubject.value()
            let task = try newTask(title: title, listId: listId, dueDate: dueDate, tasks: currentTasks)
            currentTasks.insert(task, at: 0)
            tasksSubject.onNext(currentTasks)
            return task
        }
    }

    func tryCreateScheduledTask(title: String, listId: UUID?, startDate: Date,
                                endDate: Date, alertOffset: TimeInterval?) throws -> WorkspaceTimeBlockItem {
        try lock.withLock {
            var tasks = try tasksSubject.value()
            var blocks = try timeBlocksSubject.value()
            let task = try newTask(title: title, listId: listId, dueDate: nil, tasks: tasks)
            let block = Self.makeBlock(task: task, draft: WorkspaceTimeBlockDraft(
                taskId: task.id, startDate: startDate, endDate: endDate, alertOffset: alertOffset
            ))
            tasks.insert(task, at: 0)
            blocks.append(block)
            timeBlocksSubject.onNext(blocks)
            tasksSubject.onNext(Self.recomputeSummaries(tasks: tasks, blocks: blocks))
            return block
        }
    }

    func tryUpdateTask(id: UUID, title: String?, notes: String?, listId: UUID?, dueDate: Date??) throws {
        try lock.withLock {
            var currentTasks = try tasksSubject.value()
            guard let idx = currentTasks.firstIndex(where: { $0.id == id }) else { throw LocalStoreError.missingRecord }
            if let title { currentTasks[idx].title = title }
            if let notes { currentTasks[idx].notes = notes }
            if let listId { currentTasks[idx].listId = listId }
            if let dueDate { currentTasks[idx].dueDate = dueDate }
            let blocks = try timeBlocksSubject.value()
            var updatedBlocks = blocks
            for bIdx in updatedBlocks.indices where updatedBlocks[bIdx].taskId == id {
                updatedBlocks[bIdx].title = currentTasks[idx].title
                updatedBlocks[bIdx].listId = currentTasks[idx].listId
                updatedBlocks[bIdx].notes = currentTasks[idx].notes
            }
            tasksSubject.onNext(currentTasks)
            if updatedBlocks != blocks {
                timeBlocksSubject.onNext(updatedBlocks)
            }
        }
    }

    func trySetTaskCompleted(id: UUID, isCompleted: Bool) throws {
        try lock.withLock {
            var currentTasks = try tasksSubject.value()
            guard let idx = currentTasks.firstIndex(where: { $0.id == id }) else { throw LocalStoreError.missingRecord }
            currentTasks[idx].isCompleted = isCompleted
            tasksSubject.onNext(currentTasks)

            var blocks = try timeBlocksSubject.value()
            for i in blocks.indices where blocks[i].taskId == id {
                blocks[i].isCompleted = isCompleted
            }
            timeBlocksSubject.onNext(blocks)
        }
    }

    func trySetTimeBlockCompleted(id: UUID, isCompleted: Bool) throws {
        try lock.withLock {
            var blocks = try timeBlocksSubject.value()
            guard let idx = blocks.firstIndex(where: { $0.id == id }) else { throw LocalStoreError.missingRecord }
            let taskId = blocks[idx].taskId
            blocks[idx].isCompleted = isCompleted
            let allDone = blocks.filter { $0.taskId == taskId }.allSatisfy(\.isCompleted)
            timeBlocksSubject.onNext(blocks)

            var tasks = try tasksSubject.value()
            if let t = tasks.firstIndex(where: { $0.id == taskId }) {
                tasks[t].isCompleted = allDone
                tasksSubject.onNext(tasks)
            }
        }
    }

    func tryReorderTasks(orderedIds: [UUID]) throws {
        try lock.withLock {
            var currentTasks = try tasksSubject.value()
            let rank = Dictionary(uniqueKeysWithValues: orderedIds.enumerated().map { ($1, $0) })
            for i in currentTasks.indices {
                if let newRank = rank[currentTasks[i].id] {
                    currentTasks[i].sortOrder = newRank
                }
            }
            currentTasks.sort { $0.sortOrder < $1.sortOrder }
            tasksSubject.onNext(currentTasks)
        }
    }

    func tryDeleteTask(id: UUID) throws {
        try lock.withLock {
            var currentTasks = try tasksSubject.value()
            guard currentTasks.contains(where: { $0.id == id }) else { throw LocalStoreError.missingRecord }
            filesLock.withLock { taskFiles[id] = nil }
            currentTasks.removeAll { $0.id == id }
            tasksSubject.onNext(currentTasks)

            var blocks = try timeBlocksSubject.value()
            blocks.removeAll { $0.taskId == id }
            timeBlocksSubject.onNext(blocks)
        }
    }

    // MARK: - Time blocks

    @discardableResult
    func tryCreateTimeBlock(
        taskId: UUID,
        startDate: Date,
        endDate: Date,
        alertOffset: TimeInterval? = nil
    ) throws -> WorkspaceTimeBlockItem {
        try lock.withLock {
            let currentTasks = try tasksSubject.value()
            guard let task = currentTasks.first(where: { $0.id == taskId }) else { throw LocalStoreError.missingRecord }
            let block = Self.makeBlock(task: task, draft: WorkspaceTimeBlockDraft(
                taskId: taskId, startDate: startDate, endDate: endDate, alertOffset: alertOffset
            ))
            var blocks = try timeBlocksSubject.value()
            blocks.append(block)
            timeBlocksSubject.onNext(blocks)
            tasksSubject.onNext(Self.recomputeSummaries(tasks: currentTasks, blocks: blocks))
            return block
        }
    }

    @discardableResult
    func tryCreateTimeBlocks(_ drafts: [WorkspaceTimeBlockDraft]) throws -> [WorkspaceTimeBlockItem] {
        try lock.withLock {
            guard !drafts.isEmpty else { return [] }
            let currentTasks = try tasksSubject.value()
            let tasksById = Dictionary(uniqueKeysWithValues: currentTasks.map { ($0.id, $0) })
            // Validate the entire batch before publishing anything.
            let newBlocks = try drafts.map { draft -> WorkspaceTimeBlockItem in
                guard let task = tasksById[draft.taskId] else { throw LocalStoreError.missingRecord }
                return Self.makeBlock(task: task, draft: draft)
            }
            var blocks = try timeBlocksSubject.value()
            blocks.append(contentsOf: newBlocks)
            timeBlocksSubject.onNext(blocks)
            tasksSubject.onNext(Self.recomputeSummaries(tasks: currentTasks, blocks: blocks))
            return newBlocks
        }
    }

    func tryRestoreTimeBlock(_ deleted: DeletedWorkspaceTimeBlock) throws {
        let block = deleted.block
        try lock.withLock {
            var blocks = try timeBlocksSubject.value()
            guard !blocks.contains(where: { $0.id == block.id }) else { throw LocalStoreError.database("duplicate time block") }
            blocks.append(block)
            timeBlocksSubject.onNext(blocks)
            let currentTasks = try tasksSubject.value()
            tasksSubject.onNext(Self.recomputeSummaries(tasks: currentTasks, blocks: blocks))
        }
    }

    func tryMoveOrResizeTimeBlock(id: UUID, startDate: Date, endDate: Date) throws {
        try lock.withLock {
            var blocks = try timeBlocksSubject.value()
            guard let idx = blocks.firstIndex(where: { $0.id == id }) else { throw LocalStoreError.missingRecord }
            blocks[idx].startDate = startDate
            blocks[idx].endDate = max(startDate.addingTimeInterval(300), endDate)
            timeBlocksSubject.onNext(blocks)
            let currentTasks = try tasksSubject.value()
            tasksSubject.onNext(Self.recomputeSummaries(tasks: currentTasks, blocks: blocks))
        }
    }

    func tryUpdateTimeBlockAlert(id: UUID, alertOffset: TimeInterval?) throws {
        try lock.withLock {
            var blocks = try timeBlocksSubject.value()
            guard let idx = blocks.firstIndex(where: { $0.id == id }) else { throw LocalStoreError.missingRecord }
            blocks[idx].alertOffset = alertOffset
            timeBlocksSubject.onNext(blocks)
        }
    }

    func tryTakeTimeBlockForUndo(id: UUID) throws -> DeletedWorkspaceTimeBlock {
        try lock.withLock {
            var blocks = try timeBlocksSubject.value()
            guard let index = blocks.firstIndex(where: { $0.id == id }) else { throw LocalStoreError.missingRecord }
            let block = blocks.remove(at: index)
            let currentTasks = try tasksSubject.value()
            timeBlocksSubject.onNext(blocks)
            tasksSubject.onNext(Self.recomputeSummaries(tasks: currentTasks, blocks: blocks))
            return DeletedWorkspaceTimeBlock(block: block)
        }
    }

    private static func makeBlock(task: WorkspaceTaskItem, draft: WorkspaceTimeBlockDraft) -> WorkspaceTimeBlockItem {
        WorkspaceTimeBlockItem(
            id: UUID(),
            taskId: draft.taskId,
            listId: task.listId,
            title: task.title,
            startDate: draft.startDate,
            endDate: max(draft.startDate.addingTimeInterval(300), draft.endDate),
            isCompleted: task.isCompleted,
            notes: task.notes,
            alertOffset: draft.alertOffset
        )
    }

    // MARK: - Events

    @discardableResult
    func tryCreateEvent(
        title: String,
        listId: UUID?,
        startDate: Date,
        endDate: Date,
        isAllDay: Bool,
        notes: String?,
        alertOffset: TimeInterval? = nil
    ) throws -> WorkspaceCalendarEventItem {
        try lock.withLock {
            let currentLists = try listsSubject.value()
            let resolvedListId = try Self.resolveListId(listId, in: currentLists)
            let event = WorkspaceCalendarEventItem(
                id: UUID(),
                listId: resolvedListId,
                title: title,
                startDate: startDate,
                endDate: max(startDate.addingTimeInterval(300), endDate),
                isAllDay: isAllDay,
                location: nil,
                url: nil,
                notes: notes,
                alertOffset: alertOffset
            )
            var current = try eventsSubject.value()
            current.append(event)
            eventsSubject.onNext(current)
            return event
        }
    }

    func tryRestoreEvent(_ deleted: DeletedWorkspaceEvent) throws {
        let event = deleted.event
        let files = deleted.files
        try lock.withLock {
            var current = try eventsSubject.value()
            guard !current.contains(where: { $0.id == event.id }) else { throw LocalStoreError.database("duplicate event") }
            filesLock.withLock { eventFiles[event.id] = files }
            current.append(event)
            eventsSubject.onNext(current)
        }
    }

    func tryUpdateEvent(
        id: UUID,
        title: String?,
        listId: UUID?,
        startDate: Date?,
        endDate: Date?,
        notes: String?,
        alertOffset: TimeInterval?? = nil
    ) throws {
        try lock.withLock {
            var current = try eventsSubject.value()
            guard let idx = current.firstIndex(where: { $0.id == id }) else { throw LocalStoreError.missingRecord }
            if let title { current[idx].title = title }
            if let listId { current[idx].listId = listId }
            if let startDate { current[idx].startDate = startDate }
            if let endDate { current[idx].endDate = endDate }
            if let notes { current[idx].notes = notes }
            if let alertOffset { current[idx].alertOffset = alertOffset }
            eventsSubject.onNext(current)
        }
    }

    func tryDeleteEvent(id: UUID) throws -> DeletedWorkspaceEvent {
        try lock.withLock {
            var current = try eventsSubject.value()
            guard let index = current.firstIndex(where: { $0.id == id }) else { throw LocalStoreError.missingRecord }
            let event = current.remove(at: index)
            let files = filesLock.withLock { eventFiles.removeValue(forKey: id) ?? [] }
            eventsSubject.onNext(current)
            return DeletedWorkspaceEvent(event: event, files: files)
        }
    }

    // MARK: - Point reads

    func timeBlock(id: UUID) -> WorkspaceTimeBlockItem? {
        lock.withLock {
            ((try? timeBlocksSubject.value()) ?? []).first(where: { $0.id == id })
        }
    }

    func calendarItem(id: String) -> WorkspaceCalendarItem? {
        lock.withLock {
            if id.hasPrefix("tb:"), let uuid = UUID(uuidString: String(id.dropFirst(3))) {
                return ((try? timeBlocksSubject.value()) ?? []).first(where: { $0.id == uuid }).map { .timeBlock($0) }
            }
            if id.hasPrefix("ev:"), let uuid = UUID(uuidString: String(id.dropFirst(3))) {
                return ((try? eventsSubject.value()) ?? []).first(where: { $0.id == uuid }).map { .event($0) }
            }
            return nil
        }
    }

    private static func resolveListId(_ id: UUID?, in lists: [WorkspaceListItem]) throws -> UUID {
        if let id {
            guard lists.contains(where: { $0.id == id }) else { throw LocalStoreError.invalidCollection }
            return id
        }
        guard let list = lists.first(where: \.isDefault) ?? lists.first else {
            throw LocalStoreError.invalidCollection
        }
        return list.id
    }

    private static func recomputeSummaries(
        tasks: [WorkspaceTaskItem],
        blocks: [WorkspaceTimeBlockItem]
    ) -> [WorkspaceTaskItem] {
        let grouped = Dictionary(grouping: blocks, by: \.taskId)
        return tasks.map { task in
            var copy = task
            let taskBlocks = grouped[task.id] ?? []
            copy.scheduledBlockCount = taskBlocks.count
            copy.scheduledDuration = taskBlocks.reduce(0) { $0 + max(0, $1.endDate.timeIntervalSince($1.startDate)) }
            return copy
        }
    }
}

#endif
