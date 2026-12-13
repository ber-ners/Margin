import Foundation
import RxSwift
import Testing
@testable import Calendr

struct CaptureEdgeCasesTests {

    @Test func recoversFromInvalidUTF8InboxBacksUpAndWritesCleanJSON() throws {
        let fixture = CaptureEdgeCaseFixture()
        let directory = fixture.url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let invalid = Data([0xFF, 0xFE, 0x7B, 0x22, 0x00])
        try invalid.write(to: fixture.url)

        let store = fixture.store
        #expect(store.items.take(1).lastValue() == [])

        let backups = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter { $0.hasPrefix("inbox.json.corrupt-") }
        #expect(backups == ["inbox.json.corrupt-2026-12-12T09-00-00Z"])
        let backupName = try #require(backups.first)
        #expect(try Data(contentsOf: directory.appending(path: backupName)) == invalid)
        #expect(!FileManager.default.fileExists(atPath: fixture.url.path))

        let item = try #require(store.add(text: "Fresh start #clean"))
        let saved = try Data(contentsOf: fixture.url)
        #expect(try JSONDecoder().decode([CaptureItem].self, from: saved) == [item])
        #expect(CaptureStore(storageURL: fixture.url, dateProvider: fixture.dateProvider).items.take(1).lastValue() == [item])
    }

    @Test func createsMissingNestedParentDirectoryBeforeFirstWrite() throws {
        let fixture = CaptureEdgeCaseFixture()
        let nested = fixture.root.appending(path: "Application Support/Margin/inbox.json")
        #expect(!FileManager.default.fileExists(atPath: nested.deletingLastPathComponent().path))

        let store = CaptureStore(storageURL: nested, dateProvider: fixture.dateProvider)
        #expect(store.add(text: "Nested capture") != nil)
        #expect(FileManager.default.fileExists(atPath: nested.deletingLastPathComponent().path))
        let saved = try Data(contentsOf: nested)
        #expect(try JSONDecoder().decode([CaptureItem].self, from: saved).map(\.text) == ["Nested capture"])
        #expect(CaptureStore(storageURL: nested, dateProvider: fixture.dateProvider).pendingCount.take(1).lastValue() == 1)
    }

    @Test func preservesExactItemStateAcrossStoreReloadsThroughFullLifecycle() throws {
        let fixture = CaptureEdgeCaseFixture()
        let store = fixture.store
        func reopened() -> CaptureStore {
            CaptureStore(storageURL: fixture.url, dateProvider: fixture.dateProvider)
        }
        func current() -> [CaptureItem] {
            store.items.take(1).lastValue() ?? []
        }

        let added = try #require(store.add(text: "Draft #Alpha https://a.example.com"))
        #expect(reopened().items.take(1).lastValue() == [added])

        fixture.dateProvider.now = fixture.laterDate
        store.update(id: added.id, text: "Draft #Beta https://b.example.org/path")
        let edited = try #require(current().first)
        #expect(edited.tags == ["Beta"])
        #expect(edited.detectedURLs == [URL(string: "https://b.example.org/path")!])
        #expect(edited.updatedAt == fixture.laterDate)
        #expect(reopened().items.take(1).lastValue() == [edited])

        store.archive(id: added.id)
        let archived = try #require(current().first)
        #expect(archived.status == .archived)
        #expect(reopened().items.take(1).lastValue() == [archived])

        store.restore(id: added.id)
        let restored = try #require(current().first)
        #expect(restored.status == .pending)
        #expect(restored.convertedKind == nil)
        #expect(reopened().items.take(1).lastValue() == [restored])

        store.delete(id: added.id)
        #expect(current() == [])
        #expect(reopened().items.take(1).lastValue() == [])
        #expect(try JSONDecoder().decode([CaptureItem].self, from: Data(contentsOf: fixture.url)) == [])
    }

