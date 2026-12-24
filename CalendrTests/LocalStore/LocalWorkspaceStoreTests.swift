import Foundation
import RxSwift
import SQLite3
import Testing
import UserNotifications
@testable import Calendr

@MainActor
struct LocalWorkspaceStoreTests {
    let date = Date(timeIntervalSinceReferenceDate: 123456)

    func store() throws -> LocalWorkspaceStore {
        try LocalWorkspaceStore(database: LocalDatabase(path: ":memory:"), now: { self.date })
    }

    @Test func schemaSeedsAndOrderingPersistAcrossConnections() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("margin.sqlite")
        let db = try LocalDatabase(url: url)
        let store = try LocalWorkspaceStore(database: db)
        #expect(try db.rows("PRAGMA journal_mode") == ["wal"])
        #expect(try db.rows("PRAGMA foreign_keys") == ["1"])
        #expect(try db.rows("PRAGMA user_version") == ["5"])
        #expect(try db.rows("SELECT name FROM sqlite_master WHERE type='table' AND name='agent_operations'") == ["agent_operations"])
        let initial = try store.collectionSnapshot()
        #expect(initial.count == 4)
        var first = try store.createTask(title: "One")
        let second = try store.createTask(title: "Two")
        first.title = "Edited"
        try store.updateTask(first)
        try store.setTaskCompleted(id: first.id, completed: true, at: date)
        #expect(try store.record(LocalTask.self, first.id).completedAt == date)
        try store.setTaskCompleted(id: first.id, completed: false, at: date)
        try store.reorderTasks(orderedIds: [second.id, first.id], inCollection: first.collectionId)
        let reopened = try LocalWorkspaceStore(database: LocalDatabase(url: url))
        #expect(try reopened.collectionSnapshot() == initial)
        let tasks = try reopened.taskSnapshot()
        #expect(tasks.map(\.title) == ["Two", "Edited"])
        #expect(tasks.allSatisfy { !$0.isCompleted && $0.completedAt == nil && $0.dueDate == nil })
    }

    @Test func blocksHaveIndependentIntervalsAndUndo() throws {
        let store = try store()
        let task = try store.createTask(title: "Read", dueDate: date)
        let a = try store.createTimeBlock(taskId: task.id, startDate: date, endDate: date + 90)
        let b = try store.createTimeBlock(taskId: task.id, startDate: date + 250, endDate: date + 500)
        let old = try store.moveOrResizeTimeBlock(id: b.id, startDate: date + 300, endDate: date + 500)
        #expect(old == b)
        #expect(store.taskScheduleSummaries.lastValue()?[task.id] == TaskScheduleSummary(taskId: task.id, blockCount: 2, totalDuration: 290))
        #expect(store.timeBlocks(from: date + 90, to: date + 301).lastValue()?.map(\.id) == [b.id])
        try store.deleteTimeBlock(id: a.id)
        #expect(try store.record(LocalTask.self, task.id) == task)
        try store.restoreTimeBlock(a)
        #expect(try store.record(LocalTimeBlock.self, a.id) == a)
        try store.deleteTask(id: task.id)
        #expect(try store.all(LocalTimeBlock.self).isEmpty)
    }

    @Test func reassignAndRollback() throws {
        let store = try store()
        let task = try store.createTask(title: "Keep")
        let list = try store.createCollection(kind: .taskList, title: "Other", colorHex: "#FFFFFF")
        let cal = try #require(store.collectionSnapshot().first { $0.kind == .calendar })
        #expect(throws: LocalStoreError.invalidCollection) { try store.deleteCollection(id: task.collectionId, reassignTo: cal.id) }
        #expect(try store.record(LocalTask.self, task.id) == task)
        try store.deleteCollection(id: task.collectionId, reassignTo: list.id)
        #expect(try store.record(LocalTask.self, task.id).collectionId == list.id)
        #expect(try store.record(LocalCollection.self, list.id).isDefault)
        #expect(throws: LocalStoreError.invalidOrder) {
            try store.database.inTransaction { db in
                try db.execute("DELETE FROM tasks")
                throw LocalStoreError.invalidOrder
            }
        }
        #expect(try store.taskSnapshot().count == 1)
    }

    @Test func cascadingListDeletionRefreshesBlockObservers() throws {
        let store = try store()
        let list = try store.createCollection(kind: .taskList, title: "Temporary", colorHex: "#FFFFFF")
        let task = try store.createTask(title: "Task", collectionId: list.id)
        let block = try store.createTimeBlock(taskId: task.id, startDate: date, endDate: date + 60)
        var snapshots: [[LocalTimeBlock]] = []
        let observer = store.timeBlocks(from: date, to: date + 60).subscribe(onNext: { snapshots.append($0) })
        defer { observer.dispose() }
        try store.deleteCollection(id: list.id)
        #expect(snapshots == [[block], []])
    }

    @Test func migrationPreservesBackupAndDeletedImports() throws {
        let store = try store()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("inbox.json")
        let item = CaptureItem(text: "Pending", createdAt: date)
        let data = try JSONEncoder().encode([item, CaptureItem(text: "Archived", status: .archived, createdAt: date)])
        try data.write(to: url)
        try store.migrateCaptureInboxIfNeeded(from: url)
        try store.migrateCaptureInboxIfNeeded(from: url)
        let tasks = try store.taskSnapshot()
        #expect(tasks.map(\.sourceCaptureId) == [item.id])
        #expect(try Data(contentsOf: url) == data)
        #expect(try Data(contentsOf: url.appendingPathExtension("bak")) == data)
        try store.deleteTask(id: tasks[0].id)
        try store.migrateCaptureInboxIfNeeded(from: url)
        #expect(try store.taskSnapshot().isEmpty)
    }

    @Test func providerProjectsAndEditsStoredItems() async throws {
        let store = try store()
        let provider = LocalCalendarServiceProvider(store: store, dateProvider: MockDateProvider(now: date))
        let lists = try await provider.calendars().value
        let ids = lists.map(\.id)
        let cal = try #require(provider.defaultCalendar(forNew: .event))
        let list = try #require(provider.defaultCalendar(forNew: .reminder))
        let change = expectation(description: "Committed write on main thread")
        let observer = provider.changeObservable.take(1).subscribe(onNext: {
            #expect(Thread.isMainThread)
            change.fulfill()
        })
        defer { observer.dispose() }
        let undated = try store.createTask(title: "Scheduled")
        let block = try store.createTimeBlock(taskId: undated.id, startDate: date, endDate: date + 60)
        try await provider.createReminder(title: "Due", calendar: list.id, date: date, isAllDay: false, notes: nil).value
        try await provider.createEvent(title: "All day", calendar: cal.id, start: date, end: date, isAllDay: true,
                                       location: nil, url: nil, notes: nil, alertOffset: nil, timeZone: .gmt).value
        await fulfillment(of: [change])
        let models = try await provider.events(from: date, to: date + 60, calendars: ids).value
        #expect(Set(models.map(\.title)) == ["Scheduled", "Due", "All day"])
        let scheduled = try await provider.calendarEvents(from: date, to: date + 60, calendars: ids).value
        #expect(scheduled.count == 2)
        let projected = try #require(scheduled.first { $0.id == "timeblock:\(block.id.uuidString)" })
        #expect(projected.externalId == undated.id.uuidString)
        #expect(projected.calendar.id == list.id)
        let dues = try await provider.dueAndOverdueReminders(on: date, calendars: ids).value
        #expect(Set(dues.map(\.title)) == ["Due", "Scheduled"])
        let inbox = try await provider.undatedIncompleteReminders(calendars: ids).value
        #expect(inbox.isEmpty)
        try await provider.deleteEvent(id: projected.id, date: date, scope: .thisEvent).value
        #expect(try store.record(LocalTask.self, undated.id) == undated)
        #expect(try store.all(LocalTimeBlock.self).isEmpty)
    }

    @Test func reminderBucketsUseTheEarliestIntersectingBlockAndExcludeTasksScheduledOnOtherDays() async throws {
        let today: Date = .make(year: 2026, month: 12, day: 12)
        let calendar = Calendar.gregorian.with(locale: Locale(identifier: "en_US")).with(timeZone: .utc)
        let providerDate = MockDateProvider(calendar: calendar, now: today)
        let store = try store()
        let provider = LocalCalendarServiceProvider(store: store, dateProvider: providerDate)
        let otherList = try store.createCollection(kind: .taskList, title: "Hidden", colorHex: "#FFFFFF")
        let hidden = try store.createTask(title: "Hidden block", collectionId: otherList.id)
        let free = try store.createTask(title: "Truly unscheduled")
        let completed = try store.createTask(title: "Completed", dueDate: .make(year: 2026, month: 12, day: 10))
        try store.setTaskCompleted(id: completed.id, completed: true, at: today)
        let later = try store.createTask(title: "Scheduled tomorrow")
        let earlier = try store.createTask(title: "Block ends at midnight")
        let earlyStart: Date = .make(year: 2026, month: 12, day: 11, hour: 23)
        let earlyEnd: Date = .make(year: 2026, month: 12, day: 12, hour: 1)
        let laterStart: Date = .make(year: 2026, month: 12, day: 12, hour: 14)
        let laterEnd: Date = .make(year: 2026, month: 12, day: 12, hour: 15)
        let tomorrow: Date = .make(year: 2026, month: 12, day: 13)
        _ = try store.createTimeBlock(taskId: completed.id, startDate: laterStart, endDate: laterEnd)
        _ = try store.createTimeBlock(taskId: completed.id, startDate: earlyStart, endDate: earlyEnd)
        _ = try store.createTimeBlock(taskId: hidden.id, startDate: laterStart, endDate: laterEnd)
        _ = try store.createTimeBlock(taskId: later.id, startDate: tomorrow, endDate: tomorrow + 3600)
        _ = try store.createTimeBlock(taskId: earlier.id, startDate: earlyStart, endDate: today)

        let ids = [free.collectionId.uuidString]
        let due = try await provider.dueAndOverdueReminders(on: today, calendars: ids).value
        #expect(due.map(\.id) == [completed.id.uuidString])
        let scheduled = try #require(due.first)
        #expect(scheduled.start == .make(year: 2026, month: 12, day: 11, hour: 23))
        #expect(scheduled.end == .make(year: 2026, month: 12, day: 12, hour: 1))
        #expect(!scheduled.isAllDay)
        #expect(!scheduled.isUndated)
        #expect(scheduled.type == .reminder(completed: true))
        let unscheduled = try await provider.undatedIncompleteReminders(calendars: ids).value
        #expect(unscheduled.map(\.id) == [free.id.uuidString])
        #expect(unscheduled.first?.isUndated == true)
    }

    @Test func providerPartialEditsPreserveOtherFieldsAndRespectCompletion() async throws {
        let store = try store()
        let provider = LocalCalendarServiceProvider(store: store, dateProvider: MockDateProvider(now: date))
        let calendar = try #require(provider.defaultCalendar(forNew: .event))
        let list = try #require(provider.defaultCalendar(forNew: .reminder))
        try await provider.createEvent(title: "Before", calendar: calendar.id, start: date, end: date + 120,
                                       isAllDay: false, location: "Office", url: nil, notes: nil, alertOffset: -30,
                                       timeZone: .gmt).value
        let event = try #require(store.all(LocalEvent.self).first)
        try await provider.updateEvent(id: event.id.uuidString, eventIdentifier: nil, occurrenceDate: date,
                                       originalStart: date, title: "After", calendar: "", start: date + 200,
                                       end: date + 200, isAllDay: true, location: nil, url: nil, notes: nil,
                                       alertOffset: nil, timeZone: nil, fields: [.title]).value
        let edited = try store.record(LocalEvent.self, event.id)
        #expect(edited.title == "After")
        #expect(edited.location == "Office")
        #expect(edited.startDate == date)
        #expect(edited.alertOffset == -30)

        let task = try store.createTask(title: "Before", dueDate: date)
        let id = task.id.uuidString
        try await provider.updateReminder(id: id, title: "After", calendar: list.id, date: nil,
                                          isAllDay: true, notes: "Keep due", updateDueDate: false).value
        #expect(try store.record(LocalTask.self, task.id).dueDate == date)
        let block = try store.createTimeBlock(taskId: task.id, startDate: date, endDate: date + 60)
        try await provider.completeReminder(id: id, complete: true).value
        try await provider.rescheduleReminder(id: id, to: date + 3600, isAllDay: false,
                                              preserveCompletion: true, preserveAlarms: true).value
        let completed = try store.record(LocalTask.self, task.id)
        #expect(completed.isCompleted)
        #expect(completed.completedAt == date)
        #expect(completed.dueDate == date + 3600)
        #expect(try store.record(LocalTimeBlock.self, block.id).isCompleted == true)
        try await provider.rescheduleReminder(id: id, to: date, isAllDay: false).value
        #expect(try store.record(LocalTask.self, task.id).completedAt == nil)
        #expect(try store.record(LocalTimeBlock.self, block.id).isCompleted == false)
        try await provider.deleteEvent(id: event.id.uuidString, date: date, scope: .thisEvent).value
        #expect(try store.all(LocalEvent.self).isEmpty)
    }

    @Test func databaseMigrationConstraintsAndTransactionIntegrity() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let legacyURL = folder.appendingPathComponent("v1.sqlite")
        for suffix in ["", "-wal", "-shm"] {
            try? FileManager.default.removeItem(at: URL(fileURLWithPath: legacyURL.path + suffix))
        }
        let preserved = LocalTask(collectionId: UUID(), title: "Preserved", createdAt: date, updatedAt: date)
        try createLegacyDatabase(at: legacyURL, version: 1)
        do {
            let legacy = try LocalDatabase(url: legacyURL)
            try legacy.execute("INSERT INTO tasks(id,payload) VALUES (?,?)",
                               [.text(preserved.id.uuidString),
                                .text(try String(decoding: JSONEncoder().encode(preserved), as: UTF8.self))])
        }
        let migrated = try LocalDatabase(url: legacyURL)
        #expect(try migrated.rows("PRAGMA user_version") == ["5"])
        let reopened = try LocalWorkspaceStore(database: migrated)
        #expect(try reopened.record(LocalTask.self, preserved.id).title == "Preserved")
        #expect(try migrated.rows("SELECT name FROM sqlite_master WHERE type='table' AND name='focus_sessions'").count == 1)
        #expect(try migrated.rows("SELECT name FROM sqlite_master WHERE type='index' AND name='focus_group'").count == 1)
        #expect(try migrated.rows("SELECT name FROM sqlite_master WHERE type='table' AND name='agent_operations'").count == 1)

        for unsupported in [6, 99] {
            let futureURL = folder.appendingPathComponent("future-\(unsupported).sqlite")
            let future = try LocalDatabase(url: futureURL)
            try future.execute("PRAGMA user_version = \(unsupported)")
            #expect(throws: LocalStoreError.unsupportedSchema) { try LocalDatabase(url: futureURL) }
        }
        let store = try LocalWorkspaceStore(database: migrated, now: { self.date })
        let task = try store.createTask(title: "Interval")
        #expect(throws: LocalStoreError.database("")) {
            try migrated.execute("INSERT INTO blocks(id,payload) VALUES ('bad','{\"id\":\"bad\",\"taskId\":\"\(task.id.uuidString)\",\"startDate\":100,\"endDate\":50}')")
        }
        #expect(try migrated.readTransaction { db in try db.rows("SELECT 1") } == ["1"])
        let nested = try migrated.inTransaction { outer in
            try outer.inTransaction { inner in try inner.rows("SELECT 2") }
        }
        #expect(nested == ["2"])
        #expect(try migrated.rows("SELECT count(*) FROM tasks") == ["2"])
    }

    @Test func completionSyncsPerBlockAndCollectionsProtectLastKind() async throws {
        let store = try store()
        let provider = LocalCalendarServiceProvider(store: store, dateProvider: MockDateProvider(now: date))
        let task = try store.createTask(title: "Segments")
        let first = try store.createTimeBlock(taskId: task.id, startDate: date, endDate: date + 60)
        let second = try store.createTimeBlock(taskId: task.id, startDate: date + 120, endDate: date + 180)
        try await provider.completeReminder(id: task.id.uuidString, complete: true).value
        #expect(try store.record(LocalTimeBlock.self, first.id).isCompleted == true)
        #expect(try store.record(LocalTimeBlock.self, second.id).isCompleted == true)
        try await provider.completeReminder(id: task.id.uuidString, complete: false).value
        #expect(try store.record(LocalTimeBlock.self, first.id).isCompleted == false)
        #expect(try store.record(LocalTimeBlock.self, second.id).isCompleted == false)

        let lists = try store.collectionSnapshot().filter { $0.kind == .taskList }
        for list in lists.dropLast() { try store.deleteCollection(id: list.id, reassignTo: lists.last!.id) }
        let last = try #require(try store.collectionSnapshot().first { $0.kind == .taskList })
        #expect(throws: LocalStoreError.invalidCollection) { try store.deleteCollection(id: last.id) }
        let calendar = try #require(try store.collectionSnapshot().first { $0.kind == .calendar })
        #expect(throws: LocalStoreError.invalidCollection) { try store.deleteCollection(id: calendar.id) }
        let reassigned = try store.taskSnapshot()
        #expect(Set(reassigned.map(\.sortOrder)).count == reassigned.count)
    }

    @Test @MainActor func allDayEditorIncludesLastDayAcrossSpringClockChange() throws {
        let zone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let start = Date.make(year: 2026, month: 3, day: 7, timeZone: zone)
        let dates = MockDateProvider(calendar: .gregorian.with(timeZone: zone), now: start)
        let store = try store()
        let scheduler = ConcurrentMainScheduler.instance
        let service = LocalCalendarServiceProvider(store: store, dateProvider: dates, scheduler: scheduler, queryScheduler: scheduler)
        let editor = EventEditorViewModel(startDate: start, dateProvider: dates, calendarService: service,
                                          settings: MockEventEditorSettings(), scheduler: CurrentThreadScheduler.instance)
        editor.title = "Both days"
        editor.isAllDay = true
        editor.endDate = Date.make(year: 2026, month: 3, day: 8, timeZone: zone)
        editor.saveEvent()
        let saved = try #require(try store.all(LocalEvent.self).first)
        #expect(saved.startDate == start)
        #expect(saved.endDate == Date.make(year: 2026, month: 3, day: 9, timeZone: zone))
    }

    @Test func allDayRoundTripAndCrossDayDueVisibility() async throws {
        var calendar = Calendar.gregorian
        calendar.timeZone = .gmt
        let start: Date = .make(year: 2026, month: 12, day: 15, timeZone: .gmt)
        let providerDate = MockDateProvider(calendar: calendar, now: start)
        let store = try store()
        let provider = LocalCalendarServiceProvider(store: store, dateProvider: providerDate)
        let cal = try #require(provider.defaultCalendar(forNew: .event))
        try await provider.createEvent(title: "All day", calendar: cal.id, start: start, end: start.addingTimeInterval(72 * 3600),
                                       isAllDay: true, location: nil, url: nil, notes: nil, alertOffset: nil, timeZone: .gmt).value
        let event = try #require(try store.all(LocalEvent.self).first)
        #expect(event.endDate == start.addingTimeInterval(72 * 3600))
        for _ in 0..<3 {
            try await provider.updateEvent(id: event.id.uuidString, eventIdentifier: nil, occurrenceDate: event.startDate,
                                           originalStart: event.startDate, title: event.title, calendar: cal.id,
                                           start: event.startDate, end: event.endDate, isAllDay: true, location: nil,
                                           url: nil, notes: nil, alertOffset: nil, timeZone: .gmt, fields: [.end]).value
        }
        #expect(try store.record(LocalEvent.self, event.id).endDate == event.endDate)

        let list = try #require(provider.defaultCalendar(forNew: .reminder))
        let due = start.addingTimeInterval(3600)
        let task = try store.createTask(title: "Due day", dueDate: due)
        _ = try store.createTimeBlock(taskId: task.id, startDate: start.addingTimeInterval(25 * 3600), endDate: start.addingTimeInterval(26 * 3600))
        let ids = [list.id]
        let dueDay = try await provider.events(from: start, to: start.addingTimeInterval(24 * 3600), calendars: ids).value
        #expect(dueDay.contains { $0.id == task.id.uuidString })
        let blockDay = try await provider.dueAndOverdueReminders(on: start.addingTimeInterval(25 * 3600), calendars: ids).value
        #expect(blockDay.contains { $0.id == task.id.uuidString })
    }

    @Test func completedBlocksAreExcludedFromAlerts() async throws {
        let store = try store()
        let task = try store.createTask(title: "Done")
        let block = try store.createTimeBlock(taskId: task.id, startDate: date + 60, endDate: date + 120, alertOffset: 0)
        #expect(try store.upcomingAlerts(after: date, through: date + 300).count == 1)
        try store.setTaskCompleted(id: task.id, completed: true, at: date)
        #expect(try store.upcomingAlerts(after: date, through: date + 300).isEmpty)
        try store.setTaskCompleted(id: task.id, completed: false, at: date)
        try store.mutate {
            var completed = try store.record(LocalTimeBlock.self, block.id)
            completed.isCompleted = true
            try store.save(completed)
        }
        #expect(try store.upcomingAlerts(after: date, through: date + 300).isEmpty)
    }

    @Test func schedulerFiltersByFireDateAndReconcilesOwnedRequests() async throws {
        let store = try store()
        let task = try store.createTask(title: "Segment")
        let horizon = date + 48 * 3600
        let included = try store.createTimeBlock(taskId: task.id, startDate: horizon + 60, endDate: horizon + 80, alertOffset: -60)
        for instant in [date, horizon + 1] {
            try store.createTimeBlock(taskId: task.id, startDate: instant, endDate: instant + 60, alertOffset: 0)
        }
        let center = TestNotificationCenter()
        let scheduler = LocalNotificationScheduler(notifications: MockLocalNotificationProvider(), store: store,
                                                   dateProvider: MockDateProvider(now: date), center: center)
        try await center.add(.init(identifier: "another-feature", content: UNMutableNotificationContent(), trigger: nil))
        await scheduler.refresh()
        let expected = LocalWorkspaceAlert.prefix + "block." + included.id.uuidString
        #expect(Set(center.requests.keys) == ["another-feature", expected])
        #expect(center.requests[expected]?.content.title == "Segment")
        #expect(center.requests[expected]?.trigger is UNCalendarNotificationTrigger)
        try store.deleteTimeBlock(id: included.id)
        let calendar = try #require(store.collectionSnapshot().first { $0.kind == .calendar })
        for i in 1...51 {
            try store.createEvent(.init(collectionId: calendar.id, title: String(i), startDate: date + Double(i),
                                        endDate: date + 100, alertOffset: 0))
        }
        await scheduler.refresh()
        #expect(center.requests.count == 51)
        #expect(center.requests[expected] == nil)
        #expect(!center.requests.values.contains { $0.content.title == "51" })
    }
}

