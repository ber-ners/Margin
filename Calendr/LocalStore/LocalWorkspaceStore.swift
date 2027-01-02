import Foundation
import RxSwift

/// One bit per independently observed local data family. Keeping the mask
/// narrow lets each view re-query only when its own data could have changed.
struct WorkspaceChange: OptionSet, Hashable, Sendable {
    let rawValue: Int

    init(rawValue: Int) { self.rawValue = rawValue }

    static let collections = Self(rawValue: 1 << 0)
    static let tasks = Self(rawValue: 1 << 1)
    static let timeBlocks = Self(rawValue: 1 << 2)
    static let events = Self(rawValue: 1 << 3)
    static let focusSessions = Self(rawValue: 1 << 4)
    static let captures = Self(rawValue: 1 << 5)
    static let all = Self(rawValue: (1 << 6) - 1)
}

struct LocalTimeBlockDraft: Equatable, Sendable {
    let taskId: UUID
    let startDate: Date
    let endDate: Date
    let alertOffset: TimeInterval?
}

protocol LocalWorkspaceStoring: AnyObject {
    func upcomingAlerts(after start: Date, through end: Date) throws -> [LocalWorkspaceAlert]
    var changeObservable: Observable<Void> { get }
    var typedChanges: Observable<WorkspaceChange> { get }
    var readErrors: Observable<Error> { get }
    var collections: Observable<[LocalCollection]> { get }
    var tasks: Observable<[LocalTask]> { get }
    var taskScheduleSummaries: Observable<[UUID: TaskScheduleSummary]> { get }
    func timeBlocks(from start: Date, to end: Date) -> Observable<[LocalTimeBlock]>
    func events(from start: Date, to end: Date) -> Observable<[LocalEvent]>
    func createCollection(kind: LocalCollectionKind, title: String, colorHex: String) throws -> LocalCollection
    func updateCollection(_ value: LocalCollection) throws
    func deleteCollection(id: UUID, reassignTo destination: UUID?) throws
    func reorderCollections(orderedIds: [UUID]) throws
    func createTask(title: String, collectionId: UUID?, notes: String?, dueDate: Date?, isAllDayDue: Bool) throws -> LocalTask
    func updateTask(_ value: LocalTask) throws
    func setTaskCompleted(id: UUID, completed: Bool, at date: Date) throws
    func reorderTasks(orderedIds: [UUID], inCollection id: UUID) throws
    func deleteTask(id: UUID) throws
    func createTimeBlock(taskId: UUID, startDate: Date, endDate: Date, alertOffset: TimeInterval?) throws -> LocalTimeBlock
    func createTimeBlocks(_ drafts: [LocalTimeBlockDraft]) throws -> [LocalTimeBlock]
    func restoreTimeBlock(_ block: LocalTimeBlock) throws
    func moveOrResizeTimeBlock(id: UUID, startDate: Date, endDate: Date) throws -> LocalTimeBlock
    func deleteTimeBlock(id: UUID) throws
    func createEvent(_ value: LocalEvent) throws -> LocalEvent
    func updateEvent(_ value: LocalEvent) throws
    func deleteEvent(id: UUID) throws
    func migrateCaptureInboxIfNeeded(from inboxURL: URL) throws

    var focusSessions: Observable<[LocalFocusSession]> { get }
    func allFocusSessions() throws -> [LocalFocusSession]
    func focusSessions(groupId: UUID) throws -> [LocalFocusSession]
    func focusSessions(from start: Date, to end: Date) throws -> [LocalFocusSession]
    @discardableResult func createFocusSession(_ session: LocalFocusSession) throws -> LocalFocusSession
    func updateFocusSession(_ session: LocalFocusSession) throws
    func deleteFocusSession(id: UUID) throws
}

extension LocalWorkspaceStoring {
    @discardableResult
    func createTask(title: String, collectionId: UUID? = nil) throws -> LocalTask {
        try createTask(title: title, collectionId: collectionId, notes: nil, dueDate: nil, isAllDayDue: false)
    }
}

protocol WorkspaceRecord: Identifiable, Codable where ID == UUID {
    static var table: String { get }
}

extension LocalCollection: WorkspaceRecord { static let table = "collections" }
extension LocalTask: WorkspaceRecord { static let table = "tasks" }
extension LocalTimeBlock: WorkspaceRecord { static let table = "blocks" }
extension LocalEvent: WorkspaceRecord { static let table = "events" }
extension LocalFocusSession: WorkspaceRecord { static let table = "focus_sessions" }

final class LocalWorkspaceStore: LocalWorkspaceStoring {
    let database: LocalDatabase
    let now: () -> Date
    /// A nil block ID means the task and all its sessions changed together.
    struct CompletionChange {
        let taskID: UUID
        let blockID: UUID?
    }

    enum UpdateSource: Equatable, Sendable {
        case local
        case mirrorInbound
    }

    struct Update {
        let changes: WorkspaceChange
        var completion: CompletionChange? = nil
        var source: UpdateSource = .local

        var isMirrorInbound: Bool { source == .mirrorInbound }
    }
    private let updateSubject = PublishSubject<Update>()

