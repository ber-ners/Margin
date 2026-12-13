//
//  LocalWorkspaceDataAdapter.swift
//  Calendr
//
//  Bridges LocalWorkspaceStore (SQLite WAL) to WorkspaceDataProviding so the
//  2-column Workspace UI, Edge Dock, Menu Bar Popover, and Notifications share
//  one single source of truth.
//

import AppKit
import RxSwift

final class LocalWorkspaceDataAdapter: WorkspaceDataProviding {

    private let store: LocalWorkspaceStore
    private let scheduler: SchedulerType

    let lists: Observable<[WorkspaceListItem]>
    let allCollectionColors: Observable<[UUID: NSColor]>
    let tasks: Observable<[WorkspaceTaskItem]>
    let timeBlocks: Observable<[WorkspaceTimeBlockItem]>
    let events: Observable<[WorkspaceCalendarEventItem]>

    init(store: LocalWorkspaceStore, scheduler: SchedulerType = MainScheduler.instance) {
        self.store = store
        self.scheduler = scheduler

        lists = store.collections
            .map { collections in
                collections
                    .filter { $0.kind == .taskList }
                    .sorted { $0.sortOrder < $1.sortOrder }
                    .map {
                        WorkspaceListItem(
                            id: $0.id,
                            title: $0.title,
                            colorHex: $0.colorHex,
                            sortOrder: $0.sortOrder,
                            isDefault: $0.isDefault,
                            isPinned: $0.isPinned ?? false
                        )
                    }
            }
            .distinctUntilChanged()
            .observe(on: scheduler)
            .share(replay: 1)

        allCollectionColors = store.collections
            .map { collections in
                Dictionary(uniqueKeysWithValues: collections.map {
                    ($0.id, MarginTheme.color(fromHex: $0.colorHex) ?? NSColor.systemBlue)
                })
            }
            .observe(on: scheduler)
            .share(replay: 1)

        tasks = Observable.combineLatest(store.tasks, store.taskScheduleSummaries)
            .map { localTasks, summaries in
                localTasks.map { task in
                    let summary = summaries[task.id]
                    return WorkspaceTaskItem(
                        id: task.id,
                        listId: task.collectionId,
                        title: task.title,
                        notes: task.notes,
                        isCompleted: task.isCompleted,
                        dueDate: task.dueDate,
                        sortOrder: task.sortOrder,
                        scheduledBlockCount: summary?.blockCount ?? 0,
                        scheduledDuration: summary?.totalDuration ?? 0,
                        createdAt: task.createdAt
                    )
                }
            }
            .distinctUntilChanged()
            .observe(on: scheduler)
            .share(replay: 1)

        timeBlocks = store.changeObservable
            .startWith(())
            .map { [store] _ in
                try Self.read(store: store, empty: { [] }) { store in
                    let taskMap = Dictionary(uniqueKeysWithValues: try store.taskSnapshot().map { ($0.id, $0) })
                    return try store.all(LocalTimeBlock.self).compactMap { block in
                        guard let task = taskMap[block.taskId] else { return nil }
                        return WorkspaceTimeBlockItem(
                            id: block.id,
                            taskId: block.taskId,
                            listId: task.collectionId,
                            title: task.title,
                            startDate: block.startDate,
                            endDate: block.endDate,
                            isCompleted: block.isCompleted ?? task.isCompleted,
                            notes: task.notes,
                            alertOffset: block.alertOffset
                        )
                    }
                }
            }
            .distinctUntilChanged()
            .observe(on: scheduler)
            .share(replay: 1)

        events = store.changeObservable
            .startWith(())
            .map { [store] _ in
                try Self.read(store: store, empty: { [] }) { _ in try store.all(LocalEvent.self) }.map {
                    WorkspaceCalendarEventItem(
                        id: $0.id,
                        listId: $0.collectionId,
                        title: $0.title,
                        startDate: $0.startDate,
                        endDate: $0.endDate,
                        isAllDay: $0.isAllDay,
                        location: $0.location,
                        url: $0.url,
                        notes: $0.notes,
                        alertOffset: $0.alertOffset
                    )
                }
            }
            .distinctUntilChanged()
            .observe(on: scheduler)
            .share(replay: 1)
    }