    @Test func extractsUniqueURLsAndTrimsTrailingPunctuation() {
        let text = "Read https://a.example/1 and https://a.example/1 plus (https://b.example/2). Finish https://c.example/3!"
        #expect(CaptureItem.extractURLs(from: text) == [
            URL(string: "https://a.example/1")!,
            URL(string: "https://b.example/2")!,
            URL(string: "https://c.example/3")!
        ])
    }

    @Test func extractsTagsWithCaseInsensitiveDedupAndIgnoresURLFragments() {
        #expect(
            CaptureItem.extractTags(from: "Review #Alpha #alpha #ALPHA #beta-notes https://example.com/#section")
                == ["Alpha", "beta-notes"]
        )
        #expect(CaptureItem.extractTags(from: "mail#notatag #real #REAL") == ["real"])
        #expect(CaptureItem.extractTags(from: "https://example.com/page#section #page") == ["page"])
    }

    @Test func searchReactsToAddEditAndArchiveAcrossTextTagsAndURLs() throws {
        let fixture = CaptureEdgeCaseFixture()
        let store = fixture.store
        var results: [[CaptureItem]] = []
        var tagResults: [[CaptureItem]] = []
        let subscription = store.search(query: "Design EXAMPLE.org").subscribe(onNext: { results.append($0) })
        let tagSubscription = store.search(query: "#design").subscribe(onNext: { tagResults.append($0) })
        defer {
            subscription.dispose()
            tagSubscription.dispose()
        }
        #expect(results == [[]])
        #expect(tagResults == [[]])

        let added = try #require(store.add(text: "Spec #Design https://example.org/one"))
        #expect(results.count == 2)
        #expect(results.last == [added])
        #expect(tagResults.last == [added])

        fixture.dateProvider.now = fixture.laterDate
        store.update(id: added.id, text: "Spec #Design https://example.org/two")
        let edited = try #require(store.items.take(1).lastValue()?.first)
        #expect(results.count == 3)
        #expect(results.last == [edited])
        #expect(edited.detectedURLs == [URL(string: "https://example.org/two")!])

        store.archive(id: added.id)
        let archived = try #require(store.items.take(1).lastValue()?.first)
        #expect(results.count == 4)
        #expect(results.last == [archived])
        #expect(archived.status == .archived)

        _ = store.add(text: "Unrelated #personal https://elsewhere.net")
        #expect(results.count == 4)
    }

    @Test func addCapturePublishesPendingInboxState() throws {
        let fixture = InboxDashboardFixture()
        fixture.subscribe()
        #expect(fixture.latest?.inbox == .empty)

        let item = try #require(fixture.viewModel.addCapture(text: "Collect #idea https://example.net/note"))
        fixture.sync()

        #expect(fixture.latest?.inbox.pendingCount == 1)
        #expect(fixture.latest?.inbox.pendingItems == [item])
        #expect(fixture.latest?.inbox.archivedItems == [])
    }

    @Test func convertsCaptureToReminderWithExactArgumentsAndArchivesIt() throws {
        let fixture = InboxDashboardFixture()
        fixture.subscribe()
        let item = try #require(fixture.viewModel.addCapture(text: "Call office\nUse the direct line #urgent"))
        fixture.sync()

        fixture.viewModel.convertCaptureToReminder(
            id: item.id, calendarId: fixture.list.id, date: fixture.dateProvider.now, isAllDay: true
        )
        .subscribe()
        .disposed(by: fixture.bag)
        fixture.sync()

        let reminder = try #require(fixture.service.reminderArgs.first)
        #expect(reminder.title == "Call office")
        #expect(reminder.notes == "Use the direct line #urgent")
        #expect(reminder.calendar == fixture.list.id)
        #expect(reminder.date == fixture.dateProvider.now)
        #expect(reminder.isAllDay == true)
        #expect(fixture.service.reminderArgs.count == 1)
        #expect(fixture.latest?.inbox.pendingCount == 0)
        #expect(fixture.latest?.inbox.pendingItems == [])
        #expect(fixture.latest?.inbox.archivedItems.first?.status == .archived)
        #expect(fixture.latest?.inbox.archivedItems.first?.convertedKind == .reminder)
    }

    @Test func convertsCaptureToEventWithExactTitleNotesURLAndArchivesIt() throws {
        let fixture = InboxDashboardFixture()
        fixture.subscribe()
        let item = try #require(
            fixture.viewModel.addCapture(text: "Review https://example.com/spec\nDetails #followup\nhttps://example.org/agenda")
        )
        fixture.sync()
        let start: Date = .make(year: 2026, month: 12, day: 12, hour: 14, timeZone: .utc)
        let end: Date = .make(year: 2026, month: 12, day: 12, hour: 15, timeZone: .utc)

        fixture.viewModel.convertCaptureToEvent(
            id: item.id, calendarId: fixture.list.id, start: start, end: end, isAllDay: false
        )
        .subscribe()
        .disposed(by: fixture.bag)
        fixture.sync()

        #expect(fixture.service.eventArgs.count == 1)
        let args = try #require(fixture.service.eventArgs.first)
        #expect(args.title == "Review https://example.com/spec")
        #expect(args.notes == "Details #followup\nhttps://example.org/agenda\nhttps://example.com/spec")
        #expect(args.url == URL(string: "https://example.com/spec"))
        #expect(args.calendar == fixture.list.id)
        #expect(args.start == start)
        #expect(args.end == end)
        #expect(args.isAllDay == false)
        #expect(args.location == nil)
        #expect(args.alertOffset == nil)
        #expect(args.timeZone == .utc)
        #expect(fixture.latest?.inbox.pendingCount == 0)
        #expect(fixture.latest?.inbox.archivedItems.first?.convertedKind == .event)
    }

    @Test func failedEventKitWriteKeepsCapturePendingInInbox() throws {
        let fixture = InboxDashboardFixture()
        fixture.subscribe()
        let item = try #require(fixture.viewModel.addCapture(text: "Book tickets\nConfirmation pending"))
        fixture.sync()

        fixture.service.reminderResult = .error(CocoaError(.userCancelled))
        var receivedError: Error?
        fixture.viewModel.convertCaptureToReminder(
            id: item.id, calendarId: fixture.list.id, date: fixture.dateProvider.now, isAllDay: false
        )
        .subscribe(onError: { receivedError = $0 })
        .disposed(by: fixture.bag)
        fixture.sync()

        #expect((receivedError as? CocoaError)?.code == .userCancelled)
        #expect(fixture.latest?.inbox.pendingCount == 1)
        #expect(fixture.latest?.inbox.pendingItems == [item])
        #expect(fixture.latest?.inbox.archivedItems == [])
        #expect(fixture.store.items.take(1).lastValue()?.first?.status == .pending)
    }

    @Test func storeMutationReturnsFalseWhenDiskWriteFails() throws {
        let fixture = CaptureEdgeCaseFixture()
        let store = fixture.store
        let item = try #require(store.add(text: "Persist me"))
        let dir = fixture.url.deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path) }

        #expect(store.add(text: "Blocked") == nil)
        #expect(!store.update(id: item.id, text: "Edited"))
        #expect(!store.archive(id: item.id))
        #expect(!store.delete(id: item.id))
        #expect(!store.markConverted(id: item.id, kind: .reminder, archive: true))
        #expect(store.items.take(1).lastValue() == [item])
    }

    @Test func durableConversionReceiptPreventsDuplicateEventKitSaveAcrossRestarts() throws {
        let fixture = InboxDashboardFixture()
        let item = try #require(fixture.store.add(text: "Follow up with Alex"))

        let failingStore = FailingInboxUpdateStore(wrapping: fixture.store)
        let firstConverter = CaptureConverter(
            calendarService: fixture.service, store: failingStore, dateProvider: fixture.dateProvider
        )
        var firstError: Error?
        firstConverter.convertToReminder(
            id: item.id, calendarId: fixture.list.id, date: fixture.dateProvider.now, isAllDay: true
        )
        .subscribe(onError: { firstError = $0 })
        .disposed(by: fixture.bag)

        #expect(firstError as? CaptureConversionError == .inboxUpdateFailed)
        #expect(fixture.service.reminderArgs.count == 1)

        // Simulate app restart with a fresh CaptureConverter pointing at the same storage directory.
        let restartedConverter = CaptureConverter(
            calendarService: fixture.service, store: fixture.store, dateProvider: fixture.dateProvider
        )
        var completed = false
        restartedConverter.convertToReminder(
            id: item.id, calendarId: fixture.list.id, date: fixture.dateProvider.now, isAllDay: true
        )
        .subscribe(onCompleted: { completed = true })
        .disposed(by: fixture.bag)

        #expect(completed)
        #expect(fixture.service.reminderArgs.count == 1)
        #expect(fixture.store.items.take(1).lastValue()?.first?.status == .archived)
        #expect(fixture.store.items.take(1).lastValue()?.first?.convertedKind == .reminder)
    }

    @Test func corruptConversionReceiptIsBackedUpAndDoesNotBrickConversion() throws {
        let fixture = InboxDashboardFixture()
        let item = try #require(fixture.store.add(text: "Follow up with Alex"))
        let receiptURL = fixture.inboxURL.deletingLastPathComponent().appending(path: "pending-conversions.json")
        let directory = receiptURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("{broken".utf8).write(to: receiptURL)

        let converter = CaptureConverter(
            calendarService: fixture.service, store: fixture.store, dateProvider: fixture.dateProvider
        )
        var completed = false
        converter.convertToReminder(
            id: item.id, calendarId: fixture.list.id, date: fixture.dateProvider.now, isAllDay: true
        )
        .subscribe(onCompleted: { completed = true })
        .disposed(by: fixture.bag)

        #expect(completed)
        #expect(fixture.service.reminderArgs.count == 1)
        let backups = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter { $0.hasPrefix("pending-conversions.json.corrupt-") }
        #expect(backups.count == 1)
        #expect(fixture.store.items.take(1).lastValue()?.first?.status == .archived)
    }

    @Test func staleUnsavedReceiptAllowsAFreshSave() throws {
        let fixture = InboxDashboardFixture()
        let item = try #require(fixture.store.add(text: "Retry after crash"))
        let receiptURL = fixture.inboxURL.deletingLastPathComponent().appending(path: "pending-conversions.json")
        let directory = receiptURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Legacy receipt without `startedAt` must be treated as abandoned.
        let receipt = "{\"\(item.id.uuidString)\":{\"kind\":\"reminder\",\"archive\":true,\"saved\":false}}"
        try Data(receipt.utf8).write(to: receiptURL)

        let converter = CaptureConverter(
            calendarService: fixture.service, store: fixture.store, dateProvider: fixture.dateProvider
        )
        var completed = false
        converter.convertToReminder(
            id: item.id, calendarId: fixture.list.id, date: fixture.dateProvider.now, isAllDay: false
        )
        .subscribe(onCompleted: { completed = true })
        .disposed(by: fixture.bag)

        #expect(completed)
        #expect(fixture.service.reminderArgs.count == 1)
        #expect(fixture.store.items.take(1).lastValue()?.first?.status == .archived)
    }
}

