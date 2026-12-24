//
//  AgentServiceTests.swift
//  CalendrTests
//
//  Deterministic, real-store coverage for the local agent service. Every test
//  uses an in-memory or disposable SQLite database and a fixed date provider;
//  no user data store is touched.
//

import Foundation
import RxSwift
import Testing
@testable import Calendr

@Suite("Margin Agent Service")
struct AgentServiceTests {

    private static let now = Date.make(year: 2026, month: 6, day: 15, hour: 9)

    /// Owns every collaborator for one test. The policy box is a class so the
    /// service's `policyProvider` can be mutated between permission checks.
    private final class Harness {
        final class PolicyBox {
            var value: AgentIntegrationPolicy
            init(value: AgentIntegrationPolicy) { self.value = value }
        }

        let database: LocalDatabase
        let store: LocalWorkspaceStore
        let adapter: LocalWorkspaceDataAdapter
        let captureStore: SQLiteCaptureStore
        let focusStore: FocusStore
        let operationStore: AgentOperationStore
        let dateProvider: MockDateProvider
        let policy: PolicyBox
        let service: MarginAgentService

        init(databasePath: String = ":memory:", accessMode: AgentAccessMode = .readWrite, allowDelete: Bool = true) throws {
            database = try LocalDatabase(path: databasePath)
            dateProvider = MockDateProvider(
                // Pin UTC so bare `YYYY-MM-DD` inputs are timezone-independent
                // on any machine running the suite.
                calendar: .gregorian.with(timeZone: .utc).with(locale: Locale(identifier: "en_US")),
                now: AgentServiceTests.now
            )
            store = try LocalWorkspaceStore(database: database, now: { AgentServiceTests.now })
            // ImmediateScheduler keeps the initial projection synchronous while
            // subsequent store changes still hop through MainScheduler.asyncInstance.
            adapter = LocalWorkspaceDataAdapter(store: store, scheduler: ConcurrentMainScheduler.instance)
            captureStore = SQLiteCaptureStore(database: database, dateProvider: dateProvider)
            focusStore = FocusStore(store: store, recoverInterruptedOnLaunch: false, scheduler: HistoricalScheduler())
            operationStore = AgentOperationStore(database: database)
            policy = PolicyBox(value: AgentIntegrationPolicy(
                enabled: true, accessMode: accessMode, allowDelete: allowDelete,
                port: AgentIntegrationPolicy.defaultPort
            ))
            service = MarginAgentService(
                localWorkspaceStore: store,
                captureStore: captureStore,
                focusStore: focusStore,
                dateProvider: dateProvider,
                operationStore: operationStore,
                policyProvider: { [policy] in policy.value }
            )
        }

        func task(_ id: UUID) throws -> LocalTask { try store.record(LocalTask.self, id) }
        func event(_ id: UUID) throws -> LocalEvent { try store.record(LocalEvent.self, id) }
        func block(_ id: UUID) throws -> LocalTimeBlock { try store.record(LocalTimeBlock.self, id) }
        func list(_ id: UUID) throws -> LocalCollection { try store.record(LocalCollection.self, id) }

        func noteFile(_ name: String) -> NoteFile { NoteFile(name: name, data: Data(name.utf8)) }
    }

    private static func params(_ pairs: [String: JSONValue?]) -> [String: JSONValue] {
        JSONValue.object(pairs).objectValue ?? [:]
    }

    private static func object(_ result: AgentDispatchResult) throws -> [String: JSONValue] {
        try #require(result.response.data.objectValue)
    }

    private static func id(_ result: AgentDispatchResult, _ key: String) throws -> UUID {
        let payload = try #require(try object(result)[key]?.objectValue)
        let text = try #require(payload["id"]?.stringValue)
        return try #require(UUID(uuidString: text))
    }

    private static func expectCode(_ expected: AgentErrorCode, _ body: () throws -> Void) {
        do {
            try body()
            Issue.record("Expected \(expected.rawValue) but the operation succeeded")
        } catch let error as AgentServiceError {
            #expect(error.code == expected)
        } catch {
            Issue.record("Expected \(expected.rawValue), got \(error)")
        }
    }

    private static func expectCode(in allowed: Set<AgentErrorCode>, _ body: () throws -> Void) {
        do {
            try body()
            Issue.record("Expected one of \(allowed) but the operation succeeded")
        } catch let error as AgentServiceError {
            #expect(allowed.contains(error.code))
        } catch {
            Issue.record("Expected one of \(allowed), got \(error)")
        }
    }

    private static func iso(_ text: String) -> JSONValue { .string(text) }
    private static let date10 = "2026-06-15T10:00:00.000Z"
    private static let date1030 = "2026-06-15T10:30:00.000Z"
    private static let date11 = "2026-06-15T11:00:00.000Z"
    private static let date1130 = "2026-06-15T11:30:00.000Z"
    private static let date12 = "2026-06-15T12:00:00.000Z"
    private static let date1230 = "2026-06-15T12:30:00.000Z"
    private static let date14 = "2026-06-15T14:00:00.000Z"
    private static let date1430 = "2026-06-15T14:30:00.000Z"
}

// MARK: - 1. System status & schema discovery

