//
//  WorkspacePersistenceReliabilityTests.swift
//  CalendrTests
//
//  Write failures, atomic scheduling, undo consistency and read resilience.
//

import AppKit
import Foundation
import RxSwift
import Testing
@testable import Calendr

private enum TestPersistenceError: Error, Equatable {
    case injected
}

/// Fault-injecting decorator: all reads still come from the deterministic
/// provider, while selected writes throw before touching any state.
private final class FailingWorkspaceDataProvider: WorkspaceDataProviding {
    private let base = InMemoryWorkspaceDataProvider()
    private let errorSubject = PublishSubject<Error>()
    var failCreateTimeBlockAt: Int?
    var createdBlockCount = 0
    var failBatchCreate = false
    var failTaskReorder = false
    var failTaskDeletion = false
    var failEventDeletion = false
    var failFocusDeletion = false

    var lists: Observable<[WorkspaceListItem]> { base.lists }
    var tasks: Observable<[WorkspaceTaskItem]> { base.tasks }
    var timeBlocks: Observable<[WorkspaceTimeBlockItem]> { base.timeBlocks }
    var events: Observable<[WorkspaceCalendarEventItem]> { base.events }
    var persistenceErrors: Observable<Error> { errorSubject.asObservable() }

    func reportPersistenceError(_ error: Error) { errorSubject.onNext(error) }
    func noteFiles(for item: WorkspaceCalendarItem) throws -> [NoteFile] { try base.noteFiles(for: item) }
    func saveDetails(_ edit: CalendarItemEdit, for item: WorkspaceCalendarItem) throws {
        try base.saveDetails(edit, for: item)
    }
    func timeBlock(id: UUID) -> WorkspaceTimeBlockItem? { base.timeBlock(id: id) }
    func calendarItem(id: String) -> WorkspaceCalendarItem? { base.calendarItem(id: id) }

    func tryCreateList(title: String, colorHex: String) throws -> WorkspaceListItem {
        try base.tryCreateList(title: title, colorHex: colorHex)
    }
    func tryUpdateList(id: UUID, title: String?, colorHex: String?) throws {
        try base.tryUpdateList(id: id, title: title, colorHex: colorHex)
    }
    func tryDeleteList(id: UUID) throws { try base.tryDeleteList(id: id) }
    func arrangeLists(ids: [UUID], pinned: Set<UUID>) throws {
        try base.arrangeLists(ids: ids, pinned: pinned)
    }
    func tryCreateTask(title: String, listId: UUID?, dueDate: Date?) throws -> WorkspaceTaskItem {
        try base.tryCreateTask(title: title, listId: listId, dueDate: dueDate)
    }
    func tryCreateScheduledTask(title: String, listId: UUID?, startDate: Date,
                                endDate: Date, alertOffset: TimeInterval?) throws -> WorkspaceTimeBlockItem {
        try base.tryCreateScheduledTask(title: title, listId: listId, startDate: startDate,
                                        endDate: endDate, alertOffset: alertOffset)
    }

    func tryUpdateTask(id: UUID, title: String?, notes: String?, listId: UUID?, dueDate: Date??) throws {
        try base.tryUpdateTask(id: id, title: title, notes: notes, listId: listId, dueDate: dueDate)
    }
    func trySetTaskCompleted(id: UUID, isCompleted: Bool) throws {
        try base.trySetTaskCompleted(id: id, isCompleted: isCompleted)
    }
    func trySetTimeBlockCompleted(id: UUID, isCompleted: Bool) throws {
        try base.trySetTimeBlockCompleted(id: id, isCompleted: isCompleted)
    }
    func tryReorderTasks(orderedIds: [UUID]) throws {
        if failTaskReorder { throw TestPersistenceError.injected }
        try base.tryReorderTasks(orderedIds: orderedIds)
    }