private final class CaptureEdgeCaseFixture {
    let root = FileManager.default.temporaryDirectory.appending(path: "CaptureEdgeCases-\(UUID().uuidString)")
    let dateProvider = MockDateProvider(
        calendar: .gregorian.with(timeZone: .utc).with(locale: Locale(identifier: "en_US")),
        now: .make(year: 2026, month: 12, day: 12, hour: 9, timeZone: .utc)
    )
    let laterDate: Date = .make(year: 2026, month: 12, day: 12, hour: 11, timeZone: .utc)
    var url: URL { root.appending(path: "Margin/inbox.json") }
    lazy var store = CaptureStore(storageURL: url, dateProvider: dateProvider)

    deinit { try? FileManager.default.removeItem(at: root) }
}

private final class InboxDashboardFixture {
    let list = CalendarModel.make(id: "inbox-enabled")
    let root = FileManager.default.temporaryDirectory.appending(path: "EdgeDockInboxEdgeCases-\(UUID().uuidString)")
    var inboxURL: URL { root.appending(path: "Margin/inbox.json") }
    let dateProvider: MockDateProvider
    let storage = MockLocalStorageProvider()
    let enabledCalendarIDs = BehaviorSubject(value: ["inbox-enabled"])
    let service: InboxCalendarService
    let workspace: MockWorkspaceServiceProvider
    let scheduler: HistoricalScheduler
    let refreshScheduler: HistoricalScheduler
    let store: CaptureStore
    let converter: CaptureConverter
    let viewModel: EdgeDockViewModel
    let bag = DisposeBag()