    init(database: LocalDatabase, now: @escaping () -> Date = Date.init) throws {
        self.database = database
        self.now = now
        try database.inTransaction { _ in
            guard try all(LocalCollection.self).isEmpty else { return }
            let date = now()
            for (i, title) in [Strings.Workspace.defaultListStudy, Strings.Workspace.defaultListPersonal, Strings.Workspace.defaultListDev, Strings.Workspace.defaultListCalendar].enumerated() {
                try insert(LocalCollection(kind: i == 3 ? .calendar : .taskList, title: title,
                                           colorHex: ["#4285F4", "#49A3B0", "#9B7EDE", "#4285F4"][i],
                                           sortOrder: i, isDefault: i == 0 || i == 3, createdAt: date, updatedAt: date))
            }
        }
    }

    var updates: Observable<Update> { updateSubject.asObservable() }
    var typedChanges: Observable<WorkspaceChange> { updates.map(\.changes) }

    /// Delivered on the main queue for backward-compatible UI observers.
    var changeObservable: Observable<Void> {
        Observable.deferred { [weak self] in
            guard let self else { return .empty() }
            return self.typedChanges.observe(on: MainScheduler.asyncInstance).void()
        }
    }

    private let readErrorSubject = PublishSubject<Error>()
    var readErrors: Observable<Error> { readErrorSubject.asObservable() }

    /// A failed read emits the last good value (or an empty snapshot if no
    /// successful read has happened yet) and keeps the UI stream alive.
    private func observe<T>(_ changes: WorkspaceChange,
                            query: @escaping () throws -> T,
                            empty: @escaping () -> T) -> Observable<T> {
        Observable.deferred { [weak self] in
            guard let self else { return .empty() }
            let state = ReadState<T>()
            return self.typedChanges
                .filter { !$0.isDisjoint(with: changes) }
                .startWith(changes)
                .map { [weak self] _ -> T in
                    guard let self else { return empty() }
                    do {
                        let value = try self.database.readTransaction { _ in try query() }
                        state.lastGood = value
                        return value
                    } catch {
                        NSLog("Margin local workspace read failed: %@", error.localizedDescription)
                        self.readErrorSubject.onNext(error)
                        return state.lastGood ?? empty()
                    }
                }
        }
    }

    /// Mutable read cache owned by a single subscription; all access happens
    /// synchronously inside that subscription's `map`.
    private final class ReadState<T> {
        var lastGood: T?
    }

    var collections: Observable<[LocalCollection]> {
        observe(.collections, query: { try self.collectionSnapshot() }, empty: { [] })
    }

    var tasks: Observable<[LocalTask]> {
        observe(.tasks, query: { try self.taskSnapshot() }, empty: { [] })
    }

    var taskScheduleSummaries: Observable<[UUID: TaskScheduleSummary]> {
        observe([.tasks, .timeBlocks], query: { try self.scheduleSummaries() }, empty: { [:] })
    }

    /// Aggregation is done by SQLite: task and block payloads are never decoded.
    func scheduleSummaries() throws -> [UUID: TaskScheduleSummary] {
        let ids = try database.rows("SELECT id FROM tasks")
        var result = Dictionary(uniqueKeysWithValues: ids.compactMap { UUID(uuidString: $0) }.map {
            ($0, TaskScheduleSummary(taskId: $0, blockCount: 0, totalDuration: 0))
        })
        let aggregates = try database.scheduleAggregates()
        for (id, count, duration) in aggregates {
            guard let id = UUID(uuidString: id), var summary = result[id] else { continue }
            summary.blockCount = count
            summary.totalDuration = duration
            result[id] = summary
        }
        return result
    }

    func timeBlocks(from start: Date, to end: Date) -> Observable<[LocalTimeBlock]> {
        observe(.timeBlocks, query: { try self.intersecting(LocalTimeBlock.self, start, end) }, empty: { [] })
    }

    func events(from start: Date, to end: Date) -> Observable<[LocalEvent]> {
        observe(.events, query: { try self.intersecting(LocalEvent.self, start, end) }, empty: { [] })
    }

    func intersecting<T: WorkspaceRecord>(_ type: T.Type, _ start: Date, _ end: Date) throws -> [T] {
        guard start < end else { return [] }
        return try all(type, "WHERE start < ? AND end > ? ORDER BY start, id",
                       [.date(end), .date(start)])
    }

    func all<T: WorkspaceRecord>(_ type: T.Type, _ clause: String = "", _ args: [LocalSQLValue] = []) throws -> [T] {
        let decoder = JSONDecoder()
        return try database.rows("SELECT payload FROM \(T.table) \(clause)", args).map {
            try decoder.decode(type, from: Data($0.utf8))
        }
    }

    func record<T: WorkspaceRecord>(_ type: T.Type, _ id: UUID) throws -> T {
        guard let value = try all(type, "WHERE id = ?", [.text(id.uuidString)]).first else { throw LocalStoreError.missingRecord }
        return value
    }

