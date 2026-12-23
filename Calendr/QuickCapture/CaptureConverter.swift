import Foundation
import OSLog
import RxSwift

protocol CaptureConverting: AnyObject {
    func convertToReminder(id: UUID, calendarId: String, date: Date, isAllDay: Bool, archive: Bool) -> Completable
    func convertToEvent(id: UUID, calendarId: String, start: Date, end: Date, isAllDay: Bool, archive: Bool) -> Completable
}

enum CaptureConversionError: LocalizedError, Equatable {
    case captureUnavailable
    case conversionInProgress
    case inboxUpdateFailed
    case receiptUnavailable

    var errorDescription: String? {
        switch self {
        case .captureUnavailable: Strings.InboxConversion.captureUnavailable
        case .conversionInProgress: Strings.InboxConversion.inProgress
        case .inboxUpdateFailed: Strings.InboxConversion.updateFailed
        case .receiptUnavailable: Strings.Inbox.saveFailed
        }
    }
}

final class CaptureConverter: CaptureConverting {
    private struct Conversion: Codable {
        let kind: CaptureConversionKind
        let archive: Bool
        var saved = false
        /// Absent in older receipts; used to age out an interrupted save.
        var startedAt: Date?
    }

    /// A receipt older than this is treated as an abandoned save, not a live lock.
    private static let staleReceiptInterval: TimeInterval = 60 * 60

    private static let receiptLock = NSLock()
    private let calendarService: CalendarServiceProviding
    private let store: CaptureStoring
    private let dateProvider: DateProviding
    private let receiptURL: URL
    /// When present, conversions run atomically against the shared SQLite database
    /// instead of the receipt-backed calendar service path.
    private let sqliteCaptureStore: SQLiteCaptureStore?
    private let localWorkspaceStore: LocalWorkspaceStore?
    private let lock = NSLock()
    private var inFlight = Set<UUID>()
    private var savedConversions: [UUID: Conversion] = [:]

    init(calendarService: CalendarServiceProviding, store: CaptureStoring, dateProvider: DateProviding) {
        self.calendarService = calendarService
        self.store = store
        self.dateProvider = dateProvider
        self.sqliteCaptureStore = nil
        self.localWorkspaceStore = nil
        receiptURL = store.storageURL.deletingLastPathComponent().appending(path: "pending-conversions.json")
    }

    /// SQLite path: the target record and the capture status change commit in one
    /// `LocalDatabase` transaction, so a failure rolls back both together.
    init(
        calendarService: CalendarServiceProviding,
        store: CaptureStoring,
        dateProvider: DateProviding,
        localWorkspaceStore: LocalWorkspaceStore,
        sqliteCaptureStore: SQLiteCaptureStore
    ) {
        self.calendarService = calendarService
        self.store = store
        self.dateProvider = dateProvider
        self.localWorkspaceStore = localWorkspaceStore
        self.sqliteCaptureStore = sqliteCaptureStore
        receiptURL = store.storageURL.deletingLastPathComponent().appending(path: "pending-conversions.json")
    }

    convenience init(
        calendarService: CalendarServiceProviding,
        sqliteCaptureStore: SQLiteCaptureStore,
        localWorkspaceStore: LocalWorkspaceStore,
        dateProvider: DateProviding
    ) {
        self.init(
            calendarService: calendarService, store: sqliteCaptureStore, dateProvider: dateProvider,
            localWorkspaceStore: localWorkspaceStore, sqliteCaptureStore: sqliteCaptureStore
        )
    }

    func convertToReminder(id: UUID, calendarId: String, date: Date, isAllDay: Bool, archive: Bool = true) -> Completable {
        if let sqliteCaptureStore, let localWorkspaceStore {
            return convertSQLite(id: id, kind: .reminder, archive: archive) { [dateProvider] item in
                let list = try Self.collection(
                    in: localWorkspaceStore.database, id: calendarId, kind: .taskList
                )
                if var imported = try localWorkspaceStore.taskFromCapture(item.id) {
                    if imported.collectionId != list {
                        imported.sortOrder = try Self.nextTaskOrder(in: localWorkspaceStore.database, list: list)
                        imported.collectionId = list
                    }
                    imported.dueDate = date
                    imported.isAllDayDue = isAllDay
                    imported.updatedAt = dateProvider.now
                    try localWorkspaceStore.save(imported)
                    return
                }
                let (title, notes) = conversionContent(for: item)
                let task = LocalTask(
                    collectionId: list, title: title, notes: notes, dueDate: date, isAllDayDue: isAllDay,
                    sortOrder: try Self.nextTaskOrder(in: localWorkspaceStore.database, list: list),
                    sourceCaptureId: item.id, createdAt: dateProvider.now, updatedAt: dateProvider.now
                )
                try Self.insert(localWorkspaceStore.database, task, id: task.id, into: "tasks")
            }
        }
        return convert(id: id, conversion: .init(kind: .reminder, archive: archive)) { [calendarService] _, title, notes in
            calendarService.createReminder(title: title, calendar: calendarId, date: date, isAllDay: isAllDay, notes: notes)
        }
    }

