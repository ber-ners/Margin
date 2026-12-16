//
//  AgentOperationStore.swift
//  Calendr
//
//  Persists undoable agent operations into the same SQLite transaction as the
//  business mutation, and replays row snapshots in reverse order to undo them.
//  Public macOS APIs only.
//

import Foundation
import RxSwift

enum AgentUndoTable: String, Codable, Sendable {
    case collections
    case tasks
    case blocks
    case events
    case captures
}

struct AgentUndoStep: Codable, Equatable, Sendable {
    let table: AgentUndoTable
    let recordId: UUID
    /// Row payload before the mutation. `nil` means the row was created.
    let beforePayload: String?
    /// Row payload after the mutation. `nil` means the row was deleted.
    let afterPayload: String?
    /// Binary note attachments owned by a task or event before the mutation.
    let beforeNoteFiles: [NoteFile]?

    init(table: AgentUndoTable, recordId: UUID, beforePayload: String?, afterPayload: String?,
         beforeNoteFiles: [NoteFile]? = nil) {
        self.table = table
        self.recordId = recordId
        self.beforePayload = beforePayload
        self.afterPayload = afterPayload
        self.beforeNoteFiles = beforeNoteFiles
    }

    private enum CodingKeys: String, CodingKey {
        case table, recordId, beforePayload, afterPayload, beforeNoteFiles
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        table = try container.decode(AgentUndoTable.self, forKey: .table)
        recordId = try container.decode(UUID.self, forKey: .recordId)
        beforePayload = try container.decodeIfPresent(String.self, forKey: .beforePayload)
        afterPayload = try container.decodeIfPresent(String.self, forKey: .afterPayload)
        beforeNoteFiles = try container.decodeIfPresent([NoteFile].self, forKey: .beforeNoteFiles)
    }
}

struct AgentPlanReceipt: Codable, Equatable, Sendable {
    let fingerprint: String
    let result: AgentDispatchResult
}

struct AgentOperationRecord: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let createdAt: Date
    var undoneAt: Date?
    let actor: String
    let method: String
    let summary: String
    let steps: [AgentUndoStep]
    let planReceipt: AgentPlanReceipt?

    init(id: UUID = UUID(), createdAt: Date, undoneAt: Date? = nil,
         actor: String, method: String, summary: String, steps: [AgentUndoStep],
         planReceipt: AgentPlanReceipt? = nil) {
        self.id = id
        self.createdAt = createdAt
        self.undoneAt = undoneAt
        self.actor = actor
        self.method = method
        self.summary = summary
        self.steps = steps
        self.planReceipt = planReceipt
    }
}

struct AgentOperationSummary: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let createdAt: Date
    let undoneAt: Date?
    let actor: String
    let method: String
    let summary: String

    init(_ record: AgentOperationRecord) {
        id = record.id
        createdAt = record.createdAt
        undoneAt = record.undoneAt
        actor = record.actor
        method = record.method
        summary = record.summary
    }

    init(id: UUID, createdAt: Date, undoneAt: Date?, actor: String, method: String, summary: String) {
        self.id = id
        self.createdAt = createdAt
        self.undoneAt = undoneAt
        self.actor = actor
        self.method = method
        self.summary = summary
    }
}

/// Collects row snapshots while a mutation is prepared. Calling `capture`
/// twice for the same row keeps the earliest `beforePayload`, which is what a
/// lossless multi-step batch needs.
final class AgentUndoJournal {
    private(set) var steps: [AgentUndoStep] = []
    private var indices: [String: Int] = [:]

    /// Must be called BEFORE changing the row. `noteFiles` supplies the
    /// pre-mutation attachments for tasks/events that own note files.
    func capture(table: AgentUndoTable, recordId: UUID, beforePayload: String?,
                 afterPayload: String? = nil, beforeNoteFiles: [NoteFile]? = nil) {
        let key = "\(table.rawValue):\(recordId.uuidString)"
        if let index = indices[key] {
            let existing = steps[index]
            steps[index] = AgentUndoStep(
                table: table, recordId: recordId,
                beforePayload: existing.beforePayload ?? beforePayload,
                afterPayload: afterPayload ?? existing.afterPayload,
                beforeNoteFiles: beforeNoteFiles ?? existing.beforeNoteFiles
            )
            return
        }
        indices[key] = steps.count
        steps.append(AgentUndoStep(table: table, recordId: recordId,
                                   beforePayload: beforePayload,
                                   afterPayload: afterPayload,
                                   beforeNoteFiles: beforeNoteFiles))
    }

    /// Captures the post-mutation state for every recorded row, inside the
    /// same transaction as `record(operation:)`. This is the stable witness
    /// that undo uses to detect later user or agent edits.
    func captureAfterImages(from database: LocalDatabase) throws {
        for index in steps.indices {
            let step = steps[index]
            let payload = try database.rows(
                "SELECT payload FROM \(step.table.rawValue) WHERE id=?",
                [.text(step.recordId.uuidString)]
            ).first
            steps[index] = AgentUndoStep(
                table: step.table,
                recordId: step.recordId,
                beforePayload: step.beforePayload,
                afterPayload: payload,
                beforeNoteFiles: step.beforeNoteFiles
            )
        }
    }
}