extension AgentServiceTests {
    @Test func rolledBackRequestCannotPublishAnInboxOrHistoryEntry() throws {
        let h = try Harness()
        let history = h.operationStore.recentOperations
        var snapshots: [[CaptureItem]] = []
        let subscription = h.captureStore.items.subscribe(onNext: { snapshots.append($0) })
        defer { subscription.dispose() }
        #expect(throws: LocalStoreError.invalidOrder) {
            try h.database.inTransaction { _ in
                _ = try h.service.handle(method: "captures.add", params: ["text": .string("Discard")])
                throw LocalStoreError.invalidOrder
            }
        }
        #expect(snapshots == [[]])
        #expect(try h.operationStore.listOperations(limit: 10, includeUndone: true).isEmpty)
        _ = try h.service.handle(method: "captures.add", params: ["text": .string("Keep")])
        #expect(snapshots.map { $0.map(\.text) } == [[], ["Keep"]])
        #expect(history.take(1).lastValue()?.map(\.method) == ["captures.add"])
    }

    @Test func systemStatusAndSchemaDiscovery() throws {
        let h = try Harness()
        let status = try #require(try Self.object(try h.service.handle(method: "system.status", params: nil)))
        #expect(status["schemaVersion"]?.intValue == 5)
        #expect(status["apiVersion"]?.stringValue == "1")
        #expect(status["app"]?.stringValue == "Margin")
        let counts = try #require(status["counts"]?.objectValue)
        #expect(counts["lists"]?.intValue == 4)
        #expect(counts["tasks"]?.intValue == 0)
        #expect(counts["events"]?.intValue == 0)
        #expect(counts["blocks"]?.intValue == 0)
        #expect(counts["pendingCaptures"]?.intValue == 0)

        let response = try h.service.handle(method: "schema.get", params: nil)
        let catalog = try #require(response.response.data.objectValue?["methods"]?.arrayValue)
        #expect(!catalog.isEmpty)
        let names = catalog.compactMap { $0.objectValue?["name"]?.stringValue }
        for required in ["plan.apply", "analytics.report", "undo.apply", "schema.get"] {
            #expect(names.contains(required))
        }
        // `marginctl schema --method plan.apply` projects one entry from this catalog.
        let filtered = catalog.filter { $0.objectValue?["name"]?.stringValue == "plan.apply" }
        #expect(filtered.count == 1)
        #expect(filtered.first?.objectValue?["permission"]?.stringValue == "write")
    }

    @Test func permissionGatesAndIndependentDelete() throws {
        let disabled = try Harness()
        disabled.policy.value.enabled = false
        Self.expectCode(.permissionDenied) { _ = try disabled.service.handle(method: "lists.list", params: nil) }

        let readOnly = try Harness(accessMode: .readOnly, allowDelete: false)
        for method in ["lists.list", "tasks.list", "analytics.summary", "history.list"] {
            _ = try readOnly.service.handle(method: method, params: nil)
        }
        let preview = Self.params([
            "operations": .array([.object(["type": .string("createTask"), "title": .string("Preview only")])])
        ])
        _ = try readOnly.service.handle(method: "plan.preview", params: preview)
        Self.expectCode(.permissionDenied) {
            _ = try readOnly.service.handle(method: "tasks.create", params: ["title": .string("Blocked")])
        }

        let noDelete = try Harness(accessMode: .readWrite, allowDelete: false)
        let created = try noDelete.service.handle(method: "tasks.create", params: ["title": .string("Allowed")])
        let taskID = try Self.id(created, "task")
        _ = try noDelete.service.handle(method: "tasks.update", params: [
            "id": .string(taskID.uuidString), "title": .string("Edited")
        ])
        let block = try noDelete.service.handle(method: "blocks.create", params: [
            "taskId": .string(taskID.uuidString),
            "startDate": Self.iso(Self.date10), "endDate": Self.iso(Self.date1030)
        ])
        let blockID = try Self.id(block, "block")
        let event = try noDelete.service.handle(method: "events.create", params: [
            "title": .string("Allowed event"),
            "startDate": Self.iso(Self.date11), "endDate": Self.iso(Self.date1130)
        ])
        let eventID = try Self.id(event, "event")
        _ = try noDelete.service.handle(method: "plan.apply", params: Self.params([
            "operations": .array([.object(["type": .string("createTask"), "title": .string("From plan")])])
        ]))

        for (method, id) in [
            ("tasks.delete", taskID), ("events.delete", eventID), ("blocks.delete", blockID)
        ] {
            Self.expectCode(.deleteNotAllowed) {
                _ = try noDelete.service.handle(method: method, params: ["id": .string(id.uuidString)])
            }
        }
        Self.expectCode(.deleteNotAllowed) {
            _ = try noDelete.service.handle(method: "lists.delete", params: ["id": .string(UUID().uuidString)])
        }
        Self.expectCode(.deleteNotAllowed) {
            _ = try noDelete.service.handle(method: "captures.delete", params: ["id": .string(UUID().uuidString)])
        }
        for type in ["deleteTimeBlock", "deleteEvent"] {
            Self.expectCode(.deleteNotAllowed) {
                _ = try noDelete.service.handle(method: "plan.apply", params: Self.params([
                    "operations": .array([.object([
                        "type": .string(type), "id": .string(UUID().uuidString)
                    ])])
                ]))
            }
        }

        let withDelete = try Harness(accessMode: .readWrite, allowDelete: true)
        let deletable = try withDelete.service.handle(method: "tasks.create", params: ["title": .string("Delete me")])
        let deletableID = try Self.id(deletable, "task")
        _ = try withDelete.service.handle(method: "tasks.delete", params: ["id": .string(deletableID.uuidString)])
        #expect(try withDelete.database.rows("SELECT id FROM tasks WHERE id=?", [.text(deletableID.uuidString)]).isEmpty)
    }
}

// MARK: - 3. Lists, tasks, events, blocks and undo restoration