    /// Loads all requested tasks in a single SQLite round trip.
    func tasks(with ids: Set<UUID>) throws -> [UUID: LocalTask] {
        guard !ids.isEmpty else { return [:] }
        // A full schedule can exceed SQLite's per-statement variable limit.
        let encoded = String(decoding: try JSONEncoder().encode(ids), as: UTF8.self)
        let tasks = try all(LocalTask.self, "WHERE id IN (SELECT value FROM json_each(?))", [.text(encoded)])
        return Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0) })
    }

    func collectionSnapshot() throws -> [LocalCollection] {
        try all(LocalCollection.self, "ORDER BY json_extract(payload,'$.sortOrder'), id")
    }

    func taskSnapshot() throws -> [LocalTask] {
        try all(LocalTask.self, "ORDER BY collection_id, json_extract(payload,'$.sortOrder'), id")
    }

    /// Commits one narrow change mask with each successful SQLite transaction.
    @discardableResult
    func mutate<T>(changes: WorkspaceChange = .all, _ work: () throws -> T) throws -> T {
        try mutate(changesForResult: { _ in changes }, work)
    }

    /// Some operations (e.g. a replay) can determine changed records only
    /// during the transaction. Deliver notifications only after it commits.
    @discardableResult
    func mutate<T>(
        changesForResult: (T) -> WorkspaceChange,
        source: UpdateSource = .local,
        _ work: () throws -> T
    ) throws -> T {
        try mutate(updateForResult: { Update(changes: changesForResult($0), source: source) }, work)
    }

    // Access only inside database.inTransaction, under its recursive lock.
    private var currentMutation: Mutation?

    private final class Mutation {
        var update: Update?

        func include(_ next: Update) {
            guard !next.changes.isEmpty else { return }
            if let previous = update {
                // A completion patch alone cannot describe a compound write.
                let combinedSource: UpdateSource =
                    (previous.source == .mirrorInbound && next.source == .mirrorInbound)
                    ? .mirrorInbound
                    : .local
                update = Update(
                    changes: previous.changes.union(next.changes),
                    completion: nil,
                    source: combinedSource
                )
            } else {
                update = next
            }
        }
    }

    private func mutate<T>(updateForResult: (T) -> Update, _ work: () throws -> T) throws -> T {
        try database.inTransaction { db in
            if let currentMutation {
                let result = try work()
                currentMutation.include(updateForResult(result))
                return result
            }
            let mutation = Mutation()
            currentMutation = mutation
            defer { currentMutation = nil }
            let result = try work()
            mutation.include(updateForResult(result))
            if let update = mutation.update {
                db.afterCommit { [updateSubject] in updateSubject.onNext(update) }
            }
            return result
        }
    }

    private func payload<T: WorkspaceRecord>(_ item: T) throws -> String {
        String(decoding: try JSONEncoder().encode(item), as: UTF8.self)
    }

    private func insert<T: WorkspaceRecord>(_ item: T) throws {
        try database.execute("INSERT INTO \(T.table)(id,payload) VALUES (?,?)", [.text(item.id.uuidString), .text(try payload(item))])
    }

    func save<T: WorkspaceRecord>(_ item: T) throws {
        guard try database.execute("UPDATE \(T.table) SET payload=? WHERE id=?", [.text(try payload(item)), .text(item.id.uuidString)]) == 1
        else { throw LocalStoreError.missingRecord }
    }

    private func remove<T: WorkspaceRecord>(_ type: T.Type, _ id: UUID) throws {
        guard try database.execute("DELETE FROM \(T.table) WHERE id=?", [.text(id.uuidString)]) == 1
        else { throw LocalStoreError.missingRecord }
    }

    func validate(_ collection: UUID, kind: LocalCollectionKind) throws {
        guard try record(LocalCollection.self, collection).kind == kind else { throw LocalStoreError.invalidCollection }
    }

    @discardableResult
    func createCollection(kind: LocalCollectionKind, title: String, colorHex: String) throws -> LocalCollection {
        try mutate(changes: .collections) {
            let existing = try collectionSnapshot()
            let collection = LocalCollection(kind: kind, title: title, colorHex: colorHex,
                                             sortOrder: (existing.last?.sortOrder ?? -1) + 1,
                                             isDefault: !existing.contains { $0.kind == kind }, createdAt: now(), updatedAt: now())
            try insert(collection)
            return collection
        }
    }

    func updateCollection(_ value: LocalCollection) throws {
        try mutate(changes: .collections) {
            let previous = try record(LocalCollection.self, value.id)
            guard value.kind == previous.kind, value.isDefault || !previous.isDefault else { throw LocalStoreError.invalidCollection }
            if value.isDefault && !previous.isDefault {
                for var other in try collectionSnapshot() where other.kind == value.kind && other.isDefault {
                    other.isDefault = false
                    other.updatedAt = now()
                    try save(other)
                }
            }
            var collection = value
            collection.updatedAt = now()
            try save(collection)
        }
    }

    func deleteCollection(id: UUID, reassignTo destination: UUID? = nil) throws {
        _ = try mutate(changesForResult: { (changes: WorkspaceChange) in changes }) {
            let source = try record(LocalCollection.self, id)
            let remaining = try collectionSnapshot().filter { $0.id != id && $0.kind == source.kind }
            guard let fallback = remaining.first else { throw LocalStoreError.invalidCollection }
            let target = destination ?? (source.isDefault ? fallback.id : nil)
            if let destination = target {
                guard remaining.contains(where: { $0.id == destination }) else { throw LocalStoreError.invalidCollection }
                let date = now()
                let displaced = try all(LocalTask.self, "WHERE collection_id=? ORDER BY json_extract(payload,'$.sortOrder'), id",
                                        [.text(id.uuidString)])
                let occupied = Set(try all(LocalTask.self, "WHERE collection_id=?", [.text(destination.uuidString)])
                    .map(\.sortOrder))
                var sortOrder = displaced.map(\.sortOrder).min() ?? 0
                for var task in displaced {
                    while occupied.contains(sortOrder) { sortOrder += 1 }
                    task.collectionId = destination
                    task.sortOrder = sortOrder
                    task.updatedAt = date
                    try save(task)
                    sortOrder += 1
                }
                for var event in try all(LocalEvent.self, "WHERE collection_id=?", [.text(id.uuidString)]) {
                    event.collectionId = destination
                    event.updatedAt = date
                    try save(event)
                }
            }
            try remove(LocalCollection.self, id)
            if source.isDefault, var replacement = remaining.first(where: { $0.id == target }) {
                replacement.isDefault = true
                replacement.updatedAt = now()
                try save(replacement)
            }
            if source.kind == .calendar { return [.collections, .events] }
            // Deleting without reassignment cascades through tasks to their blocks.
            return target == nil ? [.collections, .tasks, .timeBlocks] : [.collections, .tasks]
        }
    }

    func arrangeTaskLists(ids: [UUID], pinned: Set<UUID>) throws {
        try mutate(changes: .collections) {
            let lists = try collectionSnapshot().filter { $0.kind == .taskList }
            try validateOrder(ids, lists)
            let byID = Dictionary(uniqueKeysWithValues: lists.map { ($0.id, $0) })
            // Reuse the task list slots so calendars retain their own order.
            for (id, slot) in zip(ids, lists) {
                guard var list = byID[id] else { throw LocalStoreError.invalidOrder }
                let pin = pinned.contains(id)
                guard list.sortOrder != slot.sortOrder || (list.isPinned ?? false) != pin else { continue }
                list.sortOrder = slot.sortOrder
                list.isPinned = pin
                list.updatedAt = now()
                try save(list)
            }
        }
    }

    func reorderCollections(orderedIds: [UUID]) throws {
        try mutate(changes: .collections) {
            let values = try collectionSnapshot()
            try validateOrder(orderedIds, values)
            let byID = Dictionary(uniqueKeysWithValues: values.map { ($0.id, $0) })
            let date = now()
            for (index, id) in orderedIds.enumerated() {
                guard var value = byID[id] else { throw LocalStoreError.missingRecord }
                guard value.sortOrder != index else { continue }
                value.sortOrder = index
                value.updatedAt = date
                try save(value)
            }
        }
    }

    private func validateOrder<T: WorkspaceRecord>(_ ids: [UUID], _ values: [T]) throws {
        guard ids.count == values.count, Set(ids) == Set(values.map(\.id)) else { throw LocalStoreError.invalidOrder }
    }

    @discardableResult
    func createTask(title: String, collectionId: UUID? = nil, notes: String? = nil, dueDate: Date? = nil, isAllDayDue: Bool = false) throws -> LocalTask {
        try mutate(changes: .tasks) {
            let list = try taskList(collectionId)
            let task = LocalTask(collectionId: list, title: title, notes: notes, dueDate: dueDate, isAllDayDue: isAllDayDue,
                                 sortOrder: try nextOrder(list), createdAt: now(), updatedAt: now())
            try insert(task)
            return task
        }
    }

    /// Existing imports keep their identity, edits, completion state and attachments.
    /// The caller owns the transaction that also marks the capture converted.
    func taskFromCapture(_ id: UUID) throws -> LocalTask? {
        try all(LocalTask.self, "WHERE source_capture_id = ?", [.text(id.uuidString)]).first
    }

    private func taskList(_ id: UUID?) throws -> UUID {
        if let id {
            try validate(id, kind: .taskList)
            return id
        }
        guard let list = try collectionSnapshot().first(where: { $0.kind == .taskList && $0.isDefault })
        else { throw LocalStoreError.invalidCollection }
        return list.id
    }

    private func nextOrder(_ id: UUID) throws -> Int {
        let rows = try database.rows("SELECT COALESCE(MAX(json_extract(payload,'$.sortOrder')), -1)+1 FROM tasks WHERE collection_id=?", [.text(id.uuidString)])
        return Int(rows[0]) ?? 0
    }

    func updateTask(_ value: LocalTask) throws {
        try mutate(changes: .tasks) {
            try validate(value.collectionId, kind: .taskList)
            var task = value
            task.updatedAt = now()
            try save(task)
        }
    }

    func setTaskCompleted(id: UUID, completed: Bool, at date: Date) throws {
        try setTaskCompleted(id: id, completed: completed, at: date, calendar: .current)
    }

    func setTaskCompleted(id: UUID, completed: Bool, at date: Date, calendar: Calendar) throws {
        var spawnedNext = false
        try mutate(updateForResult: { _ in
            let completion: CompletionChange? = spawnedNext ? nil : CompletionChange(taskID: id, blockID: nil)
            return Update(changes: [.tasks, .timeBlocks], completion: completion)
        }) {
            var task = try record(LocalTask.self, id)
            let taskBlocks = try all(LocalTimeBlock.self, "WHERE task_id = ?", [.text(id.uuidString)])
            for var block in taskBlocks {
                guard block.isCompleted != completed else { continue }
                block.isCompleted = completed
                block.updatedAt = date
                try save(block)
            }
            task.isCompleted = completed
            task.completedAt = completed ? date : nil
            task.updatedAt = date

            if completed, let rule = task.recurrenceRule, task.recurrenceGeneratedNext != true {
                let anchor = taskBlocks.map(\.startDate).max() ?? task.dueDate ?? date
                if let nextDate = RecurrenceEngine.nextDate(after: anchor, rule: rule, calendar: calendar) {
                    task.recurrenceGeneratedNext = true
                    let nextDue: Date? = task.dueDate != nil ? (task.isAllDayDue ? calendar.startOfDay(for: nextDate) : nextDate) : (taskBlocks.isEmpty ? calendar.startOfDay(for: nextDate) : nil)
                    let nextTask = LocalTask(
                        collectionId: task.collectionId,
                        title: task.title,
                        notes: task.notes,
                        dueDate: nextDue,
                        isAllDayDue: task.isAllDayDue || taskBlocks.isEmpty,
                        sortOrder: try nextOrder(task.collectionId),
                        recurrenceRule: rule,
                        createdAt: date,
                        updatedAt: date
                    )
                    try insert(nextTask)

                    // Mirror the latest non-series block onto the next occurrence if this task had one.
                    if let lastBlock = taskBlocks.max(by: { $0.startDate < $1.startDate }), lastBlock.routineSeriesId == nil {
                        let duration = lastBlock.endDate.timeIntervalSince(lastBlock.startDate)
                        if duration > 0 {
                            let nextBlock = LocalTimeBlock(
                                taskId: nextTask.id,
                                startDate: nextDate,
                                endDate: nextDate.addingTimeInterval(duration),
                                alertOffset: lastBlock.alertOffset,
                                createdAt: date,
                                updatedAt: date
                            )
                            try insert(nextBlock)
                        }
                    }
                    spawnedNext = true
                }
            }
            try save(task)
        }
    }

    func setTaskRecurrence(id: UUID, rule: LocalRecurrenceRule?) throws {
        try mutate(changes: .tasks) {
            var task = try record(LocalTask.self, id)
            task.recurrenceRule = rule
            if rule == nil {
                task.recurrenceGeneratedNext = nil
            }
            task.updatedAt = now()
            try save(task)
        }
    }

    @discardableResult
    func applyRoutineRecurrence(
        blockId: UUID,
        rule: LocalRecurrenceRule?,
        horizonDays: Int = RecurrenceEngine.defaultHorizonDays,
        calendar: Calendar = .current
    ) throws -> [LocalTimeBlock] {
        try mutate(changes: [.tasks, .timeBlocks]) {
            var anchor = try record(LocalTimeBlock.self, blockId)
            let date = now()

            // Remove existing future uncompleted occurrences in this series before regenerating.
            if let existingSeries = anchor.routineSeriesId {
                let siblings = try all(LocalTimeBlock.self, "WHERE task_id = ?", [.text(anchor.taskId.uuidString)])
                    .filter { $0.routineSeriesId == existingSeries && $0.id != anchor.id && $0.startDate > anchor.startDate && $0.isCompleted != true }
                for sibling in siblings {
                    try remove(LocalTimeBlock.self, sibling.id)
                }
            }

            guard let rule else {
                anchor.recurrenceRule = nil
                anchor.routineSeriesId = nil
                anchor.updatedAt = date
                try save(anchor)
                return [anchor]
            }

            let seriesId = anchor.routineSeriesId ?? UUID()
            anchor.routineSeriesId = seriesId
            anchor.recurrenceRule = rule
            anchor.updatedAt = date
            try save(anchor)

            let duration = anchor.endDate.timeIntervalSince(anchor.startDate)
            let futureSlots = RecurrenceEngine.futureOccurrences(
                after: anchor.startDate,
                duration: duration,
                rule: rule,
                horizonDays: horizonDays,
                calendar: calendar
            )

            var created: [LocalTimeBlock] = [anchor]
            for slot in futureSlots {
                let block = LocalTimeBlock(
                    taskId: anchor.taskId,
                    startDate: slot.start,
                    endDate: slot.end,
                    alertOffset: anchor.alertOffset,
                    isCompleted: false,
                    routineSeriesId: seriesId,
                    recurrenceRule: rule,
                    createdAt: date,
                    updatedAt: date
                )
                try insert(block)
                created.append(block)
            }
            return created
        }
    }

    func updateRoutineTimeBlock(
        id: UUID,
        startDate: Date,
        endDate: Date,
        alertOffset: TimeInterval?,
        scope: RecurrenceEditScope
    ) throws {
        guard endDate > startDate else { throw LocalStoreError.invalidDateRange }
        try mutate(changes: .timeBlocks) {
            var target = try record(LocalTimeBlock.self, id)
            let date = now()
            let delta = startDate.timeIntervalSince(target.startDate)
            let newDuration = endDate.timeIntervalSince(startDate)

            switch scope {
            case .thisOnly:
                target.startDate = startDate
                target.endDate = endDate
                target.alertOffset = alertOffset
                target.routineSeriesId = nil
                target.recurrenceRule = nil
                target.updatedAt = date
                try save(target)

            case .thisAndFuture:
                guard let seriesId = target.routineSeriesId else {
                    target.startDate = startDate
                    target.endDate = endDate
                    target.alertOffset = alertOffset
                    target.updatedAt = date
                    try save(target)
                    return
                }
                let siblings = try all(LocalTimeBlock.self, "WHERE task_id = ?", [.text(target.taskId.uuidString)])
                    .filter { $0.routineSeriesId == seriesId && $0.startDate >= target.startDate }
                for var sibling in siblings {
                    let shiftedStart = sibling.startDate.addingTimeInterval(delta)
                    sibling.startDate = shiftedStart
                    sibling.endDate = shiftedStart.addingTimeInterval(newDuration)
                    sibling.alertOffset = alertOffset
                    sibling.updatedAt = date
                    try save(sibling)
                }
            }
        }
    }

    func deleteRoutineTimeBlock(id: UUID, scope: RecurrenceEditScope) throws {
        try mutate(changes: [.tasks, .timeBlocks]) {
            let target = try record(LocalTimeBlock.self, id)
            switch scope {
            case .thisOnly:
                try remove(LocalTimeBlock.self, id)
            case .thisAndFuture:
                guard let seriesId = target.routineSeriesId else {
                    try remove(LocalTimeBlock.self, id)
                    return
                }
                let siblings = try all(LocalTimeBlock.self, "WHERE task_id = ?", [.text(target.taskId.uuidString)])
                    .filter { $0.routineSeriesId == seriesId && $0.startDate >= target.startDate }
                for sibling in siblings {
                    try remove(LocalTimeBlock.self, sibling.id)
                }
            }
        }
    }

    func reorderTasks(orderedIds: [UUID], inCollection id: UUID) throws {
        try mutate(changes: .tasks) {
            let existing = try all(LocalTask.self, "WHERE collection_id=?", [.text(id.uuidString)])
            try validateOrder(orderedIds, existing)
            let byID = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
            let date = now()
            for (index, taskId) in orderedIds.enumerated() {
                guard var task = byID[taskId] else { throw LocalStoreError.missingRecord }
                guard task.sortOrder != index else { continue }
                task.sortOrder = index
                task.updatedAt = date
                try save(task)
            }
        }
    }

    func deleteTask(id: UUID) throws { try mutate(changes: [.tasks, .timeBlocks]) { try remove(LocalTask.self, id) } }

    @discardableResult
    func createTimeBlock(taskId: UUID, startDate: Date, endDate: Date, alertOffset: TimeInterval? = nil) throws -> LocalTimeBlock {
        let block = LocalTimeBlock(taskId: taskId, startDate: startDate, endDate: endDate, alertOffset: alertOffset,
                                   createdAt: now(), updatedAt: now())
        try mutate(changes: .timeBlocks) { try insert(block) }
        return block
    }

    /// Inserts every draft in one transaction: a failed block rolls them all back.
    func createTimeBlocks(_ drafts: [LocalTimeBlockDraft]) throws -> [LocalTimeBlock] {
        let date = now()
        let blocks = drafts.map {
            LocalTimeBlock(taskId: $0.taskId, startDate: $0.startDate, endDate: $0.endDate,
                           alertOffset: $0.alertOffset, createdAt: date, updatedAt: date)
        }
        return try mutate(changes: .timeBlocks) {
            for block in blocks { try insert(block) }
            return blocks
        }
    }

    func restoreTimeBlock(_ block: LocalTimeBlock) throws {
        try mutate(changes: .timeBlocks) { try insert(block) }
    }

    @discardableResult
    func moveOrResizeTimeBlock(id: UUID, startDate: Date, endDate: Date) throws -> LocalTimeBlock {
        try mutate(changes: .timeBlocks) {
            let previous = try record(LocalTimeBlock.self, id)
            var block = previous
            block.startDate = startDate
            block.endDate = endDate
            block.updatedAt = now()
            try save(block)
            return previous
        }
    }

    func deleteTimeBlock(id: UUID) throws { try mutate(changes: .timeBlocks) { try remove(LocalTimeBlock.self, id) } }

    func setTimeBlockCompleted(id: UUID, isCompleted: Bool) throws {
        _ = try mutate(updateForResult: { taskID in
            Update(changes: [.tasks, .timeBlocks], completion: CompletionChange(taskID: taskID, blockID: id))
        }) {
            let target = try record(LocalTimeBlock.self, id)
            var task = try record(LocalTask.self, target.taskId)
            let date = now()
            var allDone = true
            for var block in try all(LocalTimeBlock.self, "WHERE task_id = ?", [.text(task.id.uuidString)]) {
                // Freeze legacy siblings at the old parent state before changing it.
                let done = block.id == id ? isCompleted : (block.isCompleted ?? task.isCompleted)
                allDone = allDone && done
                guard block.isCompleted != done else { continue }
                block.isCompleted = done
                block.updatedAt = date
                try save(block)
            }
            task.isCompleted = allDone
            task.completedAt = allDone ? (task.completedAt ?? date) : nil
            task.updatedAt = date
            try save(task)
            return task.id
        }
    }

    @discardableResult
    func createEvent(_ value: LocalEvent) throws -> LocalEvent {
        try createEvent(value, files: [])
    }

    func createEvent(_ value: LocalEvent, files: [NoteFile]) throws -> LocalEvent {
        try mutate(changes: .events) {
            try validate(value.collectionId, kind: .calendar)
            try insert(value)
            if !files.isEmpty { try database.saveNoteFiles(files, task: false, id: value.id) }
            return value
        }
    }

    func updateEvent(_ value: LocalEvent) throws {
        try mutate(changes: .events) {
            try validate(value.collectionId, kind: .calendar)
            var event = value
            event.updatedAt = now()
            try save(event)
        }
    }

    func takeEventForUndo(id: UUID) throws -> (event: LocalEvent, files: [NoteFile]) {
        try mutate(changes: .events) {
            let event = try record(LocalEvent.self, id)
            let files = try database.noteFiles(task: false, id: id)
            try remove(LocalEvent.self, id)
            return (event, files)
        }
    }

    func deleteEvent(id: UUID) throws { try mutate(changes: .events) { try remove(LocalEvent.self, id) } }

    /// Atomically reconciles inbound Apple Calendar events and their backing
    /// local calendar collections while leaving native Margin data untouched.
    func reconcileImportedAppleEvents(
        calendars: [ExternalCalendarDescriptor],
        events fetchedEvents: [ExternalCalendarEvent],
        windowStart: Date,
        windowEnd: Date,
        at timestamp: Date
    ) throws -> (created: Int, updated: Int, deleted: Int, total: Int) {
        let activeCalendarMap = Dictionary(uniqueKeysWithValues: calendars.map { ($0.id, $0) })
        let activeSourceIds = calendars.map(\.id)
        let activeSourceSet = Set(activeSourceIds)

        var collectionsChanged = false
        return try mutate(
            changesForResult: { result in
                var changes: WorkspaceChange = []
                if result.created > 0 || result.updated > 0 || result.deleted > 0 {
                    changes.insert(.events)
                }
                if collectionsChanged {
                    changes.insert(.collections)
                }
                return changes
            },
            source: .mirrorInbound
        ) {
            var collections = try collectionSnapshot()
            var externalCollectionsByCalId: [String: LocalCollection] = [:]
            for col in collections where col.kind == .calendar {
                if let extId = col.externalCalendarId {
                    externalCollectionsByCalId[extId] = col
                }
            }

            var nextSort = (collections.map(\.sortOrder).max() ?? -1) + 1
            for calId in activeSourceIds {
                guard let descriptor = activeCalendarMap[calId] else { continue }
                let displayTitle = descriptor.sourceTitle.isEmpty
                    ? descriptor.title
                    : "\(descriptor.title) (\(descriptor.sourceTitle))"

                if var existing = externalCollectionsByCalId[calId] {
                    if existing.title != displayTitle || existing.colorHex != descriptor.colorHex {
                        existing.title = displayTitle
                        existing.colorHex = descriptor.colorHex
                        existing.updatedAt = timestamp
                        try save(existing)
                        externalCollectionsByCalId[calId] = existing
                        collectionsChanged = true
                    }
                } else {
                    let created = LocalCollection(
                        kind: .calendar,
                        title: displayTitle,
                        colorHex: descriptor.colorHex,
                        sortOrder: nextSort,
                        isDefault: false,
                        isPinned: false,
                        isHoliday: false,
                        isVisible: true,
                        externalCalendarId: calId,
                        createdAt: timestamp,
                        updatedAt: timestamp
                    )
                    nextSort += 1
                    try insert(created)
                    externalCollectionsByCalId[calId] = created
                    collections.append(created)
                    collectionsChanged = true
                }
            }

            let importedEvents = try all(
                LocalEvent.self,
                "WHERE json_extract(payload, '$.externalEventKey') IS NOT NULL"
            )
            var existingByExternalKey: [String: LocalEvent] = [:]
            existingByExternalKey.reserveCapacity(importedEvents.count)
            for event in importedEvents {
                if let key = event.externalEventKey {
                    existingByExternalKey[key] = event
                }
            }

            var desiredKeys = Set<String>()
            var createdCount = 0
            var updatedCount = 0
            var deletedCount = 0

            for ext in fetchedEvents {
                guard let collection = externalCollectionsByCalId[ext.calendarId] else { continue }
                desiredKeys.insert(ext.externalKey)

                if var existing = existingByExternalKey[ext.externalKey] {
                    let changed = existing.collectionId != collection.id
                        || existing.title != ext.title
                        || abs(existing.startDate.timeIntervalSince(ext.startDate)) >= 1
                        || abs(existing.endDate.timeIntervalSince(ext.endDate)) >= 1
                        || existing.isAllDay != ext.isAllDay
                        || existing.location != ext.location
                        || existing.url != ext.url
                        || existing.notes != ext.notes
                        || existing.alertOffset != ext.alertOffset
                        || existing.timeZoneIdentifier != ext.timeZoneIdentifier

                    if changed {
                        existing.collectionId = collection.id
                        existing.title = ext.title
                        existing.startDate = ext.startDate
                        existing.endDate = ext.endDate
                        existing.isAllDay = ext.isAllDay
                        existing.location = ext.location
                        existing.url = ext.url
                        existing.notes = ext.notes
                        existing.alertOffset = ext.alertOffset
                        existing.timeZoneIdentifier = ext.timeZoneIdentifier
                        existing.updatedAt = timestamp
                        try save(existing)
                        updatedCount += 1
                    }
                } else {
                    let newEvent = LocalEvent(
                        collectionId: collection.id,
                        title: ext.title,
                        startDate: ext.startDate,
                        endDate: ext.endDate,
                        isAllDay: ext.isAllDay,
                        location: ext.location,
                        url: ext.url,
                        notes: ext.notes,
                        alertOffset: ext.alertOffset,
                        timeZoneIdentifier: ext.timeZoneIdentifier,
                        externalEventKey: ext.externalKey,
                        createdAt: timestamp,
                        updatedAt: timestamp
                    )
                    try insert(newEvent)
                    createdCount += 1
                }
            }

            let activeCollectionIds = Set(activeSourceIds.compactMap { externalCollectionsByCalId[$0]?.id })
            for (key, existing) in existingByExternalKey {
                let belongsToInactiveCollection = !activeCollectionIds.contains(existing.collectionId)
                let inSyncWindow = existing.endDate > windowStart && existing.startDate < windowEnd
                if belongsToInactiveCollection || (inSyncWindow && !desiredKeys.contains(key)) {
                    try remove(LocalEvent.self, existing.id)
                    deletedCount += 1
                }
            }

            for (extCalId, col) in externalCollectionsByCalId where !activeSourceSet.contains(extCalId) {
                let hasRemaining = try !database.rows(
                    "SELECT 1 FROM events WHERE collection_id = ? LIMIT 1",
                    [.text(col.id.uuidString)]
                ).isEmpty
                if !hasRemaining && !col.isDefault {
                    try remove(LocalCollection.self, col.id)
                    collectionsChanged = true
                }
            }

            return (createdCount, updatedCount, deletedCount, desiredKeys.count)
        }
    }

    @discardableResult
    func removeAllImportedAppleEvents() throws -> Int {
        // Fast-path read check so no-op cleanups never acquire a write transaction or emit broadcasts.
        let hasImportedData: Bool = try database.readTransaction { db in
            let hasImportedEvent = try !db.rows(
                "SELECT 1 FROM events WHERE json_extract(payload, '$.externalEventKey') IS NOT NULL LIMIT 1"
            ).isEmpty
            if hasImportedEvent { return true }
            return try !db.rows(
                "SELECT 1 FROM collections WHERE json_extract(payload, '$.externalCalendarId') IS NOT NULL LIMIT 1"
            ).isEmpty
        }
        guard hasImportedData else { return 0 }

        var collectionsChanged = false
        return try mutate(
            changesForResult: { removed in
                var changes: WorkspaceChange = []
                if removed > 0 { changes.insert(.events) }
                if collectionsChanged { changes.insert(.collections) }
                return changes
            },
            source: .mirrorInbound
        ) {
            let removed = try database.execute(
                "DELETE FROM events WHERE json_extract(payload, '$.externalEventKey') IS NOT NULL"
            )
            for col in try collectionSnapshot() where col.externalCalendarId != nil && !col.isDefault {
                let hasRemaining = try !database.rows(
                    "SELECT 1 FROM events WHERE collection_id = ? LIMIT 1",
                    [.text(col.id.uuidString)]
                ).isEmpty
                if !hasRemaining {
                    try remove(LocalCollection.self, col.id)
                    collectionsChanged = true
                }
            }
            return removed
        }
    }

    // MARK: - Focus sessions

    var focusSessions: Observable<[LocalFocusSession]> {
        observe(.focusSessions, query: { try self.allFocusSessions() }, empty: { [] })
    }

    func allFocusSessions() throws -> [LocalFocusSession] {
        try all(LocalFocusSession.self, "ORDER BY start, id")
    }

    func removeInterruptedPomodoroSessions() throws -> Int {
        try mutate(changesForResult: { $0 > 0 ? .focusSessions : [] }) {
            // Only the timer creates open placeholders. Leave manual and
            // imported history alone, even if an interval has no duration.
            let interrupted = try all(LocalFocusSession.self, "WHERE start = end")
                .filter { $0.source == .pomodoro && $0.startDate == $0.endDate }
            for segment in interrupted { try remove(LocalFocusSession.self, segment.id) }
            return interrupted.count
        }
    }

    func focusSessions(groupId: UUID) throws -> [LocalFocusSession] {
        try all(LocalFocusSession.self, "WHERE group_id = ? ORDER BY start, id", [.text(groupId.uuidString)])
    }

    func focusSessions(from start: Date, to end: Date) throws -> [LocalFocusSession] {
        try intersecting(LocalFocusSession.self, start, end)
    }

    @discardableResult
    func createFocusSession(_ session: LocalFocusSession) throws -> LocalFocusSession {
        try mutate(changes: .focusSessions) { try insert(session); return session }
    }

    func updateFocusSession(_ session: LocalFocusSession) throws {
        try mutate(changes: .focusSessions) {
            var updated = session
            updated.updatedAt = now()
            try save(updated)
        }
    }

    func deleteFocusSession(id: UUID) throws {
        try mutate(changes: .focusSessions) { try remove(LocalFocusSession.self, id) }
    }

    func migrateCaptureInboxIfNeeded(from inboxURL: URL) throws {
        guard FileManager.default.fileExists(atPath: inboxURL.path) else { return }
        let data = try Data(contentsOf: inboxURL)
        let items = try JSONDecoder().decode([CaptureItem].self, from: data)
        let backup = inboxURL.appendingPathExtension("bak")
        if !FileManager.default.fileExists(atPath: backup.path) {
            try data.write(to: backup, options: .withoutOverwriting)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
        }
        try mutate(changes: [.captures, .tasks]) {
            for item in items where item.status == .pending {
                let id = item.id.uuidString
                guard try database.rows("SELECT id FROM imported_captures WHERE id=?", [.text(id)]).isEmpty else { continue }
                let list = try taskList(nil)
                try insert(LocalTask(collectionId: list, title: item.text, sortOrder: nextOrder(list), sourceCaptureId: item.id,
                                     createdAt: item.createdAt, updatedAt: item.updatedAt))
                try database.execute("INSERT INTO imported_captures VALUES (?)", [.text(id)])
            }
        }
    }
}
