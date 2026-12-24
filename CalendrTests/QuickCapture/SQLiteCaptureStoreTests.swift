import Foundation
import RxSwift
import Testing
@testable import Calendr

struct SQLiteCaptureStoreTests {
    @Test func crudPersistsAcrossReopenOfTheSameSQLiteFile() throws {
        let fixture = SQLiteCaptureFixture()
        let store = fixture.makeStore()
        #expect(store.add(text: " \n ") == nil)

        let first = try #require(store.add(text: "First #one"))
        fixture.dateProvider.now = fixture.laterDate
        let second = try #require(store.add(text: "Second #two https://example.com"))
        #expect(store.items.take(1).lastValue()?.map(\.id) == [second.id, first.id])
        #expect(store.update(id: first.id, text: "First edited #two"))
        #expect(store.archive(id: first.id))
        #expect(store.pendingItems.take(1).lastValue()?.map(\.id) == [second.id])
        #expect(store.pendingCount.take(1).lastValue() == 1)

        let reopenedStore = SQLiteCaptureStore(
            database: try LocalDatabase(url: fixture.databaseURL), dateProvider: fixture.dateProvider
        )
        let saved = try #require(reopenedStore.items.take(1).lastValue())
        #expect(saved.count == 2)
        let archived = try #require(saved.first { $0.id == first.id })
        #expect(archived.status == .archived)
        #expect(archived.text == "First edited #two")
        #expect(archived.createdAt == first.createdAt)
        #expect(archived.updatedAt == fixture.laterDate)
        #expect(reopenedStore.delete(id: second.id))

        let finalStore = SQLiteCaptureStore(
            database: try LocalDatabase(url: fixture.databaseURL), dateProvider: fixture.dateProvider
        )
        #expect(finalStore.items.take(1).lastValue()?.map(\.id) == [first.id])
    }

    @Test func searchPendingArchiveRestoreAndConvertedSemanticsFollowTheInboxContract() throws {
        let fixture = SQLiteCaptureFixture()
        let store = fixture.makeStore()
        var results: [[CaptureItem]] = []
        let subscription = store.search(query: "#design").subscribe(onNext: { results.append($0) })
        defer { subscription.dispose() }
        #expect(results == [[]])

        let item = try #require(store.add(text: "Draft #Design https://example.org"))
        #expect(results.last == [item])
        #expect(store.pendingCount.take(1).lastValue() == 1)

        #expect(store.markConverted(id: item.id, kind: .event, archive: false))
        #expect(store.pendingCount.take(1).lastValue() == 0)
        #expect(store.items.take(1).lastValue()?.first?.status == .converted)
        #expect(store.items.take(1).lastValue()?.first?.convertedKind == .event)
        #expect(!store.restore(id: item.id))

        #expect(store.archive(id: item.id))
        #expect(store.items.take(1).lastValue()?.first?.status == .archived)
        #expect(store.restore(id: item.id))
        #expect(store.items.take(1).lastValue()?.first?.status == .pending)
        // Restore matches CaptureStore: it returns the item to pending but keeps
        // the conversion kind recorded on it.
        #expect(store.items.take(1).lastValue()?.first?.convertedKind == .event)
        #expect(store.pendingCount.take(1).lastValue() == 1)
        #expect(results.last?.first?.status == .pending)
    }

    @Test func unreadableLegacyInboxLeavesSQLiteVisibleAndReportsStartupFailure() throws {
        let fixture = SQLiteCaptureFixture()
        let item = try #require(fixture.makeStore().add(text: "Already saved"))
        let invalid = Data("invalid inbox".utf8)
        try invalid.write(to: fixture.inboxURL)
        let reopened = fixture.makeStore(legacy: true)
        #expect(reopened.items.take(1).lastValue() == [item])
        #expect(reopened.persistenceErrors.take(1).lastValue() != nil)
        #expect(try Data(contentsOf: fixture.inboxURL) == invalid)
    }