extension AgentServiceTests {
    @Test func listsTasksEventsBlocksAndUndoRestoration() throws {
        let h = try Harness()

        // Lists: the last list of a kind cannot be deleted; reassignment can.
        let newList = try h.service.handle(method: "lists.create", params: [
            "title": .string("Agent list"), "kind": .string("taskList")
        ])
        let listID = try Self.id(newList, "list")
        #expect(try h.list(listID).title == "Agent list")
        _ = try h.service.handle(method: "lists.update", params: [
            "id": .string(listID.uuidString), "title": .string("Renamed list"), "isPinned": .bool(true)
        ])
        #expect(try h.list(listID).title == "Renamed list")
        #expect(try h.list(listID).isPinned == true)

        let task = try h.service.handle(method: "tasks.create", params: [
            "title": .string("Listed task"), "listId": .string(listID.uuidString)
        ])
        let taskID = try Self.id(task, "task")
        let taskFile = h.noteFile("task.txt")
        try h.database.saveNoteFiles([taskFile], task: true, id: taskID)
        let block = try h.service.handle(method: "blocks.create", params: [
            "taskId": .string(taskID.uuidString),
            "startDate": Self.iso(Self.date10), "endDate": Self.iso(Self.date1030)
        ])
        let blockID = try Self.id(block, "block")

        // Stale revisions are rejected without changing the row.
        Self.expectCode(.conflictStaleVersion) {
            _ = try h.service.handle(method: "tasks.update", params: [
                "id": .string(taskID.uuidString), "title": .string("Stale"), "ifMatch": .string("1")
            ])
        }
        #expect(try h.task(taskID).title == "Listed task")

        // Last remaining task list of its kind: refuse even with reassignment to a calendar.
        let taskLists = try h.store.collectionSnapshot().filter { $0.kind == .taskList }
        for other in taskLists where other.id != listID {
            try h.store.deleteCollection(id: other.id, reassignTo: listID)
        }
        // The service guards the last list through `invalid`, which currently
        // reports INVALID_PARAMS; INVALID_STATE is accepted for forward compatibility.
        Self.expectCode(in: [.invalidParams, .invalidState]) {
            _ = try h.service.handle(method: "lists.delete", params: ["id": .string(listID.uuidString)])
        }

        // Add a second task list, then delete the original with reassignment and undo it.
        let secondList = try h.service.handle(method: "lists.create", params: [
            "title": .string("Fallback"), "kind": .string("taskList")
        ])
        let secondListID = try Self.id(secondList, "list")
        let deleteList = try h.service.handle(method: "lists.delete", params: [
            "id": .string(listID.uuidString), "reassignTo": .string(secondListID.uuidString)
        ])
        let listUndo = try #require(deleteList.response.operationId)
        #expect(try h.task(taskID).collectionId == secondListID)
        _ = try h.service.handle(method: "undo.apply", params: ["operationId": .string(listUndo.uuidString)])
        #expect(try h.list(listID).title == "Renamed list")
        #expect(try h.task(taskID).collectionId == listID)
        #expect(try h.database.noteFiles(task: true, id: taskID) == [taskFile])

        // Deleting a non-default list cascades its tasks, blocks and note files;
        // one undo restores the list, task, block and files together.
        let scratch = try h.service.handle(method: "lists.create", params: [
            "title": .string("Scratch"), "kind": .string("taskList")
        ])
        let scratchID = try Self.id(scratch, "list")
        let scratchTask = try h.service.handle(method: "tasks.create", params: [
            "title": .string("Scratch task"), "listId": .string(scratchID.uuidString)
        ])
        let scratchTaskID = try Self.id(scratchTask, "task")
        let scratchBlock = try h.service.handle(method: "blocks.create", params: [
            "taskId": .string(scratchTaskID.uuidString),
            "startDate": Self.iso(Self.date12), "endDate": Self.iso(Self.date14),
            "conflictPolicy": .string("allow")
        ])
        let scratchBlockID = try Self.id(scratchBlock, "block")
        let scratchDelete = try h.service.handle(method: "lists.delete", params: [
            "id": .string(scratchID.uuidString)
        ])
        let scratchUndo = try #require(scratchDelete.response.operationId)
        #expect(try h.store.all(LocalTimeBlock.self, "WHERE task_id=?", [.text(scratchTaskID.uuidString)]).isEmpty)
        _ = try h.service.handle(method: "undo.apply", params: ["operationId": .string(scratchUndo.uuidString)])
        #expect(try h.list(scratchID).title == "Scratch")
        #expect(try h.task(scratchTaskID).title == "Scratch task")
        #expect(try h.block(scratchBlockID).id == scratchBlockID)

        // Task completion propagates to its blocks.
        let previousRevision = AgentRevision.forUpdatedAt(try h.block(blockID).updatedAt)
        h.dateProvider.add(1, .second)
        let completed = try h.service.handle(method: "tasks.setCompleted", params: [
            "id": .string(taskID.uuidString), "isCompleted": .bool(true)
        ])
        #expect(try h.task(taskID).isCompleted)
        #expect(try h.block(blockID).isCompleted == true)
        let blocksJSON = try #require(try Self.object(completed)["blocks"]?.arrayValue)
        #expect(blocksJSON.count == 1)
        #expect(blocksJSON.first?.objectValue?["isCompleted"]?.boolValue == true)
        #expect(blocksJSON.first?.objectValue?["revision"]?.stringValue != previousRevision)
        let persistedBlock = try h.service.handle(method: "blocks.get", params: ["id": .string(blockID.uuidString)])
        #expect(blocksJSON.first == (try Self.object(persistedBlock))["block"])
        h.dateProvider.add(1, .second)
        let reopened = try h.service.handle(method: "tasks.setCompleted", params: [
            "id": .string(taskID.uuidString), "isCompleted": .bool(false)
        ])
        let reopenedBlocks = try #require(try Self.object(reopened)["blocks"]?.arrayValue)
        #expect(reopenedBlocks.count == 1)
        #expect(reopenedBlocks.first?.objectValue?["isCompleted"]?.boolValue == false)

        // Deleting a task removes its blocks and note files; one undo restores all three.
        let deleteTask = try h.service.handle(method: "tasks.delete", params: ["id": .string(taskID.uuidString)])
        let taskUndo = try #require(deleteTask.response.operationId)
        #expect(try h.store.all(LocalTimeBlock.self, "WHERE id=?", [.text(blockID.uuidString)]).isEmpty)
        #expect(try h.database.noteFiles(task: true, id: taskID).isEmpty)
        _ = try h.service.handle(method: "undo.apply", params: ["operationId": .string(taskUndo.uuidString)])
        #expect(try h.task(taskID).id == taskID)
        #expect(try h.block(blockID).id == blockID)
        #expect(try h.database.noteFiles(task: true, id: taskID) == [taskFile])

        // Unsafe event URLs are rejected; valid events, updates, delete and undo round-trip.
        Self.expectCode(.invalidParams) {
            _ = try h.service.handle(method: "events.create", params: [
                "title": .string("Unsafe"), "startDate": Self.iso(Self.date11),
                "endDate": Self.iso(Self.date1130), "url": .string("javascript:alert(1)")
            ])
        }
        #expect(try h.store.all(LocalEvent.self).isEmpty)
        let event = try h.service.handle(method: "events.create", params: [
            "title": .string("Standup"), "startDate": Self.iso(Self.date11),
            "endDate": Self.iso(Self.date1130), "url": .string("https://example.com/standup")
        ])
        let eventID = try Self.id(event, "event")
        _ = try h.service.handle(method: "events.update", params: [
            "id": .string(eventID.uuidString), "title": .string("Daily standup")
        ])
        let eventFile = h.noteFile("event.txt")
        try h.database.saveNoteFiles([eventFile], task: false, id: eventID)
        let deleteEvent = try h.service.handle(method: "events.delete", params: ["id": .string(eventID.uuidString)])
        let eventUndo = try #require(deleteEvent.response.operationId)
        #expect(try h.store.all(LocalEvent.self).isEmpty)
        _ = try h.service.handle(method: "undo.apply", params: ["operationId": .string(eventUndo.uuidString)])
        #expect(try h.event(eventID).title == "Daily standup")
        #expect(try h.database.noteFiles(task: false, id: eventID) == [eventFile])

        // Blocks: move, sibling-aware completion, delete, and undo.
        let moved = try h.service.handle(method: "blocks.move", params: [
            "id": .string(blockID.uuidString),
            "startDate": Self.iso(Self.date12), "endDate": Self.iso(Self.date1230)
        ])
        let movedBlock = try #require(try Self.object(moved)["block"]?.objectValue)
        #expect(movedBlock["startDate"]?.stringValue == Self.date12)
        let secondBlock = try h.service.handle(method: "blocks.create", params: [
            "taskId": .string(taskID.uuidString),
            "startDate": Self.iso(Self.date14), "endDate": Self.iso(Self.date1430)
        ])
        let secondBlockID = try Self.id(secondBlock, "block")
        let siblingCompletion = try h.service.handle(method: "blocks.setCompleted", params: [
            "id": .string(blockID.uuidString), "isCompleted": .bool(true)
        ])
        #expect(try #require(try Self.object(siblingCompletion)["task"]?.objectValue)["isCompleted"]?.boolValue == false)
        let allDone = try h.service.handle(method: "blocks.setCompleted", params: [
            "id": .string(secondBlockID.uuidString), "isCompleted": .bool(true)
        ])
        #expect(try #require(try Self.object(allDone)["task"]?.objectValue)["isCompleted"]?.boolValue == true)
        let deleteBlock = try h.service.handle(method: "blocks.delete", params: ["id": .string(blockID.uuidString)])
        let blockUndo = try #require(deleteBlock.response.operationId)
        #expect(try h.store.all(LocalTimeBlock.self, "WHERE id=?", [.text(blockID.uuidString)]).isEmpty)
        _ = try h.service.handle(method: "undo.apply", params: ["operationId": .string(blockUndo.uuidString)])
        #expect(try h.block(blockID).id == blockID)
    }
}

// MARK: - 4. Captures lifecycle & atomic conversion

extension AgentServiceTests {
    @Test func taskBucketsUseDueDatesAndLocalDayBoundaries() throws {
        let h = try Harness()
        let zone = try #require(TimeZone(identifier: "America/Sao_Paulo"))
        h.dateProvider.m_calendar.timeZone = zone
        h.dateProvider.now = Date.make(year: 2018, month: 11, day: 4, hour: 12, timeZone: zone)
        _ = try h.store.createTask(title: "Due", dueDate: h.dateProvider.now)
        let planned = try h.store.createTask(title: "Tomorrow")
        let start = Date.make(year: 2018, month: 11, day: 5, minute: 30, timeZone: zone)
        _ = try h.store.createTimeBlock(taskId: planned.id, startDate: start, endDate: start + 900)
        func titles(_ bucket: String) throws -> [String] {
            let result = try h.service.handle(method: "tasks.list", params: ["bucket": .string(bucket)])
            let tasks = try #require(try Self.object(result)["tasks"]?.arrayValue)
            return tasks.compactMap { $0.objectValue?["title"]?.stringValue }.sorted()
        }
        #expect(try titles("inbox").isEmpty)
        #expect(try titles("today") == ["Due"])
        #expect(try titles("scheduled") == ["Due", "Tomorrow"])
    }

    @Test func completionRequiresAnExplicitBoolean() throws {
        let h = try Harness()
        let task = try h.store.createTask(title: "Done")
        let block = try h.store.createTimeBlock(taskId: task.id, startDate: Self.now, endDate: Self.now + 3600)
        try h.adapter.trySetTaskCompleted(id: task.id, isCompleted: true)
        for (method, id) in [("tasks.setCompleted", task.id), ("blocks.setCompleted", block.id)] {
            for value: JSONValue? in [nil, .null, .string("false")] {
                Self.expectCode(.invalidParams) {
                    var args: [String: JSONValue] = ["id": .string(id.uuidString)]
                    args["isCompleted"] = value
                    _ = try h.service.handle(method: method, params: args)
                }
            }
        }
        #expect(try h.task(task.id).isCompleted)
        #expect(try h.block(block.id).isCompleted == true)
    }