final class AgentOperationStore {
    private let database: LocalDatabase
    /// Internal so `MarginAgentService` can schedule an emit that runs after
    /// the enclosing `mutate` transaction commits.
    let changeSubject = PublishSubject<Void>()
    private var pendingCommit: (() -> Void)?

    init(database: LocalDatabase) {
        self.database = database
    }

    /// Schedules a callback that runs once, right after the current write
    /// transaction commits (or is dropped if the transaction rolls back).
    func onCommit(_ work: @escaping () -> Void) {
        pendingCommit = work
    }

    /// Called by `MarginAgentService` after `mutate` returns successfully.
    func flushPendingCommit() {
        guard let work = pendingCommit else { return }
        pendingCommit = nil
        DispatchQueue.main.async(execute: work)
    }

    /// Drops any callback scheduled inside a transaction that failed.
    func discardPendingCommit() {
        pendingCommit = nil
    }

    var operationsChanged: Observable<Void> { changeSubject.asObservable() }

    var recentOperations: Observable<[AgentOperationSummary]> {
        operationsChanged.map { [weak self] _ in
            (try? self?.listOperations(limit: 20, includeUndone: false)) ?? []
        }.startWith((try? listOperations(limit: 20, includeUndone: false)) ?? [])
    }

    /// Record a completed operation. Call INSIDE `store.mutate` after the
    /// business writes so the journal and data commit atomically.
    func record(operation: AgentOperationRecord) throws {
        let payload = String(decoding: try JSONEncoder().encode(operation), as: UTF8.self)
        guard try database.execute(
            "INSERT INTO agent_operations(id,actor,method,summary,payload) VALUES (?,?,?,?,?)",
            [
                .text(operation.id.uuidString),
                .text(operation.actor),
                .text(operation.method),
                .text(operation.summary),
                .text(payload),
            ]
        ) == 1 else { throw LocalStoreError.database("Could not record agent operation") }
        // The emit itself is scheduled by `MarginAgentService` after `mutate`
        // commits so a rollback can never publish a phantom operation.
    }

    func listOperations(limit: Int, includeUndone: Bool) throws -> [AgentOperationSummary] {
        let clause = includeUndone ? "" : "WHERE undone_at IS NULL"
        let sql = "SELECT payload FROM agent_operations \(clause) ORDER BY created_at DESC LIMIT ?"
        return try database.rows(sql, [.int64(Int64(max(0, limit)))]).map { payload in
            AgentOperationSummary(try decode(payload))
        }
    }

    func operation(with id: UUID) throws -> AgentOperationRecord? {
        guard let payload = try database.rows(
            "SELECT payload FROM agent_operations WHERE id=?", [.text(id.uuidString)]
        ).first else { return nil }
        return try decode(payload)
    }

    func latestOperation() throws -> AgentOperationRecord? {
        guard let payload = try database.rows(
            "SELECT payload FROM agent_operations WHERE undone_at IS NULL ORDER BY created_at DESC LIMIT 1"
        ).first else { return nil }
        return try decode(payload)
    }

    /// Applies the inverse of every recorded step and marks the operation
    /// undone. Call INSIDE `store.mutate(changes: affectedChanges)`.
    /// Returns the exact set of workspace families that were touched.
    @discardableResult
    func undo(operationId: UUID?, actor: String, now: Date,
              captureStore: SQLiteCaptureStore? = nil) throws -> WorkspaceChange {
        guard let operation = operationId == nil ? try latestOperation() : try operation(with: operationId!) else {
            throw AgentServiceError(code: .notFound, message: "No agent operation is available to undo")
        }
        guard operation.undoneAt == nil else {
            throw AgentServiceError(code: .invalidState, message: "Agent operation was already undone")
        }
        // Actors cannot undo a journal they did not create in strict mode.
        guard actor == operation.actor || actor == "system" else {
            throw AgentServiceError(code: .permissionDenied, message: "Operation belongs to a different actor")
        }

        // Undo restores snapshots, so every row affected by this operation
        // must still be in the exact post-operation state. Otherwise a later
        // user or agent edit would be overwritten by this stale reversal.
        for step in operation.steps {
            let current = try currentPayload(for: step)
            let expected = step.afterPayload
            guard current == expected else {
                throw AgentServiceError(
                    code: .conflictStaleVersion,
                    message: "Record changed after the agent operation and cannot be undone safely",
                    hint: "Read the current record and resolve the newer change before retrying."
                )
            }
        }

        // Foreign keys: deletions go children first, insertions/updates go
        // parents first. Note files follow their owning task/event row.
        let ordered = operation.steps.sorted { lhs, rhs in
            // A step with no before-image undoes a creation (delete the new row);
            // everything else re-inserts or restores an existing row.
            let leftRank = lhs.beforePayload == nil ? Self.deletionRank(lhs.table) : Self.insertionRank(lhs.table)
            let rightRank = rhs.beforePayload == nil ? Self.deletionRank(rhs.table) : Self.insertionRank(rhs.table)
            if leftRank != rightRank { return leftRank < rightRank }
            // A child may be moved back to its original parent, rather than
            // deleted. Restore it before deleting the newly created parent.
            if (lhs.beforePayload == nil) != (rhs.beforePayload == nil) { return lhs.beforePayload != nil }
            return lhs.recordId.uuidString < rhs.recordId.uuidString
        }

        var changes: WorkspaceChange = []
        for step in ordered {
            changes.insert(Self.change(for: step.table))
            if step.beforePayload == nil { try requireNoDependentRows(for: step) }
            try Self.apply(step, database: database)
            if let files = step.beforeNoteFiles {
                try database.saveNoteFiles(files, task: step.table == .tasks, id: step.recordId)
            }
        }

        var undone = operation
        undone.undoneAt = now
        let payload = String(decoding: try JSONEncoder().encode(undone), as: UTF8.self)
        guard try database.execute(
            "UPDATE agent_operations SET payload=? WHERE id=?",
            [.text(payload), .text(operation.id.uuidString)]
        ) == 1 else { throw LocalStoreError.database("Could not mark agent operation undone") }
        return changes
    }

