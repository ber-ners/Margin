import Darwin
import Foundation
import SQLite3

enum LocalStoreError: Error, Equatable {
    case database(String), unsupportedSchema, missingRecord, invalidCollection, invalidOrder, invalidDateRange, unsupportedEdit

    /// Callers distinguish failure categories; SQLite message text is diagnostic.
    static func == (lhs: LocalStoreError, rhs: LocalStoreError) -> Bool {
        switch (lhs, rhs) {
        case (.database, .database): return true
        case (.unsupportedSchema, .unsupportedSchema),
             (.missingRecord, .missingRecord),
             (.invalidCollection, .invalidCollection),
             (.invalidOrder, .invalidOrder),
             (.invalidDateRange, .invalidDateRange),
             (.unsupportedEdit, .unsupportedEdit): return true
        default: return false
        }
    }
}

enum LocalSQLValue {
    case text(String)
    case double(Double)
    case int64(Int64)
    case data(Data)
    case null

    static func date(_ date: Date) -> LocalSQLValue { .double(date.timeIntervalSinceReferenceDate) }
    static func optionalDate(_ date: Date?) -> LocalSQLValue { date.map(Self.date) ?? .null }
}

final class LocalDatabase {
    private let handle: OpaquePointer
    private let dbPath: String
    private var readHandle: OpaquePointer?
    private let lock = NSRecursiveLock()
    private let readLock = NSRecursiveLock()
    private let writeDepthKey: String
    private let readDepthKey: String
    private var inTransactionScope = false
    private var nestedWriteFailure: Error?
    private var pendingReloads: Set<ObjectIdentifier> = []
    private var pendingActions: [() -> Void] = []
    private var committedActions: [() -> Void] = []
    private var delivering = false

    convenience init() throws {
        try self.init(url: BuildConfig.dataRootURL.appendingPathComponent("margin.sqlite"))
    }