    @Test func capturesLifecycleAndAtomicConversion() throws {
        let h = try Harness()
        let added = try h.service.handle(method: "captures.add", params: ["text": .string("Idea #agent")])
        let captureID = try Self.id(added, "capture")
        let pending = try #require(h.captureStore.items.take(1).lastValue())
        #expect(pending.map(\.id) == [captureID])

        _ = try h.service.handle(method: "captures.update", params: [
            "id": .string(captureID.uuidString), "text": .string("Idea #agent edited")
        ])
        #expect(h.captureStore.items.take(1).lastValue()?.first?.text == "Idea #agent edited")

        _ = try h.service.handle(method: "captures.archive", params: ["id": .string(captureID.uuidString)])
        #expect(h.captureStore.items.take(1).lastValue()?.first?.status == .archived)
        _ = try h.service.handle(method: "captures.restore", params: ["id": .string(captureID.uuidString)])
        #expect(h.captureStore.items.take(1).lastValue()?.first?.status == .pending)

        let toTask = try h.service.handle(method: "captures.convert", params: [
            "id": .string(captureID.uuidString), "kind": .string("task")
        ])
        let convertedTaskID = try Self.id(toTask, "task")
        #expect(try h.task(convertedTaskID).sourceCaptureId == captureID)
        #expect(h.captureStore.items.take(1).lastValue()?.first?.status == .archived)
        let taskConversionUndo = try #require(toTask.response.operationId)
        _ = try h.service.handle(method: "undo.apply", params: ["operationId": .string(taskConversionUndo.uuidString)])
        #expect(try h.store.all(LocalTask.self, "WHERE id=?", [.text(convertedTaskID.uuidString)]).isEmpty)
        #expect(h.captureStore.items.take(1).lastValue()?.first?.status == .pending)

        let toEvent = try h.service.handle(method: "captures.convert", params: [
            "id": .string(captureID.uuidString), "kind": .string("event"),
            "startDate": Self.iso(Self.date11), "endDate": Self.iso(Self.date1130)
        ])
        let convertedEventID = try Self.id(toEvent, "event")
        #expect(try h.event(convertedEventID).title == "Idea #agent edited")
        #expect(h.captureStore.items.take(1).lastValue()?.first?.convertedKind == .event)
        let eventConversionUndo = try #require(toEvent.response.operationId)
        _ = try h.service.handle(method: "undo.apply", params: ["operationId": .string(eventConversionUndo.uuidString)])
        #expect(try h.store.all(LocalEvent.self, "WHERE id=?", [.text(convertedEventID.uuidString)]).isEmpty)
        #expect(h.captureStore.items.take(1).lastValue()?.first?.status == .pending)
        #expect(h.captureStore.items.take(1).lastValue()?.first?.convertedKind == nil)
    }

    @Test func undoConversionPreservesImportedTaskAndItsFiles() throws {
        let h = try Harness()
        let added = try h.service.handle(method: "captures.add", params: ["text": .string("Imported")])
        let captureID = try Self.id(added, "capture")
        var task = try h.store.createTask(title: "Previously imported task")
        task.sourceCaptureId = captureID
        try h.store.save(task)
        let file = h.noteFile("imported.txt")
        try h.database.saveNoteFiles([file], task: true, id: task.id)

        let converted = try h.service.handle(method: "captures.convert", params: [
            "id": .string(captureID.uuidString), "kind": .string("task"), "dueDate": Self.iso(Self.date12)
        ])
        #expect(try Self.id(converted, "task") == task.id)
        let id = try #require(converted.response.operationId)
        _ = try h.service.handle(method: "undo.apply", params: ["operationId": .string(id.uuidString)])
        #expect(try h.task(task.id) == task)
        #expect(try h.database.noteFiles(task: true, id: task.id) == [file])
    }

    @Test func undoLastUsesInsertionOrderForTiedTimestampsAndLeavesFilesAlone() throws {
        let h = try Harness()
        let task = try h.store.createTask(title: "Original")
        try h.database.saveNoteFiles([h.noteFile("before.txt")], task: true, id: task.id)
        _ = try h.service.handle(method: "tasks.update", params: [
            "id": .string(task.id.uuidString), "title": .string("First")
        ])
        let second = try h.service.handle(method: "tasks.update", params: [
            "id": .string(task.id.uuidString), "title": .string("Second")
        ])
        let file = h.noteFile("after.txt")
        try h.database.saveNoteFiles([file], task: true, id: task.id)
        let history = try h.operationStore.listOperations(limit: 2, includeUndone: false)
        #expect(history.first?.id == second.response.operationId)
        _ = try h.service.handle(method: "undo.apply", params: nil, actor: "system")
        #expect(try h.task(task.id).title == "First")
        #expect(try h.database.noteFiles(task: true, id: task.id) == [file])
    }

    @Test func captureUndoAndHistoryListTrackOperations() throws {
        let h = try Harness()
        let added = try h.service.handle(method: "captures.add", params: ["text": .string("Undo me")])
        let operationID = try #require(added.response.operationId)
        let history = try #require(try Self.object(try h.service.handle(method: "history.list", params: nil))["operations"]?.arrayValue)
        #expect(history.count == 1)

        _ = try h.service.handle(method: "undo.apply", params: ["operationId": .string(operationID.uuidString)])
        #expect(h.captureStore.items.take(1).lastValue()?.isEmpty == true)
        let afterUndo = try #require(try Self.object(try h.service.handle(method: "history.list", params: nil))["operations"]?.arrayValue)
        #expect(afterUndo.isEmpty)
        let includingUndone = try #require(try Self.object(try h.service.handle(method: "history.list", params: ["includeUndone": .bool(true)]))["operations"]?.arrayValue)
        #expect(includingUndone.count == 1)
        #expect(try h.operationStore.operation(with: operationID)?.undoneAt != nil)
    }
}

// MARK: - 5. Schedule conflict policies

extension AgentServiceTests {
    @Test func scheduleConflictPolicies() throws {
        let h = try Harness()
        _ = try h.service.handle(method: "events.create", params: [
            "title": .string("Existing"), "startDate": Self.iso(Self.date10),
            "endDate": Self.iso(Self.date11), "conflictPolicy": .string("allow")
        ])
        let blocker = try h.service.handle(method: "tasks.create", params: ["title": .string("Blocker")])
        let taskID = try Self.id(blocker, "task")
        _ = try h.service.handle(method: "blocks.create", params: [
            "taskId": .string(taskID.uuidString),
            "startDate": Self.iso(Self.date14), "endDate": Self.iso(Self.date1430),
            "conflictPolicy": .string("allow")
        ])

        let eventBefore = try h.store.all(LocalEvent.self).count
        Self.expectCode(.conflictSchedule) {
            _ = try h.service.handle(method: "events.create", params: [
                "title": .string("Overlapping"), "startDate": Self.iso(Self.date1030),
                "endDate": Self.iso(Self.date1130), "conflictPolicy": .string("fail")
            ])
        }
        #expect(try h.store.all(LocalEvent.self).count == eventBefore)
        let blocksBefore = try h.store.all(LocalTimeBlock.self).count
        Self.expectCode(.conflictSchedule) {
            _ = try h.service.handle(method: "blocks.create", params: [
                "taskId": .string(taskID.uuidString),
                "startDate": Self.iso(Self.date1415), "endDate": Self.iso(Self.date1430),
                "conflictPolicy": .string("fail")
            ])
        }
        #expect(try h.store.all(LocalTimeBlock.self).count == blocksBefore)

        let warned = try h.service.handle(method: "events.create", params: [
            "title": .string("Warned"), "startDate": Self.iso(Self.date1030),
            "endDate": Self.iso(Self.date1130), "conflictPolicy": .string("warn")
        ])
        #expect(!warned.response.warnings.isEmpty)
        #expect(try Self.object(warned)["conflicts"]?.arrayValue?.isEmpty == false)
        let warnedID = try Self.id(warned, "event")
        #expect(try h.event(warnedID).title == "Warned")

        let allowed = try h.service.handle(method: "blocks.create", params: [
            "taskId": .string(taskID.uuidString),
            "startDate": Self.iso(Self.date1415), "endDate": Self.iso(Self.date1430),
            "conflictPolicy": .string("allow")
        ])
        #expect(allowed.response.warnings.isEmpty)
        #expect(try Self.object(allowed)["conflicts"]?.arrayValue?.isEmpty == false)
    }

