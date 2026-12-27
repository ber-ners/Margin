import Foundation
import RxSwift
import SQLite3
import Testing
@testable import Calendr

@MainActor
struct LocalDatabaseReliabilityTests {
    let date = Date(timeIntervalSinceReferenceDate: 123456)

    private func temporaryDirectory() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func store(_ db: LocalDatabase) throws -> LocalWorkspaceStore {
        try LocalWorkspaceStore(database: db, now: { self.date })
    }

    /// Writes a hand-built legacy snapshot with the original schema and the
    /// requested user_version, before LocalDatabase ever sees the file.
    private func createLegacySnapshot(at url: URL, version: Int) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        for suffix in ["", "-wal", "-shm"] {
            try? FileManager.default.removeItem(at: URL(fileURLWithPath: url.path + suffix))
        }
        var raw: OpaquePointer?
        try withUnsafeMutablePointer(to: &raw) { pointer in
            let flags = Int32(SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
            guard sqlite3_open_v2(url.path, pointer, flags, nil) == SQLITE_OK, let db = pointer.pointee else {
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
            try run("CREATE TABLE tasks (id TEXT PRIMARY KEY NOT NULL, payload TEXT NOT NULL, collection_id TEXT AS (json_extract(payload,'$.collectionId')) NOT NULL, source_capture_id TEXT AS (json_extract(payload,'$.sourceCaptureId')) UNIQUE)")
            try run("CREATE TABLE blocks (id TEXT PRIMARY KEY NOT NULL, payload TEXT NOT NULL, task_id TEXT AS (json_extract(payload,'$.taskId')) NOT NULL, start REAL AS (json_extract(payload,'$.startDate')) NOT NULL, end REAL AS (json_extract(payload,'$.endDate')) NOT NULL)")
            try run("CREATE TABLE events (id TEXT PRIMARY KEY NOT NULL, payload TEXT NOT NULL, collection_id TEXT AS (json_extract(payload,'$.collectionId')) NOT NULL, start REAL AS (json_extract(payload,'$.startDate')) NOT NULL, end REAL AS (json_extract(payload,'$.endDate')) NOT NULL)")
            try run("CREATE TABLE imported_captures (id TEXT PRIMARY KEY NOT NULL)")
            try run("CREATE INDEX block_range ON blocks(end, start)")
            try run("CREATE INDEX event_range ON events(end, start)")
            try run("CREATE INDEX task_blocks ON blocks(task_id)")
            if version >= 2 { try run("CREATE TABLE focus_sessions (id TEXT PRIMARY KEY NOT NULL, payload TEXT NOT NULL, group_id TEXT AS (json_extract(payload,'$.groupId')) NOT NULL, start REAL AS (json_extract(payload,'$.startDate')) NOT NULL, end REAL AS (json_extract(payload,'$.endDate')) NOT NULL)") }
            if version >= 3 { try run("CREATE TABLE note_files (task_id TEXT, event_id TEXT, contents BLOB NOT NULL)") }
        }
        for suffix in ["-wal", "-shm"] {
            try? FileManager.default.removeItem(at: URL(fileURLWithPath: url.path + suffix))
        }
    }

    @Test func commitFailureRollsBackAndLeavesTransactionStateHealthy() throws {
        let db = try LocalDatabase(path: ":memory:")
        _ = try store(db)
        let task = UUID()
        // Deferred foreign keys are enabled before the violating insert, so the
        // insert succeeds inside `work`; COMMIT enforces the constraint and fails.
        #expect(throws: LocalStoreError.database("")) {
            try db.inTransaction { database in
                try database.execute("PRAGMA defer_foreign_keys = ON")
                try database.execute("""
                    INSERT INTO blocks(id,payload)
                    VALUES ('orphan','{"id":"orphan","taskId":"\(task.uuidString)","startDate":1,"endDate":2}')
                    """)
            }
        }
        #expect(try db.rows("SELECT count(*) FROM tasks") == ["0"])
        #expect(try db.rows("SELECT count(*) FROM blocks") == ["0"])
        // A later transaction must neither think it is still nested nor inherit
        // a read-only flag from the failed one.
        let inserted = try db.inTransaction { database in
            try database.execute("INSERT INTO collections(id,payload) VALUES ('t','{\"id\":\"t\"}')")
            return try database.rows("SELECT count(*) FROM collections")
        }
        #expect(inserted == ["5"])
        #expect(try db.readTransaction { try $0.rows("SELECT 1") } == ["1"])
    }