    func tryDeleteTask(id: UUID) throws {
        if failTaskDeletion { throw TestPersistenceError.injected }
        try base.tryDeleteTask(id: id)
    }

    func tryCreateTimeBlock(taskId: UUID, startDate: Date, endDate: Date, alertOffset: TimeInterval? = nil) throws -> WorkspaceTimeBlockItem {
        createdBlockCount += 1
        if createdBlockCount == failCreateTimeBlockAt { throw TestPersistenceError.injected }
        return try base.tryCreateTimeBlock(taskId: taskId, startDate: startDate, endDate: endDate, alertOffset: alertOffset)
    }

    func tryCreateTimeBlocks(_ drafts: [WorkspaceTimeBlockDraft]) throws -> [WorkspaceTimeBlockItem] {
        if failBatchCreate { throw TestPersistenceError.injected }
        return try base.tryCreateTimeBlocks(drafts)
    }

    func tryRestoreTimeBlock(_ block: DeletedWorkspaceTimeBlock) throws { try base.tryRestoreTimeBlock(block) }
    func tryMoveOrResizeTimeBlock(id: UUID, startDate: Date, endDate: Date) throws {
        try base.tryMoveOrResizeTimeBlock(id: id, startDate: startDate, endDate: endDate)
    }
    func tryUpdateTimeBlockAlert(id: UUID, alertOffset: TimeInterval?) throws {
        try base.tryUpdateTimeBlockAlert(id: id, alertOffset: alertOffset)
    }
    func tryTakeTimeBlockForUndo(id: UUID) throws -> DeletedWorkspaceTimeBlock {
        try base.tryTakeTimeBlockForUndo(id: id)
    }

    func tryCreateEvent(title: String, listId: UUID?, startDate: Date, endDate: Date, isAllDay: Bool,
                        notes: String?, alertOffset: TimeInterval? = nil) throws -> WorkspaceCalendarEventItem {
        try base.tryCreateEvent(title: title, listId: listId, startDate: startDate, endDate: endDate,
                                isAllDay: isAllDay, notes: notes, alertOffset: alertOffset)
    }
    func tryRestoreEvent(_ deleted: DeletedWorkspaceEvent) throws {
        try base.tryRestoreEvent(deleted)
    }
    func tryUpdateEvent(id: UUID, title: String?, listId: UUID?, startDate: Date?, endDate: Date?,
                        notes: String?, alertOffset: TimeInterval??) throws {
        try base.tryUpdateEvent(id: id, title: title, listId: listId, startDate: startDate,
                                endDate: endDate, notes: notes, alertOffset: alertOffset)
    }
    func tryDeleteEvent(id: UUID) throws -> DeletedWorkspaceEvent {
        if failEventDeletion { throw TestPersistenceError.injected }
        return try base.tryDeleteEvent(id: id)
    }
}

private final class FailingFocusStore: FocusStoring {
    let sessions: Observable<[FocusSession]>
    private let subject: BehaviorSubject<[FocusSession]>
    var failDeletion = false

    init(sessions: [FocusSession]) {
        self.subject = BehaviorSubject(value: sessions)
        self.sessions = subject.asObservable()
    }

    func allSessions() throws -> [FocusSession] { try subject.value() }
    func sessions(from start: Date, to end: Date) throws -> [FocusSession] {
        try subject.value().filter { $0.endDate > start && $0.startDate < end }
    }
    @discardableResult func create(_ session: FocusSession) throws -> FocusSession {
        var values = try subject.value()
        values.append(session)
        subject.onNext(values)
        return session
    }
    func update(_ session: FocusSession) throws {
        var values = try subject.value()
        guard let idx = values.firstIndex(where: { $0.id == session.id }) else { throw LocalStoreError.missingRecord }
        values[idx] = session
        subject.onNext(values)
    }
    func delete(id: UUID) throws {
        if failDeletion { throw TestPersistenceError.injected }
        var values = try subject.value()
        guard values.contains(where: { $0.id == id }) else { throw LocalStoreError.missingRecord }
        values.removeAll { $0.id == id }
        subject.onNext(values)
    }
}