    private(set) var latest: EdgeDockDashboardSnapshot?

    init() {
        let now: Date = .make(year: 2026, month: 12, day: 12, hour: 9, timeZone: .utc)
        let calendar = Calendar.gregorian.with(locale: Locale(identifier: "en_US")).with(timeZone: .utc)
        dateProvider = MockDateProvider(calendar: calendar, now: now)
        service = InboxCalendarService(calendars: [list], dateProvider: dateProvider)
        workspace = MockWorkspaceServiceProvider(localStorage: storage, dateProvider: dateProvider)
        scheduler = HistoricalScheduler(initialClock: now)
        refreshScheduler = HistoricalScheduler(initialClock: now)
        registerDefaultPrefs(in: storage, calendar: calendar, preferredLocalizations: ["en"])

        let settings = SettingsViewModel(
            autoLauncher: MockAutoLauncher(),
            autoUpdater: MockAutoUpdater(),
            dateProvider: dateProvider,
            workspace: workspace,
            localStorage: storage,
            notificationCenter: NotificationCenter(),
            scheduler: scheduler
        )
        let url = root.appending(path: "Margin/inbox.json")
        store = CaptureStore(storageURL: url, dateProvider: dateProvider)
        converter = CaptureConverter(calendarService: service, store: store, dateProvider: dateProvider)
        viewModel = EdgeDockViewModel(
            calendarService: service,
            dateProvider: dateProvider,
            settings: settings,
            enabledCalendarIDs: enabledCalendarIDs.asObservable(),
            workspace: workspace,
            scheduler: scheduler,
            refreshScheduler: refreshScheduler,
            captureStore: store,
            captureConverter: converter
        )
    }