    @Test func nestedWritesPublishOnceAndOnlyAfterTheOutermostCommit() throws {
        let db = try LocalDatabase(path: ":memory:")
        let store = try store(db)
        var updates: [LocalWorkspaceStore.Update] = []
        let subscription = store.updates.subscribe(onNext: { updates.append($0) })
        defer { subscription.dispose() }

        #expect(throws: LocalStoreError.invalidOrder) {
            try db.inTransaction { _ in
                _ = try store.createTask(title: "Rolled back")
                throw LocalStoreError.invalidOrder
            }
        }
        #expect(updates.isEmpty)
        #expect(try store.taskSnapshot().isEmpty)

        try store.mutate(changes: .tasks) {
            let task = try store.createTask(title: "Scheduled")
            let block = try store.createTimeBlock(taskId: task.id, startDate: date, endDate: date + 60)
            try store.setTimeBlockCompleted(id: block.id, isCompleted: true)
            #expect(updates.isEmpty)
        }
        #expect(updates.map(\.changes) == [[.tasks, .timeBlocks]])
        #expect(updates.first?.completion == nil)
    }

    @Test func subscriberWritesAreDeliveredAfterTheCurrentNotification() throws {
        let store = try store(LocalDatabase(path: ":memory:"))
        var order: [String] = []
        let subscription = store.typedChanges.subscribe(onNext: { change in
            if change == .tasks {
                order.append("start")
                do { _ = try store.createCollection(kind: .taskList, title: "Next", colorHex: "#FFFFFF") }
                catch { Issue.record(error) }
                order.append("end")
            } else {
                order.append("list")
            }
        })
        defer { subscription.dispose() }
        _ = try store.createTask(title: "First")
        #expect(order == ["start", "end", "list"])
    }

    @Test func sequentialMigrationsReachV5AndRejectNewerSchemas() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("versions.sqlite")

        // v1 snapshot: the original tables only, with no additive tables.
        // A v1 snapshot has the original schema only, with the version already
        // set before LocalDatabase is constructed.
        try createLegacySnapshot(at: url, version: 1)

        let upgraded = try LocalDatabase(url: url)
        let version = try upgraded.rows("PRAGMA user_version")
        #expect(version == ["5"])
        for table in ["focus_sessions", "note_files", "captures", "agent_operations"] {
            let rows = try upgraded.rows("SELECT name FROM sqlite_master WHERE type='table' AND name=?", [.text(table)])
            #expect(rows == [table])
        }
        let index = try upgraded.rows("SELECT name FROM sqlite_master WHERE type='index' AND name='captures_status_created'")
        #expect(index == ["captures_status_created"])
        let agentIndex = try upgraded.rows("SELECT name FROM sqlite_master WHERE type='index' AND name='agent_operations_created'")
        #expect(agentIndex == ["agent_operations_created"])

        for version in [2, 3] {
            let legacyURL = folder.appendingPathComponent("v\(version).sqlite")
            for suffix in ["", "-wal", "-shm"] {
                try? FileManager.default.removeItem(at: URL(fileURLWithPath: legacyURL.path + suffix))
            }
            try createLegacySnapshot(at: legacyURL, version: version)
            let migrated = try LocalDatabase(url: legacyURL)
            let migratedVersion = try migrated.rows("PRAGMA user_version")
            #expect(migratedVersion == ["5"])
            let captures = try migrated.rows("SELECT count(*) FROM captures")
            #expect(captures == ["0"])
            let operations = try migrated.rows("SELECT count(*) FROM agent_operations")
            #expect(operations == ["0"])
        }

        for unsupported in [6, 99] {
            let futureURL = folder.appendingPathComponent("future-\(unsupported).sqlite")
            let future = try LocalDatabase(url: futureURL)
            try future.execute("PRAGMA user_version = \(unsupported)")
            #expect(throws: LocalStoreError.unsupportedSchema) { try LocalDatabase(url: futureURL) }
        }
    }

    @Test func backupRestoreRoundTripAndValidation() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let liveURL = folder.appendingPathComponent("live.sqlite")
        try? FileManager.default.removeItem(at: liveURL)
        let backupURL = folder.appendingPathComponent("backup.sqlite")
        let live = try LocalDatabase(url: liveURL)
        let store = try store(live)
        let task = try store.createTask(title: "Preserved")

        try? FileManager.default.removeItem(at: backupURL)
        try live.backup(to: backupURL)
        #expect(FileManager.default.fileExists(atPath: backupURL.path))
        try store.deleteTask(id: task.id)
        #expect(try store.taskSnapshot().isEmpty)

        try live.restore(from: backupURL)
        #expect(try store.record(LocalTask.self, task.id).title == "Preserved")
        #expect(try live.rows("PRAGMA user_version") == ["5"])

        // Restore migrates a staged copy and leaves the original snapshot intact.
        let legacyURL = folder.appendingPathComponent("legacy.sqlite")
        try createLegacySnapshot(at: legacyURL, version: 3)
        let legacyTask = LocalTask(collectionId: UUID(), title: "Legacy", createdAt: date, updatedAt: date)
        do {
            let legacy = try LocalDatabase(url: legacyURL)
            try legacy.execute("INSERT INTO tasks(id,payload) VALUES (?,?)",
                               [.text(legacyTask.id.uuidString),
                                .text(try String(decoding: JSONEncoder().encode(legacyTask), as: UTF8.self))])
        }
        try live.restore(from: legacyURL)
        #expect(try live.rows("PRAGMA user_version") == ["5"])
        #expect(try live.rows("SELECT payload FROM tasks WHERE id=?", [.text(legacyTask.id.uuidString)]).first?.contains("Legacy") == true)

        let corruptURL = folder.appendingPathComponent("corrupt.sqlite")
        try Data("not a database".utf8).write(to: corruptURL)
        #expect(throws: LocalStoreError.self) { try live.restore(from: corruptURL) }
        #expect(try live.rows("PRAGMA user_version") == ["5"])

        let futureURL = folder.appendingPathComponent("future.sqlite")
        let future = try LocalDatabase(url: futureURL)
        try future.execute("PRAGMA user_version = 99")
        #expect(throws: LocalStoreError.unsupportedSchema) { try live.restore(from: futureURL) }
        #expect(try live.rows("PRAGMA user_version") == ["5"])
    }

    @Test func backupRejectsLivePathsAndLeavesExistingSidecarsAlone() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("live.sqlite")
        let live = try LocalDatabase(url: url)
        let store = try store(live)
        let task = try store.createTask(title: "Keep")
        #expect(throws: LocalStoreError.self) { try live.backup(to: url) }
        let alias = folder.appendingPathComponent("LIVE.sqlite")
        if FileManager.default.fileExists(atPath: alias.path) {
            #expect(throws: LocalStoreError.self) { try live.backup(to: alias) }
        }
        #expect(throws: LocalStoreError.self) { try live.backup(to: URL(fileURLWithPath: url.path + "-wal")) }
        let backup = folder.appendingPathComponent("previous.sqlite")
        let sidecar = URL(fileURLWithPath: backup.path + "-wal")
        try live.backup(to: backup)
        let original = try Data(contentsOf: backup)
        let marker = Data("pending".utf8)
        try marker.write(to: sidecar)
        #expect(throws: LocalStoreError.self) { try live.backup(to: backup) }
        #expect(try Data(contentsOf: backup) == original)
        #expect(try Data(contentsOf: sidecar) == marker)
        #expect(try store.taskSnapshot() == [task])
    }

    @Test func restoreRejectsIncompleteSchemaAndUnreadableRecordsBeforeReplacingLiveData() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let live = try LocalDatabase(url: folder.appendingPathComponent("live.sqlite"))
        let store = try store(live)
        let task = try store.createTask(title: "Keep")
        let url = folder.appendingPathComponent("partial.sqlite")
        let partial = try LocalDatabase(url: url)
        try partial.execute("INSERT INTO collections(id,payload) VALUES ('bad','{\"id\":\"bad\"}')")
        #expect(throws: DecodingError.self) { try live.restore(from: url) }
        #expect(try store.taskSnapshot() == [task])
        try partial.execute("DELETE FROM collections")
        try partial.execute("DROP TABLE tasks")
        #expect(throws: LocalStoreError.self) { try live.restore(from: url) }
        #expect(try store.taskSnapshot() == [task])
    }

    @Test func narrowChangesAvoidUnrelatedRequeriesAndRetainLastGoodRead() throws {
        let db = try LocalDatabase(path: ":memory:")
        let store = try store(db)
        var collectionQueries = 0
        var taskQueries = 0
        let collections = store.collections.subscribe(onNext: { _ in collectionQueries += 1 })
        let tasks = store.tasks.subscribe(onNext: { _ in taskQueries += 1 })
        defer { collections.dispose(); tasks.dispose() }
        #expect(collectionQueries == 1)
        #expect(taskQueries == 1)

        let session = LocalFocusSession(groupId: UUID(), startDate: date, endDate: date + 60, source: .manual)
        _ = try store.createFocusSession(session)
        #expect(collectionQueries == 1)
        #expect(taskQueries == 1)

        let task = try store.createTask(title: "Invalidates tasks")
        #expect(collectionQueries == 1)
        #expect(taskQueries == 2)

        var emittedTasks: [[LocalTask]] = []
        let taskCollector = store.tasks.subscribe(onNext: { emittedTasks.append($0) })
        defer { taskCollector.dispose() }
        var errors: [Error] = []
        let errorObserver = store.readErrors.subscribe(onNext: { errors.append($0) })
        defer { errorObserver.dispose() }

        try db.execute("DROP TABLE tasks")
        // A task-only mutation re-queries tasks; the last good snapshot remains
        // visible and the failure is published separately.
        try store.mutate(changes: .tasks) {}
        #expect(errors.count >= 1)
        #expect(emittedTasks.last == [task])

        // A fresh subscription with no successful read falls back to empty.
        try store.mutate(changes: .tasks) {}
        #expect(store.tasks.lastValue() == [])
    }

    @Test func scheduleLookupBindsTheWholeIDSetAsOneValue() throws {
        let store = try store(LocalDatabase(path: ":memory:"))
        let selected = try store.createTask(title: "Selected")
        _ = try store.createTask(title: "Unrelated")
        var ids = Set((0..<1024).map { _ in UUID() })
        ids.insert(selected.id)
        #expect(try store.tasks(with: ids) == [selected.id: selected])
        #expect(try store.tasks(with: []).isEmpty)
    }

    @Test func batchTimeBlockCreationIsAtomic() throws {
        let store = try store(LocalDatabase(path: ":memory:"))
        let task = try store.createTask(title: "Batch")
        let drafts = [
            LocalTimeBlockDraft(taskId: task.id, startDate: date, endDate: date + 60, alertOffset: nil),
            LocalTimeBlockDraft(taskId: UUID(), startDate: date + 120, endDate: date + 180, alertOffset: nil)
        ]
        #expect(throws: LocalStoreError.self) { try store.createTimeBlocks(drafts) }
        #expect(try store.all(LocalTimeBlock.self).isEmpty)

        var updates = 0
        let subscription = store.typedChanges.subscribe(onNext: { _ in updates += 1 })
        defer { subscription.dispose() }
        #expect(throws: LocalStoreError.self) {
            try store.database.inTransaction { _ in
                _ = try store.createTask(title: "Must roll back")
                _ = try? store.createTimeBlocks(drafts)
            }
        }
        #expect(try store.all(LocalTimeBlock.self).isEmpty)
        #expect(try store.all(LocalTask.self) == [task])
        #expect(updates == 0)

        let valid = [LocalTimeBlockDraft(taskId: task.id, startDate: date, endDate: date + 60, alertOffset: 30)]
        let blocks = try store.createTimeBlocks(valid)
        #expect(updates == 1)
        #expect(blocks.count == 1)
        #expect(blocks.first?.alertOffset == 30)
        #expect(try store.all(LocalTimeBlock.self) == blocks)
    }

    @Test func performanceIndexesExistWithoutBumpingSchemaVersionAndReorderUpdatesChangedRowsOnly() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("perf-index.sqlite")
        let db = try LocalDatabase(url: url)
        #expect(try db.rows("PRAGMA user_version") == ["5"])

        let expectedIndexes = [
            "tasks_collection",
            "events_collection",
            "captures_created",
            "events_alert_time",
            "blocks_alert_time"
        ]
        for name in expectedIndexes {
            let found = try db.rows("SELECT name FROM sqlite_master WHERE type='index' AND name=?", [.text(name)])
            #expect(found == [name])
        }

        // Verify file-backed readTransaction sees committed writes on the read connection.
        var current = date
        let store = try LocalWorkspaceStore(database: db, now: { current })
        let a = try store.createTask(title: "A")
        let b = try store.createTask(title: "B")
        let c = try store.createTask(title: "C")
        let readCount = try db.readTransaction { try $0.rows("SELECT count(*) FROM tasks") }
        #expect(readCount == ["3"])

        // Reorder swaps only B and C; A stays at sortOrder 0 with unchanged updatedAt.
        current = date.addingTimeInterval(60)
        try store.reorderTasks(orderedIds: [a.id, c.id, b.id], inCollection: a.collectionId)
        let after = try store.taskSnapshot()
        #expect(after.map(\.id) == [a.id, c.id, b.id])
        #expect(after[0].updatedAt == date)
        #expect(after[1].updatedAt == current)
        #expect(after[2].updatedAt == current)
    }

    @Test func emptyBlobBindsAsNonNullAndRestoreRejectsActiveWriteTransaction() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }

        let dbURL = folder.appendingPathComponent("margin.sqlite")
        let backupURL = folder.appendingPathComponent("backup.sqlite")
        let db = try LocalDatabase(path: dbURL.path)
        _ = try store(db)

        try db.execute("CREATE TABLE blob_test (id INTEGER PRIMARY KEY, payload BLOB NOT NULL)")
        try db.execute("INSERT INTO blob_test (id, payload) VALUES (?, ?)", [.int64(1), .data(Data())])
        let lengths = try db.rows("SELECT typeof(payload) || ':' || length(payload) FROM blob_test WHERE id = 1")
        #expect(lengths == ["blob:0"])

        try db.backup(to: backupURL)
        #expect(throws: LocalStoreError.database("")) {
            try db.inTransaction { database in
                try database.restore(from: backupURL)
            }
        }
    }
}