    /// Read-only streams never terminate on a transient SQLite failure: emit
    /// an empty collection for the affected stream and keep the pipeline alive.
    private static func read<T>(store: LocalWorkspaceStore, empty: @escaping () -> T,
                                _ query: (LocalWorkspaceStore) throws -> T) throws -> T {
        do { return try store.database.readTransaction { _ in try query(store) } }
        catch {
            NSLog("Margin workspace adapter read failed: %@", error.localizedDescription)
            return empty()
        }
    }

    @discardableResult
    func createList(title: String, colorHex: String) -> WorkspaceListItem {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let created = try? store.createCollection(kind: .taskList, title: trimmed, colorHex: colorHex)
        return WorkspaceListItem(
            id: created?.id ?? UUID(),
            title: created?.title ?? trimmed,
            colorHex: created?.colorHex ?? colorHex,
            sortOrder: created?.sortOrder ?? 0,
            isDefault: created?.isDefault ?? false
        )
    }

    func updateList(id: UUID, title: String?, colorHex: String?) {
        guard var collection = try? store.record(LocalCollection.self, id) else { return }
        if let title { collection.title = title }
        if let colorHex { collection.colorHex = colorHex }
        try? store.updateCollection(collection)
    }

    func arrangeLists(ids: [UUID], pinned: Set<UUID>) throws {
        try store.arrangeTaskLists(ids: ids, pinned: pinned)
    }

    func deleteList(id: UUID) {
        guard let collections = try? store.collectionSnapshot() else { return }
        let taskLists = collections.filter { $0.kind == .taskList }
        guard taskLists.count > 1, let destination = taskLists.first(where: { $0.id != id }) else { return }
        try? store.deleteCollection(id: id, reassignTo: destination.id)
    }

    @discardableResult
    func createTask(title: String, listId: UUID?, dueDate: Date?) -> WorkspaceTaskItem {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let created = try? store.createTask(
            title: trimmed,
            collectionId: listId,
            notes: nil,
            dueDate: dueDate,
            isAllDayDue: dueDate != nil
        )
        return WorkspaceTaskItem(
            id: created?.id ?? UUID(),
            listId: created?.collectionId ?? listId ?? UUID(),
            title: created?.title ?? trimmed,
            notes: created?.notes,
            isCompleted: created?.isCompleted ?? false,
            dueDate: created?.dueDate,
            sortOrder: created?.sortOrder ?? 0,
            scheduledBlockCount: 0,
            scheduledDuration: 0,
            createdAt: created?.createdAt ?? Date()
        )
    }

    func updateTask(id: UUID, title: String?, notes: String?, listId: UUID?, dueDate: Date??) {
        guard var task = try? store.record(LocalTask.self, id) else { return }
        if let title { task.title = title }
        if let notes { task.notes = notes }
        if let listId { task.collectionId = listId }
        if let dueDate { task.dueDate = dueDate }
        try? store.updateTask(task)
    }

    func setTimeBlockCompleted(id: UUID, isCompleted: Bool) {
        try? store.mutate {
            let target = try store.record(LocalTimeBlock.self, id)
            var task = try store.record(LocalTask.self, target.taskId)
            let date = store.now()
            // Materialize every session's state first so none keeps following the old task state.
            var allDone = true
            for var block in try store.all(LocalTimeBlock.self, "WHERE task_id = ?", [.text(target.taskId.uuidString)]) {
                block.isCompleted = block.id == id ? isCompleted : (block.isCompleted ?? task.isCompleted)
                block.updatedAt = date
                allDone = allDone && block.isCompleted == true
                try store.save(block)
            }
            task.isCompleted = allDone
            task.completedAt = allDone ? (task.completedAt ?? date) : nil
            task.updatedAt = date
            try store.save(task)
        }
    }

    func setTaskCompleted(id: UUID, isCompleted: Bool) {
        try? store.mutate {
            let date = store.now()
            for var block in try store.all(LocalTimeBlock.self, "WHERE task_id = ?", [.text(id.uuidString)]) {
                block.isCompleted = isCompleted
                block.updatedAt = date
                try store.save(block)
            }
            var task = try store.record(LocalTask.self, id)
            task.isCompleted = isCompleted
            task.completedAt = isCompleted ? date : nil
            task.updatedAt = date
            try store.save(task)
        }
    }

