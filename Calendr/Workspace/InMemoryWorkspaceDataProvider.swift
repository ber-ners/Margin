//
//  InMemoryWorkspaceDataProvider.swift
//  Calendr
//
//  Deterministic in-memory implementation of WorkspaceDataProviding for
//  previews, tests, and standalone UI runs.
//

import AppKit
import RxSwift

/// Deterministic in-memory data provider for previews, tests, and standalone UI runs.
final class InMemoryWorkspaceDataProvider: WorkspaceDataProviding {

    private let listsSubject: BehaviorSubject<[WorkspaceListItem]>
    private let tasksSubject: BehaviorSubject<[WorkspaceTaskItem]>
    private let timeBlocksSubject: BehaviorSubject<[WorkspaceTimeBlockItem]>
    private let eventsSubject: BehaviorSubject<[WorkspaceCalendarEventItem]>
    private let lock = NSLock()
    // A synchronous calendar subscriber can request attachments while the
    // schedule lock is held by the publisher. File access never publishes.
    private let filesLock = NSLock()
    private var taskFiles: [UUID: [NoteFile]] = [:]
    private var eventFiles: [UUID: [NoteFile]] = [:]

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
            updateTask(id: block.taskId, title: edit.title, notes: edit.notes ?? "", listId: edit.listId, dueDate: nil)
            moveOrResizeTimeBlock(id: block.id, startDate: edit.start, endDate: edit.end)
            updateTimeBlockAlert(id: block.id, alertOffset: edit.alert)
        case .event(let event):
            if let files = edit.files { filesLock.withLock { eventFiles[event.id] = files } }
            updateEvent(id: event.id, title: edit.title, listId: edit.listId, startDate: edit.start,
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

    @discardableResult
    func createList(title: String, colorHex: String) -> WorkspaceListItem {
        lock.withLock {
            var current = (try? listsSubject.value()) ?? []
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

    func updateList(id: UUID, title: String?, colorHex: String?) {
        lock.withLock {
            var current = (try? listsSubject.value()) ?? []
            guard let idx = current.firstIndex(where: { $0.id == id }) else { return }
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

    func deleteList(id: UUID) {
        lock.withLock {
            var currentLists = (try? listsSubject.value()) ?? []
            guard currentLists.count > 1, let fallback = currentLists.first(where: { $0.id != id }) else { return }
            currentLists.removeAll { $0.id == id }
            listsSubject.onNext(currentLists)

            var currentTasks = (try? tasksSubject.value()) ?? []
            for i in currentTasks.indices where currentTasks[i].listId == id {
                currentTasks[i].listId = fallback.id
            }
            tasksSubject.onNext(currentTasks)
        }
    }

    @discardableResult
    func createTask(title: String, listId: UUID?, dueDate: Date?) -> WorkspaceTaskItem {
        lock.withLock {
            let currentLists = (try? listsSubject.value()) ?? []
            let resolvedListId = listId ?? currentLists.first(where: \.isDefault)?.id ?? currentLists.first!.id
            var currentTasks = (try? tasksSubject.value()) ?? []
            let minOrder = currentTasks.map(\.sortOrder).min() ?? 1
            let task = WorkspaceTaskItem(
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
            currentTasks.insert(task, at: 0)
            tasksSubject.onNext(currentTasks)
            return task
        }
    }

    func updateTask(id: UUID, title: String?, notes: String?, listId: UUID?, dueDate: Date??) {
        lock.withLock {
            var currentTasks = (try? tasksSubject.value()) ?? []
            guard let idx = currentTasks.firstIndex(where: { $0.id == id }) else { return }
            if let title { currentTasks[idx].title = title }
            if let notes { currentTasks[idx].notes = notes }
            if let listId { currentTasks[idx].listId = listId }
            if let dueDate { currentTasks[idx].dueDate = dueDate }
            let blocks = (try? timeBlocksSubject.value()) ?? []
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

    func setTimeBlockCompleted(id: UUID, isCompleted: Bool) {
        lock.withLock {
            var blocks = (try? timeBlocksSubject.value()) ?? []
            guard let idx = blocks.firstIndex(where: { $0.id == id }) else { return }
            let taskId = blocks[idx].taskId
            blocks[idx].isCompleted = isCompleted
            let allDone = blocks.filter { $0.taskId == taskId }.allSatisfy(\.isCompleted)
            timeBlocksSubject.onNext(blocks)

            var tasks = (try? tasksSubject.value()) ?? []
            if let t = tasks.firstIndex(where: { $0.id == taskId }) {
                tasks[t].isCompleted = allDone
                tasksSubject.onNext(tasks)
            }
        }
    }

    func setTaskCompleted(id: UUID, isCompleted: Bool) {
        lock.withLock {
            var currentTasks = (try? tasksSubject.value()) ?? []
            guard let idx = currentTasks.firstIndex(where: { $0.id == id }) else { return }
            currentTasks[idx].isCompleted = isCompleted
            tasksSubject.onNext(currentTasks)

            var blocks = (try? timeBlocksSubject.value()) ?? []
            for i in blocks.indices where blocks[i].taskId == id {
                blocks[i].isCompleted = isCompleted
            }
            timeBlocksSubject.onNext(blocks)
        }
    }

    func reorderTasks(orderedIds: [UUID]) {
        lock.withLock {
            var currentTasks = (try? tasksSubject.value()) ?? []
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

    func deleteTask(id: UUID) {
        lock.withLock {
            var currentTasks = (try? tasksSubject.value()) ?? []
            filesLock.withLock { taskFiles[id] = nil }
            currentTasks.removeAll { $0.id == id }
            tasksSubject.onNext(currentTasks)

            var blocks = (try? timeBlocksSubject.value()) ?? []
            blocks.removeAll { $0.taskId == id }
            timeBlocksSubject.onNext(blocks)
        }
    }

    @discardableResult
    func createTimeBlock(taskId: UUID, startDate: Date, endDate: Date, alertOffset: TimeInterval? = nil) -> WorkspaceTimeBlockItem? {
        lock.withLock {
            let currentTasks = (try? tasksSubject.value()) ?? []
            guard let task = currentTasks.first(where: { $0.id == taskId }) else { return nil }
            let block = WorkspaceTimeBlockItem(
                id: UUID(),
                taskId: taskId,
                listId: task.listId,
                title: task.title,
                startDate: startDate,
                endDate: max(startDate.addingTimeInterval(300), endDate),
                isCompleted: task.isCompleted,
                notes: task.notes,
                alertOffset: alertOffset
            )
            var blocks = (try? timeBlocksSubject.value()) ?? []
            blocks.append(block)
            timeBlocksSubject.onNext(blocks)
            tasksSubject.onNext(Self.recomputeSummaries(tasks: currentTasks, blocks: blocks))
            return block
        }
    }

    func restoreTimeBlock(_ block: WorkspaceTimeBlockItem) {
        lock.withLock {
            var blocks = (try? timeBlocksSubject.value()) ?? []
            guard !blocks.contains(where: { $0.id == block.id }) else { return }
            blocks.append(block)
            timeBlocksSubject.onNext(blocks)
            let currentTasks = (try? tasksSubject.value()) ?? []
            tasksSubject.onNext(Self.recomputeSummaries(tasks: currentTasks, blocks: blocks))
        }
    }

    func moveOrResizeTimeBlock(id: UUID, startDate: Date, endDate: Date) {
        lock.withLock {
            var blocks = (try? timeBlocksSubject.value()) ?? []
            guard let idx = blocks.firstIndex(where: { $0.id == id }) else { return }
            blocks[idx].startDate = startDate
            blocks[idx].endDate = max(startDate.addingTimeInterval(300), endDate)
            timeBlocksSubject.onNext(blocks)
            let currentTasks = (try? tasksSubject.value()) ?? []
            tasksSubject.onNext(Self.recomputeSummaries(tasks: currentTasks, blocks: blocks))
        }
    }

    func updateTimeBlockAlert(id: UUID, alertOffset: TimeInterval?) {
        lock.withLock {
            var blocks = (try? timeBlocksSubject.value()) ?? []
            guard let idx = blocks.firstIndex(where: { $0.id == id }) else { return }
            blocks[idx].alertOffset = alertOffset
            timeBlocksSubject.onNext(blocks)
        }
    }

    func deleteTimeBlock(id: UUID) {
        lock.withLock {
            var blocks = (try? timeBlocksSubject.value()) ?? []
            blocks.removeAll { $0.id == id }
            timeBlocksSubject.onNext(blocks)
            let currentTasks = (try? tasksSubject.value()) ?? []
            tasksSubject.onNext(Self.recomputeSummaries(tasks: currentTasks, blocks: blocks))
        }
    }

    @discardableResult
    func createEvent(
        title: String,
        listId: UUID?,
        startDate: Date,
        endDate: Date,
        isAllDay: Bool,
        notes: String?,
        alertOffset: TimeInterval? = nil
    ) -> WorkspaceCalendarEventItem {
        lock.withLock {
            let currentLists = (try? listsSubject.value()) ?? []
            let resolvedListId = listId ?? currentLists.first(where: \.isDefault)?.id ?? currentLists.first!.id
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
            var current = (try? eventsSubject.value()) ?? []
            current.append(event)
            eventsSubject.onNext(current)
            return event
        }
    }

    func restoreEvent(_ event: WorkspaceCalendarEventItem, files: [NoteFile]) {
        lock.withLock {
            var current = (try? eventsSubject.value()) ?? []
            guard !current.contains(where: { $0.id == event.id }) else { return }
            filesLock.withLock { eventFiles[event.id] = files }
            current.append(event)
            eventsSubject.onNext(current)
        }
    }

    func updateEvent(
        id: UUID,
        title: String?,
        listId: UUID?,
        startDate: Date?,
        endDate: Date?,
        notes: String?,
        alertOffset: TimeInterval?? = nil
    ) {
        lock.withLock {
            var current = (try? eventsSubject.value()) ?? []
            guard let idx = current.firstIndex(where: { $0.id == id }) else { return }
            if let title { current[idx].title = title }
            if let listId { current[idx].listId = listId }
            if let startDate { current[idx].startDate = startDate }
            if let endDate { current[idx].endDate = endDate }
            if let notes { current[idx].notes = notes }
            if let alertOffset { current[idx].alertOffset = alertOffset }
            eventsSubject.onNext(current)
        }
    }

    func deleteEvent(id: UUID) {
        lock.withLock {
            filesLock.withLock { eventFiles[id] = nil }
            var current = (try? eventsSubject.value()) ?? []
            current.removeAll { $0.id == id }
            eventsSubject.onNext(current)
        }
    }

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