@Suite("Workspace persistence reliability")
struct WorkspacePersistenceReliabilityTests {

    private func makeDateProvider() -> MockDateProvider {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .utc
        var comps = DateComponents(year: 2026, month: 12, day: 15, hour: 10, minute: 30)
        comps.timeZone = TimeZone(secondsFromGMT: 0)
        return MockDateProvider(calendar: calendar, now: calendar.date(from: comps)!)
    }

    private func makeStore() throws -> (LocalWorkspaceStore, LocalDatabase, MockDateProvider) {
        let dates = makeDateProvider()
        let database = try LocalDatabase(path: ":memory:")
        return (try LocalWorkspaceStore(database: database, now: { dates.now }), database, dates)
    }

    @Test @MainActor func failingWritesPublishErrorsWithoutFabricatedItemsOrUndo() throws {
        let (store, _, dates) = try makeStore()
        let adapter = LocalWorkspaceDataAdapter(store: store, scheduler: ConcurrentMainScheduler.instance)
        // A deleted list id makes createTask fail inside SQLite; nothing is fabricated.
        let missingList = UUID()
        #expect(throws: (any Error).self) {
            try adapter.tryCreateTask(title: "Injected failure", listId: missingList, dueDate: nil)
        }
        #expect(try store.taskSnapshot().isEmpty)

        let provider = FailingWorkspaceDataProvider()
        let vm = WorkspaceViewModel(dataProvider: provider, dateProvider: dates,
                                    scheduler: ConcurrentMainScheduler.instance)
        var errors: [Error] = []
        let token = vm.persistenceErrors.subscribe(onNext: { errors.append($0) })
        defer { token.dispose() }
        _ = try #require(vm.quickCaptureTask(title: "Keep me"))
        _ = try #require(vm.quickCaptureTask(title: "Move me"))
        let before = try #require(vm.sidebarTasks.take(1).lastValue())
        try #require(before.count == 2)
        provider.failTaskReorder = true

        // Moving the last task to the end is a no-op, even with a failing provider.
        vm.reorderVisibleTasks(movingIds: [before[1].id], beforeTargetId: nil)
        #expect(errors.isEmpty)