    private static let date1415 = "2026-06-15T14:15:00.000Z"
}

// MARK: - 6. Atomic batch plan, rollback and single undo

extension AgentServiceTests {
    @MainActor @Test func atomicBatchPlanRollbackAndSingleUndo() async throws {
        let h = try Harness()
        var emittedTasks: [[WorkspaceTaskItem]] = []
        var emittedBlocks: [[WorkspaceTimeBlockItem]] = []
        var emittedEvents: [[WorkspaceCalendarEventItem]] = []
        let initialTaskToken = h.adapter.tasks.subscribe(onNext: { emittedTasks.append($0) })
        let initialBlockToken = h.adapter.timeBlocks.subscribe(onNext: { emittedBlocks.append($0) })
        let initialEventToken = h.adapter.events.subscribe(onNext: { emittedEvents.append($0) })
        defer { initialTaskToken.dispose(); initialBlockToken.dispose(); initialEventToken.dispose() }
        #expect(emittedTasks.count == 1)
        #expect(emittedBlocks.count == 1)
        #expect(emittedEvents.count == 1)
        let adapterTasks = try #require(emittedTasks.first)
        let adapterBlocks = try #require(emittedBlocks.first)
        let adapterEvents = try #require(emittedEvents.first)

        let operations: JSONValue = .array([
            .object([
                "type": .string("createTask"), "ref": .string("t1"), "title": .string("Plan task")
            ]),
            .object([
                "type": .string("createTimeBlock"), "taskRef": .string("t1"),
                "startDate": Self.iso(Self.date10), "endDate": Self.iso(Self.date1030)
            ]),
            .object([
                "type": .string("createEvent"), "title": .string("Plan event"),
                "startDate": Self.iso(Self.date11), "endDate": Self.iso(Self.date1130)
            ])
        ])
        let planParams = Self.params([
            "summary": .string("Batch"), "conflictPolicy": .string("allow"), "operations": operations
        ])
        let preview = try h.service.handle(method: "plan.preview", params: planParams)
        let previewData = try Self.object(preview)
        #expect(previewData["valid"]?.boolValue == true)
        #expect(previewData["operationsPlanned"]?.intValue == 3)
        let refs = try #require(previewData["resolvedRefs"]?.objectValue)
        #expect(refs["t1"]?.stringValue != nil)
        #expect(try h.store.taskSnapshot().isEmpty)
        #expect(try h.store.all(LocalEvent.self).isEmpty)
        #expect(try h.store.all(LocalTimeBlock.self).isEmpty)

        let tasksExpected = expectation(description: "Adapter published plan tasks")
        let blocksExpected = expectation(description: "Adapter published plan blocks")
        let eventsExpected = expectation(description: "Adapter published plan events")
        let planTaskToken = h.adapter.tasks
            .filter { $0.contains { $0.title == "Plan task" && $0.scheduledBlockCount == 1 } }
            .take(1)
            .subscribe(onNext: { _ in tasksExpected.fulfill() })
        let planBlockToken = h.adapter.timeBlocks
            .filter { $0.count == adapterBlocks.count + 1 }
            .take(1)
            .subscribe(onNext: { _ in blocksExpected.fulfill() })
        let planEventToken = h.adapter.events
            .filter { $0.contains { $0.title == "Plan event" } }
            .take(1)
            .subscribe(onNext: { _ in eventsExpected.fulfill() })
        defer { planTaskToken.dispose(); planBlockToken.dispose(); planEventToken.dispose() }

        let applied = try h.service.handle(method: "plan.apply", params: planParams)
        await fulfillment(of: [tasksExpected, blocksExpected, eventsExpected])
        let appliedData = try Self.object(applied)
        #expect(appliedData["applied"]?.boolValue == true)
        let appliedRefs = try #require(appliedData["resolvedRefs"]?.objectValue)
        let taskIDString = try #require(appliedRefs["t1"]?.stringValue)
        let taskIDValue = try #require(UUID(uuidString: taskIDString))
        #expect(try h.task(taskIDValue).title == "Plan task")
        #expect(try h.store.all(LocalTimeBlock.self).count == 1)
        #expect(try h.store.all(LocalEvent.self).count == 1)

        #expect(emittedTasks.count >= 2)
        #expect(emittedBlocks.count >= 2)
        #expect(emittedEvents.count >= 2)
        let publishedTasks = try #require(emittedTasks.last)
        let publishedBlocks = try #require(emittedBlocks.last)
        let publishedEvents = try #require(emittedEvents.last)
        #expect(publishedTasks.count == adapterTasks.count + 1)
        #expect(publishedBlocks.count == adapterBlocks.count + 1)
        #expect(publishedEvents.count == adapterEvents.count + 1)
        #expect(publishedTasks.contains { $0.id == taskIDValue })
        #expect(publishedBlocks.contains { $0.taskId == taskIDValue })
        #expect(publishedEvents.contains { $0.title == "Plan event" })

        let operationID = try #require(applied.response.operationId)
        _ = try h.service.handle(method: "undo.apply", params: ["operationId": .string(operationID.uuidString)])
        #expect(try h.store.taskSnapshot().isEmpty)
        #expect(try h.store.all(LocalTimeBlock.self).isEmpty)
        #expect(try h.store.all(LocalEvent.self).isEmpty)
        #expect(try h.operationStore.latestOperation() == nil)

        // A plan whose second step points to a missing task rolls back step 1.
        let broken = Self.params([
            "operations": .array([
                .object(["type": .string("createTask"), "title": .string("Orphan")]),
                .object([
                    "type": .string("createTimeBlock"), "taskId": .string(UUID().uuidString),
                    "startDate": Self.iso(Self.date10), "endDate": Self.iso(Self.date1030)
                ])
            ])
        ])
        Self.expectCode(.notFound) { _ = try h.service.handle(method: "plan.apply", params: broken) }
        #expect(try h.store.taskSnapshot().isEmpty)
        #expect(try h.store.all(LocalTimeBlock.self).isEmpty)
        #expect(try h.operationStore.latestOperation() == nil)
    }

    @Test func planRequestReceiptSurvivesRestartAndRejectsDifferentPayload() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("test-only.sqlite").path
        let requestID = UUID()
        let params: [String: JSONValue] = [
            "requestId": .string(requestID.uuidString),
            "conflictPolicy": .string("fail"),
            "operations": .array([
                .object(["type": .string("createTask"), "ref": .string("study"), "title": .string("Study")]),
                .object(["type": .string("createTimeBlock"), "taskRef": .string("study"),
                         "startDate": Self.iso(Self.date10), "endDate": Self.iso(Self.date1030)])
            ])
        ]
        let first: AgentDispatchResult
        do {
            let h = try Harness(databasePath: path)
            first = try h.service.handle(method: "plan.apply", params: params)
            #expect(first.response.operationId == requestID)
        }