    func subscribe() {
        viewModel.snapshot.subscribe(onNext: { [weak self] in self?.latest = $0 }).disposed(by: bag)
        sync()
    }

    func sync() {
        scheduler.advanceTo(scheduler.clock)
    }

    deinit { try? FileManager.default.removeItem(at: root) }
}

private final class InboxCalendarService: MockCalendarServiceProvider {
    var reminderResult: Completable = .empty()
    var eventResult: Completable = .empty()
    private(set) var reminderArgs: [CreateReminderArgs] = []
    private(set) var eventArgs: [CreateEventArgs] = []

    override func createReminder(title: String, calendar: String, date: Date?, isAllDay: Bool, notes: String?) -> Completable {
        reminderArgs.append((title, calendar, date, isAllDay, notes))
        return reminderResult
    }

    override func createEvent(
        title: String,
        calendar: String,
        start: Date,
        end: Date,
        isAllDay: Bool,
        location: String?,
        url: URL?,
        notes: String?,
        alertOffset: TimeInterval?,
        timeZone: TimeZone
    ) -> Completable {
        eventArgs.append((title, calendar, start, end, isAllDay, location, url, notes, alertOffset, timeZone))
        return eventResult
    }
}

private final class FailingInboxUpdateStore: CaptureStoring {
    private let wrapped: CaptureStore

    init(wrapping wrapped: CaptureStore) {
        self.wrapped = wrapped
    }

    var storageURL: URL { wrapped.storageURL }
    var items: Observable<[CaptureItem]> { wrapped.items }
    var pendingItems: Observable<[CaptureItem]> { wrapped.pendingItems }
    var pendingCount: Observable<Int> { wrapped.pendingCount }

    func add(text: String) -> CaptureItem? { wrapped.add(text: text) }
    func update(id: UUID, text: String) -> Bool { wrapped.update(id: id, text: text) }
    func delete(id: UUID) -> Bool { wrapped.delete(id: id) }
    func markConverted(id: UUID, kind: CaptureConversionKind, archive: Bool) -> Bool { false }
    func archive(id: UUID) -> Bool { wrapped.archive(id: id) }
    func restore(id: UUID) -> Bool { wrapped.restore(id: id) }
    func search(query: String) -> Observable<[CaptureItem]> { wrapped.search(query: query) }
}