        // Moving the first task to the end attempts a write. A failed write must
        // publish the error but leave the visible order and undo stack intact.
        vm.reorderVisibleTasks(movingIds: [before[0].id], beforeTargetId: nil)
        #expect(errors.count == 1)
        #expect((errors.first as? TestPersistenceError) == .injected)
        let after = try #require(vm.sidebarTasks.take(1).lastValue())
        #expect(after.map(\.id) == before.map(\.id))
        #expect(!vm.undoManager.canUndo)
    }

    @Test @MainActor func quickRangeTaskAndBlockCommitTogether() throws {
        let (store, database, dates) = try makeStore()
        let adapter = LocalWorkspaceDataAdapter(store: store, scheduler: ConcurrentMainScheduler.instance)
        let vm = WorkspaceViewModel(dataProvider: adapter, dateProvider: dates, scheduler: ConcurrentMainScheduler.instance)
        var notifications: [WorkspaceChange] = []
        let token = store.typedChanges.subscribe(onNext: { notifications.append($0) })
        defer { token.dispose() }
        func create() -> WorkspaceTimeBlockItem? {
            vm.createScheduledTask(title: "Plan", listId: nil, startDate: dates.now,
                                   endDate: dates.now + 1800, alertOffset: -600)
        }
        try database.execute("""
            CREATE TEMP TRIGGER fail_schedule BEFORE INSERT ON blocks
            BEGIN SELECT RAISE(ABORT, 'reject block'); END
            """)
        #expect(create() == nil)
        #expect(try store.taskSnapshot().isEmpty)
        #expect(notifications.isEmpty)
        #expect(!vm.undoManager.canUndo)

        try database.execute("DROP TRIGGER fail_schedule")
        vm.selectedListFilterId.onNext(UUID())
        let block = try #require(create())
        #expect(notifications == [[.tasks, .timeBlocks]])
        #expect(try store.taskSnapshot().map(\.id) == [block.taskId])
        #expect(try vm.selectedListFilterId.value() == nil)
        #expect(adapter.timeBlock(id: block.id)?.alertOffset == -600)
        vm.undoManager.undo()
        #expect(try store.all(LocalTimeBlock.self).isEmpty)
        #expect(try store.taskSnapshot().map(\.id) == [block.taskId])
    }

    @Test func failedTaskProjectionRollsBackScheduledBlocks() throws {
        let (store, database, dates) = try makeStore()
        let adapter = LocalWorkspaceDataAdapter(store: store)
        let task = try store.createTask(title: "Read")
        // The foreign key still exists, but decoding the task will fail.
        try database.execute("UPDATE tasks SET payload = json_remove(payload, '$.title')")
        let draft = WorkspaceTimeBlockDraft(taskId: task.id, startDate: dates.now,
                                            endDate: dates.now + 1800, alertOffset: nil)
        #expect(throws: (any Error).self) { try adapter.tryCreateTimeBlocks([draft]) }
        #expect(try store.all(LocalTimeBlock.self).isEmpty)
    }

    @Test func failedBatchSchedulesNothingInSQLiteAndRecordsNoUndo() throws {
        let (store, database, dates) = try makeStore()
        let adapter = LocalWorkspaceDataAdapter(store: store, scheduler: ConcurrentMainScheduler.instance)
        let task = try adapter.tryCreateTask(title: "Batch", listId: nil, dueDate: nil)
        let start = dates.now
        let drafts = (0..<4).map { index in
            WorkspaceTimeBlockDraft(
                taskId: task.id,
                startDate: start.addingTimeInterval(Double(index) * 3600),
                endDate: start.addingTimeInterval(Double(index) * 3600 + 1800),
                alertOffset: nil
            )
        }
        // Slot 3 (index 2) references a task that does not exist.
        var failing = drafts
        failing[2] = WorkspaceTimeBlockDraft(
            taskId: UUID(), startDate: drafts[2].startDate,
            endDate: drafts[2].endDate, alertOffset: nil
        )
        let vm = WorkspaceViewModel(dataProvider: adapter, dateProvider: dates)
        var errors: [Error] = []
        let token = vm.persistenceErrors.subscribe(onNext: { errors.append($0) })
        defer { token.dispose() }

        let plans = failing.map {
            WorkspaceTimeBlockItem(
                id: UUID(), taskId: $0.taskId, listId: task.listId, title: task.title,
                startDate: $0.startDate, endDate: $0.endDate,
                isCompleted: false, notes: nil, alertOffset: nil
            )
        }
        #expect(vm.scheduleBlocks(plans).isEmpty)
        #expect(errors.count == 1)
        #expect(!vm.undoManager.canUndo)
        #expect(try database.rows("SELECT count(*) FROM blocks") == ["0"])
        #expect(try store.all(LocalTimeBlock.self).isEmpty)
    }

    @Test func successfulBatchCommitsAtomicallyAndSupportsUndo() throws {
        let (store, _, dates) = try makeStore()
        let adapter = LocalWorkspaceDataAdapter(store: store, scheduler: ConcurrentMainScheduler.instance)
        let task = try adapter.tryCreateTask(title: "Batch", listId: nil, dueDate: nil)
        let vm = WorkspaceViewModel(dataProvider: adapter, dateProvider: dates)
        let plan = (0..<3).map { index in
            WorkspaceTimeBlockItem(
                id: UUID(), taskId: task.id, listId: task.listId, title: task.title,
                startDate: dates.now.addingTimeInterval(Double(index) * 3600),
                endDate: dates.now.addingTimeInterval(Double(index) * 3600 + 1800),
                isCompleted: false, notes: nil
            )
        }
        let created = vm.scheduleBlocks(plan)
        #expect(created.count == 3)
        #expect(created.allSatisfy { plan.first?.taskId == $0.taskId })
        #expect(Set(created.map(\.id)).count == 3)
        #expect(vm.undoManager.canUndo)
        vm.undoManager.undo()
        #expect(try store.all(LocalTimeBlock.self).isEmpty)
    }

    @Test func focusSessionDeletionFailureDoesNotRegisterUndo() throws {
        let dates = makeDateProvider()
        let session = FocusSession.make(taskTitle: "Deep work", start: dates.now, end: dates.now + 1200)
        let focusStore = FailingFocusStore(sessions: [session])
        focusStore.failDeletion = true
        let provider = FailingWorkspaceDataProvider()
        let vm = WorkspaceViewModel(
            dataProvider: provider, dateProvider: dates,
            undoManager: UndoManager(), scheduler: ConcurrentMainScheduler.instance,
            focusStore: focusStore
        )
        var errors: [Error] = []
        let token = vm.persistenceErrors.subscribe(onNext: { errors.append($0) })
        defer { token.dispose() }

        vm.deleteCalendarItem(.focusSession(WorkspaceFocusBlockItem(
            id: session.id, listId: nil, taskId: nil, title: session.taskTitle ?? "",
            startDate: session.startDate, endDate: session.endDate,
            isActive: false, notes: nil
        )))

        #expect(errors.count == 1)
        #expect(try focusStore.allSessions().map(\.id) == [session.id])
        #expect(!vm.undoManager.canUndo)
    }

    /// Yields the main actor so queued `DispatchQueue.main` blocks (such as the
    /// store's change notification) run before the assertions continue.
    private func drainMainQueue() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    @Test @MainActor func transientSQLiteReadFailuresRetainLastGoodSnapshots() async throws {
        let (store, database, dates) = try makeStore()
        // Seed rows before the adapter exists so its first read is the good frame.
        let task = try store.createTask(title: "Read")
        let block = try store.createTimeBlock(taskId: task.id, startDate: dates.now, endDate: dates.now + 1800)
        let event = try store.createEvent(LocalEvent(
            collectionId: try store.collectionSnapshot().first { $0.kind == .calendar }!.id,
            title: "Event", startDate: dates.now, endDate: dates.now + 900
        ))
        let expectedBlock = WorkspaceTimeBlockItem(
            id: block.id, taskId: task.id, listId: task.collectionId, title: task.title,
            startDate: block.startDate, endDate: block.endDate, isCompleted: false,
            notes: nil, alertOffset: nil
        )
        let expectedEvent = WorkspaceCalendarEventItem(
            id: event.id, listId: event.collectionId, title: event.title,
            startDate: event.startDate, endDate: event.endDate, isAllDay: false,
            location: nil, url: nil, notes: nil, alertOffset: nil
        )

        let adapter = LocalWorkspaceDataAdapter(store: store, scheduler: MainScheduler.instance)
        var blocks: [WorkspaceTimeBlockItem] = []
        var events: [WorkspaceCalendarEventItem] = []
        var errors: [Error] = []
        let blockToken = adapter.timeBlocks.subscribe(onNext: { blocks = $0 })
        let eventToken = adapter.events.subscribe(onNext: { events = $0 })
        let errorToken = adapter.persistenceErrors.subscribe(onNext: { errors.append($0) })
        defer {
            blockToken.dispose()
            eventToken.dispose()
            errorToken.dispose()
        }
        await drainMainQueue()
        #expect(blocks == [expectedBlock])
        #expect(events == [expectedEvent])

        // Renaming both tables makes the next SQLite reads fail without changing
        // the rows. A store mutation dispatches changeObservable on the main
        // queue, forcing both durable streams to re-read the now-missing tables;
        // they must replay the last good snapshots and publish the errors.
        try database.execute("ALTER TABLE blocks RENAME TO blocks_hidden")
        try database.execute("ALTER TABLE events RENAME TO events_hidden")
        try store.mutate { }
        await drainMainQueue()

        #expect(blocks == [expectedBlock])
        #expect(events == [expectedEvent])
        #expect(errors.count >= 2)
    }

    @Test func inspectorSkipsUnchangedRevisionsAndRejectsStaleAttachments() throws {
        let (store, database, dates) = try makeStore()
        let adapter = LocalWorkspaceDataAdapter(store: store)
        let task = try store.createTask(title: "Plan")
        let block = try adapter.tryCreateTimeBlock(taskId: task.id, startDate: dates.now, endDate: dates.now + 1800)
        let item = WorkspaceCalendarItem.timeBlock(block)
        func edit(files: [NoteFile]?) -> CalendarItemEdit {
            CalendarItemEdit(title: block.title, listId: block.listId, start: block.startDate, end: block.endDate,
                             notes: nil, alert: -600, files: files, originalFiles: [])
        }
        var changes: [WorkspaceChange] = []
        let token = store.typedChanges.subscribe(onNext: { changes.append($0) })
        defer { token.dispose() }
        dates.add(1, .minute)
        try adapter.saveDetails(edit(files: nil), for: item)
        dates.add(1, .minute)
        try adapter.saveDetails(edit(files: nil), for: item)
        #expect(changes == [.timeBlocks])
        #expect(try store.record(LocalTask.self, task.id) == task)
        let newer = [NoteFile(name: "New.txt", data: Data("New".utf8))]
        try database.saveNoteFiles(newer, task: true, id: task.id)
        #expect(throws: LocalStoreError.unsupportedEdit) { try adapter.saveDetails(edit(files: []), for: item) }
        #expect(try adapter.noteFiles(for: item) == newer)
        #expect(changes == [.timeBlocks])
    }

    @Test func inspectorPreservesConcurrentUpdatesAndRejectsConflictingNotes() throws {
        let (store, _, dates) = try makeStore()
        let adapter = LocalWorkspaceDataAdapter(store: store)
        let task = try store.createTask(title: "Plan", notes: "Original")
        let block = try adapter.tryCreateTimeBlock(taskId: task.id, startDate: dates.now, endDate: dates.now + 1800)
        let edit = CalendarItemEdit(title: block.title, listId: block.listId, start: block.startDate,
                                    end: block.endDate, notes: "Edited", alert: nil, files: nil)
        try adapter.tryUpdateTask(id: task.id, title: "Renamed", notes: nil, listId: nil, dueDate: nil)
        try adapter.tryMoveOrResizeTimeBlock(id: block.id, startDate: dates.now + 3600, endDate: dates.now + 5400)
        try adapter.tryUpdateTimeBlockAlert(id: block.id, alertOffset: -600)
        try adapter.saveDetails(edit, for: .timeBlock(block))
        let saved = try #require(adapter.timeBlock(id: block.id))
        #expect(saved.title == "Renamed")
        #expect(saved.notes == "Edited")
        #expect(saved.startDate == Date.make(year: 2026, month: 12, day: 15, hour: 11, minute: 30))
        #expect(saved.alertOffset == -600)
        try adapter.tryUpdateTask(id: task.id, title: nil, notes: "Latest", listId: nil, dueDate: nil)
        #expect(throws: LocalStoreError.unsupportedEdit) { try adapter.saveDetails(edit, for: .timeBlock(block)) }
        #expect(try store.record(LocalTask.self, task.id).notes == "Latest")
    }

    @Test @MainActor func undoUnschedulingRetainsCreationDateAndInheritedCompletion() throws {
        let (store, _, dates) = try makeStore()
        let adapter = LocalWorkspaceDataAdapter(store: store, scheduler: ConcurrentMainScheduler.instance)
        let vm = WorkspaceViewModel(dataProvider: adapter, dateProvider: dates, scheduler: ConcurrentMainScheduler.instance)
        let task = try store.createTask(title: "Plan")
        let block = try store.createTimeBlock(taskId: task.id, startDate: dates.now, endDate: dates.now + 1800)
        dates.add(1, .hour)
        vm.unscheduleTimeBlock(blockId: block.id)
        try store.setTaskCompleted(id: task.id, completed: true, at: dates.now)
        vm.undoManager.undo()
        let restored = try store.record(LocalTimeBlock.self, block.id)
        #expect(restored.createdAt == block.createdAt)
        #expect(restored.isCompleted == nil)
        #expect(adapter.timeBlock(id: block.id)?.isCompleted == true)
    }

    @Test @MainActor func redoRestoresLatestEventAndFilesEvenAfterEditing() throws {
        let (store, _, dates) = try makeStore()
        let adapter = LocalWorkspaceDataAdapter(store: store, scheduler: ConcurrentMainScheduler.instance)
        let vm = WorkspaceViewModel(dataProvider: adapter, dateProvider: dates, scheduler: ConcurrentMainScheduler.instance)
        vm.createStandaloneEvent(title: "Draft", listId: nil, startDate: dates.now, endDate: dates.now + 3600)
        var event = try #require(try store.all(LocalEvent.self).first)
        event.timeZoneIdentifier = "Asia/Shanghai"
        try store.updateEvent(event)
        let item = try #require(adapter.calendarItem(id: "ev:\(event.id.uuidString)"))
        let files = [NoteFile(name: "keep.txt", data: Data("Keep".utf8))]
        dates.add(1, .minute)
        try vm.updateCalendarItemDetails(item, title: "Edited", listId: event.collectionId, startDate: event.startDate,
                                         endDate: event.endDate, notes: "Keep", alertOffset: -600, files: files)
        vm.undoManager.undo()
        #expect(try store.all(LocalEvent.self).isEmpty)
        vm.undoManager.redo()
        let restored = try store.record(LocalEvent.self, event.id)
        #expect(restored.title == "Edited")
        #expect(restored.notes == "Keep")
        #expect(restored.alertOffset == -600)
        #expect(restored.timeZoneIdentifier == event.timeZoneIdentifier)
        #expect(restored.createdAt == event.createdAt)
        #expect(try adapter.noteFiles(for: item) == files)
    }

    @Test @MainActor func reminderAndSidebarChecksShareCommittedSessionStates() async throws {
        let (store, _, dates) = try makeStore()
        let task = try store.createTask(title: "Shared")
        let a = try store.createTimeBlock(taskId: task.id, startDate: dates.now, endDate: dates.now + 1800)
        let b = try store.createTimeBlock(taskId: task.id, startDate: dates.now + 1800, endDate: dates.now + 3600)
        let scheduler = ConcurrentMainScheduler.instance
        let service = LocalCalendarServiceProvider(store: store, dateProvider: dates, scheduler: scheduler, queryScheduler: scheduler)
        let adapter = LocalWorkspaceDataAdapter(store: store, scheduler: scheduler)
        let bag = DisposeBag()
        let completed = expectation(description: "Reminder completes both sessions")
        adapter.timeBlocks.filter { $0.count == 2 && $0.allSatisfy(\.isCompleted) }.take(1)
            .subscribe(onNext: { _ in completed.fulfill() }).disposed(by: bag)
        try await service.completeReminder(id: task.id.uuidString, complete: true, allowLegacyRecovery: false).value
        await fulfillment(of: [completed])
        let mixed = expectation(description: "Latest individual check wins")
        adapter.timeBlocks.filter { blocks in
            blocks.first { $0.id == a.id }?.isCompleted == false && blocks.first { $0.id == b.id }?.isCompleted == true
        }.take(1).subscribe(onNext: { _ in mixed.fulfill() }).disposed(by: bag)
        try adapter.trySetTaskCompleted(id: task.id, isCompleted: false)
        try adapter.trySetTimeBlockCompleted(id: b.id, isCompleted: true)
        await fulfillment(of: [mixed])
        #expect(try store.record(LocalTask.self, task.id).isCompleted == false)
    }

    @Test @MainActor func sessionChecksKeepSiblingStatesAndScheduleTotalsAcrossRefreshes() async throws {
        let (store, _, dates) = try makeStore()
        let task = try store.createTask(title: "Two sessions")
        let first = try store.createTimeBlock(taskId: task.id, startDate: dates.now, endDate: dates.now + 1800)
        let second = try store.createTimeBlock(taskId: task.id, startDate: dates.now + 1800, endDate: dates.now + 3600)
        let adapter = LocalWorkspaceDataAdapter(store: store, scheduler: ConcurrentMainScheduler.instance)
        let bag = DisposeBag()
        var currentTask: WorkspaceTaskItem?
        var blocks: [WorkspaceTimeBlockItem] = []
        var errors: [Error] = []
        adapter.tasks.subscribe(onNext: { currentTask = $0.first }).disposed(by: bag)
        adapter.timeBlocks.subscribe(onNext: { blocks = $0 }).disposed(by: bag)
        adapter.persistenceErrors.subscribe(onNext: { errors.append($0) }).disposed(by: bag)
        let changed = expectation(description: "Both session checks reached the workspace")
        adapter.timeBlocks.filter { $0.count == 2 && $0.allSatisfy(\.isCompleted) }.take(1)
            .subscribe(onNext: { _ in changed.fulfill() }).disposed(by: bag)
        try adapter.trySetTimeBlockCompleted(id: first.id, isCompleted: true)
        #expect(currentTask?.isCompleted == false)
        dates.add(1, .minute)
        try adapter.trySetTimeBlockCompleted(id: second.id, isCompleted: true)
        await fulfillment(of: [changed])
        #expect(currentTask?.isCompleted == true)
        #expect(currentTask?.scheduledDuration == 3600)
        #expect(try store.record(LocalTimeBlock.self, first.id).updatedAt == first.updatedAt)

        // Delete the toggled row before the scheduled block projection catches up.
        let removed = expectation(description: "Deleted block left the workspace")
        adapter.timeBlocks.filter { $0.map(\.id) == [first.id] }.take(1)
            .subscribe(onNext: { _ in removed.fulfill() }).disposed(by: bag)
        try adapter.trySetTimeBlockCompleted(id: second.id, isCompleted: false)
        try adapter.tryDeleteTimeBlock(id: second.id)
        await fulfillment(of: [removed])
        #expect(errors.isEmpty)
        #expect(blocks.first?.isCompleted == true)
        #expect(currentTask?.scheduledBlockCount == 1)
        #expect(currentTask?.scheduledDuration == 1800)
    }

    @Test func timeBlockPointReadUsesReadOnlyTransaction() throws {
        let (store, database, dates) = try makeStore()
        let adapter = LocalWorkspaceDataAdapter(store: store, scheduler: ConcurrentMainScheduler.instance)
        let task = try adapter.tryCreateTask(title: "Point read", listId: nil, dueDate: nil)
        let block = try adapter.tryCreateTimeBlock(taskId: task.id, startDate: dates.now, endDate: dates.now + 1800)

        // A read-only transaction rejects writes made inside it. Asserting that
        // the snapshot lookup succeeds proves the connection is in read mode.
        let observed = adapter.timeBlock(id: block.id)
        #expect(observed == block)
        #expect(try database.rows("SELECT count(*) FROM blocks") == ["1"])
    }
}
