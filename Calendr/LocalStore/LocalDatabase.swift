import Foundation
import SQLite3

enum LocalStoreError: Error, Equatable {
    case database(String), unsupportedSchema, missingRecord, invalidCollection, invalidOrder, invalidDateRange, unsupportedEdit
}

final class LocalDatabase {
    private let handle: OpaquePointer
    private let lock = NSRecursiveLock()

    convenience init() throws {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true)
        try self.init(url: support.appendingPathComponent("Margin/margin.sqlite"))
    }

    convenience init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try self.init(path: url.path)
    }

    init(path: String) throws {
        var connection: OpaquePointer?
        guard sqlite3_open(path, &connection) == SQLITE_OK, let connection else {
            let reason = connection.map { String(cString: sqlite3_errmsg($0)) } ?? "Could not open database"
            sqlite3_close(connection)
            throw LocalStoreError.database(reason)
        }
        handle = connection
        sqlite3_busy_timeout(handle, 5000)
        try execute("PRAGMA journal_mode = WAL")
        try execute("PRAGMA foreign_keys = ON")
        try inTransaction { db in
            switch try db.rows("PRAGMA user_version").first {
            case "2": return
            case "1": try db.migrateFocusSessions()
            case "0": try db.migrate()
            default: throw LocalStoreError.unsupportedSchema
            }
        }
    }

    deinit { sqlite3_close(handle) }

    func inTransaction<T>(_ work: (LocalDatabase) throws -> T) throws -> T {
        try lock.withLock {
            try execute("BEGIN IMMEDIATE")
            do {
                let result = try work(self)
                try execute("COMMIT")
                return result
            } catch {
                _ = try? execute("ROLLBACK")
                throw error
            }
        }
    }

    // Each model is encoded once. Generated columns give SQLite ownership of
    // referential integrity and indexed range lookups without duplicating state.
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
        try execute("PRAGMA user_version = 2")
    }

    /// v1 -> v2: add focus tracking without touching any existing user table.
    private func migrateFocusSessions() throws {
        try createFocusSessions()
        try execute("PRAGMA user_version = 2")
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

    @discardableResult
    func execute(_ sql: String, _ values: [String] = []) throws -> Int {
        try lock.withLock {
            _ = try rows(sql, values)
            return Int(sqlite3_changes(handle))
        }
    }

    func rows(_ sql: String, _ values: [String] = []) throws -> [String] {
        try lock.withLock {
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            func failure() -> LocalStoreError { .database(String(cString: sqlite3_errmsg(handle))) }
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { throw failure() }
            for (offset, value) in values.enumerated() {
                let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                guard sqlite3_bind_text(statement, Int32(offset + 1), value, -1, transient) == SQLITE_OK else { throw failure() }
            }
            var result: [String] = []
            while true {
                switch sqlite3_step(statement) {
                case SQLITE_ROW:
                    if let text = sqlite3_column_text(statement, 0) { result.append(String(cString: text)) }
                case SQLITE_DONE: return result
                default: throw failure()
                }
            }
        }
    }
}