    func convertToEvent(
        id: UUID, calendarId: String, start: Date, end: Date, isAllDay: Bool, archive: Bool = true
    ) -> Completable {
        if let sqliteCaptureStore, let localWorkspaceStore {
            return convertSQLite(id: id, kind: .event, archive: archive) { [dateProvider] item in
                let calendar = try Self.collection(
                    in: localWorkspaceStore.database, id: calendarId, kind: .calendar
                )
                let (title, notes) = conversionContent(for: item)
                let event = LocalEvent(
                    collectionId: calendar, title: title, startDate: start, endDate: end, isAllDay: isAllDay,
                    location: nil, url: item.detectedURLs.first, notes: notes, alertOffset: nil,
                    timeZoneIdentifier: dateProvider.calendar.timeZone.identifier,
                    createdAt: dateProvider.now, updatedAt: dateProvider.now
                )
                try Self.insert(localWorkspaceStore.database, event, id: event.id, into: "events")
            }
        }
        return convert(id: id, conversion: .init(kind: .event, archive: archive)) { [calendarService, dateProvider] item, title, notes in
            calendarService.createEvent(
                title: title,
                calendar: calendarId,
                start: start,
                end: end,
                isAllDay: isAllDay,
                location: nil,
                url: item.detectedURLs.first,
                notes: notes,
                alertOffset: nil,
                timeZone: dateProvider.calendar.timeZone
            )
        }
    }

    private func convert(
        id: UUID,
        conversion: Conversion,
        save: @escaping (CaptureItem, String, String?) -> Completable
    ) -> Completable {
        Completable.create { [self] observer in
            guard lock.withLock({ inFlight.insert(id).inserted }) else {
                observer(.error(CaptureConversionError.conversionInProgress))
                return Disposables.create()
            }
            var conversion = conversion
            conversion.startedAt = dateProvider.now

            var isFinished = false
            func finish(_ event: CompletableEvent) {
                let shouldFinish = lock.withLock { () -> Bool in
                    guard !isFinished else { return false }
                    isFinished = true
                    inFlight.remove(id)
                    return true
                }
                guard shouldFinish else { return }
                observer(event)
            }

            func updateInbox(_ conversion: Conversion) {
                let updated = store.markConverted(id: id, kind: conversion.kind, archive: conversion.archive)
                if updated { _ = setReceipt(nil, for: id) }
                lock.withLock { savedConversions[id] = updated ? nil : conversion }
                finish(updated ? .completed : .error(CaptureConversionError.inboxUpdateFailed))
            }

            if let previousConversion = lock.withLock({ savedConversions[id] }) {
                updateInbox(previousConversion)
                return Disposables.create()
            }

            _ = store.items.take(1).asSingle().flatMapCompletable { items in
                let item = items.first { $0.id == id && $0.status == .pending }
                let previous: Conversion?
                do {
                    previous = try self.beginConversion(id: id, conversion: conversion, canSave: item != nil)
                } catch {
                    finish(.error(error))
                    return .empty()
                }

                if let previous {
                    if previous.saved {
                        updateInbox(previous)
                    } else {
                        // A previous process may have quit during the EventKit save.
                        finish(.error(CaptureConversionError.conversionInProgress))
                    }
                    return .empty()
                }
                guard let item else {
                    finish(.error(CaptureConversionError.captureUnavailable))
                    return .empty()
                }

                let (title, notes) = conversionContent(for: item)
                return save(item, title, notes)
                    .do(onError: { error in
                        _ = self.setReceipt(nil, for: id)
                        finish(.error(error))
                    }, onCompleted: {
                        var saved = conversion
                        saved.saved = true
                        _ = self.setReceipt(saved, for: id)
                        updateInbox(saved)
                    })
            }
            .subscribe(onError: { [finish] error in finish(.error(error)) })

            // The system save can commit after the caller has stopped observing.
            return Disposables.create()
        }
    }

    /// Inserts the target record and updates the capture in a single database
    /// transaction. Any failure (invalid collection, missing capture, constraint
    /// violation) rolls back both; streams are notified only after commit and no
    /// pending-conversions receipt is written on this path.
    private func convertSQLite(
        id: UUID,
        kind: CaptureConversionKind,
        archive: Bool,
        prepare: @escaping (CaptureItem) throws -> Void
    ) -> Completable {
        Completable.deferred { [self] in
            guard lock.withLock({ inFlight.insert(id).inserted }) else {
                return .error(CaptureConversionError.conversionInProgress)
            }
            do {
                guard let sqliteCaptureStore, let localWorkspaceStore else {
                    throw CaptureConversionError.captureUnavailable
                }
                // One narrow transaction owns the capture status and the target
                // record, so subscribers only re-query the affected data family.
                let targetChange: WorkspaceChange
                switch kind {
                case .reminder: targetChange = .tasks
                case .event: targetChange = .events
                }
                try localWorkspaceStore.mutate(changes: [.captures, targetChange]) {
                    let item = try sqliteCaptureStore.pendingCaptureInTransaction(id: id)
                    try prepare(item)
                    try sqliteCaptureStore.markConvertedInTransaction(
                        id: id, kind: kind, archive: archive, at: dateProvider.now
                    )
                }
                sqliteCaptureStore.notifyChanges()
                lock.withLock { inFlight.remove(id) }
                return .empty()
            } catch {
                lock.withLock { inFlight.remove(id) }
                return .error(error)
            }
        }
    }

