import Foundation
import Testing
@testable import Calendr

@Suite("Agent Undo Dependent Records")
struct AgentUndoDependentRecordsTests {
    private struct Fixture {
        let database: LocalDatabase
        let operations: AgentOperationStore
        let now = Date(timeIntervalSinceReferenceDate: 1_000)

        init() throws {
            database = try LocalDatabase(path: ":memory:")
            operations = AgentOperationStore(database: database)
        }

        func insert<Record: WorkspaceRecord>(_ row: Record) throws {
            let payload = String(decoding: try JSONEncoder().encode(row), as: UTF8.self)
            try database.execute("INSERT INTO \(Record.table)(id,payload) VALUES (?,?)",
                                 [.text(row.id.uuidString), .text(payload)])
        }

        func contains(_ table: AgentUndoTable, _ id: UUID) throws -> Bool {
            try !database.rows("SELECT id FROM \(table.rawValue) WHERE id=?", [.text(id.uuidString)]).isEmpty
        }

        func record(_ writes: (AgentUndoJournal) throws -> Void) throws -> UUID {
            try database.inTransaction { _ in
                let journal = AgentUndoJournal()
                try writes(journal)
                try journal.captureAfterImages(from: database)
                let record = AgentOperationRecord(createdAt: now, actor: "agent", method: "test",
                                                  summary: "Fixture operation", steps: journal.steps)
                try operations.record(operation: record)
                return record.id
            }
        }

        func undo(_ id: UUID) throws {
            try database.inTransaction { _ in
                _ = try operations.undo(operationId: id, actor: "agent", now: now.addingTimeInterval(1))
            }
        }

        func expectConflict(_ id: UUID) throws {
            do {
                try undo(id)
                Issue.record("Expected undo to reject unjournaled dependent records")
            } catch let error as AgentServiceError {
                #expect(error.code == .conflictStaleVersion)
            }
            #expect(try operations.operation(with: id)?.undoneAt == nil)
        }

        func timeBlock(for taskId: UUID, hours: TimeInterval = 0) -> LocalTimeBlock {
            let startDate = now.addingTimeInterval(hours * 3600)
            return LocalTimeBlock(taskId: taskId, startDate: startDate,
                                  endDate: startDate.addingTimeInterval(1800))
        }
    }

    @Test func preservesLaterBlockAndRollsBackAllOtherReversals() throws {
        let fixture = try Fixture()
        let list = LocalCollection(kind: .taskList, title: "List", colorHex: "#123456")
        try fixture.insert(list)
        let task = LocalTask(collectionId: list.id, title: "Agent task")
        let planned = fixture.timeBlock(for: task.id)
        let operation = try fixture.record { journal in
            journal.capture(table: .tasks, recordId: task.id, beforePayload: nil)
            try fixture.insert(task)
            journal.capture(table: .blocks, recordId: planned.id, beforePayload: nil)
            try fixture.insert(planned)
        }
        let later = fixture.timeBlock(for: task.id, hours: 1)
        try fixture.insert(later)

        try fixture.expectConflict(operation)
        #expect(try fixture.contains(.tasks, task.id))
        #expect(try fixture.contains(.blocks, planned.id))
        #expect(try fixture.contains(.blocks, later.id))

        // Once the unrelated block no longer depends on this task, the
        // operation can safely remove its own task and block together.
        try fixture.database.execute("DELETE FROM blocks WHERE id=?", [.text(later.id.uuidString)])
        try fixture.undo(operation)
        #expect(try !fixture.contains(.tasks, task.id))
        #expect(try !fixture.contains(.blocks, planned.id))
        #expect(try fixture.operations.operation(with: operation)?.undoneAt != nil)
    }

    @Test func preservesTasksOrEventsMovedIntoAnAgentCreatedCollection() throws {
        let fixture = try Fixture()
        let list = LocalCollection(kind: .taskList, title: "Agent list", colorHex: "#123456")
        let calendar = LocalCollection(kind: .calendar, title: "Agent calendar", colorHex: "#123456")
        let operation = try fixture.record { journal in
            for collection in [list, calendar] {
                journal.capture(table: .collections, recordId: collection.id, beforePayload: nil)
                try fixture.insert(collection)
            }
        }
        let oldList = LocalCollection(kind: .taskList, title: "Existing list", colorHex: "#abcdef")
        try fixture.insert(oldList)
        var task = LocalTask(collectionId: oldList.id, title: "Existing task")
        try fixture.insert(task)
        task.collectionId = list.id
        let payload = String(decoding: try JSONEncoder().encode(task), as: UTF8.self)
        try fixture.database.execute("UPDATE tasks SET payload=? WHERE id=?", [.text(payload), .text(task.id.uuidString)])

        try fixture.expectConflict(operation)
        #expect(try fixture.contains(.tasks, task.id))
        #expect(try fixture.contains(.collections, list.id))
        #expect(try fixture.contains(.collections, calendar.id))

        let event = LocalEvent(collectionId: calendar.id, title: "Later event",
                               startDate: fixture.now, endDate: fixture.now.addingTimeInterval(1800))
        try fixture.insert(event)
        try fixture.database.execute("DELETE FROM tasks WHERE id=?", [.text(task.id.uuidString)])
        try fixture.expectConflict(operation)
        #expect(try fixture.contains(.events, event.id))
        #expect(try fixture.contains(.collections, list.id))
        #expect(try fixture.contains(.collections, calendar.id))
    }

    @Test func preservesLaterBinaryNotesOnCreatedTask() throws {
        let fixture = try Fixture()
        let list = LocalCollection(kind: .taskList, title: "List", colorHex: "#123456")
        try fixture.insert(list)
        let task = LocalTask(collectionId: list.id, title: "Agent task with later notes")
        let operation = try fixture.record { journal in
            journal.capture(table: .tasks, recordId: task.id, beforePayload: nil)
            try fixture.insert(task)
        }
        let note = NoteFile(name: "notes.txt", data: Data("New user notes".utf8))
        try fixture.database.saveNoteFiles([note], task: true, id: task.id)

        try fixture.expectConflict(operation)
        #expect(try fixture.contains(.tasks, task.id))
        #expect(try fixture.database.noteFiles(task: true, id: task.id) == [note])
    }
}
