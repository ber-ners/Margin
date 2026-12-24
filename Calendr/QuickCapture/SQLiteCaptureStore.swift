import Foundation
import OSLog
import RxSwift

/// Capture inbox backed directly by the workspace SQLite database. The payload
/// is the single source of truth; generated columns mirror `status` and
/// `createdAt` for indexed queries without duplicating state.
final class SQLiteCaptureStore: CaptureStoring {
    private static let capturesDDL = """
    CREATE TABLE IF NOT EXISTS captures (
        id TEXT PRIMARY KEY NOT NULL,
        payload TEXT NOT NULL CHECK(json_extract(payload,'$.id') = id),
        status TEXT AS (json_extract(payload,'$.status')) NOT NULL,
        created_at REAL AS (json_extract(payload,'$.createdAt')) NOT NULL
    )
    """
    private static let capturesIndexDDL =
        "CREATE INDEX IF NOT EXISTS captures_status_created ON captures(status, created_at DESC)"

    let storageURL: URL

    private let database: LocalDatabase
    private let dateProvider: DateProviding
    private let lock = NSLock()
    private let changes = BehaviorSubject<[CaptureItem]>(value: [])
    // Startup migration can fail before AppDelegate subscribes.
    private let errors = ReplaySubject<Error>.create(bufferSize: 1)
    private var reloading = false
    private var reloadRequested = false

    init(database: LocalDatabase, legacyInboxURL: URL? = nil, dateProvider: DateProviding) {
        self.database = database
        self.dateProvider = dateProvider
        let directory = legacyInboxURL?.deletingLastPathComponent()
            ?? BuildConfig.dataRootURL
        storageURL = directory.appending(path: "captures.sqlite")
        do {
            try database.inTransaction { db in
                try db.execute(Self.capturesDDL)
                try db.execute(Self.capturesIndexDDL)
            }
            try importLegacyInboxIfNeeded(legacyInboxURL)
        } catch {
            errors.onNext(error)
            sqliteCaptureLogger.error("Could not initialize captures: \(error.localizedDescription, privacy: .private)")
        }
        // Even a malformed JSON inbox or failed backup must not hide SQLite data.
        reload()
    }

    var items: Observable<[CaptureItem]> { changes.asObservable() }

    var persistenceErrors: Observable<Error> { errors.asObservable() }

    var pendingItems: Observable<[CaptureItem]> {
        items.map { $0.filter { $0.status == .pending } }.distinctUntilChanged()
    }

    var pendingCount: Observable<Int> {
        pendingItems.map(\.count).distinctUntilChanged()
    }