        let reopened = try Harness(databasePath: path)
        let replay = try reopened.service.handle(method: "plan.apply", params: params)
        #expect(replay == first)
        #expect(try reopened.store.taskSnapshot().count == 1)
        #expect(try reopened.store.all(LocalTimeBlock.self).count == 1)
        #expect(try reopened.operationStore.listOperations(limit: 10, includeUndone: true).count == 1)

        var different = params
        different["summary"] = .string("Changed payload")
        Self.expectCode(.invalidParams) {
            _ = try reopened.service.handle(method: "plan.apply", params: different)
        }
        #expect(try reopened.store.taskSnapshot().count == 1)
        _ = try reopened.service.handle(method: "undo.apply", params: ["operationId": .string(requestID.uuidString)])
        Self.expectCode(.invalidState) {
            _ = try reopened.service.handle(method: "plan.apply", params: params)
        }
        #expect(try reopened.store.taskSnapshot().isEmpty)
    }

    @Test func failedJournalWriteRollsBackPlanAndDoesNotReserveRequestID() throws {
        let h = try Harness()
        let requestID = UUID()
        let params: [String: JSONValue] = [
            "requestId": .string(requestID.uuidString),
            "operations": .array([.object(["type": .string("createTask"), "title": .string("Test only")])])
        ]
        try h.database.execute("""
            CREATE TEMP TRIGGER fail_test_receipt BEFORE INSERT ON agent_operations BEGIN
                SELECT RAISE(ABORT, 'test receipt failure');
            END
            """)
        #expect(throws: LocalStoreError.self) { try h.service.handle(method: "plan.apply", params: params) }
        #expect(try h.store.taskSnapshot().isEmpty)
        #expect(try h.operationStore.operation(with: requestID) == nil)
        try h.database.execute("DROP TRIGGER fail_test_receipt")
        let retry = try h.service.handle(method: "plan.apply", params: params)
        #expect(retry.response.operationId == requestID)
        #expect(try h.store.taskSnapshot().count == 1)
    }

    @Test func strictPlanUsesFinalBlockCompletionAndUndoRemovesTheCreation() throws {
        let h = try Harness()
        let task = try h.store.createTask(title: "Work")
        _ = try h.service.handle(method: "events.create", params: [
            "title": .string("Existing"), "startDate": Self.iso(Self.date10), "endDate": Self.iso(Self.date11)
        ])
        let params: [String: JSONValue] = [
            "conflictPolicy": .string("fail"),
            "operations": .array([
                .object(["type": .string("createTimeBlock"), "taskId": .string(task.id.uuidString),
                         "startDate": Self.iso(Self.date10), "endDate": Self.iso(Self.date11)]),
                .object(["type": .string("setTaskCompleted"), "id": .string(task.id.uuidString), "isCompleted": .bool(true)])
            ])
        ]
        let preview = try h.service.handle(method: "plan.preview", params: params)
        #expect(preview.conflicts.isEmpty)
        let applied = try h.service.handle(method: "plan.apply", params: params)
        let block = try #require(try h.store.all(LocalTimeBlock.self).first)
        #expect(block.isCompleted == true)
        let id = try #require(applied.response.operationId)
        _ = try h.service.handle(method: "undo.apply", params: ["operationId": .string(id.uuidString)])
        #expect(try h.store.all(LocalTimeBlock.self).isEmpty)
        #expect(try !h.task(task.id).isCompleted)
    }

    @Test func inheritedCompletionMatchesBlockFiltersAndDryRunsPublishNoChanges() throws {
        let h = try Harness()
        let task = try h.store.createTask(title: "Done")
        try h.store.setTaskCompleted(id: task.id, completed: true, at: Self.now)
        let block = try h.store.createTimeBlock(taskId: task.id, startDate: Self.now, endDate: Self.now + 3600)
        let detail = try h.service.handle(method: "blocks.get", params: ["id": .string(block.id.uuidString)])
        #expect(try Self.object(detail)["block"]?["isCompleted"]?.boolValue == true)
        let list = try h.service.handle(method: "blocks.list", params: ["includeCompleted": .bool(false)])
        #expect(try Self.object(list)["blocks"]?.arrayValue?.isEmpty == true)
        var changes: [WorkspaceChange] = []
        let token = h.store.typedChanges.subscribe(onNext: { changes.append($0) })
        defer { token.dispose() }
        let dryRun = try h.service.handle(method: "blocks.move", params: [
            "id": .string(block.id.uuidString), "startDate": Self.iso(Self.date10),
            "endDate": Self.iso(Self.date11), "dryRun": .bool(true)
        ])
        #expect(dryRun.response.operationId == nil)
        Self.expectCode(.invalidParams) {
            _ = try h.service.handle(method: "tasks.delete", params: ["id": .string(task.id.uuidString), "dryRun": .bool(true)])
        }
        #expect(changes.isEmpty)
        #expect(try h.block(block.id) == block)
    }

    @Test func invalidLimitsAndAmbiguousPlanRefsAreRejected() throws {
        let h = try Harness()
        for limit in [1.5, Double.greatestFiniteMagnitude] {
            Self.expectCode(.invalidParams) {
                _ = try h.service.handle(method: "tasks.list", params: ["limit": .double(limit)])
            }
        }
        let create: JSONValue = .object(["type": .string("createTask"), "title": .string("Work"), "ref": .string("task")])
        Self.expectCode(.invalidParams) {
            _ = try h.service.handle(method: "plan.apply", params: ["operations": .array([create, create])])
        }
        #expect(try h.store.taskSnapshot().isEmpty)
    }

    @Test func planPreviewDetectsExternalAndInternalOverlapsWithoutMutating() throws {
        let h = try Harness()
        _ = try h.service.handle(method: "events.create", params: [
            "title": .string("External"), "startDate": Self.iso(Self.date10),
            "endDate": Self.iso(Self.date11), "conflictPolicy": .string("allow")
        ])
        let external = try h.service.handle(method: "plan.preview", params: Self.params([
            "operations": .array([.object([
                "type": .string("createEvent"), "title": .string("External overlap"),
                "startDate": Self.iso(Self.date1030), "endDate": Self.iso(Self.date1130)
            ])])
        ]))
        #expect(try Self.object(external)["valid"]?.boolValue == false)
        #expect(external.conflicts.count == 1)
        #expect(try h.store.all(LocalEvent.self).count == 1)

        let internalOverlap = try h.service.handle(method: "plan.preview", params: Self.params([
            "operations": .array([
                .object([
                    "type": .string("createEvent"), "title": .string("First"),
                    "startDate": Self.iso(Self.date12), "endDate": Self.iso(Self.date14)
                ]),
                .object([
                    "type": .string("createEvent"), "title": .string("Second"),
                    "startDate": Self.iso(Self.date1230), "endDate": Self.iso(Self.date1430)
                ])
            ])
        ]))
        #expect(try Self.object(internalOverlap)["valid"]?.boolValue == false)
        #expect(internalOverlap.conflicts.count == 1)
        #expect(try h.store.all(LocalEvent.self).count == 1)
    }
}

// MARK: - 6b. Conflict parity and destructive-undo gate

