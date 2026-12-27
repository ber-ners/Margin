import Foundation
import OSLog
import RxSwift

protocol CaptureStoring: AnyObject {
    var storageURL: URL { get }
    var items: Observable<[CaptureItem]> { get }
    var pendingItems: Observable<[CaptureItem]> { get }
    var pendingCount: Observable<Int> { get }
    /// Failed writes surface here so callers can report them instead of losing them silently.
    /// The default keeps existing conformers (including test doubles) source-compatible.
    var persistenceErrors: Observable<Error> { get }

    @discardableResult func add(text: String) -> CaptureItem?
    @discardableResult func update(id: UUID, text: String) -> Bool
    @discardableResult func delete(id: UUID) -> Bool
    @discardableResult func markConverted(id: UUID, kind: CaptureConversionKind, archive: Bool) -> Bool
    @discardableResult func archive(id: UUID) -> Bool
    @discardableResult func restore(id: UUID) -> Bool
    func search(query: String) -> Observable<[CaptureItem]>
}

extension CaptureStoring {
    var persistenceErrors: Observable<Error> { .empty() }
}

final class CaptureStore: CaptureStoring {
    let storageURL: URL
    private let dateProvider: DateProviding
    private let lock = NSLock()
    private let changes: BehaviorSubject<[CaptureItem]>
    private let errors = PublishSubject<Error>()
    private var canWrite: Bool
    private var currentItems: [CaptureItem]
    private var queuedChanges: [[CaptureItem]] = []
    private var isPublishing = false

    init(storageURL: URL = CaptureStore.defaultStorageURL, dateProvider: DateProviding) {
        self.storageURL = storageURL
        self.dateProvider = dateProvider
        let savedItems = loadCaptures(from: storageURL, now: dateProvider.now)
        canWrite = savedItems != nil
        currentItems = savedItems ?? []
        changes = BehaviorSubject(value: currentItems)
    }

    static var defaultStorageURL: URL {
        BuildConfig.dataRootURL.appending(path: "inbox.json")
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
        return mutate { items in
            let item = CaptureItem(text: text, createdAt: dateProvider.now)
            items.insert(item, at: 0)
            return item
        }
    }

    @discardableResult
    func update(id: UUID, text: String) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        return update(id: id) { item in
            guard item.text != text else { return }
            item.updateText(text, at: dateProvider.now)
        }
    }

    @discardableResult
    func delete(id: UUID) -> Bool {
        mutate { items in
            guard let index = items.firstIndex(where: { $0.id == id }) else { return nil }
            items.remove(at: index)
            return true
        } ?? false
    }

    @discardableResult
    func markConverted(id: UUID, kind: CaptureConversionKind, archive: Bool) -> Bool {
        update(id: id) { item in
            let status: CaptureStatus = archive || item.status == .archived ? .archived : .converted
            guard item.status != status || item.convertedKind != kind else { return }
            item.status = status
            item.convertedKind = kind
            item.updatedAt = dateProvider.now
        }
    }

    @discardableResult
    func archive(id: UUID) -> Bool {
        update(id: id) { item in
            guard item.status != .archived else { return }
            item.status = .archived
            item.updatedAt = dateProvider.now
        }
    }

    @discardableResult
    func restore(id: UUID) -> Bool {
        update(id: id) { item in
            guard item.status == .archived else { return }
            // Returning to the inbox always means pending; a `.converted` status
            // with no pending copy would orphan the capture.
            item.status = .pending
            item.updatedAt = dateProvider.now
        }
    }

    func search(query: String) -> Observable<[CaptureItem]> {
        items.map { $0.filter { $0.matches(query: query) } }.distinctUntilChanged()
    }

    @discardableResult
    private func update(id: UUID, _ updateItem: (inout CaptureItem) -> Void) -> Bool {
        mutate { items in
            guard let index = items.firstIndex(where: { $0.id == id }) else { return nil }
            updateItem(&items[index])
            return true
        } ?? false
    }

    /// A transient read failure at init must not permanently freeze the store.
    private func recoverLoadIfNeeded() {
        _ = lock.withLock { () -> [CaptureItem]? in
            guard !canWrite else { return nil }
            guard let items = loadCaptures(from: storageURL, now: dateProvider.now) else { return nil }
            currentItems = items
            canWrite = true
            return items
        }
    }

    @discardableResult
    private func mutate<Result>(_ change: (inout [CaptureItem]) -> Result?) -> Result? {
        recoverLoadIfNeeded()
        let (result, shouldPublish): (Result?, Bool) = lock.withLock {
            var updated = currentItems
            guard let result = change(&updated) else { return (nil, false) }
            guard updated != currentItems else { return (result, false) }
            guard canWrite else { return (nil, false) }
            do {
                try writeSecureJSON(JSONEncoder().encode(updated), to: storageURL)
            } catch {
                captureLogger.error("Could not save Inbox: \(error.localizedDescription, privacy: .private)")
                errors.onNext(error)
                return (nil, false)
            }
            currentItems = updated
            queuedChanges.append(updated)
            guard !isPublishing else { return (result, false) }
            isPublishing = true
            return (result, true)
        }
        if shouldPublish { publishChanges() }
        return result
    }

    // Serialize notifications while allowing observers to perform another store mutation.
    private func publishChanges() {
        while let next = lock.withLock({ () -> [CaptureItem]? in
            guard !queuedChanges.isEmpty else {
                isPublishing = false
                return nil
            }
            return queuedChanges.removeFirst()
        }) {
            changes.onNext(next)
        }
    }
}

private let captureLogger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Margin", category: "Inbox")

/// Inbox files hold user text and links, so they are created privately (0600) and swapped atomically.
func writeSecureJSON(_ data: Data, to url: URL) throws {
    let dir = url.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let tmp = dir.appendingPathComponent(".\(url.lastPathComponent)-\(UUID().uuidString).tmp")
    let fd = open(tmp.path, O_WRONLY | O_CREAT | O_EXCL, mode_t(0o600))
    guard fd >= 0 else {
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    defer { _ = unlink(tmp.path) }
    try handle.write(contentsOf: data)
    try handle.synchronize()
    try handle.close()
    guard rename(tmp.path, url.path) == 0 else {
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}

private func loadCaptures(from url: URL, now: Date) -> [CaptureItem]? {
    let data: Data
    do {
        data = try Data(contentsOf: url)
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
        return []
    } catch {
        captureLogger.error("Could not read Inbox: \(error.localizedDescription, privacy: .private)")
        return nil
    }

    do {
        return try JSONDecoder().decode([CaptureItem].self, from: data)
    } catch {
        let timestamp = now.ISO8601Format().replacingOccurrences(of: ":", with: "-")
        let filename = "\(url.lastPathComponent).corrupt-\(timestamp)"
        let directory = url.deletingLastPathComponent()
        let backup = directory.appending(path: filename)
        let destination = FileManager.default.fileExists(atPath: backup.path)
            ? directory.appending(path: "\(filename)-\(UUID().uuidString)")
            : backup
        do {
            try FileManager.default.moveItem(at: url, to: destination)
            return []
        } catch {
            captureLogger.error("Could not back up the corrupt Inbox: \(error.localizedDescription, privacy: .private)")
            return nil
        }
    }
}