private func createLegacyDatabase(at url: URL, version: Int) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    for suffix in ["", "-wal", "-shm"] {
        try? FileManager.default.removeItem(at: URL(fileURLWithPath: url.path + suffix))
    }
    var raw: OpaquePointer?
    try withUnsafeMutablePointer(to: &raw) { pointer in
        guard sqlite3_open(url.path, pointer) == SQLITE_OK, let db = pointer.pointee else {
            throw LocalStoreError.database("Could not create legacy fixture")
        }
        defer { sqlite3_close(db) }
        func run(_ sql: String) throws {
            guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
                throw LocalStoreError.database(String(cString: sqlite3_errmsg(db)))
            }
        }
        try run("PRAGMA journal_mode = DELETE")
        try run("PRAGMA user_version = \(version)")
        try run("CREATE TABLE collections (id TEXT PRIMARY KEY NOT NULL, payload TEXT NOT NULL)")
        try run("CREATE TABLE tasks (id TEXT PRIMARY KEY NOT NULL, payload TEXT NOT NULL, collection_id TEXT AS (json_extract(payload,'$.collectionId')) NOT NULL)")
        try run("CREATE TABLE blocks (id TEXT PRIMARY KEY NOT NULL, payload TEXT NOT NULL, task_id TEXT AS (json_extract(payload,'$.taskId')) NOT NULL, start REAL AS (json_extract(payload,'$.startDate')) NOT NULL, end REAL AS (json_extract(payload,'$.endDate')) NOT NULL CHECK(end > start))")
        try run("CREATE TABLE events (id TEXT PRIMARY KEY NOT NULL, payload TEXT NOT NULL, collection_id TEXT AS (json_extract(payload,'$.collectionId')) NOT NULL, start REAL AS (json_extract(payload,'$.startDate')) NOT NULL, end REAL AS (json_extract(payload,'$.endDate')) NOT NULL)")
        try run("CREATE TABLE imported_captures (id TEXT PRIMARY KEY NOT NULL)")
        try run("CREATE INDEX block_range ON blocks(end, start)")
        try run("CREATE INDEX event_range ON events(end, start)")
        try run("CREATE INDEX task_blocks ON blocks(task_id)")
    }
}

private final class TestNotificationCenter: PendingLocalNotificationScheduling {
    var requests: [String: UNNotificationRequest] = [:]
    func pendingNotificationRequests() async -> [UNNotificationRequest] { Array(requests.values) }
    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {
        for id in identifiers { requests.removeValue(forKey: id) }
    }
    func add(_ request: UNNotificationRequest) async throws { requests[request.identifier] = request }
}