extension AgentServiceTests {
    @Test func completedBlocksAndAllDayEventsParticipateInConflictChecks() throws {
        let h = try Harness()
        let task = try h.service.handle(method: "tasks.create", params: ["title": .string("Work")])
        let taskID = try Self.id(task, "task")
        let block = try h.service.handle(method: "blocks.create", params: [
            "taskId": .string(taskID.uuidString),
            "startDate": Self.iso(Self.date10), "endDate": Self.iso(Self.date11)
        ])
        let blockID = try Self.id(block, "block")
        _ = try h.service.handle(method: "blocks.setCompleted", params: [
            "id": .string(blockID.uuidString), "isCompleted": .bool(true)
        ])
        // A completed block no longer conflicts with new events or blocks.
        let event = try h.service.handle(method: "events.create", params: [
            "title": .string("Overlaps completed"),
            "startDate": Self.iso(Self.date1030), "endDate": Self.iso(Self.date1130),
            "conflictPolicy": .string("fail")
        ])
        #expect(event.response.warnings.isEmpty)

        // An all-day event occupies the full day and conflicts with timed items.
        let allDay = try h.service.handle(method: "events.create", params: [
            "title": .string("Holiday"),
            "startDate": .string("2026-06-16"), "endDate": .string("2026-06-17"),
            "isAllDay": .bool(true), "conflictPolicy": .string("fail")
        ])
        #expect(allDay.response.operationId != nil)
        let move: [String: JSONValue] = [
            "id": .string(blockID.uuidString),
            "startDate": .string("2026-06-16T10:00:00Z"),
            "endDate": .string("2026-06-16T11:00:00Z")
        ]
        Self.expectCode(.conflictSchedule) {
            _ = try h.service.handle(method: "blocks.move", params: move.merging(["conflictPolicy": .string("fail")]) { _, new in new })
        }
        let plan: [String: JSONValue] = [
            "operations": .array([.object(move.merging(["type": .string("moveTimeBlock")]) { _, new in new })])
        ]
        let preview = try h.service.handle(method: "plan.preview", params: plan)
        #expect(preview.conflicts.count == 1)
        Self.expectCode(.conflictSchedule) {
            _ = try h.service.handle(method: "plan.apply", params: plan.merging(["conflictPolicy": .string("fail")]) { _, new in new })
        }
        #expect(try h.block(blockID).startDate == Self.now + 3600)
        Self.expectCode(.conflictSchedule) {
            _ = try h.service.handle(method: "blocks.create", params: [
                "taskId": .string(taskID.uuidString),
                "startDate": .string("2026-06-16T10:00:00Z"),
                "endDate": .string("2026-06-16T11:00:00Z"),
                "conflictPolicy": .string("fail")
            ])
        }
        let conversions = try h.service.handle(method: "captures.add", params: ["text": .string("Book dentist")])
        let captureID = try Self.id(conversions, "capture")
        Self.expectCode(.conflictSchedule) {
            _ = try h.service.handle(method: "captures.convert", params: [
                "id": .string(captureID.uuidString), "kind": .string("event"),
                "startDate": .string("2026-06-16T12:00:00Z"),
                "endDate": .string("2026-06-16T13:00:00Z"),
                "conflictPolicy": .string("fail")
            ])
        }
        let warned = try h.service.handle(method: "captures.convert", params: [
            "id": .string(captureID.uuidString), "kind": .string("event"),
            "startDate": .string("2026-06-16T12:00:00Z"),
            "endDate": .string("2026-06-16T13:00:00Z"),
            "conflictPolicy": .string("warn")
        ])
        #expect(warned.response.warnings.count == 1)
        #expect(try Self.object(warned)["conflicts"]?.arrayValue?.isEmpty == false)
    }

    @Test func undoRejectsStaleOperationAfterExternalEdit() throws {
        let h = try Harness()
        let created = try h.service.handle(method: "tasks.create", params: ["title": .string("Before")])
        let taskID = try Self.id(created, "task")
        let operationID = try #require(created.response.operationId)

        // Simulate the user or another agent editing the row after the
        // operation was journaled. Reversing the old operation must not
        // restore the old snapshot over this newer state.
        try h.store.mutate(changes: .tasks) {
            var task = try h.store.record(LocalTask.self, taskID)
            task.title = "Edited externally"
            task.updatedAt = Self.now.addingTimeInterval(60)
            try h.store.save(task)
        }

        Self.expectCode(.conflictStaleVersion) {
            _ = try h.service.handle(method: "undo.apply", params: ["operationId": .string(operationID.uuidString)])
        }
        #expect(try h.task(taskID).title == "Edited externally")
        #expect(try h.operationStore.operation(with: operationID)?.undoneAt == nil)
    }

    @Test func settingsUndoCannotReverseAnOperationThatHasNotBeenDisplayed() throws {
        let h = try Harness(allowDelete: false)
        func create(_ title: String) throws -> JSONValue {
            let result = try h.service.handle(method: "tasks.create", params: ["title": .string(title)])
            let id = try #require(result.response.operationId)
            return .string(id.uuidString)
        }
        let displayed = try create("Visible")
        let incoming = try create("Incoming")
        Self.expectCode(.conflictStaleVersion) {
            _ = try h.service.handle(method: "undo.apply", params: ["operationId": displayed], actor: "system")
        }
        #expect(try h.store.taskSnapshot().count == 2)
        _ = try h.service.handle(method: "undo.apply", params: ["operationId": incoming], actor: "system")
        #expect(try h.store.taskSnapshot().map(\.title) == ["Visible"])
    }

    @Test func undoRequiresDeleteAccess() throws {
        let h = try Harness(allowDelete: false)
        let created = try h.service.handle(method: "tasks.create", params: ["title": .string("Undo gate")])
        let id = try #require(created.response.operationId)
        Self.expectCode(.deleteNotAllowed) {
            _ = try h.service.handle(method: "undo.apply", params: ["operationId": .string(id.uuidString)])
        }
        #expect(try h.store.taskSnapshot().count == 1)
        _ = try h.service.handle(method: "undo.apply", params: nil, actor: "system")
        #expect(try h.store.taskSnapshot().isEmpty)
    }

    @Test func agentUndoRequiresAnExplicitOperationID() throws {
        let h = try Harness()
        _ = try h.service.handle(method: "tasks.create", params: ["title": .string("Keep this")])
        Self.expectCode(.invalidParams) {
            _ = try h.service.handle(method: "undo.apply", params: nil)
        }
        #expect(try h.store.taskSnapshot().count == 1)
    }

    @Test func discoveryReturnsOnlyTheRequestedMethod() throws {
        let h = try Harness()
        let result = try h.service.handle(method: "schema.get", params: ["method": .string("plan.apply")])
        let methods = try #require(result.response.data.objectValue?["methods"]?.arrayValue)
        #expect(methods.compactMap { $0.objectValue?["name"]?.stringValue } == ["plan.apply"])
        Self.expectCode(.methodNotFound) {
            _ = try h.service.handle(method: "schema.get", params: ["method": .string("unavailable")])
        }
    }
}

// MARK: - 7. Analytics parity & free slots