    @discardableResult
    func add(text: String) -> CaptureItem? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let item = CaptureItem(text: text, createdAt: dateProvider.now)
        do {
            _ = try database.inTransaction { db in
                try db.execute("INSERT INTO captures(id,payload) VALUES (?,?)",
                               [.text(item.id.uuidString), .text(try Self.encode(item))])
            }
            reload()
            return item
        } catch {
            report(error)
            return nil
        }
    }

    @discardableResult
    func update(id: UUID, text: String) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        do {
            let changed = try database.inTransaction { db -> Bool in
                guard var item = try Self.find(db, id), item.text != text else { return false }
                item.updateText(text, at: dateProvider.now)
                try Self.save(db, item)
                return true
            }
            if changed { reload() }
            return changed
        } catch {
            report(error)
            return false
        }
    }

    @discardableResult
    func delete(id: UUID) -> Bool {
        do {
            let changed = try database.inTransaction { db in
                try db.execute("DELETE FROM captures WHERE id=?", [.text(id.uuidString)]) == 1
            }
            if changed { reload() }
            return changed
        } catch {
            report(error)
            return false
        }
    }

    @discardableResult
    func markConverted(id: UUID, kind: CaptureConversionKind, archive: Bool) -> Bool {
        updateCapture(id) { item in
            let status: CaptureStatus = archive || item.status == .archived ? .archived : .converted
            guard item.status != status || item.convertedKind != kind else { return false }
            item.status = status
            item.convertedKind = kind
            item.updatedAt = dateProvider.now
            return true
        }
    }

    @discardableResult
    func archive(id: UUID) -> Bool {
        updateCapture(id) { item in
            guard item.status != .archived else { return false }
            item.status = .archived
            item.updatedAt = dateProvider.now
            return true
        }
    }

    @discardableResult
    func restore(id: UUID) -> Bool {
        updateCapture(id) { item in
            guard item.status == .archived else { return false }
            // Returning to the inbox always means pending; a converted status with
            // no pending copy would orphan the capture.
            item.status = .pending
            item.updatedAt = dateProvider.now
            return true
        }
    }

    func search(query: String) -> Observable<[CaptureItem]> {
        items.map { $0.filter { $0.matches(query: query) } }.distinctUntilChanged()
    }

    // MARK: - Conversion support

    /// Reads a pending capture inside the caller's transaction. Missing or
    /// already-converted captures throw so the whole transaction rolls back.
    func pendingCaptureInTransaction(id: UUID) throws -> CaptureItem {
        guard let item = try Self.find(database, id), item.status == .pending else {
            throw LocalStoreError.missingRecord
        }
        return item
    }

    /// Writes the conversion outcome inside the caller's transaction, never
    /// publishing until that transaction has committed.
    func markConvertedInTransaction(id: UUID, kind: CaptureConversionKind, archive: Bool, at date: Date) throws {
        guard var item = try Self.find(database, id) else { throw LocalStoreError.missingRecord }
        let status: CaptureStatus = archive || item.status == .archived ? .archived : .converted
        item.status = status
        item.convertedKind = kind
        item.updatedAt = date
        try Self.save(database, item)
    }

    /// Publishes committed state to the items/search streams.
    func notifyChanges() { reload() }

    // MARK: - Internals

    @discardableResult
    private func updateCapture(_ id: UUID, _ change: (inout CaptureItem) -> Bool) -> Bool {
        do {
            let changed = try database.inTransaction { db -> Bool in
                guard var item = try Self.find(db, id), change(&item) else { return false }
                try Self.save(db, item)
                return true
            }
            if changed { reload() }
            return changed
        } catch {
            report(error)
            return false
        }
    }

    /// Reloads from SQLite on every write. A read failure leaves the last known
    /// good snapshot on the stream instead of terminating it.
    private func reload() {
        // A subscriber may edit again while receiving the snapshot. Coalesce
        // concurrent reloads without holding a lock across SQLite or Rx callbacks.
        let shouldStart = lock.withLock {
            if reloading {
                reloadRequested = true
                return false
            }
            reloading = true
            return true
        }
        guard shouldStart else { return }
        while true {
            do {
                changes.onNext(try Self.load(database))
            } catch {
                errors.onNext(error)
                sqliteCaptureLogger.error("Could not read captures: \(error.localizedDescription, privacy: .private)")
            }
            let again = lock.withLock {
                reloading = reloadRequested
                reloadRequested = false
                return reloading
            }
            if !again { return }
        }
    }

    private func report(_ error: Error) {
        errors.onNext(error)
        sqliteCaptureLogger.error("Could not write captures: \(error.localizedDescription, privacy: .private)")
    }

    /// One-time import of a legacy JSON inbox. All items (pending, converted and
    /// archived) move into `captures`; only pending items that the workspace has
    /// not already imported as tasks get a task row, then the active inbox is
    /// retired so a later launch never re-imports deleted items.
    private func importLegacyInboxIfNeeded(_ url: URL?) throws {
        guard let url, FileManager.default.fileExists(atPath: url.path) else { return }
        let data = try Data(contentsOf: url)
        let items = try JSONDecoder().decode([CaptureItem].self, from: data)

        try database.inTransaction { db in
            let hasImportedCaptures = try Self.tableExists(db, "imported_captures")
            for item in items {
                try db.execute("INSERT OR IGNORE INTO captures(id,payload) VALUES (?,?)",
                               [.text(item.id.uuidString), .text(try Self.encode(item))])
                guard item.status == .pending, hasImportedCaptures else { continue }
                guard try db.rows("SELECT id FROM imported_captures WHERE id=?", [.text(item.id.uuidString)]).isEmpty
                else { continue }
                let list = try Self.defaultTaskListID(db)
                let task = LocalTask(
                    collectionId: list, title: item.text, sortOrder: try Self.nextOrder(db, list),
                    sourceCaptureId: item.id, createdAt: item.createdAt, updatedAt: item.updatedAt
                )
                try db.execute("INSERT INTO tasks(id,payload) VALUES (?,?)",
                               [.text(task.id.uuidString), .text(try Self.encode(task))])
                try db.execute("INSERT INTO imported_captures(id) VALUES (?)", [.text(item.id.uuidString)])
            }
        }

        let backup = url.appendingPathExtension("bak")
        if !FileManager.default.fileExists(atPath: backup.path) {
            try data.write(to: backup, options: .withoutOverwriting)
        }
        try FileManager.default.removeItem(at: url)
    }

    private static func load(_ database: LocalDatabase) throws -> [CaptureItem] {
        try database.rows("SELECT payload FROM captures ORDER BY created_at DESC, rowid DESC")
            .map { try decode($0) }
    }

    private static func find(_ database: LocalDatabase, _ id: UUID) throws -> CaptureItem? {
        guard let payload = try database.rows("SELECT payload FROM captures WHERE id=?", [.text(id.uuidString)]).first
        else { return nil }
        return try decode(payload)
    }

    private static func decode<T: Decodable>(_ payload: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(payload.utf8))
    }

    private static func encode<T: Encodable>(_ value: T) throws -> String {
        String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
    }

    private static func save(_ database: LocalDatabase, _ item: CaptureItem) throws {
        guard try database.execute("UPDATE captures SET payload=? WHERE id=?",
                                   [.text(try encode(item)), .text(item.id.uuidString)]) == 1
        else { throw LocalStoreError.missingRecord }
    }

    private static func tableExists(_ database: LocalDatabase, _ name: String) throws -> Bool {
        try !database.rows("SELECT name FROM sqlite_master WHERE type='table' AND name=?", [.text(name)]).isEmpty
    }

    private static func defaultTaskListID(_ database: LocalDatabase) throws -> UUID {
        for payload in try database.rows("SELECT payload FROM collections ORDER BY json_extract(payload,'$.sortOrder'), id") {
            let collection: LocalCollection = try decode(payload)
            if collection.kind == .taskList, collection.isDefault { return collection.id }
        }
        throw LocalStoreError.invalidCollection
    }

    private static func nextOrder(_ database: LocalDatabase, _ list: UUID) throws -> Int {
        let rows = try database.rows(
            "SELECT COALESCE(MAX(json_extract(payload,'$.sortOrder')), -1)+1 FROM tasks WHERE collection_id=?",
            [.text(list.uuidString)]
        )
        return Int(rows[0]) ?? 0
    }
}

private let sqliteCaptureLogger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Margin", category: "Captures")