    // MARK: - Internals

    private func currentPayload(for step: AgentUndoStep) throws -> String? {
        guard let payload = try database.rows(
            "SELECT payload FROM \(step.table.rawValue) WHERE id=?",
            [.text(step.recordId.uuidString)]
        ).first else { return nil }
        return payload
    }

    /// A newly added child does not change the parent's payload. Never let a
    /// foreign-key cascade erase it out of the undo journal. At this point the
    /// journal's own child reversals have run; a conflict rolls them back too.
    private func requireNoDependentRows(for step: AgentUndoStep) throws {
        let queries: [(table: String, column: String)]
        switch step.table {
        case .collections: queries = [("tasks", "collection_id"), ("events", "collection_id")]
        case .tasks: queries = [("blocks", "task_id"), ("note_files", "task_id")]
        case .events: queries = [("note_files", "event_id")]
        case .blocks, .captures: return
        }
        for (table, column) in queries {
            let result = try database.rows(
                "SELECT 1 FROM \(table) WHERE \(column)=? LIMIT 1", [.text(step.recordId.uuidString)]
            )
            if !result.isEmpty {
                throw AgentServiceError(
                    code: .conflictStaleVersion,
                    message: "Undo would remove related records not reversed by this agent operation",
                    hint: "Keep this item or move its dependent records before retrying. No records were changed."
                )
            }
        }
    }

    private func decode(_ payload: String) throws -> AgentOperationRecord {
        try JSONDecoder().decode(AgentOperationRecord.self, from: Data(payload.utf8))
    }

    private static func change(for table: AgentUndoTable) -> WorkspaceChange {
        switch table {
        case .collections: return .collections
        case .tasks: return .tasks
        case .blocks: return .timeBlocks
        case .events: return .events
        case .captures: return .captures
        }
    }

    /// Order for restoring rows that existed before (update or re-insert).
    private static func insertionRank(_ table: AgentUndoTable) -> Int {
        switch table {
        case .collections: return 0
        case .tasks: return 1
        case .blocks: return 2
        case .events: return 3
        case .captures: return 4
        }
    }

    /// Order for removing rows that did not exist before the mutation.
    private static func deletionRank(_ table: AgentUndoTable) -> Int {
        switch table {
        case .blocks: return 0
        case .events: return 1
        case .tasks: return 2
        case .collections: return 3
        case .captures: return 4
        }
    }

    private static func apply(_ step: AgentUndoStep, database: LocalDatabase) throws {
        let id = step.recordId.uuidString
        if let before = step.beforePayload {
            let exists = try !database.rows("SELECT id FROM \(step.table.rawValue) WHERE id=?", [.text(id)]).isEmpty
            if exists {
                guard try database.execute(
                    "UPDATE \(step.table.rawValue) SET payload=? WHERE id=?",
                    [.text(before), .text(id)]
                ) == 1 else { throw LocalStoreError.missingRecord }
            } else {
                guard try database.execute(
                    "INSERT INTO \(step.table.rawValue)(id,payload) VALUES (?,?)",
                    [.text(id), .text(before)]
                ) == 1 else { throw LocalStoreError.database("Could not restore agent row") }
            }
            if step.beforeNoteFiles == nil, step.table == .tasks || step.table == .events {
                // No captured attachments: remove any attachments created by
                // the undone mutation so the row returns to its original state.
                try database.saveNoteFiles([], task: step.table == .tasks, id: step.recordId)
            }
        } else {
            _ = try database.execute("DELETE FROM \(step.table.rawValue) WHERE id=?", [.text(id)])
            if step.table == .tasks || step.table == .events {
                try database.saveNoteFiles([], task: step.table == .tasks, id: step.recordId)
            }
        }
    }
}
