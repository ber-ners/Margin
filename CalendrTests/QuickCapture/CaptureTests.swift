import Foundation
import RxSwift
import Testing
@testable import Calendr

struct CaptureTests {
    @Test func detectsLinksAndTagsAndKeepsExplicitTagsWhenEdited() throws {
        let created: Date = .make(year: 2026, month: 12, day: 12, hour: 9, timeZone: .utc)
        let edited: Date = .make(year: 2026, month: 12, day: 12, hour: 10, timeZone: .utc)
        let source = "Café #Work #work #提醒 https://example.com/page#section https://example.com/page#section"
        var item = CaptureItem(text: source, tags: ["#WORK", " Reference "], createdAt: created)

        #expect(item.detectedURLs == [URL(string: "https://example.com/page#section")!])
        #expect(CaptureItem.extractTags(from: source) == ["Work", "提醒"])
        #expect(item.tags == ["WORK", "Reference", "提醒"])
        #expect(item.matches(query: "cafe #reference example.com"))
        #expect(!item.matches(query: "cafe missing"))
        #expect(item.matches(query: " \n"))

        item = try JSONDecoder().decode(CaptureItem.self, from: JSONEncoder().encode(item))
        item.updateText("New #personal https://example.org", at: edited)
        #expect(item.detectedURLs == [URL(string: "https://example.org")!])
        #expect(item.tags == ["WORK", "Reference", "personal"])
        #expect(item.createdAt == created)
        #expect(item.updatedAt == edited)
    }

    @Test func persistsEditsAndStateTransitionsAndUpdatesLiveSearch() throws {
        let fixture = CaptureFixture()
        let store = fixture.store
        var searchResults: [[CaptureItem]] = []
        let search = store.search(query: "#work").subscribe(onNext: { searchResults.append($0) })
        defer { search.dispose() }

        #expect(store.add(text: " \n ") == nil)
        let item = try #require(store.add(text: "  Read #home  "))
        #expect(item.text == "Read #home")
        #expect(store.pendingCount.take(1).lastValue() == 1)

        fixture.dateProvider.now = .make(year: 2026, month: 12, day: 12, hour: 10, timeZone: .utc)
        store.update(id: item.id, text: "Read #Work https://example.com")
        #expect(searchResults.count == 2)
        #expect(searchResults.last?.first?.tags == ["Work"])
        #expect(searchResults.last?.first?.updatedAt == fixture.dateProvider.now)

        store.archive(id: item.id)
        #expect(store.pendingCount.take(1).lastValue() == 0)
        store.restore(id: item.id)
        #expect(store.pendingCount.take(1).lastValue() == 1)
        #expect(store.markConverted(id: item.id, kind: .event, archive: false))

        let reopened = CaptureStore(storageURL: fixture.url, dateProvider: fixture.dateProvider)
        let saved = try #require(reopened.items.take(1).lastValue()?.first)
        #expect(saved.status == .converted)
        #expect(saved.convertedKind == .event)
        #expect(saved.detectedURLs == [URL(string: "https://example.com")!])
        #expect(reopened.pendingCount.take(1).lastValue() == 0)
        reopened.delete(id: item.id)
        #expect(CaptureStore(storageURL: fixture.url, dateProvider: fixture.dateProvider).items.take(1).lastValue() == [])
    }

    @Test func backsUpCorruptionAndStartsWithAnEmptyStore() throws {
        let fixture = CaptureFixture()
        let directory = fixture.url.deletingLastPathComponent()
        let corrupted = Data("{broken".utf8)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try corrupted.write(to: fixture.url)

        let store = fixture.store
        #expect(store.items.take(1).lastValue() == [])
        let backup = directory.appending(path: "inbox.json.corrupt-2026-12-12T09-00-00Z")
        #expect(try Data(contentsOf: backup) == corrupted)
        let item = try #require(store.add(text: "Recovered"))
        #expect(CaptureStore(storageURL: fixture.url, dateProvider: fixture.dateProvider).items.take(1).lastValue() == [item])
    }

    @Test func keepsFailedWritesOutOfObservableState() throws {
        let fixture = CaptureFixture()
        let store = fixture.store
        try FileManager.default.createDirectory(at: fixture.url, withIntermediateDirectories: true)
        #expect(store.add(text: "Cannot write") == nil)
        #expect(store.items.take(1).lastValue() == [])

        try FileManager.default.removeItem(at: fixture.url)
        #expect(store.add(text: "Write recovered") != nil)
        #expect(store.pendingCount.take(1).lastValue() == 1)
    }

    @Test func convertsAnEventWithTitleNotesAndDetectedURLOnSubscription() throws {
        let fixture = CaptureFixture()
        let bag = DisposeBag()
        let item = try #require(fixture.store.add(text: "Read https://example.com\nAgenda\nhttps://example.org"))
        let end: Date = .make(year: 2026, month: 12, day: 12, hour: 10, timeZone: .utc)
        var args: CreateEventArgs?
        fixture.service.spyCreateEventObservable.subscribe(onNext: { args = $0 }).disposed(by: bag)

        let write = fixture.converter.convertToEvent(
            id: item.id, calendarId: "events", start: fixture.dateProvider.now, end: end, isAllDay: false
        )
        #expect(args == nil)
        #expect(fixture.store.pendingCount.take(1).lastValue() == 1)
        write.subscribe().disposed(by: bag)

        #expect(args?.title == "Read https://example.com")
        #expect(args?.notes == "Agenda\nhttps://example.org\nhttps://example.com")
        #expect(args?.url == URL(string: "https://example.com"))
        #expect(args?.calendar == "events")
        #expect(args?.end == end)
        #expect(args?.timeZone == .utc)
        let archived = fixture.store.items.take(1).lastValue()?.first
        #expect(archived?.status == .archived)
        #expect(archived?.convertedKind == .event)
    }