    private static func collection(in database: LocalDatabase, id: String, kind: LocalCollectionKind) throws -> UUID {
        guard let uuid = UUID(uuidString: id) else { throw LocalStoreError.invalidCollection }
        let rows = try database.rows("SELECT payload FROM collections WHERE id=?", [.text(uuid.uuidString)])
        guard let payload = rows.first else { throw LocalStoreError.invalidCollection }
        let collection = try JSONDecoder().decode(LocalCollection.self, from: Data(payload.utf8))
        guard collection.kind == kind else { throw LocalStoreError.invalidCollection }
        return collection.id
    }

    private static func nextTaskOrder(in database: LocalDatabase, list: UUID) throws -> Int {
        let rows = try database.rows(
            "SELECT COALESCE(MAX(json_extract(payload,'$.sortOrder')), -1)+1 FROM tasks WHERE collection_id=?",
            [.text(list.uuidString)]
        )
        return Int(rows[0]) ?? 0
    }

    private static func insert<T: Encodable>(_ database: LocalDatabase, _ value: T, id: UUID, into table: String) throws {
        let payload = String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
        try database.execute("INSERT INTO \(table)(id,payload) VALUES (?,?)", [.text(id.uuidString), .text(payload)])
    }

    private func beginConversion(id: UUID, conversion: Conversion, canSave: Bool) throws -> Conversion? {
        try Self.receiptLock.withLock {
            do {
                var receipts = try loadReceipts()
                if let previous = receipts[id] {
                    let isStale = !previous.saved && (previous.startedAt.map {
                        dateProvider.now.timeIntervalSince($0) >= Self.staleReceiptInterval
                    } ?? true)
                    guard isStale else { return previous }
                    // A crashed or abandoned save must not lock the capture forever.
                    receipts[id] = nil
                    if canSave {
                        receipts[id] = conversion
                        try writeReceipts(receipts)
                    }
                    return nil
                }
                if canSave {
                    receipts[id] = conversion
                    try writeReceipts(receipts)
                }
                return nil
            } catch {
                receiptLogger.error("Could not prepare Inbox conversion receipt: \(error.localizedDescription, privacy: .private)")
                throw CaptureConversionError.receiptUnavailable
            }
        }
    }

    @discardableResult
    private func setReceipt(_ conversion: Conversion?, for id: UUID) -> Bool {
        Self.receiptLock.withLock {
            do {
                var receipts = try loadReceipts()
                receipts[id] = conversion
                try writeReceipts(receipts)
                return true
            } catch {
                receiptLogger.error("Could not update Inbox conversion receipt: \(error.localizedDescription, privacy: .private)")
                return false
            }
        }
    }

    private func loadReceipts() throws -> [UUID: Conversion] {
        let data: Data
        do {
            data = try Data(contentsOf: receiptURL)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return [:]
        }
        do {
            return try JSONDecoder().decode([UUID: Conversion].self, from: data)
        } catch {
            // A corrupt receipt must not brick conversions forever. Back it up and reset.
            let timestamp = dateProvider.now.ISO8601Format().replacingOccurrences(of: ":", with: "-")
            let directory = receiptURL.deletingLastPathComponent()
            let base = directory.appending(path: "\(receiptURL.lastPathComponent).corrupt-\(timestamp)")
            let destination = FileManager.default.fileExists(atPath: base.path)
                ? directory.appending(path: "\(base.lastPathComponent)-\(UUID().uuidString)")
                : base
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: receiptURL, to: destination)
            } catch {
                receiptLogger.error("Could not back up a corrupt conversion receipt: \(error.localizedDescription, privacy: .private)")
            }
            return [:]
        }
    }

    private func writeReceipts(_ receipts: [UUID: Conversion]) throws {
        try writeSecureJSON(JSONEncoder().encode(receipts), to: receiptURL)
    }
}

private let receiptLogger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Margin", category: "InboxConversion")

private func conversionContent(for item: CaptureItem) -> (title: String, notes: String?) {
    let text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
    let lines = text.split(maxSplits: 1, whereSeparator: \.isNewline)
    let title = lines.first.map { $0.trimmingCharacters(in: .whitespaces) } ?? text
    let body = lines.dropFirst().first.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
    let bodyURLs = Set(CaptureItem.extractURLs(from: body))
    let links = item.detectedURLs.filter { !bodyURLs.contains($0) }.map(\.absoluteString)
    let notes = ([body] + links).filter { !$0.isEmpty }.joined(separator: "\n")
    return (title, notes.isEmpty ? nil : notes)
}