    func reorderTasks(orderedIds: [UUID]) {
        guard let allTasks = try? store.taskSnapshot() else { return }
        let byId = Dictionary(uniqueKeysWithValues: allTasks.map { ($0.id, $0) })
        let affectedCollections = Set(orderedIds.compactMap { byId[$0]?.collectionId })

        for collectionId in affectedCollections {
            let collectionTaskIds = allTasks.filter { $0.collectionId == collectionId }.map(\.id)
            let visibleOrdered = orderedIds.filter { byId[$0]?.collectionId == collectionId }
            let visibleSet = Set(visibleOrdered)
            let remaining = collectionTaskIds.filter { !visibleSet.contains($0) }
            try? store.reorderTasks(orderedIds: visibleOrdered + remaining, inCollection: collectionId)
        }
    }

    func deleteTask(id: UUID) {
        try? store.deleteTask(id: id)
    }

    @discardableResult
    func createTimeBlock(taskId: UUID, startDate: Date, endDate: Date, alertOffset: TimeInterval? = nil) -> WorkspaceTimeBlockItem? {
        guard let task = try? store.record(LocalTask.self, taskId),
              let block = try? store.createTimeBlock(
                taskId: taskId,
                startDate: startDate,
                endDate: max(startDate.addingTimeInterval(300), endDate),
                alertOffset: alertOffset
              ) else {
            return nil
        }
        return WorkspaceTimeBlockItem(
            id: block.id,
            taskId: block.taskId,
            listId: task.collectionId,
            title: task.title,
            startDate: block.startDate,
            endDate: block.endDate,
            isCompleted: task.isCompleted,
            notes: task.notes,
            alertOffset: block.alertOffset
        )
    }

    func restoreTimeBlock(_ block: WorkspaceTimeBlockItem) {
        let local = LocalTimeBlock(
            id: block.id,
            taskId: block.taskId,
            startDate: block.startDate,
            endDate: block.endDate,
            alertOffset: block.alertOffset,
            isCompleted: block.isCompleted
        )
        try? store.restoreTimeBlock(local)
    }

    func moveOrResizeTimeBlock(id: UUID, startDate: Date, endDate: Date) {
        _ = try? store.moveOrResizeTimeBlock(
            id: id,
            startDate: startDate,
            endDate: max(startDate.addingTimeInterval(300), endDate)
        )
    }

    func updateTimeBlockAlert(id: UUID, alertOffset: TimeInterval?) {
        try? store.mutate {
            var block = try store.record(LocalTimeBlock.self, id)
            block.alertOffset = alertOffset
            block.updatedAt = store.now()
            try store.save(block)
        }
    }

    func deleteTimeBlock(id: UUID) {
        try? store.deleteTimeBlock(id: id)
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
        let calendarCollectionId = resolveCalendarCollectionId(preferred: listId)
        let local = LocalEvent(
            collectionId: calendarCollectionId,
            title: title,
            startDate: startDate,
            endDate: max(startDate.addingTimeInterval(300), endDate),
            isAllDay: isAllDay,
            notes: notes,
            alertOffset: alertOffset,
            createdAt: store.now(),
            updatedAt: store.now()
        )
        _ = try? store.createEvent(local)
        return WorkspaceCalendarEventItem(
            id: local.id,
            listId: local.collectionId,
            title: local.title,
            startDate: local.startDate,
            endDate: local.endDate,
            isAllDay: local.isAllDay,
            location: local.location,
            url: local.url,
            notes: local.notes,
            alertOffset: local.alertOffset
        )
    }

    func noteFiles(for item: WorkspaceCalendarItem) throws -> [NoteFile] {
        switch item {
        case .timeBlock(let block): return try store.database.noteFiles(task: true, id: block.taskId)
        case .event(let event): return try store.database.noteFiles(task: false, id: event.id)
        case .focusSession: return []
        }
    }