    @Test func leavesCapturePendingOnReminderFailureAndFinishesAfterObserverDisposes() throws {
        let fixture = CaptureFixture()
        let item = try #require(fixture.store.add(text: "Call office\nUse the direct line"))
        let write = fixture.converter.convertToReminder(id: item.id, calendarId: "tasks", date: fixture.dateProvider.now, isAllDay: true)
        fixture.service.reminderResult = .error(CocoaError(.userCancelled))
        var receivedError: Error?
        let failed = write.subscribe(onError: { receivedError = $0 })
        defer { failed.dispose() }
        #expect((receivedError as? CocoaError)?.code == .userCancelled)
        #expect(fixture.store.pendingItems.take(1).lastValue() == [item])

        let result = PublishSubject<Never>()
        fixture.service.reminderResult = result.asCompletable()
        let abandoned = write.subscribe()
        abandoned.dispose()
        let duplicate = write.subscribe(onError: { receivedError = $0 })
        defer { duplicate.dispose() }
        #expect(receivedError as? CaptureConversionError == .conversionInProgress)
        #expect(fixture.service.reminderWrites == 2)
        #expect(fixture.service.reminderArgs?.title == "Call office")
        #expect(fixture.service.reminderArgs?.notes == "Use the direct line")
        result.onCompleted()
        #expect(fixture.store.items.take(1).lastValue()?.first?.convertedKind == .reminder)
        #expect(fixture.store.pendingCount.take(1).lastValue() == 0)
    }

    @Test func retriesInboxWriteWithoutCreatingAnotherSystemItem() throws {
        let fixture = CaptureFixture()
        let item = try #require(fixture.store.add(text: "Read paper"))
        let write = fixture.converter.convertToReminder(id: item.id, calendarId: "tasks", date: fixture.dateProvider.now, isAllDay: false)
        try FileManager.default.removeItem(at: fixture.url)
        try FileManager.default.createDirectory(at: fixture.url, withIntermediateDirectories: true)

        var receivedError: Error?
        let failed = write.subscribe(onError: { receivedError = $0 })
        defer { failed.dispose() }
        #expect(receivedError as? CaptureConversionError == .inboxUpdateFailed)
        #expect(fixture.store.pendingItems.take(1).lastValue() == [item])
        #expect(fixture.service.reminderWrites == 1)

        try FileManager.default.removeItem(at: fixture.url)
        var completed = false
        let retry = write.subscribe(onCompleted: { completed = true })
        defer { retry.dispose() }
        #expect(completed)
        #expect(fixture.service.reminderWrites == 1)
        #expect(fixture.store.items.take(1).lastValue()?.first?.status == .archived)
    }

    @Test func detectedURLsAllowOnlySafeSchemes() {
        #expect(CaptureLink.isSafe(URL(string: "https://example.com/path")!))
        #expect(CaptureLink.isSafe(URL(string: "http://example.com")!))
        #expect(CaptureLink.isSafe(URL(string: "mailto:someone@example.com")!))
        #expect(!CaptureLink.isSafe(URL(string: "file:///etc/passwd")!))
        #expect(!CaptureLink.isSafe(URL(string: "ftp://example.com/file")!))
        #expect(!CaptureLink.isSafe(URL(string: "/relative/path")!))

        let text = "Read https://example.com/path, not file:///etc/passwd"
        let item = CaptureItem(text: text, createdAt: .make(year: 2026, month: 12, day: 12, hour: 9, timeZone: .utc))
        #expect(CaptureItem.extractURLs(from: text) == [URL(string: "https://example.com/path")!])
        #expect(item.detectedURLs == [URL(string: "https://example.com/path")!])
    }

    @Test func extractMetadataMatchesSinglePassAndFastPathsPlainText() {
        let plain = CaptureItem.extractMetadata(from: "Buy milk and eggs tomorrow")
        #expect(plain.urls.isEmpty)
        #expect(plain.tags.isEmpty)

        let rich = "Check https://example.com/a#frag #Focus #focus"
        let extracted = CaptureItem.extractMetadata(from: rich)
        #expect(extracted.urls == CaptureItem.extractURLs(from: rich))
        #expect(extracted.tags == CaptureItem.extractTags(from: rich))
        #expect(extracted.tags == ["Focus"])
    }
}

private final class CaptureFixture {
    private let root = FileManager.default.temporaryDirectory.appending(path: "CaptureTests-\(UUID().uuidString)")
    lazy var url = root.appending(path: "Margin/inbox.json")
    let dateProvider = MockDateProvider(
        calendar: .gregorian.with(timeZone: .utc).with(locale: Locale(identifier: "en_US")),
        now: .make(year: 2026, month: 12, day: 12, hour: 9, timeZone: .utc)
    )
    let service = CaptureCalendarService()
    lazy var store = CaptureStore(storageURL: url, dateProvider: dateProvider)
    lazy var converter = CaptureConverter(calendarService: service, store: store, dateProvider: dateProvider)

    deinit { try? FileManager.default.removeItem(at: root) }
}

private final class CaptureCalendarService: MockCalendarServiceProvider {
    var reminderResult = Completable.empty()
    private(set) var reminderWrites = 0
    private(set) var reminderArgs: CreateReminderArgs?

    override func createReminder(title: String, calendar: String, date: Date?, isAllDay: Bool, notes: String?) -> Completable {
        reminderWrites += 1
        reminderArgs = (title, calendar, date, isAllDay, notes)
        return reminderResult
    }
}