    convenience init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try self.init(path: url.path)
    }

    init(path: String) throws {
        let instanceID = UUID().uuidString
        writeDepthKey = "Margin.LocalDatabase.writeDepth.\(instanceID)"
        readDepthKey = "Margin.LocalDatabase.readDepth.\(instanceID)"
        dbPath = path

        var connection: OpaquePointer?
        guard sqlite3_open(path, &connection) == SQLITE_OK, let connection else {
            let reason = connection.map { String(cString: sqlite3_errmsg($0)) } ?? "Could not open database"
            sqlite3_close(connection)
            throw LocalStoreError.database(reason)
        }
        handle = connection
        sqlite3_busy_timeout(handle, 5000)
        try execute("PRAGMA journal_mode = WAL")
        try execute("PRAGMA synchronous = NORMAL")
        try execute("PRAGMA temp_store = MEMORY")
        try execute("PRAGMA foreign_keys = ON")
        try inTransaction { db in
            try db.migrateToCurrentVersion()
            try db.ensurePerformanceIndexes()
        }
        openReadHandleIfFileBacked()
    }

    deinit {
        if let readHandle { sqlite3_close_v2(readHandle) }
        sqlite3_close_v2(handle)
    }

    private func openReadHandleIfFileBacked() {
        guard !dbPath.isEmpty, dbPath != ":memory:" else { return }
        var connection: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(dbPath, &connection, flags, nil) == SQLITE_OK, let connection else {
            sqlite3_close(connection)
            return
        }
        sqlite3_busy_timeout(connection, 5000)
        _ = try? query(on: connection, "PRAGMA temp_store = MEMORY", []) { _ in nil as Void? }
        readHandle = connection
    }

    private var isInCurrentThreadWriteTransaction: Bool {
        (Thread.current.threadDictionary[writeDepthKey] as? Int ?? 0) > 0
    }

    private var isInCurrentThreadReadHandle: Bool {
        (Thread.current.threadDictionary[readDepthKey] as? Int ?? 0) > 0
    }

    /// Re-entrant under NSRecursiveLock: a nested write joins the outer
    /// transaction, while a read nested in a write never issues its own BEGIN.
    func inTransaction<T>(readOnly: Bool = false, _ work: (LocalDatabase) throws -> T) throws -> T {
        var shouldDeliver = false
        let result = try lock.withLock {
            if inTransactionScope {
                do {
                    return try work(self)
                } catch {
                    // Nested writes share the outer transaction. Even if a caller
                    // catches the error, earlier statements may have succeeded.
                    if !readOnly && nestedWriteFailure == nil { nestedWriteFailure = error }
                    throw error
                }
            }

            try execute(readOnly ? "BEGIN DEFERRED" : "BEGIN IMMEDIATE")
            inTransactionScope = true
            let previousDepth = Thread.current.threadDictionary[writeDepthKey] as? Int ?? 0
            Thread.current.threadDictionary[writeDepthKey] = previousDepth + 1
            defer {
                if previousDepth == 0 {
                    Thread.current.threadDictionary.removeObject(forKey: writeDepthKey)
                } else {
                    Thread.current.threadDictionary[writeDepthKey] = previousDepth
                }
                inTransactionScope = false
                nestedWriteFailure = nil
                pendingActions.removeAll()
                pendingReloads.removeAll()
            }
            do {
                let value = try work(self)
                if let nestedWriteFailure { throw nestedWriteFailure }
                try execute("COMMIT")
                if !pendingActions.isEmpty {
                    committedActions.append(contentsOf: pendingActions)
                    if !delivering {
                        delivering = true
                        shouldDeliver = true
                    }
                }
                return value
            } catch {
                if sqlite3_get_autocommit(handle) == 0 { _ = try? execute("ROLLBACK") }
                throw error
            }
        }
        if shouldDeliver { deliverCommittedActions() }
        return result
    }

    /// Enqueue while holding the transaction lock. Rollback drops the callbacks.
    func afterCommit(reloading owner: AnyObject? = nil, _ action: @escaping () -> Void) {
        lock.withLock {
            precondition(inTransactionScope)
            if let owner, !pendingReloads.insert(ObjectIdentifier(owner)).inserted { return }
            pendingActions.append(action)
        }
    }

    /// One writer drains the queue in commit order, without the database lock.
    /// A subscriber can itself write without recursively notifying Rx observers.
    private func deliverCommittedActions() {
        while true {
            let batch = lock.withLock {
                let actions = committedActions
                committedActions = []
                if actions.isEmpty { delivering = false }
                return actions
            }
            guard !batch.isEmpty else { return }
            for action in batch { action() }
        }
    }

    func readTransaction<T>(_ work: (LocalDatabase) throws -> T) throws -> T {
        // Nested reads inside an active write transaction stay on the write handle for read-your-own-writes.
        guard !isInCurrentThreadWriteTransaction else {
            return try inTransaction(readOnly: true, work)
        }
        // Check/execute on readHandle under readLock without ever acquiring `lock` while holding `readLock`
        // (preserves global lock order `lock -> readLock` and prevents AB-BA deadlock with `restore(from:)`).
        let (usedReadHandle, result): (Bool, T?) = try readLock.withLock {
            guard let rh = readHandle else {
                return (false, nil)
            }
            if isInCurrentThreadReadHandle {
                return (true, try work(self))
            }
            _ = try query(on: rh, "BEGIN DEFERRED", []) { _ in nil as Void? }
            Thread.current.threadDictionary[readDepthKey] = 1
            defer { Thread.current.threadDictionary.removeObject(forKey: readDepthKey) }
            do {
                let value = try work(self)
                _ = try query(on: rh, "COMMIT", []) { _ in nil as Void? }
                return (true, value)
            } catch {
                if sqlite3_get_autocommit(rh) == 0 {
                    _ = try? query(on: rh, "ROLLBACK", []) { _ in nil as Void? }
                }
                throw error
            }
        }
        if usedReadHandle, let value = result {
            return value
        }
        return try inTransaction(readOnly: true, work)
    }

    /// Additive, idempotent indexes applied without bumping `user_version` so v5 compatibility stays intact.
    private func ensurePerformanceIndexes() throws {
        try execute("CREATE INDEX IF NOT EXISTS tasks_collection ON tasks(collection_id)")
        try execute("CREATE INDEX IF NOT EXISTS events_collection ON events(collection_id)")
        try execute("CREATE INDEX IF NOT EXISTS captures_created ON captures(created_at DESC)")
        try execute("""
            CREATE INDEX IF NOT EXISTS events_alert_time
            ON events(start + json_extract(payload,'$.alertOffset'))
            WHERE json_extract(payload,'$.alertOffset') IS NOT NULL
            """)
        try execute("""
            CREATE INDEX IF NOT EXISTS blocks_alert_time
            ON blocks(start + json_extract(payload,'$.alertOffset'))
            WHERE json_extract(payload,'$.alertOffset') IS NOT NULL
            """)
        try execute("""
            CREATE INDEX IF NOT EXISTS events_external_key
            ON events(json_extract(payload, '$.externalEventKey'))
            WHERE json_extract(payload, '$.externalEventKey') IS NOT NULL
            """)
    }

    // MARK: - Schema migrations

    /// Every version from an empty database through v5 is expressed as an
    /// explicit step. Unexpected versions (including v99) are rejected so a
    /// newer build's schema is never downgraded by an older binary.
    private func migrateToCurrentVersion() throws {
        while true {
            switch try schemaVersion() {
            case 0: try migrate()
            case 1: try migrateFocusSessions()
            case 2: try migrateNoteFiles()
            case 3: try migrateCaptures()
            case 4: try migrateAgentOperations()
            case 5: return
            default: throw LocalStoreError.unsupportedSchema
            }
        }
    }

    private func schemaVersion() throws -> Int {
        guard let text = try rows("PRAGMA user_version").first else { return 0 }
        guard let version = Int(text), (0...5).contains(version) else { throw LocalStoreError.unsupportedSchema }
        return version
    }

    // v0 -> v5: create the original schema and every additive table in one
    // transaction, so a partially created database is never observed.
    private func migrate() throws {
        let common = "id TEXT PRIMARY KEY NOT NULL, payload TEXT NOT NULL CHECK(json_extract(payload,'$.id') = id)"
        let collection = "collection_id TEXT AS (json_extract(payload,'$.collectionId')) NOT NULL REFERENCES collections(id) ON DELETE CASCADE"
        let interval = """
            start REAL AS (json_extract(payload,'$.startDate')) NOT NULL,
            end REAL AS (json_extract(payload,'$.endDate')) NOT NULL CHECK(end > start)
            """
        try execute("CREATE TABLE collections (\(common))")
        try execute("CREATE TABLE tasks (\(common), \(collection), source_capture_id TEXT AS (json_extract(payload,'$.sourceCaptureId')) UNIQUE)")
        try execute("""
            CREATE TABLE blocks (\(common), task_id TEXT AS (json_extract(payload,'$.taskId'))
            NOT NULL REFERENCES tasks(id) ON DELETE CASCADE, \(interval))
            """)
        try execute("CREATE TABLE events (\(common), \(collection), \(interval))")
        try execute("CREATE INDEX block_range ON blocks(end, start)")
        try execute("CREATE INDEX event_range ON events(end, start)")
        try execute("CREATE INDEX task_blocks ON blocks(task_id)")
        try execute("CREATE TABLE imported_captures (id TEXT PRIMARY KEY NOT NULL)")
        try createFocusSessions()
        try createNoteFiles()
        try createCaptures()
        try createAgentOperations()
        try execute("PRAGMA user_version = 5")
    }

    /// v1 -> v2: add focus tracking without touching any existing user table.
    private func migrateFocusSessions() throws {
        try createFocusSessions()
        try execute("PRAGMA user_version = 2")
    }

    /// v2 -> v3: keep binary note data out of calendar range queries.
    private func migrateNoteFiles() throws {
        try createNoteFiles()
        try execute("PRAGMA user_version = 3")
    }

    /// v3 -> v4: index captures owned by Quick Capture.
    private func migrateCaptures() throws {
        try createCaptures()
        try execute("PRAGMA user_version = 4")
    }

    /// v4 -> v5: add the agent operation journal used for atomic undo.
    private func migrateAgentOperations() throws {
        try createAgentOperations()
        try execute("PRAGMA user_version = 5")
    }

    private func createFocusSessions() throws {
        try execute("""
            CREATE TABLE IF NOT EXISTS focus_sessions (
                id TEXT PRIMARY KEY NOT NULL,
                payload TEXT NOT NULL CHECK(json_extract(payload,'$.id') = id),
                group_id TEXT AS (json_extract(payload,'$.groupId')) NOT NULL,
                start REAL AS (json_extract(payload,'$.startDate')) NOT NULL,
                end REAL AS (json_extract(payload,'$.endDate')) NOT NULL CHECK(end >= start)
            )
            """)
        try execute("CREATE INDEX IF NOT EXISTS focus_range ON focus_sessions(end, start)")
        try execute("CREATE INDEX IF NOT EXISTS focus_group ON focus_sessions(group_id)")
    }

    private func createNoteFiles() throws {
        try execute("""
            CREATE TABLE IF NOT EXISTS note_files (
                task_id TEXT UNIQUE REFERENCES tasks(id) ON DELETE CASCADE,
                event_id TEXT UNIQUE REFERENCES events(id) ON DELETE CASCADE,
                contents BLOB NOT NULL,
                CHECK ((task_id IS NULL) != (event_id IS NULL))
            )
            """)
    }

    private func createCaptures() throws {
        try execute("""
            CREATE TABLE IF NOT EXISTS captures (
                id TEXT PRIMARY KEY NOT NULL,
                payload TEXT NOT NULL CHECK(json_extract(payload,'$.id') = id),
                status TEXT AS (json_extract(payload,'$.status')) NOT NULL,
                created_at REAL AS (json_extract(payload,'$.createdAt')) NOT NULL
            )
            """)
        try execute("CREATE INDEX IF NOT EXISTS captures_status_created ON captures(status, created_at DESC)")
    }

    private func createAgentOperations() throws {
        try execute("""
            CREATE TABLE IF NOT EXISTS agent_operations (
                id TEXT PRIMARY KEY NOT NULL,
                created_at REAL AS (json_extract(payload,'$.createdAt')) NOT NULL,
                undone_at REAL AS (json_extract(payload,'$.undoneAt')),
                actor TEXT NOT NULL,
                method TEXT NOT NULL,
                summary TEXT NOT NULL,
                payload TEXT NOT NULL CHECK(json_extract(payload,'$.id') = id)
            )
            """)
        try execute("CREATE INDEX IF NOT EXISTS agent_operations_created ON agent_operations(created_at DESC)")
    }

    // MARK: - Online backup and validated restore

    /// Streams a consistent copy of the live database into `destinationURL`,
    /// publishing it only after the temporary file has been fully written.
    func backup(to destinationURL: URL) throws {
        let directory = destinationURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try checkBackupDestination(destinationURL)
        let temporary = directory.appendingPathComponent(".\(destinationURL.lastPathComponent).\(UUID().uuidString).tmp")
        var installed = false
        defer { if !installed { try? FileManager.default.removeItem(at: temporary) } }

        var destination: OpaquePointer?
        guard sqlite3_open(temporary.path, &destination) == SQLITE_OK, let destination else {
            let reason = destination.map { String(cString: sqlite3_errmsg($0)) } ?? "Could not open backup destination"
            sqlite3_close(destination)
            throw LocalStoreError.database(reason)
        }
        do {
            if !isInCurrentThreadWriteTransaction {
                let copiedViaReadHandle: Bool = try readLock.withLock {
                    guard let rh = readHandle else { return false }
                    try copyDatabase(from: rh, to: destination)
                    return true
                }
                if !copiedViaReadHandle {
                    try lock.withLock { try copyDatabase(from: handle, to: destination) }
                }
            } else {
                try lock.withLock { try copyDatabase(from: handle, to: destination) }
            }
            let mode = try query(on: destination, "PRAGMA journal_mode = DELETE", []) {
                sqlite3_column_text($0, 0).map { String(cString: $0) }
            }
            guard mode == ["delete"] else { throw LocalStoreError.database("Backup requires a standalone file") }
        } catch {
            sqlite3_close(destination)
            throw error
        }
        sqlite3_close(destination)
        try checkBackupDestination(destinationURL)
        // Both paths share a directory. A failed rename leaves the last backup intact.
        guard rename(temporary.path, destinationURL.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        installed = true
    }

    private func checkBackupDestination(_ url: URL) throws {
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        let live = lock.withLock { sqlite3_db_filename(handle, "main").map { String(cString: $0) } }
        let suffixes = ["-wal", "-shm", "-journal"]
        if let live, !live.isEmpty {
            let base = URL(fileURLWithPath: live).resolvingSymlinksInPath().standardizedFileURL.path
            // String equality alone misses aliases on case-insensitive volumes.
            var destination = stat()
            let exists = stat(path, &destination) == 0
            let targetsWorkspace = ([""] + suffixes).contains { suffix in
                let protected = base + suffix
                if path == protected { return true }
                var file = stat()
                return exists && stat(protected, &file) == 0
                    && file.st_dev == destination.st_dev && file.st_ino == destination.st_ino
            }
            guard !targetsWorkspace else {
                throw LocalStoreError.database("Cannot overwrite the open workspace")
            }
        }
        guard !suffixes.contains(where: { FileManager.default.fileExists(atPath: path + $0) }) else {
            throw LocalStoreError.database("Backup destination has SQLite sidecars")
        }
    }

    /// Migrate and validate a private temporary copy. Only a complete snapshot
    /// reaches the live handle, in a single SQLite backup transaction.
    func restore(from sourceURL: URL) throws {
        guard !isInCurrentThreadWriteTransaction else {
            throw LocalStoreError.database("Cannot restore workspace during an active transaction")
        }
        var source: OpaquePointer?
        guard sqlite3_open_v2(sourceURL.path, &source, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let source else {
            let reason = source.map { String(cString: sqlite3_errmsg($0)) } ?? "Could not open backup source"
            sqlite3_close(source)
            throw LocalStoreError.database(reason)
        }
        defer { sqlite3_close(source) }

        let staged = try LocalDatabase(path: "") // SQLite owns and removes the temporary file.
        try copyDatabase(from: source, to: staged.handle)
        guard try staged.schemaVersion() > 0 else { throw LocalStoreError.unsupportedSchema }
        try staged.inTransaction { db in
            try db.migrateToCurrentVersion()
            try db.ensurePerformanceIndexes()
        }
        try staged.validateSnapshot()
        try lock.withLock {
            try readLock.withLock {
                if let rh = readHandle {
                    sqlite3_close_v2(rh)
                    readHandle = nil
                }
                defer { openReadHandleIfFileBacked() }
                try copyDatabase(from: staged.handle, to: handle)
            }
        }
    }

    private func validateSnapshot() throws {
        guard try rows("PRAGMA integrity_check") == ["ok"], try rows("PRAGMA foreign_key_check").isEmpty else {
            throw LocalStoreError.database("Backup failed integrity check")
        }
        // An unrelated database can also pass integrity_check and have user_version 5.
        let decoder = JSONDecoder()
        func validate<T: Decodable & Identifiable>(_ type: T.Type, table: String, columns: String) throws where T.ID == UUID {
            _ = try query("SELECT payload, id, \(columns) FROM \(table)", []) { statement -> Void? in
                guard let payload = sqlite3_column_text(statement, 0) else { throw LocalStoreError.unsupportedSchema }
                let data = Data(bytes: payload, count: Int(sqlite3_column_bytes(statement, 0)))
                let record = try decoder.decode(type, from: data)
                guard let id = sqlite3_column_text(statement, 1), record.id.uuidString == String(cString: id) else {
                    throw LocalStoreError.unsupportedSchema
                }
                return nil
            }
        }
        try validate(LocalCollection.self, table: "collections", columns: "rowid")
        try validate(LocalTask.self, table: "tasks", columns: "collection_id, source_capture_id")
        try validate(LocalTimeBlock.self, table: "blocks", columns: "task_id, start, end")
        try validate(LocalEvent.self, table: "events", columns: "collection_id, start, end")
        try validate(LocalFocusSession.self, table: "focus_sessions", columns: "group_id, start, end")
        try validate(CaptureItem.self, table: "captures", columns: "status, created_at")
        _ = try rows("SELECT id FROM imported_captures LIMIT 0")
        _ = try query("SELECT contents, task_id, event_id FROM note_files", []) { statement -> Void? in
            guard let bytes = sqlite3_column_blob(statement, 0) else { throw LocalStoreError.unsupportedSchema }
            let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 0)))
            _ = try PropertyListDecoder().decode([NoteFile].self, from: data)
            return nil
        }
        _ = try rows("SELECT id, created_at, undone_at, actor, method, summary, payload FROM agent_operations LIMIT 0")
    }

    private func copyDatabase(from source: OpaquePointer, to destination: OpaquePointer) throws {
        guard let backup = sqlite3_backup_init(destination, "main", source, "main") else {
            throw LocalStoreError.database(String(cString: sqlite3_errmsg(destination)))
        }
        let status = sqlite3_backup_step(backup, -1)
        let finished = sqlite3_backup_finish(backup)
        guard finished == SQLITE_OK else {
            throw LocalStoreError.database(String(cString: sqlite3_errstr(finished)))
        }
        guard status == SQLITE_DONE else {
            throw LocalStoreError.database(String(cString: sqlite3_errstr(status)))
        }
    }

    // Each model is encoded once. Generated columns give SQLite ownership of
    // referential integrity and indexed range lookups without duplicating state.
    @discardableResult
    func execute(_ sql: String, _ values: [LocalSQLValue] = []) throws -> Int {
        try lock.withLock {
            _ = try query(on: handle, sql, values) { _ in nil as Void? }
            return Int(sqlite3_changes(handle))
        }
    }

    func rows(_ sql: String, _ values: [LocalSQLValue] = []) throws -> [String] {
        try query(sql, values) { sqlite3_column_text($0, 0).map { String(cString: $0) } }
    }

    /// (task id, block count, summed duration) grouped entirely inside SQLite.
    func scheduleAggregates() throws -> [(String, Int, Double)] {
        try query("SELECT task_id, COUNT(*), COALESCE(SUM(end - start), 0) FROM blocks GROUP BY task_id", []) {
            statement in
            guard let task = sqlite3_column_text(statement, 0) else { return nil }
            return (String(cString: task), Int(sqlite3_column_int64(statement, 1)), sqlite3_column_double(statement, 2))
        }
    }

    func noteFiles(task: Bool, id: UUID) throws -> [NoteFile] {
        let column = task ? "task_id" : "event_id"
        let data: [Data] = try query("SELECT contents FROM note_files WHERE \(column)=?", [.text(id.uuidString)]) {
            guard let bytes = sqlite3_column_blob($0, 0) else { throw LocalStoreError.unsupportedEdit }
            return Data(bytes: bytes, count: Int(sqlite3_column_bytes($0, 0)))
        }
        guard let contents = data.first else { return [] }
        return try PropertyListDecoder().decode([NoteFile].self, from: contents)
    }

    // Called inside the same transaction as the owning record.
    func saveNoteFiles(_ files: [NoteFile], task: Bool, id: UUID) throws {
        let column = task ? "task_id" : "event_id"
        if files.isEmpty {
            try execute("DELETE FROM note_files WHERE \(column)=?", [.text(id.uuidString)])
        } else {
            let data = try PropertyListEncoder().encode(files)
            try execute("INSERT OR REPLACE INTO note_files(\(column),contents) VALUES (?,?)",
                        [.text(id.uuidString), .data(data)])
        }
    }

    private static func isPragmaQuery(_ sql: String) -> Bool {
        let trimmed = sql.drop { $0.isWhitespace }
        return trimmed.prefix(6).caseInsensitiveCompare("PRAGMA") == .orderedSame
    }

    private func query<T>(_ sql: String, _ values: [LocalSQLValue],
                          read: (OpaquePointer) throws -> T?) throws -> [T] {
        // Route read-only queries outside an active write transaction onto the WAL readHandle
        // so UI/main-thread reads never block behind the write lock while preserving
        // read-your-own-writes inside write transactions and the lock -> readLock ordering.
        if isInCurrentThreadReadHandle || (!isInCurrentThreadWriteTransaction && !Self.isPragmaQuery(sql)) {
            let readResult: [T]? = try readLock.withLock {
                guard let rh = readHandle else { return nil }
                return try query(on: rh, sql, values, read: read)
            }
            if let readResult {
                return readResult
            }
        }
        return try lock.withLock { try query(on: handle, sql, values, read: read) }
    }

    private func query<T>(on handle: OpaquePointer, _ sql: String, _ values: [LocalSQLValue],
                          read: (OpaquePointer) throws -> T?) throws -> [T] {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        func failure() -> LocalStoreError { .database(String(cString: sqlite3_errmsg(handle))) }
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw failure() }
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            let status: Int32
            switch value {
            case .text(let text):
                status = text.withCString { sqlite3_bind_text(statement, index, $0, -1, transient) }
            case .double(let number):
                status = sqlite3_bind_double(statement, index, number)
            case .int64(let number):
                status = sqlite3_bind_int64(statement, index, number)
            case .data(let data):
                if data.isEmpty {
                    status = sqlite3_bind_zeroblob(statement, index, 0)
                } else {
                    status = data.withUnsafeBytes { raw in
                        guard let base = raw.baseAddress, raw.count <= Int32.max else { return SQLITE_TOOBIG }
                        return sqlite3_bind_blob64(statement, index, base, sqlite3_uint64(raw.count), transient)
                    }
                }
            case .null:
                status = sqlite3_bind_null(statement, index)
            }
            guard status == SQLITE_OK else { throw failure() }
        }
        var result: [T] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                if let value = try read(statement) { result.append(value) }
            case SQLITE_DONE: return result
            default: throw failure()
            }
        }
    }
}