    @Test func compoundEditsOnlyPublishOneCommittedInbox() throws {
        let fixture = SQLiteCaptureFixture()
        let store = fixture.makeStore()
        var snapshots: [[String]] = []
        let token = store.items.subscribe(onNext: { snapshots.append($0.map(\.text)) })
        defer { token.dispose() }
        let id = try fixture.database.inTransaction { _ in
            let item = try #require(store.add(text: "Draft"))
            #expect(store.update(id: item.id, text: "Saved"))
            #expect(snapshots == [[]])
            return item.id
        }
        #expect(snapshots == [[], ["Saved"]])
        #expect(throws: LocalStoreError.unsupportedEdit) {
            try fixture.database.inTransaction { _ in
                #expect(store.delete(id: id))
                throw LocalStoreError.unsupportedEdit
            }
        }
        #expect(snapshots == [[], ["Saved"]])
        #expect(store.items.take(1).lastValue()?.first?.id == id)
    }

    @Test func subscriberEditsPublishInOrderWithoutRecursiveDelivery() throws {
        let fixture = SQLiteCaptureFixture()
        let store = fixture.makeStore()
        var values: [String] = []
        let subscription = store.items.skip(1).subscribe(onNext: { items in
            guard let item = items.first else { return }
            values.append(item.text)
            if item.text == "First" {
                _ = store.update(id: item.id, text: "Second")
                values.append("returned")
            }
        })
        defer { subscription.dispose() }
        _ = try #require(store.add(text: "First"))
        #expect(values == ["First", "returned", "Second"])
    }

    @Test func importsLegacyInboxOnceBacksItUpAndNeverResurrectsDeletedCaptures() throws {
        let fixture = SQLiteCaptureFixture()
        let now = fixture.dateProvider.now
        let pending = CaptureItem(id: UUID(), text: "Legacy pending", createdAt: now)
        let converted = CaptureItem(
            id: UUID(), text: "Legacy converted", status: .converted, convertedKind: .event,
            createdAt: now.addingTimeInterval(1)
        )
        let archived = CaptureItem(
            id: UUID(), text: "Legacy archived", status: .archived, createdAt: now.addingTimeInterval(2)
        )
        let original = try JSONEncoder().encode([pending, converted, archived])
        try FileManager.default.createDirectory(at: fixture.inboxURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try original.write(to: fixture.inboxURL)

        let workspace = fixture.makeWorkspaceStore()
        let store = fixture.makeStore(legacy: true)
        #expect(store.items.take(1).lastValue()?.map(\.id) == [archived.id, converted.id, pending.id])
        #expect(store.pendingItems.take(1).lastValue()?.map(\.id) == [pending.id])
        #expect(try Data(contentsOf: fixture.backupURL) == original)
        #expect(!FileManager.default.fileExists(atPath: fixture.inboxURL.path))
        let initialTasks = try workspace.all(LocalTask.self)
        #expect(initialTasks.count == 1)
        #expect(initialTasks.first?.sourceCaptureId == pending.id)
        #expect(initialTasks.first?.title == "Legacy pending")
        #expect(initialTasks.first?.createdAt == pending.createdAt)

        // A reintroduced legacy inbox must neither duplicate tasks already
        // imported nor overwrite the original backup.
        try original.write(to: fixture.inboxURL)
        _ = fixture.makeStore(legacy: true)
        #expect(try workspace.all(LocalTask.self).count == 1)
        #expect(try Data(contentsOf: fixture.backupURL) == original)

        #expect(store.delete(id: pending.id))
        let relaunched = fixture.makeStore(legacy: true)
        #expect(relaunched.items.take(1).lastValue()?.map(\.id) == [archived.id, converted.id])
        #expect(try workspace.all(LocalTask.self).count == 1)
    }

    @Test func convertingALegacyCaptureReusesItsEditedTask() async throws {
        let fixture = SQLiteCaptureFixture()
        let now = fixture.dateProvider.now
        let item = CaptureItem(text: "Imported", createdAt: now)
        try FileManager.default.createDirectory(at: fixture.inboxURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode([item]).write(to: fixture.inboxURL)
        let workspace = fixture.makeWorkspaceStore()
        let store = fixture.makeStore(legacy: true)
        var task = try #require(try workspace.taskFromCapture(item.id))
        task.title = "Updated"
        try workspace.updateTask(task)
        let converter = fixture.makeConverter(store: store, workspace: workspace)
        try await converter.convertToReminder(id: item.id, calendarId: task.collectionId.uuidString,
                                              date: now, isAllDay: true).value
        #expect(try workspace.all(LocalTask.self).count == 1)
        let saved = try workspace.record(LocalTask.self, task.id)
        #expect(saved.title == "Updated")
        #expect(saved.dueDate == now)
        #expect(store.pendingCount.take(1).lastValue() == 0)
    }

    @Test func convertsToLocalTaskAndLocalEventWithCaptureStatusCommittedTogether() throws {
        let fixture = SQLiteCaptureFixture()
        let store = fixture.makeStore()
        let workspace = fixture.makeWorkspaceStore()
        let converter = fixture.makeConverter(store: store, workspace: workspace)
        let bag = DisposeBag()
        let listID = try fixture.defaultCollectionID(kind: .taskList)

        let reminder = try #require(store.add(text: "Call office\nUse the direct line"))
        var reminderCompleted = false
        converter.convertToReminder(
            id: reminder.id, calendarId: listID.uuidString, date: fixture.dateProvider.now, isAllDay: true
        )
        .subscribe(onCompleted: { reminderCompleted = true })
        .disposed(by: bag)
        #expect(reminderCompleted)

        let tasks = try workspace.all(LocalTask.self)
        #expect(tasks.count == 1)
        #expect(tasks.first?.sourceCaptureId == reminder.id)
        #expect(tasks.first?.collectionId == listID)
        #expect(tasks.first?.title == "Call office")
        #expect(tasks.first?.notes == "Use the direct line")
        #expect(tasks.first?.dueDate == fixture.dateProvider.now)
        #expect(tasks.first?.isAllDayDue == true)

        let calendarID = try fixture.defaultCollectionID(kind: .calendar)
        let event = try #require(store.add(text: "Review\nhttps://example.com/spec"))
        let start: Date = .make(year: 2026, month: 12, day: 12, hour: 14, timeZone: .utc)
        let end = start.addingTimeInterval(3600)
        var eventCompleted = false
        converter.convertToEvent(
            id: event.id, calendarId: calendarID.uuidString, start: start, end: end, isAllDay: false
        )
        .subscribe(onCompleted: { eventCompleted = true })
        .disposed(by: bag)
        #expect(eventCompleted)

        let events = try workspace.all(LocalEvent.self)
        #expect(events.count == 1)
        #expect(events.first?.collectionId == calendarID)
        #expect(events.first?.title == "Review")
        #expect(events.first?.url == URL(string: "https://example.com/spec"))
        #expect(events.first?.startDate == start)
        #expect(events.first?.endDate == end)

        let captures = try #require(store.items.take(1).lastValue())
        #expect(captures.count == 2)
        #expect(captures.allSatisfy { $0.status == .archived })
        #expect(captures.allSatisfy { $0.convertedKind != nil })
        let receipt = fixture.databaseURL.deletingLastPathComponent().appending(path: "pending-conversions.json")
        #expect(!FileManager.default.fileExists(atPath: receipt.path))
    }

    @Test func midTransactionFailuresRollBackTargetAndKeepCapturePending() throws {
        let fixture = SQLiteCaptureFixture()
        let store = fixture.makeStore()
        let workspace = fixture.makeWorkspaceStore()
        let converter = fixture.makeConverter(store: store, workspace: workspace)
        let bag = DisposeBag()
        let item = try #require(store.add(text: "Rollback me"))
        let listID = try fixture.defaultCollectionID(kind: .taskList)

        var invalidError: Error?
        converter.convertToReminder(
            id: item.id, calendarId: UUID().uuidString, date: fixture.dateProvider.now, isAllDay: false
        )
        .subscribe(onError: { invalidError = $0 })
        .disposed(by: bag)
        #expect(invalidError as? LocalStoreError == .invalidCollection)
        #expect(try workspace.all(LocalTask.self).isEmpty)
        #expect(store.items.take(1).lastValue()?.first?.status == .pending)
        #expect(store.items.take(1).lastValue()?.first?.convertedKind == nil)

        var missingError: Error?
        converter.convertToReminder(
            id: UUID(), calendarId: listID.uuidString, date: fixture.dateProvider.now, isAllDay: false
        )
        .subscribe(onError: { missingError = $0 })
        .disposed(by: bag)
        #expect(missingError as? LocalStoreError == .missingRecord)
        #expect(try workspace.all(LocalTask.self).isEmpty)
        #expect(store.items.take(1).lastValue()?.first?.status == .pending)

        var wrongKindError: Error?
        converter.convertToEvent(
            id: item.id, calendarId: listID.uuidString,
            start: fixture.dateProvider.now, end: fixture.dateProvider.now.addingTimeInterval(3600), isAllDay: false
        )
        .subscribe(onError: { wrongKindError = $0 })
        .disposed(by: bag)
        #expect(wrongKindError as? LocalStoreError == .invalidCollection)
        #expect(try workspace.all(LocalEvent.self).isEmpty)
        #expect(store.items.take(1).lastValue()?.first?.status == .pending)
    }

    @Test func readFailureKeepsLastKnownGoodSnapshotAndSurfacesTheError() throws {
        let fixture = SQLiteCaptureFixture()
        let store = fixture.makeStore()
        let bag = DisposeBag()
        let item = try #require(store.add(text: "Keep me"))
        var errors: [Error] = []
        store.persistenceErrors.subscribe(onNext: { errors.append($0) }).disposed(by: bag)

        // Valid JSON and generated columns keep the CHECK satisfied, but the
        // payload no longer decodes into a CaptureItem.
        let brokenPayload = "{\"id\":\"\(item.id.uuidString)\",\"status\":\"pending\",\"createdAt\":0}"
        try fixture.database.execute("UPDATE captures SET payload=? WHERE id=?",
                                     [.text(brokenPayload), .text(item.id.uuidString)])
        _ = store.add(text: "Another")

        #expect(store.items.take(1).lastValue() == [item])
        #expect(!errors.isEmpty)
    }
}

private final class SQLiteCaptureFixture {
    let root = FileManager.default.temporaryDirectory.appending(path: "SQLiteCaptureTests-\(UUID().uuidString)")
    let dateProvider: MockDateProvider
    let laterDate: Date
    let service = MockCalendarServiceProvider()

    lazy var databaseURL = root.appending(path: "Margin/margin.sqlite")
    lazy var inboxURL = root.appending(path: "Margin/inbox.json")
    lazy var backupURL = root.appending(path: "Margin/inbox.json.bak")
    lazy var database = try! LocalDatabase(url: databaseURL)

    init() {
        let calendar = Calendar.gregorian.with(locale: Locale(identifier: "en_US")).with(timeZone: .utc)
        dateProvider = MockDateProvider(
            calendar: calendar, now: .make(year: 2026, month: 12, day: 12, hour: 9, timeZone: .utc)
        )
        laterDate = .make(year: 2026, month: 12, day: 12, hour: 11, timeZone: .utc)
    }

    func makeStore(legacy: Bool = false) -> SQLiteCaptureStore {
        SQLiteCaptureStore(
            database: database, legacyInboxURL: legacy ? inboxURL : nil, dateProvider: dateProvider
        )
    }

    func makeWorkspaceStore() -> LocalWorkspaceStore {
        try! LocalWorkspaceStore(database: database, now: { self.dateProvider.now })
    }

    func makeConverter(store: SQLiteCaptureStore, workspace: LocalWorkspaceStore) -> CaptureConverter {
        CaptureConverter(
            calendarService: service, sqliteCaptureStore: store, localWorkspaceStore: workspace,
            dateProvider: dateProvider
        )
    }

    func defaultCollectionID(kind: LocalCollectionKind) throws -> UUID {
        let workspace = makeWorkspaceStore()
        let collection = try workspace.collectionSnapshot().first { $0.kind == kind && $0.isDefault }
        return try #require(collection).id
    }

    deinit { try? FileManager.default.removeItem(at: root) }
}