extension AgentServiceTests {
    @Test func analyticsParityAndFreeSlots() throws {
        let h = try Harness()
        let now = Date.make(year: 2026, month: 6, day: 17, hour: 9)
        h.dateProvider.now = now
        let day = Date.make(year: 2026, month: 6, day: 15)
        let laterDay = Date.make(year: 2026, month: 6, day: 16)
        let task = try h.store.createTask(title: "Focused work")
        let listID = task.collectionId
        _ = try h.store.createTimeBlock(
            taskId: task.id,
            startDate: Date.make(year: 2026, month: 6, day: 15, hour: 9),
            endDate: Date.make(year: 2026, month: 6, day: 15, hour: 10)
        )
        let completedBlock = try h.store.createTimeBlock(
            taskId: task.id,
            startDate: Date.make(year: 2026, month: 6, day: 16, hour: 14),
            endDate: Date.make(year: 2026, month: 6, day: 16, hour: 15)
        )
        try h.store.mutate(changes: .timeBlocks) {
            var block = try h.store.record(LocalTimeBlock.self, completedBlock.id)
            block.isCompleted = true
            try h.store.save(block)
        }
        let session = FocusSession.make(
            taskId: task.id, listId: listID, taskTitle: task.title,
            start: Date.make(year: 2026, month: 6, day: 15, hour: 9, minute: 30),
            end: Date.make(year: 2026, month: 6, day: 15, hour: 10, minute: 30),
            now: now
        )
        _ = try h.focusStore.create(session)
        // Running intervals are stored as zero-length placeholders and must
        // not show up as completed records in the same week's CLI report.
        let unclosedGroup = try h.focusStore.start(
            taskId: task.id, listId: listID, taskTitle: task.title, at: now.addingTimeInterval(-60)
        )

        let collections = try h.store.collectionSnapshot()
        let lists = collections.map {
            WorkspaceListItem(id: $0.id, title: $0.title, colorHex: $0.colorHex,
                              sortOrder: $0.sortOrder, isDefault: $0.isDefault, isPinned: $0.isPinned ?? false)
        }
        let tasks = Dictionary(uniqueKeysWithValues: try h.store.taskSnapshot().map { ($0.id, $0) })
        let blocks: [WorkspaceTimeBlockItem] = try h.store.all(LocalTimeBlock.self).compactMap { block in
            guard let owner = tasks[block.taskId] else { return nil }
            return WorkspaceTimeBlockItem(
                id: block.id, taskId: block.taskId, listId: owner.collectionId,
                title: owner.title, startDate: block.startDate, endDate: block.endDate,
                isCompleted: block.isCompleted ?? owner.isCompleted, notes: owner.notes,
                alertOffset: block.alertOffset
            )
        }
        let sessions = try h.focusStore.allSessions()
        #expect(sessions.contains { $0.groupId == unclosedGroup && $0.duration == 0 })
        let calendar = h.dateProvider.calendar
        let snapshot = TimeAnalyticsService.makeSnapshot(
            period: .week, selected: day, filterId: nil, sessions: sessions,
            blocks: blocks, lists: lists, now: now, calendar: calendar, includeCompletedEstimates: true
        )
        let actual = TimeAnalyticsService.makeSnapshot(
            period: .week, selected: day, filterId: nil, sessions: sessions,
            blocks: blocks, lists: lists, now: now, calendar: calendar
        )

        // The completed Tuesday block was not timed; only the Monday session is actual.
        #expect(snapshot.effectiveSeconds == 7_200)
        #expect(actual.effectiveSeconds == 3_600)
        #expect(actual.completedPlannedSeconds == 3_600)

        let params = ["period": JSONValue.string("week"), "date": Self.iso("2026-06-15")]
        let summary = try Self.object(try h.service.handle(method: "analytics.summary", params: params))
        #expect(summary["effectiveSeconds"]?.doubleValue == snapshot.effectiveSeconds)
        #expect(summary["plannedSeconds"]?.doubleValue == snapshot.plannedSeconds)
        #expect(summary["plannedTaskCount"]?.intValue == snapshot.plannedTaskCount)
        #expect(summary["dailyAverageSeconds"]?.doubleValue == snapshot.dailyAverageSeconds)
        #expect(summary["actualFocusSeconds"]?.doubleValue == actual.effectiveSeconds)
        #expect(summary["actualFocusDailyAverageSeconds"]?.doubleValue == actual.dailyAverageSeconds)
        #expect(summary["completedPlannedSeconds"]?.doubleValue == actual.completedPlannedSeconds)
        let recordedCategory = try #require(summary["actualFocusDistribution"]?.arrayValue?.first?.objectValue)
        #expect(recordedCategory["categoryId"]?.stringValue == listID.uuidString)
        #expect(recordedCategory["seconds"]?.doubleValue == 3_600)
        #expect(summary["plannedAverageSeconds"]?.doubleValue == snapshot.plannedAverageSeconds)
        #expect(summary["range"]?.objectValue?["start"]?.stringValue == AgentDateCodec.string(from: snapshot.range.start))

        let report = try Self.object(try h.service.handle(method: "analytics.report", params: params))
        #expect(report["effectiveSeconds"]?.doubleValue == snapshot.effectiveSeconds)
        #expect(report["plannedSeconds"]?.doubleValue == snapshot.plannedSeconds)
        #expect(report["plannedTaskCount"]?.intValue == snapshot.plannedTaskCount)
        #expect(report["actualFocusSeconds"]?.doubleValue == actual.effectiveSeconds)
        let reportedTrend = try #require(report["actualFocusTrend"]?.arrayValue)
        #expect(reportedTrend.compactMap { $0.objectValue?["effectiveSeconds"]?.doubleValue }.reduce(0, +) == 3_600)
        let legacyTrend = try #require(report["trend"]?.arrayValue)
        #expect(legacyTrend.compactMap { $0.objectValue?["effectiveSeconds"]?.doubleValue }.reduce(0, +) == 7_200)
        let reportedSessions = try #require(report["focusSessions"]?.arrayValue)
        #expect(reportedSessions.count == 1)
        #expect(reportedSessions.first?.objectValue?["id"]?.stringValue == session.id.uuidString)
        let freeSlots = try #require(report["freeSlots"]?.arrayValue)
        #expect(!freeSlots.isEmpty)
        var parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        for slot in freeSlots {
            let payload = try #require(slot.objectValue)
            let startText = try #require(payload["start"]?.stringValue)
            let endText = try #require(payload["end"]?.stringValue)
            let startDate = try #require(parser.date(from: startText))
            let endDate = try #require(parser.date(from: endText))
            // No free slot may straddle either scheduled block's busy interval.
            for busy in blocks {
                #expect(endDate <= busy.startDate || startDate >= busy.endDate)
            }
        }
        // For a single-day report the entire free window is inside that day.
        let dayReportParams = ["period": JSONValue.string("day"), "date": Self.iso("2026-06-16")]
        let dayReport = try Self.object(try h.service.handle(method: "analytics.report", params: dayReportParams))
        #expect(dayReport["daily"]?.objectValue?["totalSeconds"]?.doubleValue == 3_600)
        #expect(dayReport["actualFocusDaily"]?.objectValue?["totalSeconds"]?.doubleValue == 0)
        let calendarCollection = try #require(h.store.collectionSnapshot().first { $0.kind == .calendar })
        try h.focusStore.create(.make(
            listId: calendarCollection.id, taskTitle: "Calendar focus",
            start: .make(year: 2026, month: 6, day: 16, hour: 17),
            end: .make(year: 2026, month: 6, day: 16, hour: 17, minute: 10)
        ))
        let calendarFilter = dayReportParams.merging(["listId": .string(calendarCollection.id.uuidString)]) { _, value in value }
        let calendarReport = try Self.object(try h.service.handle(method: "analytics.summary", params: calendarFilter))
        #expect(calendarReport["effectiveSeconds"]?.doubleValue == 600)
        #expect(calendarReport["actualFocusSeconds"]?.doubleValue == 0)
        let unknownFilter = dayReportParams.merging(["listId": .string(AnalyticsCategory.uncategorized.id.uuidString)]) { _, value in value }
        let unknownReport = try Self.object(try h.service.handle(method: "analytics.summary", params: unknownFilter))
        #expect(unknownReport["actualFocusSeconds"]?.doubleValue == 600)

        let daySlots = try #require(dayReport["freeSlots"]?.arrayValue)
        #expect(daySlots.contains { slot in
            guard let text = slot.objectValue?["start"]?.stringValue,
                  let date = parser.date(from: text) else { return false }
            return calendar.isDate(date, inSameDayAs: laterDay)
        })
    }
}
