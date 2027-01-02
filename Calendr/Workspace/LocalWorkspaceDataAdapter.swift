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
    private let persistenceErrorSubject = PublishSubject<Error>()
    private let disposeBag = DisposeBag()
    private let lock = NSLock()

    let lists: Observable<[WorkspaceListItem]>
    let eventCalendars: Observable<[WorkspaceListItem]>
    let allCollectionColors: Observable<[UUID: NSColor]>
    let tasks: Observable<[WorkspaceTaskItem]>
    let timeBlocks: Observable<[WorkspaceTimeBlockItem]>
    let events: Observable<[WorkspaceCalendarEventItem]>
    let persistenceErrors: Observable<Error>

    func reportPersistenceError(_ error: Error) {
        lock.lock()
        let subject = persistenceErrorSubject
        lock.unlock()
        subject.onNext(error)
    }

    private func publishReadError(_ error: Error, context: StaticString) {
        NSLog("Margin workspace adapter read failed (%@): %@", "\(context)", error.localizedDescription)
        reportPersistenceError(error)
    }

    init(store: LocalWorkspaceStore, scheduler: SchedulerType = MainScheduler.instance) {
        self.store = store
        self.scheduler = scheduler
        self.persistenceErrors = persistenceErrorSubject.asObservable()
        let sharedCollections = store.collections.share(replay: 1)
        self.lists = Self.makeLists(collections: sharedCollections, kind: .taskList, scheduler: scheduler)
        self.eventCalendars = Self.makeLists(collections: sharedCollections, kind: .calendar, scheduler: scheduler)
        self.allCollectionColors = Self.makeCollectionColors(collections: sharedCollections, scheduler: scheduler)
        self.tasks = Self.durableStream(
            errorSubject: persistenceErrorSubject, store: store, scheduler: scheduler,
            changes: [.tasks, .timeBlocks], empty: { [] }, refreshScheduler: CurrentThreadScheduler.instance,
            applyCompletion: { tasks, change in
                guard let index = tasks.firstIndex(where: { $0.id == change.taskID }) else { return false }
                tasks[index].isCompleted = try store.record(LocalTask.self, change.taskID).isCompleted
                return true
            }, Self.taskQuery
        )
        self.timeBlocks = Self.durableStream(
            errorSubject: persistenceErrorSubject, store: store, scheduler: scheduler,
            changes: [.tasks, .timeBlocks], empty: { [] },
            applyCompletion: { blocks, change in
                if let id = change.blockID {
                    guard let index = blocks.firstIndex(where: { $0.id == id }),
                          blocks[index].taskId == change.taskID else { return false }
                    let block = try store.record(LocalTimeBlock.self, id)
                    guard let done = block.isCompleted else { return false }
                    blocks[index].isCompleted = done
                } else {
                    // Another session may already have been unchecked before this scheduled read.
                    let current = try store.all(LocalTimeBlock.self, "WHERE task_id = ?", [.text(change.taskID.uuidString)])
                    let states = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
                    var count = 0
                    for index in blocks.indices where blocks[index].taskId == change.taskID {
                        guard let done = states[blocks[index].id]?.isCompleted else { return false }
                        blocks[index].isCompleted = done
                        count += 1
                    }
                    guard count == current.count else { return false }
                }
                return true
            }, Self.timeBlockQuery
        )
        self.events = Self.durableStream(
            errorSubject: persistenceErrorSubject, store: store, scheduler: scheduler,
            changes: .events, empty: { [] }, Self.eventQuery
        )
        // Store reads made outside the adapter's own streams (for example the
        // sidebar snapshots) publish on `readErrors`; surface them here too.
        store.readErrors
            .observe(on: MainScheduler.asyncInstance)
            .subscribe(onNext: { [weak self] in self?.reportPersistenceError($0) })
            .disposed(by: disposeBag)
    }

    private static func makeLists(
        collections: Observable<[LocalCollection]>, kind: LocalCollectionKind, scheduler: SchedulerType
    ) -> Observable<[WorkspaceListItem]> {
        return collections
            .map { collections in
                collections
                    .filter { $0.kind == kind }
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

    }

    private static func makeCollectionColors(
        collections: Observable<[LocalCollection]>, scheduler: SchedulerType
    ) -> Observable<[UUID: NSColor]> {
        return collections
            .map { collections in
                Dictionary(uniqueKeysWithValues: collections.map { ($0.id, $0.colorHex) })
            }
            .distinctUntilChanged()
            .map { hexByID in
                hexByID.mapValues { MarginTheme.color(fromHex: $0) ?? NSColor.systemBlue }
            }
            .observe(on: scheduler)
            .share(replay: 1)

    }

    private static let taskQuery = { (store: LocalWorkspaceStore) throws -> [WorkspaceTaskItem] in
        var aggregates: [UUID: (count: Int, duration: Double)] = [:]
        for (rawID, count, duration) in try store.database.scheduleAggregates() {
            if let id = UUID(uuidString: rawID) {
                aggregates[id] = (count, duration)
            }
        }
        return try store.taskSnapshot().map { task in
            let summary = aggregates[task.id]
            return WorkspaceTaskItem(
                id: task.id,
                listId: task.collectionId,
                title: task.title,
                notes: task.notes,
                isCompleted: task.isCompleted,
                dueDate: task.dueDate,
                sortOrder: task.sortOrder,
                scheduledBlockCount: summary?.count ?? 0,
                scheduledDuration: summary?.duration ?? 0,
                createdAt: task.createdAt,
                recurrenceRule: task.recurrenceRule
            )
        }
    }

    private static func timeBlockQuery(_ store: LocalWorkspaceStore) throws -> [WorkspaceTimeBlockItem] {
        let blocks = try store.all(LocalTimeBlock.self)
        guard !blocks.isEmpty else { return [] }
        let taskMap = try store.tasks(with: Set(blocks.map(\.taskId)))
        return blocks.compactMap { block in
            guard let task = taskMap[block.taskId] else { return nil }
            return Self.project(block: block, task: task)
        }
    }

    private static func eventQuery(_ store: LocalWorkspaceStore) throws -> [WorkspaceCalendarEventItem] {
        try store.all(LocalEvent.self).map { Self.project(event: $0) }
    }

    /// Maps each store change through a read transaction while retaining the
    /// last good snapshot. The first failed read (before any snapshot exists)
    /// emits an empty collection; later failures replay the prior value.
    private static func durableStream<T: Equatable>(
        errorSubject: PublishSubject<Error>,
        store: LocalWorkspaceStore,
        scheduler: SchedulerType,
        changes: WorkspaceChange,
        empty: @escaping () -> T,
        refreshScheduler: ImmediateSchedulerType = MainScheduler.asyncInstance,
        applyCompletion: ((inout T, LocalWorkspaceStore.CompletionChange) throws -> Bool)? = nil,
        _ query: @escaping (LocalWorkspaceStore) throws -> T
    ) -> Observable<T> {
        Observable<T>.deferred {
            let stateLock = NSLock()
            var lastGood: T?
            var needsReload = true
            return store.updates
                .filter { !$0.changes.isDisjoint(with: changes) }
                .observe(on: refreshScheduler)
                .startWith(.init(changes: changes))
                .map { update -> T in
                    do {
                        // Read the latest committed value, even if several clicks arrived
                        // before this refresh. Never patch a stale or missing snapshot.
                        let (shouldReload, snapshotCopy): (Bool, T?) = stateLock.withLock {
                            (needsReload, lastGood)
                        }
                        let value = try store.database.readTransaction { _ -> T in
                            if !shouldReload, let change = update.completion, let applyCompletion, var snapshot = snapshotCopy {
                                do {
                                    if try applyCompletion(&snapshot, change) { return snapshot }
                                } catch LocalStoreError.missingRecord {
                                    // A later delete may have committed before the queued refresh.
                                }
                            }
                            return try query(store)
                        }
                        stateLock.withLock {
                            needsReload = false
                            lastGood = value
                        }
                        return value
                    } catch {
                        stateLock.withLock {
                            needsReload = true
                        }
                        NSLog("Margin workspace adapter read failed: %@", error.localizedDescription)
                        errorSubject.onNext(error)
                        return stateLock.withLock { lastGood } ?? empty()
                    }
                }
        }
        .distinctUntilChanged()
        .observe(on: scheduler)
        .share(replay: 1)
    }

    // MARK: - Lists

    @discardableResult
    func tryCreateList(title: String, colorHex: String) throws -> WorkspaceListItem {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let created = try store.createCollection(kind: .taskList, title: trimmed, colorHex: colorHex)
        return WorkspaceListItem(
            id: created.id,
            title: created.title,
            colorHex: created.colorHex,
            sortOrder: created.sortOrder,
            isDefault: created.isDefault,
            isPinned: created.isPinned ?? false
        )
    }

    func tryUpdateList(id: UUID, title: String?, colorHex: String?) throws {
        try store.mutate(changes: .collections) {
            var collection = try store.record(LocalCollection.self, id)
            if let title { collection.title = title }
            if let colorHex { collection.colorHex = colorHex }
            try store.updateCollection(collection)
        }
    }

    func tryDeleteList(id: UUID) throws {
        let collections = try store.collectionSnapshot()
        let taskLists = collections.filter { $0.kind == .taskList }
        guard taskLists.count > 1, let destination = taskLists.first(where: { $0.id != id }) else {
            throw LocalStoreError.invalidCollection
        }
        try store.deleteCollection(id: id, reassignTo: destination.id)
    }

    func arrangeLists(ids: [UUID], pinned: Set<UUID>) throws {
        try store.arrangeTaskLists(ids: ids, pinned: pinned)
    }

    // MARK: - Tasks

    @discardableResult
    func tryCreateTask(title: String, listId: UUID?, dueDate: Date?) throws -> WorkspaceTaskItem {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let created = try store.createTask(
            title: trimmed,
            collectionId: listId,
            notes: nil,
            dueDate: dueDate,
            isAllDayDue: dueDate != nil
        )
        return WorkspaceTaskItem(
            id: created.id,
            listId: created.collectionId,
            title: created.title,
            notes: created.notes,
            isCompleted: created.isCompleted,
            dueDate: created.dueDate,
            sortOrder: created.sortOrder,
            scheduledBlockCount: 0,
            scheduledDuration: 0,
            createdAt: created.createdAt
        )
    }

    func tryCreateScheduledTask(title: String, listId: UUID?, startDate: Date,
                                endDate: Date, alertOffset: TimeInterval?) throws -> WorkspaceTimeBlockItem {
        try store.mutate(changes: [.tasks, .timeBlocks]) {
            let task = try store.createTask(title: title, collectionId: listId)
            let block = try store.createTimeBlock(taskId: task.id, startDate: startDate,
                                                  endDate: endDate, alertOffset: alertOffset)
            return Self.project(block: block, task: task)
        }
    }

    func tryUpdateTask(id: UUID, title: String?, notes: String?, listId: UUID?, dueDate: Date??) throws {
        try store.mutate(changes: .tasks) {
            var task = try store.record(LocalTask.self, id)
            if let title { task.title = title }
            if let notes { task.notes = notes }
            if let listId { task.collectionId = listId }
            if let dueDate { task.dueDate = dueDate }
            try store.updateTask(task)
        }
    }

    func trySetTaskCompleted(id: UUID, isCompleted: Bool) throws {
        try store.setTaskCompleted(id: id, completed: isCompleted, at: store.now())
    }

    func trySetTimeBlockCompleted(id: UUID, isCompleted: Bool) throws {
        try store.setTimeBlockCompleted(id: id, isCompleted: isCompleted)
    }

    func tryReorderTasks(orderedIds: [UUID]) throws {
        try store.mutate(changes: .tasks) {
            let allTasks = try store.taskSnapshot()
            let byId = Dictionary(uniqueKeysWithValues: allTasks.map { ($0.id, $0) })
            let affectedCollections = Set(orderedIds.compactMap { byId[$0]?.collectionId })
            for collectionId in affectedCollections {
                let collectionTaskIds = allTasks.filter { $0.collectionId == collectionId }.map(\.id)
                let visibleOrdered = orderedIds.filter { byId[$0]?.collectionId == collectionId }
                let visibleSet = Set(visibleOrdered)
                let remaining = collectionTaskIds.filter { !visibleSet.contains($0) }
                try store.reorderTasks(orderedIds: visibleOrdered + remaining, inCollection: collectionId)
            }
        }
    }

    func tryDeleteTask(id: UUID) throws {
        try store.deleteTask(id: id)
    }

    // MARK: - Time blocks

    @discardableResult
    func tryCreateTimeBlock(
        taskId: UUID,
        startDate: Date,
        endDate: Date,
        alertOffset: TimeInterval?
    ) throws -> WorkspaceTimeBlockItem {
        return try store.mutate(changes: .timeBlocks) {
            let task = try store.record(LocalTask.self, taskId)
            let block = try store.createTimeBlock(
                taskId: taskId,
                startDate: startDate,
                endDate: max(startDate.addingTimeInterval(300), endDate),
                alertOffset: alertOffset
            )
            return Self.project(block: block, task: task)
        }
    }

    @discardableResult
    func tryCreateTimeBlocks(_ drafts: [WorkspaceTimeBlockDraft]) throws -> [WorkspaceTimeBlockItem] {
        guard !drafts.isEmpty else { return [] }
        // A failed projection must roll back the inserts as well. Otherwise
        // the caller sees a failed drop with persisted blocks and no undo.
        return try store.mutate(changes: .timeBlocks) {
            let blocks = try store.createTimeBlocks(drafts.map {
                LocalTimeBlockDraft(
                    taskId: $0.taskId,
                    startDate: $0.startDate,
                    endDate: max($0.startDate.addingTimeInterval(300), $0.endDate),
                    alertOffset: $0.alertOffset
                )
            })
            let tasks = try store.tasks(with: Set(blocks.map(\.taskId)))
            return try blocks.map { block in
                guard let task = tasks[block.taskId] else { throw LocalStoreError.missingRecord }
                return Self.project(block: block, task: task)
            }
        }
    }

    func tryRestoreTimeBlock(_ deleted: DeletedWorkspaceTimeBlock) throws {
        let block = deleted.block
        let local = LocalTimeBlock(
            id: block.id,
            taskId: block.taskId,
            startDate: block.startDate,
            endDate: block.endDate,
            alertOffset: block.alertOffset,
            isCompleted: deleted.inheritsTaskCompletion ? nil : block.isCompleted,
            createdAt: deleted.createdAt ?? store.now(),
            updatedAt: store.now()
        )
        try store.restoreTimeBlock(local)
    }

    func tryMoveOrResizeTimeBlock(id: UUID, startDate: Date, endDate: Date) throws {
        _ = try store.moveOrResizeTimeBlock(
            id: id,
            startDate: startDate,
            endDate: max(startDate.addingTimeInterval(300), endDate)
        )
    }

    func tryUpdateTimeBlockAlert(id: UUID, alertOffset: TimeInterval?) throws {
        try store.mutate(changes: .timeBlocks) {
            var block = try store.record(LocalTimeBlock.self, id)
            block.alertOffset = alertOffset
            block.updatedAt = store.now()
            try store.save(block)
        }
    }

    func tryTakeTimeBlockForUndo(id: UUID) throws -> DeletedWorkspaceTimeBlock {
        try store.mutate(changes: .timeBlocks) {
            let block = try store.record(LocalTimeBlock.self, id)
            let task = try store.record(LocalTask.self, block.taskId)
            try store.deleteTimeBlock(id: id)
            return DeletedWorkspaceTimeBlock(block: Self.project(block: block, task: task),
                                             createdAt: block.createdAt, inheritsTaskCompletion: block.isCompleted == nil)
        }
    }

    @discardableResult
    func tryCreateTimeBlock(taskId: UUID, startDate: Date, endDate: Date) throws -> WorkspaceTimeBlockItem {
        try tryCreateTimeBlock(taskId: taskId, startDate: startDate, endDate: endDate, alertOffset: nil)
    }

    private static func project(block: LocalTimeBlock, task: LocalTask) -> WorkspaceTimeBlockItem {
        WorkspaceTimeBlockItem(
            id: block.id,
            taskId: block.taskId,
            listId: task.collectionId,
            title: task.title,
            startDate: block.startDate,
            endDate: block.endDate,
            isCompleted: block.isCompleted ?? task.isCompleted,
            notes: task.notes,
            alertOffset: block.alertOffset,
            routineSeriesId: block.routineSeriesId,
            recurrenceRule: block.recurrenceRule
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
        alertOffset: TimeInterval?
    ) throws -> WorkspaceCalendarEventItem {
        let calendarCollectionId = try resolveCalendarCollectionId(preferred: listId)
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
        _ = try store.createEvent(local)
        return Self.project(event: local)
    }

    @discardableResult
    func tryCreateEvent(title: String, listId: UUID?, startDate: Date, endDate: Date,
                        isAllDay: Bool, notes: String?) throws -> WorkspaceCalendarEventItem {
        try tryCreateEvent(title: title, listId: listId, startDate: startDate, endDate: endDate,
                           isAllDay: isAllDay, notes: notes, alertOffset: nil)
    }

    func noteFiles(for item: WorkspaceCalendarItem) throws -> [NoteFile] {
        try store.database.readTransaction { db in
            switch item {
            case .timeBlock(let block): return try db.noteFiles(task: true, id: block.taskId)
            case .event(let event): return try db.noteFiles(task: false, id: event.id)
            case .focusSession: return []
            }
        }
    }

    // The inspector can stay open across Agent or Edge Dock writes. Keep the
    // current values of untouched fields and reject conflicting edits rather
    // than overwriting either side of an interval or stale attachment offsets.
    private static func resolve(_ edit: CalendarItemEdit, original: WorkspaceCalendarItem,
                                current: WorkspaceCalendarItem) throws -> CalendarItemEdit {
        func merge<T: Equatable>(_ proposed: T, _ initial: T, _ latest: T) throws -> T {
            if proposed == initial { return latest }
            guard latest == initial || latest == proposed else { throw LocalStoreError.unsupportedEdit }
            return proposed
        }
        let moved = edit.start != original.startDate || edit.end != original.endDate
        if moved && (original.startDate != current.startDate || original.endDate != current.endDate) &&
            (edit.start != current.startDate || edit.end != current.endDate) {
            throw LocalStoreError.unsupportedEdit
        }
        if edit.files != nil, original.notes != current.notes, edit.notes != current.notes {
            throw LocalStoreError.unsupportedEdit
        }
        return try CalendarItemEdit(
            title: merge(edit.title, original.title, current.title),
            listId: merge(edit.listId, original.listId, current.listId),
            start: moved ? edit.start : current.startDate, end: moved ? edit.end : current.endDate,
            notes: merge(edit.notes, original.notes, current.notes),
            alert: merge(edit.alert, original.alertOffset, current.alertOffset), files: edit.files
        )
    }

    func saveDetails(_ edit: CalendarItemEdit, for item: WorkspaceCalendarItem) throws {
        try store.mutate(changesForResult: { $0 }) { () -> WorkspaceChange in
            if let original = edit.originalFiles, edit.files != nil || edit.notes != item.notes {
                guard try noteFiles(for: item) == original else { throw LocalStoreError.unsupportedEdit }
            }
            let now = store.now()
            switch item {
            case .timeBlock(let original):
                let savedBlock = try store.record(LocalTimeBlock.self, original.id)
                guard savedBlock.taskId == original.taskId else { throw LocalStoreError.unsupportedEdit }
                let savedTask = try store.record(LocalTask.self, savedBlock.taskId)
                let current = Self.project(block: savedBlock, task: savedTask)
                let edit = try Self.resolve(edit, original: item, current: .timeBlock(current))
                var changes: WorkspaceChange = []
                var task = savedTask
                task.title = edit.title
                task.notes = edit.notes
                task.collectionId = edit.listId
                if task != savedTask || edit.files != nil {
                    try store.validate(edit.listId, kind: .taskList)
                    task.updatedAt = now
                    try store.save(task)
                    if let files = edit.files { try store.database.saveNoteFiles(files, task: true, id: task.id) }
                    changes.insert(.tasks)
                }
                var block = savedBlock
                block.startDate = edit.start
                block.endDate = edit.end
                block.alertOffset = edit.alert
                if block != savedBlock {
                    block.updatedAt = now
                    try store.save(block)
                    changes.insert(.timeBlocks)
                }
                return changes
            case .event(let original):
                let saved = try store.record(LocalEvent.self, original.id)
                let edit = try Self.resolve(edit, original: item, current: .event(Self.project(event: saved)))
                var event = saved
                event.collectionId = edit.listId
                event.title = edit.title
                event.notes = edit.notes
                event.startDate = edit.start
                event.endDate = edit.end
                event.alertOffset = edit.alert
                guard event != saved || edit.files != nil else { return [] }
                try store.validate(edit.listId, kind: .calendar)
                event.updatedAt = now
                try store.save(event)
                if let files = edit.files { try store.database.saveNoteFiles(files, task: false, id: event.id) }
                return .events
            case .focusSession: throw LocalStoreError.unsupportedEdit
            }
        }
    }

    func tryRestoreEvent(_ deleted: DeletedWorkspaceEvent) throws {
        let event = deleted.event
        let files = deleted.files
        let calendarCollectionId = try resolveCalendarCollectionId(preferred: event.listId)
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
            timeZoneIdentifier: deleted.timeZoneIdentifier,
            createdAt: deleted.createdAt ?? store.now(),
            updatedAt: store.now()
        )
        _ = try store.createEvent(local, files: files)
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
        try store.mutate(changes: .events) {
            var event = try store.record(LocalEvent.self, id)
            if let title { event.title = title }
            if let listId { event.collectionId = listId }
            if let startDate { event.startDate = startDate }
            if let endDate { event.endDate = endDate }
            if let notes { event.notes = notes }
            if let alertOffset { event.alertOffset = alertOffset }
            try store.updateEvent(event)
        }
    }

    func tryDeleteEvent(id: UUID) throws -> DeletedWorkspaceEvent {
        let snapshot = try store.takeEventForUndo(id: id)
        return DeletedWorkspaceEvent(event: Self.project(event: snapshot.event), files: snapshot.files,
                                     timeZoneIdentifier: snapshot.event.timeZoneIdentifier, createdAt: snapshot.event.createdAt)
    }

    private static func project(event: LocalEvent) -> WorkspaceCalendarEventItem {
        WorkspaceCalendarEventItem(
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
        )
    }

    // MARK: - Point reads

    func timeBlock(id: UUID) -> WorkspaceTimeBlockItem? {
        do {
            // Read-only transaction: a point lookup never starts a write.
            return try store.database.readTransaction { _ in
                let block = try store.record(LocalTimeBlock.self, id)
                let task = try store.record(LocalTask.self, block.taskId)
                return Self.project(block: block, task: task)
            }
        } catch {
            publishReadError(error, context: #function)
            return nil
        }
    }

    func calendarItem(id: String) -> WorkspaceCalendarItem? {
        if id.hasPrefix("tb:"), let uuid = UUID(uuidString: String(id.dropFirst(3))) {
            return timeBlock(id: uuid).map { .timeBlock($0) }
        }
        if id.hasPrefix("ev:"), let uuid = UUID(uuidString: String(id.dropFirst(3))) {
            do {
                return try store.database.readTransaction { _ in
                    guard let event = try store.all(LocalEvent.self, "WHERE id = ?", [.text(uuid.uuidString)]).first else {
                        return nil
                    }
                    return .event(Self.project(event: event))
                }
            } catch {
                publishReadError(error, context: #function)
                return nil
            }
        }
        return nil
    }

    func syncPendingCapturesIfNeeded(from inboxURL: URL) {
        do { try store.migrateCaptureInboxIfNeeded(from: inboxURL) }
        catch { reportPersistenceError(error) }
    }

    func trySetTaskRecurrence(id: UUID, rule: LocalRecurrenceRule?) throws {
        try store.setTaskRecurrence(id: id, rule: rule)
    }

    func tryApplyRoutineRecurrence(blockId: UUID, rule: LocalRecurrenceRule?) throws {
        _ = try store.applyRoutineRecurrence(blockId: blockId, rule: rule)
    }

    func tryDeleteRoutineTimeBlock(id: UUID, scope: RecurrenceEditScope) throws {
        try store.deleteRoutineTimeBlock(id: id, scope: scope)
    }

    private func resolveCalendarCollectionId(preferred: UUID?) throws -> UUID {
        let collections = try store.collectionSnapshot()
        if let preferred, let match = collections.first(where: { $0.id == preferred && $0.kind == .calendar }) {
            return match.id
        }
        if let def = collections.first(where: { $0.kind == .calendar && $0.isDefault }) {
            return def.id
        }
        if let firstCal = collections.first(where: { $0.kind == .calendar }) {
            return firstCal.id
        }
        return try store.createCollection(
            kind: .calendar,
            title: Strings.Workspace.defaultListCalendar,
            colorHex: "#4285F4"
        ).id
    }
}