    func saveDetails(_ edit: CalendarItemEdit, for item: WorkspaceCalendarItem) throws {
        try store.mutate {
            let now = store.now()
            switch item {
            case .timeBlock(let original):
                var block = try store.record(LocalTimeBlock.self, original.id)
                var task = try store.record(LocalTask.self, block.taskId)
                try store.validate(edit.listId, kind: .taskList)
                task.title = edit.title
                task.notes = edit.notes
                task.collectionId = edit.listId
                task.updatedAt = now
                block.startDate = edit.start
                block.endDate = edit.end
                block.alertOffset = edit.alert
                block.updatedAt = now
                try store.save(task)
                try store.save(block)
                if let files = edit.files { try store.database.saveNoteFiles(files, task: true, id: task.id) }
            case .event(let original):
                var event = try store.record(LocalEvent.self, original.id)
                if try store.record(LocalCollection.self, edit.listId).kind == .calendar {
                    event.collectionId = edit.listId
                }
                event.title = edit.title
                event.notes = edit.notes
                event.startDate = edit.start
                event.endDate = edit.end
                event.alertOffset = edit.alert
                event.updatedAt = now
                try store.save(event)
                if let files = edit.files { try store.database.saveNoteFiles(files, task: false, id: event.id) }
            case .focusSession: throw LocalStoreError.unsupportedEdit
            }
        }
    }

    func restoreEvent(_ event: WorkspaceCalendarEventItem, files: [NoteFile]) {
        let calendarCollectionId = resolveCalendarCollectionId(preferred: event.listId)
        let local = LocalEvent(
            id: event.id,
            collectionId: calendarCollectionId,
            title: event.title,
            startDate: event.startDate,
            endDate: event.endDate,
            isAllDay: event.isAllDay,
            location: event.location,
            url: event.url,
            notes: event.notes,
            alertOffset: event.alertOffset,
            createdAt: store.now(),
            updatedAt: store.now()
        )
        _ = try? store.createEvent(local, files: files)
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
        guard var event = try? store.record(LocalEvent.self, id) else { return }
        if let title { event.title = title }
        if let listId, let cal = try? store.record(LocalCollection.self, listId), cal.kind == .calendar {
            event.collectionId = listId
        }
        if let startDate { event.startDate = startDate }
        if let endDate { event.endDate = endDate }
        if let notes { event.notes = notes }
        if let alertOffset { event.alertOffset = alertOffset }
        try? store.updateEvent(event)
    }

    func deleteEvent(id: UUID) {
        try? store.deleteEvent(id: id)
    }

    func timeBlock(id: UUID) -> WorkspaceTimeBlockItem? {
        try? store.database.inTransaction { _ in
            let block = try store.record(LocalTimeBlock.self, id)
            let task = try store.record(LocalTask.self, block.taskId)
            return WorkspaceTimeBlockItem(
                id: block.id,
                taskId: block.taskId,
                listId: task.collectionId,
                title: task.title,
                startDate: block.startDate,
                endDate: block.endDate,
                isCompleted: block.isCompleted ?? task.isCompleted,
                notes: task.notes,
                alertOffset: block.alertOffset
            )
        }
    }

    func calendarItem(id: String) -> WorkspaceCalendarItem? {
        if id.hasPrefix("tb:"), let uuid = UUID(uuidString: String(id.dropFirst(3))) {
            return timeBlock(id: uuid).map { .timeBlock($0) }
        }
        if id.hasPrefix("ev:"), let uuid = UUID(uuidString: String(id.dropFirst(3))) {
            guard let event = try? store.record(LocalEvent.self, uuid) else { return nil }
            return .event(WorkspaceCalendarEventItem(
                id: event.id,
                listId: event.collectionId,
                title: event.title,
                startDate: event.startDate,
                endDate: event.endDate,
                isAllDay: event.isAllDay,
                location: event.location,
                url: event.url,
                notes: event.notes,
                alertOffset: event.alertOffset
            ))
        }
        return nil
    }

    func syncPendingCapturesIfNeeded(from inboxURL: URL) {
        try? store.migrateCaptureInboxIfNeeded(from: inboxURL)
    }

    private func resolveCalendarCollectionId(preferred: UUID?) -> UUID {
        let collections = (try? store.collectionSnapshot()) ?? []
        if let preferred, let match = collections.first(where: { $0.id == preferred && $0.kind == .calendar }) {
            return match.id
        }
        if let def = collections.first(where: { $0.kind == .calendar && $0.isDefault }) {
            return def.id
        }
        if let firstCal = collections.first(where: { $0.kind == .calendar }) {
            return firstCal.id
        }
        return (try? store.createCollection(kind: .calendar, title: Strings.Workspace.defaultListCalendar, colorHex: "#4285F4").id) ?? UUID()
    }
}
