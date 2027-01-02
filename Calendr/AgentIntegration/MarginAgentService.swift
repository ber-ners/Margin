//
//  MarginAgentService.swift
//  Calendr
//
//  Transport-agnostic agent service. All workspace writes happen inside
//  `LocalWorkspaceStore.mutate` and record a reversible row-snapshot journal so
//  a single operation (including a whole plan) can be undone atomically.
//  Public macOS APIs only.
//

import CryptoKit
import Foundation
import RxSwift

final class MarginAgentService {
    private let localWorkspaceStore: LocalWorkspaceStore
    private let captureStore: SQLiteCaptureStore
    private let focusStore: FocusStoring
    private let dateProvider: DateProviding
    private let operationStore: AgentOperationStore
    private let policyProvider: () -> AgentIntegrationPolicy

    init(localWorkspaceStore: LocalWorkspaceStore,
         captureStore: SQLiteCaptureStore,
         focusStore: FocusStoring,
         dateProvider: DateProviding,
         operationStore: AgentOperationStore,
         policyProvider: @escaping () -> AgentIntegrationPolicy) {
        self.localWorkspaceStore = localWorkspaceStore
        self.captureStore = captureStore
        self.focusStore = focusStore
        self.dateProvider = dateProvider
        self.operationStore = operationStore
        self.policyProvider = policyProvider
    }

    // MARK: - Entry point

    func handle(method: String, params: [String: JSONValue]?, actor: String = "agent") throws -> AgentDispatchResult {
        let policy = policyProvider()
        // Direct user-initiated undo from Margin Settings or the built-in AI card must remain
        // available even after the user disables Agent Integration or downgrades to Read-Only.
        let isSystemUndo = method == "undo.apply" && actor == "system"
        if !isSystemUndo {
            guard policy.enabled else {
                throw AgentServiceError(code: .permissionDenied, message: "Agent integration is disabled")
            }
        }
        let tier = Self.permissionTier(for: method)
        guard tier != .unknown else {
            throw AgentServiceError(code: .methodNotFound, message: "Unknown method: \(method)")
        }
        if !isSystemUndo {
            switch tier {
            case .read: break
            case .write:
                guard policy.accessMode == .readWrite else {
                    throw AgentServiceError(code: .permissionDenied, message: "Write access is not enabled")
                }
            case .delete:
                guard policy.accessMode == .readWrite else {
                    throw AgentServiceError(code: .permissionDenied, message: "Write access is not enabled")
                }
                guard policy.allowDelete else {
                    throw AgentServiceError(code: .deleteNotAllowed, message: "Delete access is not enabled")
                }
            case .unknown: break
            }
        }

        let arguments = params ?? [:]
        if tier != .read, let dryRun = arguments["dryRun"], !dryRun.isNull,
           dryRun != .bool(false), !["events.create", "events.update", "blocks.create", "blocks.move"].contains(method) {
            throw invalid("dryRun is unsupported for \(method)")
        }
        if method == "plan.apply", !policy.allowDelete {
            let hasDelete = (arguments["operations"]?.arrayValue ?? []).contains { op in
                op.objectValue?["type"]?.stringValue == "deleteTimeBlock"
                    || op.objectValue?["type"]?.stringValue == "deleteEvent"
            }
            if hasDelete {
                throw AgentServiceError(code: .deleteNotAllowed, message: "Delete operations are not enabled")
            }
        }
        // Include revision checks, conflict detection and response preparation
        // in the same snapshot as the write and its undo journal.
        // Pure read-only RPCs use the dedicated WAL read connection so heavy reads
        // (e.g. analytics.report) do not block UI or write transactions.
        let reading = tier == .read || arguments["dryRun"] == .bool(true)
        if reading {
            return try localWorkspaceStore.database.readTransaction { _ in
                try dispatch(method: method, arguments: arguments, actor: actor)
            }
        }
        return try localWorkspaceStore.database.inTransaction(readOnly: false) { _ in
            try dispatch(method: method, arguments: arguments, actor: actor)
        }
    }

    private func dispatch(method: String, arguments: [String: JSONValue], actor: String) throws -> AgentDispatchResult {
        switch method {
        case "system.status": return try systemStatus()
        case "schema.get": return try schemaGet(arguments)
        case "lists.list": return try listsList(arguments)
        case "lists.get": return try listsGet(arguments)
        case "lists.create": return try listsCreate(arguments, actor: actor)
        case "lists.update": return try listsUpdate(arguments, actor: actor)
        case "lists.delete": return try listsDelete(arguments, actor: actor)
        case "tasks.list": return try tasksList(arguments)
        case "tasks.get": return try tasksGet(arguments)
        case "tasks.create": return try tasksCreate(arguments, actor: actor)
        case "tasks.update": return try tasksUpdate(arguments, actor: actor)
        case "tasks.setCompleted": return try tasksSetCompleted(arguments, actor: actor)
        case "tasks.delete": return try tasksDelete(arguments, actor: actor)
        case "events.list": return try eventsList(arguments)
        case "events.get": return try eventsGet(arguments)
        case "events.create": return try eventsCreate(arguments, actor: actor)
        case "events.update": return try eventsUpdate(arguments, actor: actor)
        case "events.delete": return try eventsDelete(arguments, actor: actor)
        case "blocks.list": return try blocksList(arguments)
        case "blocks.get": return try blocksGet(arguments)
        case "blocks.create": return try blocksCreate(arguments, actor: actor)
        case "blocks.move": return try blocksMove(arguments, actor: actor)
        case "blocks.setCompleted": return try blocksSetCompleted(arguments, actor: actor)
        case "blocks.delete": return try blocksDelete(arguments, actor: actor)
        case "captures.list": return try capturesList(arguments)
        case "captures.add": return try capturesAdd(arguments, actor: actor)
        case "captures.update": return try capturesUpdate(arguments, actor: actor)
        case "captures.archive": return try capturesArchive(arguments, actor: actor)
        case "captures.restore": return try capturesRestore(arguments, actor: actor)
        case "captures.convert": return try capturesConvert(arguments, actor: actor)
        case "captures.delete": return try capturesDelete(arguments, actor: actor)
        case "plan.preview": return try planPreview(arguments)
        case "plan.apply": return try planApply(arguments, actor: actor)
        case "analytics.summary": return try analytics(arguments, report: false)
        case "analytics.report": return try analytics(arguments, report: true)
        case "history.list": return try historyList(arguments)
        case "undo.apply": return try undoApply(arguments, actor: actor)
        default: throw AgentServiceError(code: .methodNotFound, message: "Unknown method: \(method)")
        }
    }

    private enum Tier: String { case read, write, delete, unknown }

    private static let readMethods: Set<String> = [
        "system.status", "schema.get", "lists.list", "lists.get", "tasks.list", "tasks.get",
        "events.list", "events.get", "blocks.list", "blocks.get", "captures.list",
        "plan.preview", "analytics.summary", "analytics.report", "history.list"
    ]
    private static let dryRunMethods: Set<String> = [
        "events.create", "events.update", "blocks.create", "blocks.move"
    ]
    private static let deleteMethods: Set<String> = [
        "lists.delete", "tasks.delete", "events.delete", "blocks.delete", "captures.delete"
    ]

    /// Returns true when the call will execute exclusively inside a read-only transaction
    /// without mutating SQLite or publishing RxSwift workspace changes.
    static func isReadOnlyCall(method: String, params: [String: JSONValue]?) -> Bool {
        if readMethods.contains(method) { return true }
        if dryRunMethods.contains(method), params?["dryRun"] == .bool(true) { return true }
        return false
    }

    private static func permissionTier(for method: String) -> Tier {
        if readMethods.contains(method) { return .read }
        if deleteMethods.contains(method) { return .delete }
        let writes: Set<String> = [
            "lists.create", "lists.update", "tasks.create", "tasks.update", "tasks.setCompleted",
            "events.create", "events.update", "blocks.create", "blocks.move", "blocks.setCompleted",
            "captures.add", "captures.update", "captures.archive", "captures.restore",
            "captures.convert", "plan.apply", "undo.apply"
        ]
        return writes.contains(method) ? .write : .unknown
    }

    // MARK: - System & schema

    private func systemStatus() throws -> AgentDispatchResult {
        let policy = policyProvider()
        var version = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "unknown"
        if version.isEmpty { version = "unknown" }
        func count(_ table: String, whereClause: String = "") throws -> JSONValue {
            let query = "SELECT COUNT(*) FROM \(table) \(whereClause)"
            guard let count = try localWorkspaceStore.database.rows(query).first.flatMap(Int.init) else {
                throw LocalStoreError.database("Missing workspace count")
            }
            return .int(count)
        }
        let data: JSONValue = .object([
            "app": .string("Margin"),
            "appVersion": .string(version),
            "buildVariant": .string(BuildConfig.isDebug ? "debug" : "release"),
            "apiVersion": .string("1"),
            "accessMode": .string(policy.accessMode.rawValue),
            "allowDelete": .bool(policy.allowDelete),
            "enabled": .bool(policy.enabled),
            "port": .int(policy.port),
            "now": .string(AgentDateCodec.string(from: dateProvider.now)),
            "timeZone": .string(dateProvider.calendar.timeZone.identifier),
            "schemaVersion": .int(5),
            "counts": .object([
                "lists": try count("collections"),
                "tasks": try count("tasks"),
                "events": try count("events"),
                "blocks": try count("blocks"),
                "pendingCaptures": try count("captures", whereClause: "WHERE status='pending'")
            ])
        ])
        return AgentDispatchResult(makeResponse(data: data))
    }

    /// Static, machine-readable method catalog for MCP tool discovery.
    private func schemaGet(_ args: [String: JSONValue]) throws -> AgentDispatchResult {
        func param(_ name: String, _ type: String, _ required: Bool, _ description: String) -> JSONValue {
            .object(["name": .string(name), "type": .string(type),
                     "required": .bool(required), "description": .string(description)])
        }
        func op(_ name: String, _ tier: Tier, _ params: [JSONValue]) -> JSONValue {
            .object(["name": .string(name), "permission": .string(tier.rawValue),
                     "params": .array(params)])
        }
        let id = param("id", "uuid", true, "Record identifier")
        let ifMatch = param("ifMatch", "revision", false, "Expected revision for optimistic concurrency")
        let policy = param("conflictPolicy", "'fail'|'warn'|'allow'", false, "Schedule conflict handling (default warn)")
        let dryRun = param("dryRun", "boolean", false, "Validate without writing")
        let methods: [JSONValue] = [
            op("system.status", .read, []),
            op("schema.get", .read, [param("method", "string", false, "Return only this method")]),
            op("lists.list", .read, [param("kind", "'taskList'|'calendar'|'all'", false, "List kind (default all)")]),
            op("lists.get", .read, [id]),
            op("lists.create", .write, [param("title", "string", true, "List title"),
                                        param("kind", "'taskList'|'calendar'", false, "List kind"),
                                        param("colorHex", "string", false, "Hex color")]),
            op("lists.update", .write, [id, param("title", "string", false, "New title"),
                                        param("colorHex", "string", false, "New color"),
                                        param("isPinned", "boolean", false, "Pinned flag"),
                                        param("isVisible", "boolean", false, "Visible flag"), ifMatch]),
            op("lists.delete", .delete, [id, param("reassignTo", "uuid", false, "Destination list"), ifMatch]),
            op("tasks.list", .read, [param("bucket", "'inbox'|'today'|'scheduled'|'completed'|'all'", false, "Bucket (default all)"),
                                     param("listId", "uuid", false, "Filter list"),
                                     param("includeCompleted", "boolean", false, "Include completed tasks"),
                                     param("query", "string", false, "Case-insensitive text query"),
                                     param("dueBefore", "date", false, "Due before"),
                                     param("dueAfter", "date", false, "Due after"),
                                     param("limit", "integer", false, "Maximum results (default 200)")]),
            op("tasks.get", .read, [id, param("includeBlocks", "boolean", false, "Include time blocks (default true)")]),
            op("tasks.create", .write, [param("title", "string", true, "Task title"),
                                        param("listId", "uuid", false, "Task list"),
                                        param("notes", "string", false, "Notes (includes safe file links)"),
                                        param("dueDate", "date", false, "Due date"),
                                        param("isAllDayDue", "boolean", false, "All-day due date")]),
            op("tasks.update", .write, [id, param("title", "string", false, "New title"),
                                        param("notes", "string", false, "New notes"),
                                        param("clearNotes", "boolean", false, "Clear notes"),
                                        param("listId", "uuid", false, "Move to list"),
                                        param("dueDate", "date", false, "New due date"),
                                        param("clearDueDate", "boolean", false, "Clear due date"),
                                        param("isAllDayDue", "boolean", false, "All-day due date"), ifMatch]),
            op("tasks.setCompleted", .write, [id, param("isCompleted", "boolean", true, "Completion state"), ifMatch]),
            op("tasks.delete", .delete, [id, ifMatch]),
            op("events.list", .read, [param("from", "date", false, "Range start"),
                                      param("to", "date", false, "Range end"),
                                      param("listId", "uuid", false, "Calendar filter"),
                                      param("query", "string", false, "Text query"),
                                      param("limit", "integer", false, "Maximum results")]),
            op("events.get", .read, [id]),
            op("events.create", .write, [param("title", "string", true, "Event title"),
                                         param("listId", "uuid", false, "Calendar"),
                                         param("startDate", "date", true, "Start"),
                                         param("endDate", "date", true, "End"),
                                         param("isAllDay", "boolean", false, "All-day"),
                                         param("location", "string", false, "Location"),
                                         param("url", "url", false, "Safe http/https/mailto URL"),
                                         param("notes", "string", false, "Notes"),
                                         param("alertOffset", "seconds", false, "Alert lead time"), policy, dryRun]),
            op("events.update", .write, [id, param("title", "string", false, "New title"),
                                         param("listId", "uuid", false, "Calendar"),
                                         param("startDate", "date", false, "Start"),
                                         param("endDate", "date", false, "End"),
                                         param("isAllDay", "boolean", false, "All-day"),
                                         param("location", "string", false, "Location"),
                                         param("clearLocation", "boolean", false, "Clear location"),
                                         param("url", "url", false, "Safe URL"),
                                         param("clearUrl", "boolean", false, "Clear URL"),
                                         param("notes", "string", false, "Notes"),
                                         param("clearNotes", "boolean", false, "Clear notes"),
                                         param("alertOffset", "seconds", false, "Alert lead time"),
                                         param("clearAlert", "boolean", false, "Clear alert"), ifMatch, policy, dryRun]),
            op("events.delete", .delete, [id, ifMatch]),
            op("blocks.list", .read, [param("from", "date", false, "Range start"),
                                      param("to", "date", false, "Range end"),
                                      param("taskId", "uuid", false, "Task filter"),
                                      param("listId", "uuid", false, "List filter"),
                                      param("includeCompleted", "boolean", false, "Include completed (default true)")]),
            op("blocks.get", .read, [id]),
            op("blocks.create", .write, [param("taskId", "uuid", true, "Owning task"),
                                         param("startDate", "date", true, "Start"),
                                         param("endDate", "date", true, "End (at least 5 minutes)"),
                                         param("alertOffset", "seconds", false, "Alert lead time"), policy, dryRun]),
            op("blocks.move", .write, [id, param("startDate", "date", true, "Start"),
                                       param("endDate", "date", true, "End"), ifMatch, policy, dryRun]),
            op("blocks.setCompleted", .write, [id, param("isCompleted", "boolean", true, "Completion state"), ifMatch]),
            op("blocks.delete", .delete, [id, ifMatch]),
            op("captures.list", .read, [param("status", "'pending'|'converted'|'archived'|'all'", false, "Status"),
                                        param("query", "string", false, "Text query"),
                                        param("limit", "integer", false, "Maximum results")]),
            op("captures.add", .write, [param("text", "string", true, "Capture text")]),
            op("captures.update", .write, [id, param("text", "string", true, "New text"), ifMatch]),
            op("captures.archive", .write, [id, ifMatch]),
            op("captures.restore", .write, [id, ifMatch]),
            op("captures.convert", .write, [id, param("kind", "'task'|'event'", true, "Conversion target"),
                                            param("listId", "uuid", false, "Destination list"),
                                            param("dueDate", "date", false, "Task due date"),
                                            param("startDate", "date", false, "Event start"),
                                            param("endDate", "date", false, "Event end"),
                                            param("isAllDay", "boolean", false, "All-day event"),
                                            param("archive", "boolean", false, "Archive capture (default true)"),
                                            policy, ifMatch]),
            op("captures.delete", .delete, [id, ifMatch]),
            op("plan.preview", .read, [param("summary", "string", false, "Plan label"),
                                       param("conflictPolicy", "'fail'|'warn'|'allow'", false, "Conflict handling"),
                                       param("operations", "array", true, "Ordered operation list")]),
            op("plan.apply", .write, [param("summary", "string", false, "Plan label"),
                                      param("conflictPolicy", "'fail'|'warn'|'allow'", false, "Conflict handling"),
                                      param("requestId", "uuid", false, "Stable idempotency key for this exact plan"),
                                      param("operations", "array", true, "Ordered operation list")]),
            op("analytics.summary", .read, [param("period", "'day'|'week'|'month'", false, "Period (default week)"),
                                            param("date", "date", false, "Selected date"),
                                            param("listId", "uuid", false, "List filter")]),
            op("analytics.report", .read, [param("period", "'day'|'week'|'month'", false, "Period (default week)"),
                                           param("date", "date", false, "Selected date"),
                                           param("listId", "uuid", false, "List filter")]),
            op("history.list", .read, [param("limit", "integer", false, "Maximum results (default 20)"),
                                       param("includeUndone", "boolean", false, "Include undone operations")]),
            op("undo.apply", .delete, [param("operationId", "uuid", true, "Exact operation to undo")])
        ]
        let selectedMethods: [JSONValue]
        if let name = try optionalString(args, "method") {
            selectedMethods = methods.filter { $0.objectValue?["name"]?.stringValue == name }
            guard !selectedMethods.isEmpty else {
                throw AgentServiceError(code: .methodNotFound, message: "Unknown method: \(name)")
            }
        } else {
            selectedMethods = methods
        }
        let data: JSONValue = .object([
            "apiVersion": .string("1"),
            "methods": .array(selectedMethods),
            "permissionTiers": .array(["read", "write", "delete"]),
            "errorCodes": .object(Dictionary(uniqueKeysWithValues: AgentErrorCode.allCases.map {
                ($0.rawValue, JSONValue.object(["rpcCode": .int($0.rpcCode), "description": .string($0.description)]))
            }))
        ])
        return AgentDispatchResult(makeResponse(data: data))
    }

    // MARK: - Parameter helpers

    private func invalid(_ message: String, hint: String? = nil) -> AgentServiceError {
        AgentServiceError(code: .invalidParams, message: message, hint: hint)
    }

    private func requireString(_ params: [String: JSONValue], _ key: String) throws -> String {
        guard let value = params[key]?.stringValue, !value.isEmpty else { throw invalid("\(key) must be a non-empty string") }
        return value
    }

    private func optionalString(_ params: [String: JSONValue], _ key: String) throws -> String? {
        guard let value = params[key], !value.isNull else { return nil }
        guard let text = value.stringValue else { throw invalid("\(key) must be a string") }
        return text
    }

    private func requireUUID(_ params: [String: JSONValue], _ key: String) throws -> UUID {
        let text = try requireString(params, key)
        guard let id = UUID(uuidString: text) else { throw invalid("\(key) must be a UUID") }
        return id
    }

    private func optionalUUID(_ params: [String: JSONValue], _ key: String) throws -> UUID? {
        guard let text = try optionalString(params, key) else { return nil }
        guard let id = UUID(uuidString: text) else { throw invalid("\(key) must be a UUID") }
        return id
    }

    private func requireDate(_ params: [String: JSONValue], _ key: String) throws -> Date {
        let text = try requireString(params, key)
        guard let date = AgentDateCodec.date(from: text, calendar: dateProvider.calendar) else {
            throw invalid("\(key) must be an ISO-8601 date or YYYY-MM-DD")
        }
        return date
    }

    private func optionalDate(_ params: [String: JSONValue], _ key: String) throws -> Date? {
        guard let text = try optionalString(params, key) else { return nil }
        guard let date = AgentDateCodec.date(from: text, calendar: dateProvider.calendar) else {
            throw invalid("\(key) must be an ISO-8601 date or YYYY-MM-DD")
        }
        return date
    }

    private func completionState(_ params: [String: JSONValue]) throws -> Bool {
        guard let value = params["isCompleted"]?.boolValue else { throw invalid("isCompleted must be a boolean") }
        return value
    }

    private func optionalBool(_ params: [String: JSONValue], _ key: String, default fallback: Bool = false) throws -> Bool {
        guard let value = params[key], !value.isNull else { return fallback }
        guard let flag = value.boolValue else { throw invalid("\(key) must be a boolean") }
        return flag
    }

    private func optionalInt(_ params: [String: JSONValue], _ key: String, default fallback: Int) throws -> Int {
        guard let value = params[key], !value.isNull else { return fallback }
        guard let number = value.intValue else { throw invalid("\(key) must be an integer") }
        return number
    }

    private func optionalDouble(_ params: [String: JSONValue], _ key: String) throws -> Double? {
        guard let value = params[key], !value.isNull else { return nil }
        guard let number = value.doubleValue else { throw invalid("\(key) must be a number") }
        return number
    }

    private func optionalPolicy(_ params: [String: JSONValue]) throws -> AgentConflictPolicy {
        guard let text = try optionalString(params, "conflictPolicy") else { return .warn }
        guard let policy = AgentConflictPolicy(rawValue: text) else {
            throw invalid("conflictPolicy must be fail, warn, or allow")
        }
        return policy
    }

    private func validateRevision(_ current: Date, _ expected: String?) throws {
        guard let expected else { return }
        let actual = AgentRevision.forUpdatedAt(current)
        guard expected == actual else {
            throw AgentServiceError(
                code: .conflictStaleVersion,
                message: "Record changed since it was read (expected revision \(expected), found \(actual))",
                hint: "Re-read the record and retry with its current revision."
            )
        }
    }

    private func makeResponse(data: JSONValue, warnings: [String] = [], operationId: UUID? = nil) -> AgentServiceResponse {
        AgentServiceResponse(operationId: operationId, data: data, warnings: warnings)
    }

    private func agentEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(AgentDateCodec.string(from: date))
        }
        return encoder
    }

    private func json<T: Encodable>(_ value: T) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: agentEncoder().encode(value))
    }

    private func jsonArray<T: Encodable>(_ values: [T]) throws -> JSONValue {
        let encoder = agentEncoder()
        return .array(try values.map {
            try JSONDecoder().decode(JSONValue.self, from: encoder.encode($0))
        })
    }

    private func payloadString<T: Encodable>(_ value: T) throws -> String {
        String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
    }

    private func noteFilesIfAny(task: Bool, id: UUID) throws -> [NoteFile]? {
        let files = try localWorkspaceStore.database.noteFiles(task: task, id: id)
        return files.isEmpty ? nil : files
    }

    private var now: Date { dateProvider.now }

    /// Normalize missing user-supplied IDs at the service boundary, but do not
    /// swallow query/decoding errors or an unexpected missing internal relation.
    private func requestedRecord<T: WorkspaceRecord>(_ type: T.Type, _ id: UUID, kind: String) throws -> T {
        do {
            return try localWorkspaceStore.record(type, id)
        } catch LocalStoreError.missingRecord {
            throw AgentServiceError(code: .notFound, message: "\(kind) \(id.uuidString) was not found")
        }
    }

    private func collection(_ id: UUID, kind: LocalCollectionKind) throws -> LocalCollection {
        let value = try requestedRecord(LocalCollection.self, id, kind: "List")
        guard value.kind == kind else {
            throw invalid("List \(id.uuidString) is not a \(kind.rawValue)")
        }
        return value
    }

    private func defaultListID(_ kind: LocalCollectionKind) throws -> UUID {
        let all = try localWorkspaceStore.collectionSnapshot()
        guard let value = all.first(where: { $0.kind == kind && $0.isDefault })
                ?? all.first(where: { $0.kind == kind }) else {
            throw AgentServiceError(code: .invalidState, message: "No \(kind.rawValue) list exists")
        }
        return value.id
    }

    private func nextSortOrder(_ listID: UUID) throws -> Int {
        let rows = try localWorkspaceStore.database.rows(
            "SELECT COALESCE(MAX(json_extract(payload,'$.sortOrder')), -1)+1 FROM tasks WHERE collection_id=?",
            [.text(listID.uuidString)]
        )
        return Int(rows.first ?? "") ?? 0
    }

    private func record(table: String, id: UUID) throws -> String? {
        guard let payload = try localWorkspaceStore.database.rows(
            "SELECT payload FROM \(table) WHERE id=?", [.text(id.uuidString)]
        ).first else { return nil }
        return payload
    }

    private func commit(journal: AgentUndoJournal, actor: String, method: String,
                        summary: String, operationID: UUID = UUID(),
                        planReceipt: AgentPlanReceipt? = nil) throws -> UUID {
        try journal.captureAfterImages(from: localWorkspaceStore.database)
        let operation = AgentOperationRecord(
            id: operationID, createdAt: now, actor: actor, method: method,
            summary: summary, steps: journal.steps, planReceipt: planReceipt
        )
        try operationStore.record(operation: operation)
        return operation.id
    }

    /// Runs a write transaction and only publishes the deferred observer
    /// notification once SQLite has committed; a throw discards it.
    private func mutate<T>(changes: WorkspaceChange, _ work: () throws -> T) throws -> T {
        try localWorkspaceStore.mutate(changes: changes) {
            let value = try work()
            if changes.contains(.captures) {
                captureStore.notifyAfterCommit()
            }
            return value
        }
    }
}

// MARK: - Lists

extension MarginAgentService {
    func listsList(_ params: [String: JSONValue]) throws -> AgentDispatchResult {
        let kind = try optionalString(params, "kind") ?? "all"
        let values = try localWorkspaceStore.collectionSnapshot().filter {
            kind == "all" || $0.kind.rawValue == kind
        }
        return AgentDispatchResult(makeResponse(data: .object([
            "lists": try jsonArray(values.map(ListDTO.init))
        ])))
    }

    func listsGet(_ params: [String: JSONValue]) throws -> AgentDispatchResult {
        let id = try requireUUID(params, "id")
        let value = try requestedRecord(LocalCollection.self, id, kind: "List")
        return AgentDispatchResult(makeResponse(data: .object(["list": try json(ListDTO(value))])))
    }

    func listsCreate(_ params: [String: JSONValue], actor: String) throws -> AgentDispatchResult {
        let title = try requireString(params, "title")
        let kindRaw = try optionalString(params, "kind") ?? "taskList"
        guard let kind = LocalCollectionKind(rawValue: kindRaw) else { throw invalid("kind must be taskList or calendar") }
        let colorHex = try optionalString(params, "colorHex") ?? "#4285F4"
        let date = now
        let existing = try localWorkspaceStore.collectionSnapshot().filter { $0.kind == kind }
        let value = LocalCollection(
            kind: kind, title: title, colorHex: colorHex,
            sortOrder: (existing.map(\.sortOrder).max() ?? -1) + 1,
            isDefault: existing.isEmpty,
            createdAt: date, updatedAt: date
        )
        let journal = AgentUndoJournal()
        let operationId = try mutate(changes: .collections) {
            journal.capture(table: .collections, recordId: value.id, beforePayload: nil)
            try localWorkspaceStore.database.execute(
                "INSERT INTO collections(id,payload) VALUES (?,?)",
                [.text(value.id.uuidString), .text(try payloadString(value))]
            )
            return try commit(journal: journal, actor: actor, method: "lists.create",
                              summary: "Created list \(title)")
        }
        return AgentDispatchResult(makeResponse(data: .object(["list": try json(ListDTO(value))]), operationId: operationId))
    }

    func listsUpdate(_ params: [String: JSONValue], actor: String) throws -> AgentDispatchResult {
        let id = try requireUUID(params, "id")
        var value = try requestedRecord(LocalCollection.self, id, kind: "List")
        try validateRevision(value.updatedAt, try optionalString(params, "ifMatch"))
        if let title = try optionalString(params, "title") { value.title = title }
        if let colorHex = try optionalString(params, "colorHex") { value.colorHex = colorHex }
        if let pinned = params["isPinned"], !pinned.isNull {
            guard let flag = pinned.boolValue else { throw invalid("isPinned must be a boolean") }
            value.isPinned = flag
        }
        if let visible = params["isVisible"], !visible.isNull {
            guard let flag = visible.boolValue else { throw invalid("isVisible must be a boolean") }
            value.isVisible = flag
        }
        guard !value.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw invalid("title must not be empty") }
        value.updatedAt = now
        let journal = AgentUndoJournal()
        let operationId = try mutate(changes: .collections) {
            journal.capture(table: .collections, recordId: id,
                            beforePayload: try record(table: "collections", id: id))
            try localWorkspaceStore.database.execute(
                "UPDATE collections SET payload=? WHERE id=?",
                [.text(try payloadString(value)), .text(id.uuidString)]
            )
            return try commit(journal: journal, actor: actor, method: "lists.update",
                              summary: "Updated list \(value.title)")
        }
        return AgentDispatchResult(makeResponse(data: .object(["list": try json(ListDTO(value))]), operationId: operationId))
    }

    func listsDelete(_ params: [String: JSONValue], actor: String) throws -> AgentDispatchResult {
        let id = try requireUUID(params, "id")
        let revision = try optionalString(params, "ifMatch")
        let destination = try optionalUUID(params, "reassignTo")
        let operationId = try mutate(changes: [.collections, .tasks, .timeBlocks, .events]) {
            let source = try requestedRecord(LocalCollection.self, id, kind: "List")
            try validateRevision(source.updatedAt, revision)
            let remaining = try localWorkspaceStore.collectionSnapshot().filter { $0.id != id && $0.kind == source.kind }
            guard !remaining.isEmpty else { throw invalid("Cannot delete the last \(source.kind.rawValue) list") }
            let target = destination ?? (source.isDefault ? remaining[0].id : nil)
            // Reassignment must target a list of the same kind.
            if let target {
                _ = try collection(target, kind: source.kind)
                guard target != id else { throw invalid("reassignTo must differ from id") }
            }
            let date = now
            let journal = AgentUndoJournal()
            if let target {
                // Move tasks, preserving their relative order after the target's max.
                let displaced = try localWorkspaceStore.all(
                    LocalTask.self, "WHERE collection_id=? ORDER BY json_extract(payload,'$.sortOrder'), id",
                    [.text(id.uuidString)]
                )
                var order = try nextSortOrder(target)
                for var task in displaced {
                    journal.capture(table: .tasks, recordId: task.id,
                                    beforePayload: try record(table: "tasks", id: task.id))
                    task.collectionId = target
                    task.sortOrder = order
                    task.updatedAt = date
                    try localWorkspaceStore.database.execute(
                        "UPDATE tasks SET payload=? WHERE id=?",
                        [.text(try payloadString(task)), .text(task.id.uuidString)]
                    )
                    order += 1
                }
                for var event in try localWorkspaceStore.all(LocalEvent.self, "WHERE collection_id=?", [.text(id.uuidString)]) {
                    journal.capture(table: .events, recordId: event.id,
                                    beforePayload: try record(table: "events", id: event.id))
                    event.collectionId = target
                    event.updatedAt = date
                    try localWorkspaceStore.database.execute(
                        "UPDATE events SET payload=? WHERE id=?",
                        [.text(try payloadString(event)), .text(event.id.uuidString)]
                    )
                }
            } else {
                // Children cascade with the collection; snapshot blocks and
                // tasks (and their note files) so undo can restore all of them.
                for task in try localWorkspaceStore.all(LocalTask.self, "WHERE collection_id=?", [.text(id.uuidString)]) {
                    for block in try localWorkspaceStore.all(LocalTimeBlock.self, "WHERE task_id=?", [.text(task.id.uuidString)]) {
                        journal.capture(table: .blocks, recordId: block.id,
                                        beforePayload: try record(table: "blocks", id: block.id))
                    }
                    journal.capture(table: .tasks, recordId: task.id,
                                    beforePayload: try record(table: "tasks", id: task.id),
                                    beforeNoteFiles: try noteFilesIfAny(task: true, id: task.id))
                }
                for event in try localWorkspaceStore.all(LocalEvent.self, "WHERE collection_id=?", [.text(id.uuidString)]) {
                    journal.capture(table: .events, recordId: event.id,
                                    beforePayload: try record(table: "events", id: event.id),
                                    beforeNoteFiles: try noteFilesIfAny(task: false, id: event.id))
                }
            }
            journal.capture(table: .collections, recordId: id,
                            beforePayload: try record(table: "collections", id: id))
            try localWorkspaceStore.database.execute("DELETE FROM collections WHERE id=?", [.text(id.uuidString)])
            if source.isDefault, var replacement = try localWorkspaceStore.collectionSnapshot().first(where: {
                $0.kind == source.kind && (target == nil || $0.id == target)
            }) {
                journal.capture(table: .collections, recordId: replacement.id,
                                beforePayload: try record(table: "collections", id: replacement.id))
                replacement.isDefault = true
                replacement.updatedAt = date
                try localWorkspaceStore.database.execute(
                    "UPDATE collections SET payload=? WHERE id=?",
                    [.text(try payloadString(replacement)), .text(replacement.id.uuidString)]
                )
            }
            return try commit(journal: journal, actor: actor, method: "lists.delete",
                              summary: "Deleted list \(source.title)")
        }
        return AgentDispatchResult(makeResponse(data: .object(["deleted": .bool(true)]), operationId: operationId))
    }
}

// MARK: - Tasks

extension MarginAgentService {
    func tasksList(_ params: [String: JSONValue]) throws -> AgentDispatchResult {
        let bucketRaw = try optionalString(params, "bucket") ?? "all"
        guard ["inbox", "today", "scheduled", "completed", "all"].contains(bucketRaw) else {
            throw invalid("bucket must be inbox, today, scheduled, completed, or all")
        }
        let listId = try optionalUUID(params, "listId")
        let includeCompleted = try optionalBool(params, "includeCompleted")
        let query = try optionalString(params, "query")
        let dueBefore = try optionalDate(params, "dueBefore")
        let dueAfter = try optionalDate(params, "dueAfter")
        let limit = max(0, try optionalInt(params, "limit", default: 200))
        let date = now
        let calendar = dateProvider.calendar
        let todayStart = calendar.startOfDay(for: date)
        let needsSchedule = ["inbox", "today", "scheduled"].contains(bucketRaw)
        let scheduledIDs: Set<String> = needsSchedule
            ? Set(try localWorkspaceStore.database.rows("SELECT DISTINCT task_id FROM blocks"))
            : []
        var todayIDs = Set<String>()
        if bucketRaw == "today", let end = calendar.dateInterval(of: .day, for: date)?.end {
            todayIDs = Set(try localWorkspaceStore.database.rows(
                "SELECT DISTINCT task_id FROM blocks WHERE start < ? AND end > ?", [.date(end), .date(todayStart)]
            ))
        }
        let tasks = try localWorkspaceStore.taskSnapshot().filter { task in
            if let listId, task.collectionId != listId { return false }
            if !includeCompleted, bucketRaw != "completed", task.isCompleted { return false }
            if let query, !task.matches(query: query) { return false }
            if let dueBefore, !(task.dueDate.map { $0 < dueBefore } ?? false) { return false }
            if let dueAfter, !(task.dueDate.map { $0 > dueAfter } ?? false) { return false }
            let scheduled = needsSchedule && scheduledIDs.contains(task.id.uuidString)
            switch bucketRaw {
            case "completed": return task.isCompleted
            case "inbox": return !scheduled && task.dueDate == nil
            case "today":
                if scheduled { return todayIDs.contains(task.id.uuidString) }
                guard let due = task.dueDate else { return false }
                return calendar.isDate(due, inSameDayAs: todayStart)
            case "scheduled": return scheduled || task.dueDate != nil
            default: return true
            }
        }
        .prefix(limit)
        .map { TaskDTO($0) }
        return AgentDispatchResult(makeResponse(data: .object(["tasks": try jsonArray(tasks)])))
    }

    func tasksGet(_ params: [String: JSONValue]) throws -> AgentDispatchResult {
        let id = try requireUUID(params, "id")
        let includeBlocks = try optionalBool(params, "includeBlocks", default: true)
        let task = try requestedRecord(LocalTask.self, id, kind: "Task")
        var data: [String: JSONValue] = ["task": try json(TaskDTO(task))]
        if includeBlocks {
            let blocks = try localWorkspaceStore.all(LocalTimeBlock.self, "WHERE task_id=?", [.text(id.uuidString)])
            data["blocks"] = try jsonArray(blocks.map { TimeBlockDTO($0, taskCompleted: task.isCompleted) })
        }
        return AgentDispatchResult(makeResponse(data: .object(data)))
    }

    func tasksCreate(_ params: [String: JSONValue], actor: String) throws -> AgentDispatchResult {
        let title = try requireString(params, "title")
        let listId = try optionalUUID(params, "listId") ?? defaultListID(.taskList)
        _ = try collection(listId, kind: .taskList)
        let notes = try optionalString(params, "notes")
        let dueDate = try optionalDate(params, "dueDate")
        let isAllDay = try optionalBool(params, "isAllDayDue")
        let date = now
        let value = LocalTask(
            collectionId: listId, title: title, notes: notes, dueDate: dueDate,
            isAllDayDue: isAllDay, sortOrder: try nextSortOrder(listId),
            createdAt: date, updatedAt: date
        )
        let journal = AgentUndoJournal()
        let operationId = try mutate(changes: .tasks) {
            journal.capture(table: .tasks, recordId: value.id, beforePayload: nil)
            try localWorkspaceStore.database.execute(
                "INSERT INTO tasks(id,payload) VALUES (?,?)",
                [.text(value.id.uuidString), .text(try payloadString(value))]
            )
            return try commit(journal: journal, actor: actor, method: "tasks.create",
                              summary: "Created task \(title)")
        }
        return AgentDispatchResult(makeResponse(data: .object(["task": try json(TaskDTO(value))]), operationId: operationId))
    }

    func tasksUpdate(_ params: [String: JSONValue], actor: String) throws -> AgentDispatchResult {
        let id = try requireUUID(params, "id")
        var value = try requestedRecord(LocalTask.self, id, kind: "Task")
        try validateRevision(value.updatedAt, try optionalString(params, "ifMatch"))
        if let title = try optionalString(params, "title") { value.title = title }
        if let notes = try optionalString(params, "notes") { value.notes = notes }
        if try optionalBool(params, "clearNotes") { value.notes = nil }
        if let listId = try optionalUUID(params, "listId") {
            _ = try collection(listId, kind: .taskList)
            value.collectionId = listId
            value.sortOrder = try nextSortOrder(listId)
        }
        if let dueDate = try optionalDate(params, "dueDate") { value.dueDate = dueDate }
        if try optionalBool(params, "clearDueDate") { value.dueDate = nil }
        if let allDay = params["isAllDayDue"], !allDay.isNull {
            guard let flag = allDay.boolValue else { throw invalid("isAllDayDue must be a boolean") }
            value.isAllDayDue = flag
        }
        value.updatedAt = now
        let journal = AgentUndoJournal()
        let operationId = try mutate(changes: .tasks) {
            journal.capture(table: .tasks, recordId: id,
                            beforePayload: try record(table: "tasks", id: id))
            try localWorkspaceStore.database.execute(
                "UPDATE tasks SET payload=? WHERE id=?",
                [.text(try payloadString(value)), .text(id.uuidString)]
            )
            return try commit(journal: journal, actor: actor, method: "tasks.update",
                              summary: "Updated task \(value.title)")
        }
        return AgentDispatchResult(makeResponse(data: .object(["task": try json(TaskDTO(value))]), operationId: operationId))
    }

    func tasksSetCompleted(_ params: [String: JSONValue], actor: String) throws -> AgentDispatchResult {
        let id = try requireUUID(params, "id")
        let completed = try completionState(params)
        var task = try requestedRecord(LocalTask.self, id, kind: "Task")
        try validateRevision(task.updatedAt, try optionalString(params, "ifMatch"))
        let date = now
        var blocks = try localWorkspaceStore.all(LocalTimeBlock.self, "WHERE task_id=?", [.text(id.uuidString)])
        let journal = AgentUndoJournal()
        let operationId = try mutate(changes: [.tasks, .timeBlocks]) {
            for index in blocks.indices {
                var block = blocks[index]
                guard block.isCompleted != completed else { continue }
                journal.capture(table: .blocks, recordId: block.id,
                                beforePayload: try record(table: "blocks", id: block.id))
                block.isCompleted = completed
                block.updatedAt = date
                try localWorkspaceStore.database.execute(
                    "UPDATE blocks SET payload=? WHERE id=?",
                    [.text(try payloadString(block)), .text(block.id.uuidString)]
                )
                blocks[index] = block
            }
            journal.capture(table: .tasks, recordId: id,
                            beforePayload: try record(table: "tasks", id: id))
            task.isCompleted = completed
            task.completedAt = completed ? date : nil
            task.updatedAt = date
            try localWorkspaceStore.database.execute(
                "UPDATE tasks SET payload=? WHERE id=?",
                [.text(try payloadString(task)), .text(id.uuidString)]
            )
            return try commit(journal: journal, actor: actor, method: "tasks.setCompleted",
                              summary: "Marked task \(task.title) \(completed ? "done" : "open")")
        }
        return AgentDispatchResult(makeResponse(
            data: .object(["task": try json(TaskDTO(task)),
                          "blocks": try jsonArray(blocks.map { TimeBlockDTO($0, taskCompleted: task.isCompleted) })]),
            operationId: operationId
        ))
    }

    func tasksDelete(_ params: [String: JSONValue], actor: String) throws -> AgentDispatchResult {
        let id = try requireUUID(params, "id")
        let revision = try optionalString(params, "ifMatch")
        let operationId = try mutate(changes: [.tasks, .timeBlocks]) {
            let task = try requestedRecord(LocalTask.self, id, kind: "Task")
            try validateRevision(task.updatedAt, revision)
            // Snapshot dependent rows while holding the same write transaction
            // as the cascade, so a concurrent edit cannot escape the journal.
            let blocks = try localWorkspaceStore.all(LocalTimeBlock.self, "WHERE task_id=?", [.text(id.uuidString)])
            let files = try localWorkspaceStore.database.noteFiles(task: true, id: id)
            let journal = AgentUndoJournal()
            for block in blocks {
                journal.capture(table: .blocks, recordId: block.id,
                                beforePayload: try record(table: "blocks", id: block.id))
            }
            journal.capture(table: .tasks, recordId: id,
                            beforePayload: try record(table: "tasks", id: id),
                            beforeNoteFiles: files.isEmpty ? nil : files)
            try localWorkspaceStore.database.execute("DELETE FROM tasks WHERE id=?", [.text(id.uuidString)])
            return try commit(journal: journal, actor: actor, method: "tasks.delete",
                              summary: "Deleted task \(task.title)")
        }
        return AgentDispatchResult(makeResponse(data: .object(["deleted": .bool(true)]), operationId: operationId))
    }
}

private extension LocalTask {
    func matches(query: String) -> Bool {
        let fields = [title, notes ?? ""]
        return query.split(whereSeparator: \.isWhitespace).allSatisfy { term in
            fields.contains { $0.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }
}

// MARK: - Schedule conflicts

extension MarginAgentService {
    private struct ScheduleCandidate {
        let id: UUID
        let kind: String
        let title: String
        let start: Date
        let end: Date
    }

    private func overlapSeconds(_ start: Date, _ end: Date, _ other: ScheduleCandidate) -> TimeInterval {
        max(0, min(end, other.end).timeIntervalSince(max(start, other.start)))
    }

    /// Detect overlaps with events and incomplete time blocks, excluding the edited row.
    private func conflicts(for start: Date, end: Date, excluded: UUID?) throws -> [AgentConflictWarning] {
        let calendar = dateProvider.calendar
        var candidates: [ScheduleCandidate] = []
        // Pad the SQL range by ±48h so all-day events across any timezone or DST boundary
        // are always included without scanning years of unrelated historical events.
        let paddedStart = start.addingTimeInterval(-172_800)
        let paddedEnd = end.addingTimeInterval(172_800)
        let nearbyEvents = try localWorkspaceStore.all(
            LocalEvent.self,
            "WHERE start < ? AND end > ? ORDER BY start, id",
            [.date(paddedEnd), .date(paddedStart)]
        )
        for event in nearbyEvents {
            // All-day events occupy their whole calendar days, matching the calendar UI.
            let range = effectiveEventInterval(start: event.startDate, end: event.endDate,
                                               isAllDay: event.isAllDay, calendar: calendar)
            candidates.append(ScheduleCandidate(id: event.id, kind: "event", title: event.title,
                                                start: range.start, end: range.end))
        }
        let allBlocks = try localWorkspaceStore.intersecting(LocalTimeBlock.self, start, end)
        let tasks = try localWorkspaceStore.tasks(with: Set(allBlocks.map(\.taskId)))
        for block in allBlocks {
            // A block drops out of conflict checks once its own session or its
            // owning task is explicitly completed; legacy blocks with no
            // per-session flag (nil) follow the task's completion state.
            let completed = block.isCompleted == true
                || (block.isCompleted == nil && tasks[block.taskId]?.isCompleted == true)
            guard !completed else { continue }
            candidates.append(ScheduleCandidate(id: block.id, kind: "timeBlock", title: tasks[block.taskId]?.title ?? "Time block",
                                                start: block.startDate, end: block.endDate))
        }
        return candidates.compactMap { candidate in
            guard candidate.id != excluded else { return nil }
            let seconds = overlapSeconds(start, end, candidate)
            guard seconds > 0 else { return nil }
            return AgentConflictWarning(itemId: candidate.id, kind: candidate.kind, title: candidate.title,
                                        startDate: candidate.start, endDate: candidate.end,
                                        overlapSeconds: seconds)
        }
        .sorted { $0.startDate < $1.startDate }
    }

    private func resolve(conflicts: [AgentConflictWarning], policy: AgentConflictPolicy) throws -> (
        warnings: [String], value: JSONValue
    ) {
        let encoded = conflicts.compactMap { try? json($0) }
        guard !conflicts.isEmpty else { return ([], .array(encoded)) }
        switch policy {
        case .fail:
            throw AgentServiceError(
                code: .conflictSchedule,
                message: "Schedule overlaps \(conflicts.count) existing item(s)",
                hint: "Choose a different time, set conflictPolicy to warn, or delete the conflicting item.",
                details: .array(encoded)
            )
        case .warn:
            let messages = conflicts.map {
                "Overlaps \($0.kind) '\($0.title)' by \(Int($0.overlapSeconds))s"
            }
            return (messages, .array(encoded))
        case .allow:
            return ([], .array(encoded))
        }
    }

    private func safeURL(_ text: String?) throws -> URL? {
        guard let text else { return nil }
        guard let url = URL(string: text), CaptureLink.isSafe(url) else {
            throw invalid("url must use http, https, or mailto")
        }
        return url
    }

    /// All-day events occupy whole calendar days for conflict purposes.
    /// Mirrors `LocalCalendarServiceProvider.eventDates`: an `end` at local
    /// midnight is exclusive (so `--start 06-16 --end 06-17` is one day);
    /// any other end time includes that whole day.
    private func effectiveEventInterval(start: Date, end: Date, isAllDay: Bool, calendar: Calendar) -> (start: Date, end: Date) {
        guard isAllDay else { return (start, end) }
        let dayStart = calendar.startOfDay(for: start)
        if end > start, end == calendar.startOfDay(for: end) { return (dayStart, end) }
        return (dayStart, calendar.dateInterval(of: .day, for: end)?.end ?? end)
    }

    private func validateInterval(_ start: Date, _ end: Date, minimum: TimeInterval, hint: String) throws {
        guard end > start else { throw invalid("endDate must be after startDate", hint: hint) }
        guard end.timeIntervalSince(start) >= minimum else {
            throw invalid("Duration must be at least \(Int(minimum)) seconds", hint: hint)
        }
    }
}

// MARK: - Events

extension MarginAgentService {
    func eventsList(_ params: [String: JSONValue]) throws -> AgentDispatchResult {
        let from = try optionalDate(params, "from")
        let to = try optionalDate(params, "to")
        let listId = try optionalUUID(params, "listId")
        let query = try optionalString(params, "query")
        let limit = max(0, try optionalInt(params, "limit", default: 200))
        guard limit > 0 else {
            return AgentDispatchResult(makeResponse(data: .object(["events": JSONValue.array([JSONValue]())])))
        }
        var predicates: [String] = []
        var sqlArgs: [LocalSQLValue] = []
        if let from {
            predicates.append("end > ?")
            sqlArgs.append(.date(from))
        }
        if let to {
            predicates.append("start < ?")
            sqlArgs.append(.date(to))
        }
        if let listId {
            predicates.append("collection_id = ?")
            sqlArgs.append(.text(listId.uuidString))
        }
        var clause = predicates.isEmpty ? "" : "WHERE " + predicates.joined(separator: " AND ") + " "
        clause += "ORDER BY start, id"
        if query == nil {
            clause += " LIMIT ?"
            sqlArgs.append(.int64(Int64(limit)))
        }
        var values = try localWorkspaceStore.all(LocalEvent.self, clause, sqlArgs)
        if let query {
            values = values.filter { event in
                let fields = [event.title, event.location ?? "", event.notes ?? ""]
                return query.split(whereSeparator: \.isWhitespace).allSatisfy { term in
                    fields.contains { $0.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
                }
            }
        }
        let dtos = Array(values.prefix(limit).map(EventDTO.init))
        return AgentDispatchResult(makeResponse(data: .object(["events": try jsonArray(dtos)])))
    }

    func eventsGet(_ params: [String: JSONValue]) throws -> AgentDispatchResult {
        let id = try requireUUID(params, "id")
        let value = try requestedRecord(LocalEvent.self, id, kind: "Event")
        return AgentDispatchResult(makeResponse(data: .object(["event": try json(EventDTO(value))])))
    }

    func eventsCreate(_ params: [String: JSONValue], actor: String) throws -> AgentDispatchResult {
        let title = try requireString(params, "title")
        let listId = try optionalUUID(params, "listId") ?? defaultListID(.calendar)
        _ = try collection(listId, kind: .calendar)
        let start = try requireDate(params, "startDate")
        let end = try requireDate(params, "endDate")
        try validateInterval(start, end, minimum: 1, hint: "endDate must be later than startDate")
        let isAllDay = try optionalBool(params, "isAllDay")
        let url = try safeURL(try optionalString(params, "url"))
        let date = now
        let value = LocalEvent(
            collectionId: listId, title: title, startDate: start, endDate: end,
            isAllDay: isAllDay, location: try optionalString(params, "location"),
            url: url, notes: try optionalString(params, "notes"),
            alertOffset: try optionalDouble(params, "alertOffset"),
            timeZoneIdentifier: dateProvider.calendar.timeZone.identifier,
            createdAt: date, updatedAt: date
        )
        let policy = try optionalPolicy(params)
        let dryRun = try optionalBool(params, "dryRun")
        let effective = effectiveEventInterval(start: value.startDate, end: value.endDate,
                                               isAllDay: value.isAllDay, calendar: dateProvider.calendar)
        let found = try conflicts(for: effective.start, end: effective.end, excluded: nil)
        let resolved = try resolve(conflicts: found, policy: policy)
        let operationId: UUID? = dryRun ? nil : try mutate(changes: .events) {
            let journal = AgentUndoJournal()
            journal.capture(table: .events, recordId: value.id, beforePayload: nil)
            try localWorkspaceStore.database.execute(
                "INSERT INTO events(id,payload) VALUES (?,?)",
                [.text(value.id.uuidString), .text(try payloadString(value))]
            )
            return try commit(journal: journal, actor: actor, method: "events.create",
                              summary: "Created event \(title)")
        }
        var data: [String: JSONValue] = ["event": try json(EventDTO(value)), "conflicts": resolved.value]
        if dryRun { data["dryRun"] = .bool(true) }
        return AgentDispatchResult(
            makeResponse(data: .object(data), warnings: resolved.warnings, operationId: operationId),
            conflicts: found
        )
    }

    func eventsUpdate(_ params: [String: JSONValue], actor: String) throws -> AgentDispatchResult {
        let id = try requireUUID(params, "id")
        var value = try requestedRecord(LocalEvent.self, id, kind: "Event")
        try validateRevision(value.updatedAt, try optionalString(params, "ifMatch"))
        if let title = try optionalString(params, "title") { value.title = title }
        if let listId = try optionalUUID(params, "listId") { _ = try collection(listId, kind: .calendar); value.collectionId = listId }
        if let start = try optionalDate(params, "startDate") { value.startDate = start }
        if let end = try optionalDate(params, "endDate") { value.endDate = end }
        try validateInterval(value.startDate, value.endDate, minimum: 1, hint: "endDate must be later than startDate")
        if let allDay = params["isAllDayDue"] ?? params["isAllDay"], !allDay.isNull {
            guard let flag = allDay.boolValue else { throw invalid("isAllDay must be a boolean") }
            value.isAllDay = flag
        }
        if let location = try optionalString(params, "location") { value.location = location }
        if try optionalBool(params, "clearLocation") { value.location = nil }
        if let urlText = try optionalString(params, "url") { value.url = try safeURL(urlText) }
        if try optionalBool(params, "clearUrl") { value.url = nil }
        if let notes = try optionalString(params, "notes") { value.notes = notes }
        if try optionalBool(params, "clearNotes") { value.notes = nil }
        if let alert = try optionalDouble(params, "alertOffset") { value.alertOffset = alert }
        if try optionalBool(params, "clearAlert") { value.alertOffset = nil }
        value.updatedAt = now
        let policy = try optionalPolicy(params)
        let dryRun = try optionalBool(params, "dryRun")
        let effective = effectiveEventInterval(start: value.startDate, end: value.endDate,
                                               isAllDay: value.isAllDay, calendar: dateProvider.calendar)
        let found = try conflicts(for: effective.start, end: effective.end, excluded: id)
        let resolved = try resolve(conflicts: found, policy: policy)
        let operationId: UUID? = dryRun ? nil : try mutate(changes: .events) {
            let journal = AgentUndoJournal()
            journal.capture(table: .events, recordId: id,
                            beforePayload: try record(table: "events", id: id))
            try localWorkspaceStore.database.execute(
                "UPDATE events SET payload=? WHERE id=?",
                [.text(try payloadString(value)), .text(id.uuidString)]
            )
            return try commit(journal: journal, actor: actor, method: "events.update",
                              summary: "Updated event \(value.title)")
        }
        var data: [String: JSONValue] = ["event": try json(EventDTO(value)), "conflicts": resolved.value]
        if dryRun { data["dryRun"] = .bool(true) }
        return AgentDispatchResult(
            makeResponse(data: .object(data), warnings: resolved.warnings, operationId: operationId),
            conflicts: found
        )
    }

    func eventsDelete(_ params: [String: JSONValue], actor: String) throws -> AgentDispatchResult {
        let id = try requireUUID(params, "id")
        let revision = try optionalString(params, "ifMatch")
        let operationId = try mutate(changes: .events) {
            let value = try requestedRecord(LocalEvent.self, id, kind: "Event")
            try validateRevision(value.updatedAt, revision)
            let files = try localWorkspaceStore.database.noteFiles(task: false, id: id)
            let journal = AgentUndoJournal()
            journal.capture(table: .events, recordId: id,
                            beforePayload: try record(table: "events", id: id),
                            beforeNoteFiles: files.isEmpty ? nil : files)
            try localWorkspaceStore.database.execute("DELETE FROM events WHERE id=?", [.text(id.uuidString)])
            return try commit(journal: journal, actor: actor, method: "events.delete",
                              summary: "Deleted event \(value.title)")
        }
        return AgentDispatchResult(makeResponse(data: .object(["deleted": .bool(true)]), operationId: operationId))
    }
}

// MARK: - Time blocks

extension MarginAgentService {
    func blocksList(_ params: [String: JSONValue]) throws -> AgentDispatchResult {
        let from = try optionalDate(params, "from")
        let to = try optionalDate(params, "to")
        let taskId = try optionalUUID(params, "taskId")
        let listId = try optionalUUID(params, "listId")
        let includeCompleted = try optionalBool(params, "includeCompleted", default: true)
        var predicates: [String] = []
        var sqlArgs: [LocalSQLValue] = []
        if let from {
            predicates.append("end > ?")
            sqlArgs.append(.date(from))
        }
        if let to {
            predicates.append("start < ?")
            sqlArgs.append(.date(to))
        }
        if let taskId {
            predicates.append("task_id = ?")
            sqlArgs.append(.text(taskId.uuidString))
        }
        let whereClause = predicates.isEmpty ? "" : "WHERE " + predicates.joined(separator: " AND ") + " "
        let values = try localWorkspaceStore.all(LocalTimeBlock.self, "\(whereClause)ORDER BY start, id", sqlArgs)
        let taskIDs = Set(values.compactMap { listId != nil || $0.isCompleted == nil ? $0.taskId : nil })
        let tasks = try localWorkspaceStore.tasks(with: taskIDs)
        let dtos = values.compactMap { block -> TimeBlockDTO? in
            let task = tasks[block.taskId]
            if let listId, task?.collectionId != listId { return nil }
            let dto = TimeBlockDTO(block, taskCompleted: task?.isCompleted ?? false)
            return includeCompleted || !dto.isCompleted ? dto : nil
        }
        return AgentDispatchResult(makeResponse(data: .object(["blocks": try jsonArray(dtos)])))
    }

    func blocksGet(_ params: [String: JSONValue]) throws -> AgentDispatchResult {
        let id = try requireUUID(params, "id")
        let value = try requestedRecord(LocalTimeBlock.self, id, kind: "Time block")
        let task = try localWorkspaceStore.record(LocalTask.self, value.taskId)
        return AgentDispatchResult(makeResponse(data: .object(["block": try json(TimeBlockDTO(value, taskCompleted: task.isCompleted))])))
    }

    func blocksCreate(_ params: [String: JSONValue], actor: String) throws -> AgentDispatchResult {
        let taskId = try requireUUID(params, "taskId")
        let task = try requestedRecord(LocalTask.self, taskId, kind: "Task")
        let start = try requireDate(params, "startDate")
        let end = try requireDate(params, "endDate")
        try validateInterval(start, end, minimum: 300, hint: "Time blocks require at least 5 minutes")
        let date = now
        let value = LocalTimeBlock(
            taskId: taskId, startDate: start, endDate: end,
            alertOffset: try optionalDouble(params, "alertOffset"),
            createdAt: date, updatedAt: date
        )
        let policy = try optionalPolicy(params)
        let dryRun = try optionalBool(params, "dryRun")
        // Completion removes a block as an obstacle, but a requested slot
        // still has to respect the caller's conflict policy.
        let found = try conflicts(for: start, end: end, excluded: nil)
        let resolved = try resolve(conflicts: found, policy: policy)
        let operationId: UUID? = dryRun ? nil : try mutate(changes: .timeBlocks) {
            let journal = AgentUndoJournal()
            journal.capture(table: .blocks, recordId: value.id, beforePayload: nil)
            try localWorkspaceStore.database.execute(
                "INSERT INTO blocks(id,payload) VALUES (?,?)",
                [.text(value.id.uuidString), .text(try payloadString(value))]
            )
            return try commit(journal: journal, actor: actor, method: "blocks.create",
                              summary: "Scheduled \(task.title)")
        }
        var data: [String: JSONValue] = ["block": try json(TimeBlockDTO(value, taskCompleted: task.isCompleted)), "conflicts": resolved.value]
        if dryRun { data["dryRun"] = .bool(true) }
        return AgentDispatchResult(
            makeResponse(data: .object(data), warnings: resolved.warnings, operationId: operationId),
            conflicts: found
        )
    }

    func blocksMove(_ params: [String: JSONValue], actor: String) throws -> AgentDispatchResult {
        let id = try requireUUID(params, "id")
        var value = try requestedRecord(LocalTimeBlock.self, id, kind: "Time block")
        try validateRevision(value.updatedAt, try optionalString(params, "ifMatch"))
        let start = try requireDate(params, "startDate")
        let end = try requireDate(params, "endDate")
        try validateInterval(start, end, minimum: 300, hint: "Time blocks require at least 5 minutes")
        value.startDate = start
        value.endDate = end
        value.updatedAt = now
        let policy = try optionalPolicy(params)
        let dryRun = try optionalBool(params, "dryRun")
        let task = try localWorkspaceStore.record(LocalTask.self, value.taskId)
        let found = try conflicts(for: start, end: end, excluded: id)
        let resolved = try resolve(conflicts: found, policy: policy)
        let operationId: UUID? = dryRun ? nil : try mutate(changes: .timeBlocks) {
            let journal = AgentUndoJournal()
            journal.capture(table: .blocks, recordId: id,
                            beforePayload: try record(table: "blocks", id: id))
            try localWorkspaceStore.database.execute(
                "UPDATE blocks SET payload=? WHERE id=?",
                [.text(try payloadString(value)), .text(id.uuidString)]
            )
            return try commit(journal: journal, actor: actor, method: "blocks.move",
                              summary: "Moved time block")
        }
        var data: [String: JSONValue] = ["block": try json(TimeBlockDTO(value, taskCompleted: task.isCompleted)), "conflicts": resolved.value]
        if dryRun { data["dryRun"] = .bool(true) }
        return AgentDispatchResult(
            makeResponse(data: .object(data), warnings: resolved.warnings, operationId: operationId),
            conflicts: found
        )
    }

    func blocksSetCompleted(_ params: [String: JSONValue], actor: String) throws -> AgentDispatchResult {
        let id = try requireUUID(params, "id")
        let completed = try completionState(params)
        let target = try requestedRecord(LocalTimeBlock.self, id, kind: "Time block")
        try validateRevision(target.updatedAt, try optionalString(params, "ifMatch"))
        var task = try localWorkspaceStore.record(LocalTask.self, target.taskId)
        let date = now
        var allBlocks = try localWorkspaceStore.all(LocalTimeBlock.self, "WHERE task_id=?", [.text(task.id.uuidString)])
        let journal = AgentUndoJournal()
        var result: LocalTimeBlock = target
        let operationId = try mutate(changes: [.tasks, .timeBlocks]) {
            var allDone = true
            for index in allBlocks.indices {
                let desiredState = allBlocks[index].id == id
                    ? completed : (allBlocks[index].isCompleted ?? task.isCompleted)
                allDone = allDone && desiredState
                if allBlocks[index].id == id || allBlocks[index].isCompleted != desiredState {
                    journal.capture(table: .blocks, recordId: allBlocks[index].id,
                                    beforePayload: try record(table: "blocks", id: allBlocks[index].id))
                    allBlocks[index].isCompleted = desiredState
                    allBlocks[index].updatedAt = date
                    try localWorkspaceStore.database.execute(
                        "UPDATE blocks SET payload=? WHERE id=?",
                        [.text(try payloadString(allBlocks[index])), .text(allBlocks[index].id.uuidString)]
                    )
                }
                if allBlocks[index].id == id { result = allBlocks[index] }
            }
            journal.capture(table: .tasks, recordId: task.id,
                            beforePayload: try record(table: "tasks", id: task.id))
            task.isCompleted = allDone
            task.completedAt = allDone ? (task.completedAt ?? date) : nil
            task.updatedAt = date
            try localWorkspaceStore.database.execute(
                "UPDATE tasks SET payload=? WHERE id=?",
                [.text(try payloadString(task)), .text(task.id.uuidString)]
            )
            return try commit(journal: journal, actor: actor, method: "blocks.setCompleted",
                              summary: "Updated time block completion")
        }
        return AgentDispatchResult(makeResponse(
            data: .object(["block": try json(TimeBlockDTO(result, taskCompleted: task.isCompleted)), "task": try json(TaskDTO(task))]),
            operationId: operationId
        ))
    }

    func blocksDelete(_ params: [String: JSONValue], actor: String) throws -> AgentDispatchResult {
        let id = try requireUUID(params, "id")
        let revision = try optionalString(params, "ifMatch")
        let operationId = try mutate(changes: .timeBlocks) {
            let value = try requestedRecord(LocalTimeBlock.self, id, kind: "Time block")
            try validateRevision(value.updatedAt, revision)
            let journal = AgentUndoJournal()
            journal.capture(table: .blocks, recordId: id,
                            beforePayload: try record(table: "blocks", id: id))
            try localWorkspaceStore.database.execute("DELETE FROM blocks WHERE id=?", [.text(id.uuidString)])
            return try commit(journal: journal, actor: actor, method: "blocks.delete",
                              summary: "Deleted time block")
        }
        return AgentDispatchResult(makeResponse(data: .object(["deleted": .bool(true)]), operationId: operationId))
    }
}

// MARK: - Captures

extension MarginAgentService {
    private func captureItem(_ id: UUID) throws -> CaptureItem {
        guard let payload = try localWorkspaceStore.database.rows(
            "SELECT payload FROM captures WHERE id=?", [.text(id.uuidString)]
        ).first else {
            throw AgentServiceError(code: .notFound, message: "Capture \(id.uuidString) was not found")
        }
        return try JSONDecoder().decode(CaptureItem.self, from: Data(payload.utf8))
    }

    func capturesList(_ params: [String: JSONValue]) throws -> AgentDispatchResult {
        let status = try optionalString(params, "status") ?? "pending"
        guard ["pending", "converted", "archived", "all"].contains(status) else {
            throw invalid("status must be pending, converted, archived, or all")
        }
        let query = try optionalString(params, "query")
        let limit = max(0, try optionalInt(params, "limit", default: 200))
        var values = try localWorkspaceStore.database.rows(
            "SELECT payload FROM captures ORDER BY created_at DESC"
        ).map { try JSONDecoder().decode(CaptureItem.self, from: Data($0.utf8)) }
        if status != "all" { values = values.filter { $0.status.rawValue == status } }
        if let query { values = values.filter { $0.matches(query: query) } }
        let dtos = Array(values.prefix(limit).map(CaptureDTO.init))
        return AgentDispatchResult(makeResponse(data: .object(["captures": try jsonArray(dtos)])))
    }

    func capturesAdd(_ params: [String: JSONValue], actor: String) throws -> AgentDispatchResult {
        let text = try requireString(params, "text")
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw invalid("text must not be empty") }
        let value = CaptureItem(text: text, createdAt: now)
        return try journalAndCommitCapture(actor: actor, method: "captures.add", summary: "Added capture", changes: .captures,
                                journalWork: { journal in
            journal.capture(table: .captures, recordId: value.id, beforePayload: nil)
            try localWorkspaceStore.database.execute(
                "INSERT INTO captures(id,payload) VALUES (?,?)",
                [.text(value.id.uuidString), .text(try payloadString(value))]
            )
        }, responseData: { .object(["capture": try json(CaptureDTO(value))]) })
    }

    func capturesUpdate(_ params: [String: JSONValue], actor: String) throws -> AgentDispatchResult {
        let id = try requireUUID(params, "id")
        var value = try captureItem(id)
        try validateRevision(value.updatedAt, try optionalString(params, "ifMatch"))
        let text = try requireString(params, "text")
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw invalid("text must not be empty") }
        value.updateText(text, at: now)
        return try journalAndCommitCapture(actor: actor, method: "captures.update", summary: "Updated capture", changes: .captures,
                                       journalWork: { journal in
            journal.capture(table: .captures, recordId: id,
                            beforePayload: try record(table: "captures", id: id))
            try localWorkspaceStore.database.execute(
                "UPDATE captures SET payload=? WHERE id=?",
                [.text(try payloadString(value)), .text(id.uuidString)]
            )
        }, responseData: { .object(["capture": try json(CaptureDTO(value))]) })
    }

    func capturesArchive(_ params: [String: JSONValue], actor: String) throws -> AgentDispatchResult {
        let id = try requireUUID(params, "id")
        var value = try captureItem(id)
        try validateRevision(value.updatedAt, try optionalString(params, "ifMatch"))
        value.status = .archived
        value.updatedAt = now
        return try journalAndCommitCapture(actor: actor, method: "captures.archive", summary: "Archived capture", changes: .captures,
                                       journalWork: { journal in
            journal.capture(table: .captures, recordId: id,
                            beforePayload: try record(table: "captures", id: id))
            try localWorkspaceStore.database.execute(
                "UPDATE captures SET payload=? WHERE id=?",
                [.text(try payloadString(value)), .text(id.uuidString)]
            )
        }, responseData: { .object(["capture": try json(CaptureDTO(value))]) })
    }

    func capturesRestore(_ params: [String: JSONValue], actor: String) throws -> AgentDispatchResult {
        let id = try requireUUID(params, "id")
        var value = try captureItem(id)
        try validateRevision(value.updatedAt, try optionalString(params, "ifMatch"))
        value.status = .pending
        value.updatedAt = now
        return try journalAndCommitCapture(actor: actor, method: "captures.restore", summary: "Restored capture", changes: .captures,
                                       journalWork: { journal in
            journal.capture(table: .captures, recordId: id,
                            beforePayload: try record(table: "captures", id: id))
            try localWorkspaceStore.database.execute(
                "UPDATE captures SET payload=? WHERE id=?",
                [.text(try payloadString(value)), .text(id.uuidString)]
            )
        }, responseData: { .object(["capture": try json(CaptureDTO(value))]) })
    }

    func capturesDelete(_ params: [String: JSONValue], actor: String) throws -> AgentDispatchResult {
        let id = try requireUUID(params, "id")
        let value = try captureItem(id)
        try validateRevision(value.updatedAt, try optionalString(params, "ifMatch"))
        return try journalAndCommitCapture(actor: actor, method: "captures.delete", summary: "Deleted capture", changes: .captures,
                                       journalWork: { journal in
            journal.capture(table: .captures, recordId: id,
                            beforePayload: try record(table: "captures", id: id))
            _ = try localWorkspaceStore.database.execute("DELETE FROM captures WHERE id=?", [.text(id.uuidString)])
        }, responseData: { .object(["deleted": .bool(true)]) })
    }

    func capturesConvert(_ params: [String: JSONValue], actor: String) throws -> AgentDispatchResult {
        let id = try requireUUID(params, "id")
        let kindRaw = try requireString(params, "kind")
        guard ["task", "event"].contains(kindRaw) else { throw invalid("kind must be task or event") }
        let source = try captureItem(id)
        try validateRevision(source.updatedAt, try optionalString(params, "ifMatch"))
        guard source.status == .pending else {
            throw AgentServiceError(code: .invalidState, message: "Only pending captures can be converted")
        }
        let date = now
        let archive = try optionalBool(params, "archive", default: true)
        let convertPolicy = try optionalPolicy(params)
        let journal = AgentUndoJournal()
        var result: JSONValue = .object([:])
        var warnings: [String] = []
        var convertedConflicts: [AgentConflictWarning] = []
        let changes: WorkspaceChange = kindRaw == "task" ? [.captures, .tasks] : [.captures, .events]
        let operationId = try mutate(changes: changes) {
            journal.capture(table: .captures, recordId: id,
                            beforePayload: try record(table: "captures", id: id))
            if kindRaw == "task" {
                let existing = try localWorkspaceStore.taskFromCapture(id)
                let listId = try optionalUUID(params, "listId") ?? existing?.collectionId ?? defaultListID(.taskList)
                _ = try collection(listId, kind: .taskList)
                var task = existing ?? LocalTask(collectionId: listId, title: source.text, sourceCaptureId: id,
                                                 createdAt: date, updatedAt: date)
                if existing == nil || task.collectionId != listId {
                    task.collectionId = listId
                    task.sortOrder = try nextSortOrder(listId)
                }
                if params["dueDate"] != nil { task.dueDate = try optionalDate(params, "dueDate") }
                if params["isAllDay"] != nil { task.isAllDayDue = try optionalBool(params, "isAllDay") }
                task.updatedAt = date
                journal.capture(table: .tasks, recordId: task.id,
                                beforePayload: try record(table: "tasks", id: task.id))
                if existing != nil {
                    try localWorkspaceStore.save(task)
                } else {
                    try localWorkspaceStore.database.execute(
                        "INSERT INTO tasks(id,payload) VALUES (?,?)",
                        [.text(task.id.uuidString), .text(try payloadString(task))]
                    )
                }
                result = .object(["task": try json(TaskDTO(task))])
            } else {
                let listId = try optionalUUID(params, "listId") ?? defaultListID(.calendar)
                _ = try collection(listId, kind: .calendar)
                let start = try requireDate(params, "startDate")
                let end = try requireDate(params, "endDate")
                try validateInterval(start, end, minimum: 1, hint: "endDate must be later than startDate")
                let isAllDay = try optionalBool(params, "isAllDay")
                let effective = effectiveEventInterval(start: start, end: end, isAllDay: isAllDay,
                                                       calendar: dateProvider.calendar)
                let found = try conflicts(for: effective.start, end: effective.end, excluded: nil)
                let resolved = try resolve(conflicts: found, policy: convertPolicy)
                warnings = resolved.warnings
                convertedConflicts = found
                let event = LocalEvent(
                    collectionId: listId, title: source.text, startDate: start, endDate: end,
                    isAllDay: isAllDay,
                    location: nil, url: nil, notes: source.text,
                    alertOffset: nil, timeZoneIdentifier: dateProvider.calendar.timeZone.identifier,
                    createdAt: date, updatedAt: date
                )
                journal.capture(table: .events, recordId: event.id, beforePayload: nil)
                try localWorkspaceStore.database.execute(
                    "INSERT INTO events(id,payload) VALUES (?,?)",
                    [.text(event.id.uuidString), .text(try payloadString(event))]
                )
                result = .object(["event": try json(EventDTO(event))])
            }
            try captureStore.markConvertedInTransaction(
                id: id, kind: kindRaw == "task" ? .reminder : .event,
                archive: archive, at: date
            )
            return try commit(journal: journal, actor: actor, method: "captures.convert",
                              summary: "Converted capture to \(kindRaw)")
        }
        if !convertedConflicts.isEmpty {
            var data = result.objectValue ?? [:]
            data["conflicts"] = .array(convertedConflicts.compactMap { try? json($0) })
            result = .object(data)
        }
        return AgentDispatchResult(
            makeResponse(data: result, warnings: warnings, operationId: operationId),
            conflicts: convertedConflicts
        )
    }

    private func journalAndCommitCapture(actor: String, method: String, summary: String,
                                         changes: WorkspaceChange,
                                         journalWork: (AgentUndoJournal) throws -> Void,
                                         responseData: () throws -> JSONValue) throws -> AgentDispatchResult {
        let journal = AgentUndoJournal()
        let operationId = try mutate(changes: changes) {
            try journalWork(journal)
            return try commit(journal: journal, actor: actor, method: method,
                              summary: summary)
        }
        return AgentDispatchResult(makeResponse(data: try responseData(), operationId: operationId))
    }
}

// MARK: - Analytics, history and undo

extension MarginAgentService {
    private func analytics(_ params: [String: JSONValue], report: Bool) throws -> AgentDispatchResult {
        let periodRaw = try optionalString(params, "period") ?? "week"
        guard let period = AnalyticsPeriod(rawValue: periodRaw) else { throw invalid("period must be day, week, or month") }
        let now = dateProvider.now
        let selected = try optionalDate(params, "date") ?? now
        let filterId = try optionalUUID(params, "listId")
        let calendar = dateProvider.calendar
        let collections = try localWorkspaceStore.collectionSnapshot()
        let periodRange = TimeAnalyticsService.range(for: period, selected: selected, calendar: calendar)
        let selectedDay = calendar.startOfDay(for: selected)
        let heatStart = calendar.date(byAdding: .day, value: -7, to: selectedDay) ?? periodRange.start
        let heatEnd = calendar.date(byAdding: .day, value: 2, to: selectedDay) ?? periodRange.end
        let windowStart = min(periodRange.start, heatStart)
        let windowEnd = max(periodRange.end, heatEnd)
        let rawBlocks = try localWorkspaceStore.intersecting(LocalTimeBlock.self, windowStart, windowEnd)
        let tasks = try localWorkspaceStore.tasks(with: Set(rawBlocks.map(\.taskId)))
        let lists: [WorkspaceListItem] = collections.map {
            WorkspaceListItem(id: $0.id, title: $0.title, colorHex: $0.colorHex,
                              sortOrder: $0.sortOrder, isDefault: $0.isDefault,
                              isPinned: $0.isPinned ?? false)
        }
        let blocks: [WorkspaceTimeBlockItem] = rawBlocks.compactMap { block in
            guard let task = tasks[block.taskId] else { return nil }
            return WorkspaceTimeBlockItem(
                id: block.id, taskId: block.taskId, listId: task.collectionId,
                title: task.title, startDate: block.startDate, endDate: block.endDate,
                isCompleted: block.isCompleted ?? task.isCompleted, notes: task.notes,
                alertOffset: block.alertOffset
            )
        }
        let sessions = try focusStore.sessions(from: windowStart, to: windowEnd)
        let taskLists = Set(collections.filter { $0.kind == .taskList }.map(\.id))
        func makeSnapshot(includeCompletedEstimates: Bool) -> AnalyticsSnapshot {
            let categories = includeCompletedEstimates ? lists : lists.filter { taskLists.contains($0.id) }
            return TimeAnalyticsService.makeSnapshot(
                period: period, selected: selected, filterId: filterId,
                sessions: sessions, blocks: blocks, lists: categories,
                now: now, calendar: calendar, includeCompletedEstimates: includeCompletedEstimates
            )
        }
        // Keep inferred completed-block coverage for clients of the original
        // fields. The new actual fields match the Workspace's recorded focus.
        let snapshot = makeSnapshot(includeCompletedEstimates: true)
        let actual = makeSnapshot(includeCompletedEstimates: false)
        var data: [String: JSONValue] = [
            "period": .string(snapshot.period.rawValue),
            "range": .object(["start": .string(AgentDateCodec.string(from: snapshot.range.start)),
                              "end": .string(AgentDateCodec.string(from: snapshot.range.end))]),
            "effectiveSeconds": .double(snapshot.effectiveSeconds),
            "plannedSeconds": .double(snapshot.plannedSeconds),
            "dailyAverageSeconds": .double(snapshot.dailyAverageSeconds),
            "actualFocusSeconds": .double(actual.effectiveSeconds),
            "actualFocusDailyAverageSeconds": .double(actual.dailyAverageSeconds),
            "actualFocusDistribution": try jsonArray(actual.distribution.map(AgentAnalyticsCategoryTotal.init)),
            "completedPlannedSeconds": .double(actual.completedPlannedSeconds),
            "plannedAverageSeconds": .double(snapshot.plannedAverageSeconds),
            "plannedTaskCount": .int(snapshot.plannedTaskCount),
            "completionRatio": .double(snapshot.plannedSeconds > 0
                ? min(1, snapshot.effectiveSeconds / snapshot.plannedSeconds) : 0),
            "distribution": try jsonArray(snapshot.distribution.map(AgentAnalyticsCategoryTotal.init)),
            "plannedDistribution": try jsonArray(snapshot.plannedDistribution.map(AgentAnalyticsCategoryTotal.init))
        ]
        if report {
            data["trend"] = try jsonArray(snapshot.trend.map(AgentAnalyticsTrendPoint.init))
            data["daily"] = try json(AgentAnalyticsDailyDetail(snapshot.daily))
            data["actualFocusTrend"] = try jsonArray(actual.trend.map(AgentAnalyticsTrendPoint.init))
            data["actualFocusDaily"] = try json(AgentAnalyticsDailyDetail(actual.daily))
            data["plannedDaily"] = try json(AgentAnalyticsDailyDetail(snapshot.plannedDaily))
            let sessionsInRange = sessions.filter {
                // Do not list an unclosed timer row as completed history.
                let observedEnd = min($0.endDate, now)
                return observedEnd > $0.startDate && observedEnd > snapshot.range.start
                    && $0.startDate < snapshot.range.end
            }
            data["focusSessions"] = try jsonArray(sessionsInRange.map(AgentFocusSessionDTO.init))
            let slotEvents = try localWorkspaceStore.all(
                LocalEvent.self,
                "WHERE start < ? AND end > ? ORDER BY start, id",
                [.date(snapshot.range.end.addingTimeInterval(172_800)), .date(snapshot.range.start.addingTimeInterval(-172_800))]
            )
            data["freeSlots"] = try jsonArray(freeSlots(in: snapshot.range, calendar: calendar,
                                                        blocks: blocks, events: slotEvents))
        }
        return AgentDispatchResult(makeResponse(data: .object(data)))
    }

    /// Gaps of at least 15 minutes between 08:00 and 22:00, excluding events
    /// and time blocks. For a single-day period, the whole day is considered.
    private func freeSlots(in range: DateInterval, calendar: Calendar,
                           blocks: [WorkspaceTimeBlockItem], events: [LocalEvent]) throws -> [AgentFreeSlot] {
        let calendar = calendar
        var busy: [(Date, Date)] = []
        // Completed sessions still count as busy here, matching the analytics
        // snapshot and the test contract that free slots never straddle a block.
        busy += blocks.map { ($0.startDate, $0.endDate) }
        busy += events.map { event in
            effectiveEventInterval(start: event.startDate, end: event.endDate,
                                   isAllDay: event.isAllDay, calendar: calendar)
        }
        var day = calendar.startOfDay(for: range.start)
        var slots: [AgentFreeSlot] = []
        while day < range.end {
            guard let nextDay = calendar.dateInterval(of: .day, for: day)?.end, nextDay > day else { break }
            let windowStart = calendar.date(bySettingHour: 8, minute: 0, second: 0, of: day) ?? day
            let windowEnd = calendar.date(bySettingHour: 22, minute: 0, second: 0, of: day) ?? nextDay
            let start = max(windowStart, range.start)
            let end = min(windowEnd, range.end)
            if end > start {
                let occupied = busy.filter { $0.0 < end && $0.1 > start }
                    .sorted { $0.0 < $1.0 }
                var cursor = start
                for (busyStart, busyEnd) in occupied {
                    let gapEnd = min(busyStart, end)
                    if gapEnd.timeIntervalSince(cursor) >= 900 {
                        slots.append(AgentFreeSlot(start: cursor, end: gapEnd))
                    }
                    cursor = max(cursor, min(busyEnd, end))
                }
                if end.timeIntervalSince(cursor) >= 900 { slots.append(AgentFreeSlot(start: cursor, end: end)) }
            }
            day = nextDay
        }
        return slots
    }

    func historyList(_ params: [String: JSONValue]) throws -> AgentDispatchResult {
        let limit = max(0, try optionalInt(params, "limit", default: 20))
        let includeUndone = try optionalBool(params, "includeUndone")
        let values = try operationStore.listOperations(limit: limit, includeUndone: includeUndone)
        return AgentDispatchResult(makeResponse(data: .object(["operations": try jsonArray(values)])))
    }

    func undoApply(_ params: [String: JSONValue], actor: String) throws -> AgentDispatchResult {
        let operationId = try optionalUUID(params, "operationId")
        if actor != "system", operationId == nil {
            throw invalid("operationId is required", hint: "Use history.list to find the exact operation.")
        }
        // Undo restores deleted rows or removes rows created by an agent, so
        // agent callers follow the same `allowDelete` gate as delete methods.
        // The in-app "Undo last operation" button (actor "system") is the user
        // acting directly and is not gated by the agent permission toggle.
        if actor != "system" {
            guard policyProvider().allowDelete else {
                throw AgentServiceError(code: .deleteNotAllowed, message: "Undo requires delete access to be enabled")
            }
        }
        let target: (id: UUID, changes: WorkspaceChange) = try localWorkspaceStore.mutate(changesForResult: { $0.changes }) {
            let result = try operationStore.undo(operationId: operationId, actor: actor, now: now)
            if result.changes.contains(.captures) {
                captureStore.notifyAfterCommit()
            }
            return result
        }
        return AgentDispatchResult(makeResponse(data: .object([
            "undone": .bool(true), "operationId": .string(target.id.uuidString)
        ])))
    }
}

// MARK: - Analytics DTOs

struct AgentAnalyticsCategoryTotal: Codable, Equatable, Sendable {
    let categoryId: UUID
    let name: String
    let colorHex: String
    let seconds: TimeInterval
    let ratio: Double

    init(_ value: AnalyticsCategoryTotal) {
        categoryId = value.category.id
        name = value.category.name
        colorHex = value.category.colorHex
        seconds = value.seconds
        ratio = value.ratio
    }
}

struct AgentAnalyticsTrendPoint: Codable, Equatable, Sendable {
    let id: String
    let label: String
    let date: Date
    let plannedSeconds: TimeInterval
    let effectiveSeconds: TimeInterval
    let plannedItems: [AgentAnalyticsPlannedItem]

    init(_ value: AnalyticsTrendPoint) {
        id = value.id
        label = value.label
        date = value.date
        plannedSeconds = value.plannedSeconds
        effectiveSeconds = value.effectiveSeconds
        plannedItems = value.plannedItems.map(AgentAnalyticsPlannedItem.init)
    }
}

struct AgentAnalyticsPlannedItem: Codable, Equatable, Sendable {
    let title: String
    let seconds: TimeInterval
    let colorHex: String

    init(_ value: AnalyticsPlannedItem) {
        title = value.title
        seconds = value.seconds
        colorHex = value.colorHex
    }
}

struct AgentAnalyticsDailyDetail: Codable, Equatable, Sendable {
    let date: Date
    let totalSeconds: TimeInterval
    let peakHour: Int?
    let peakSeconds: TimeInterval
    let points: [AgentAnalyticsLinePoint]

    init(_ value: AnalyticsDailyDetail) {
        date = value.date
        totalSeconds = value.totalSeconds
        peakHour = value.peakHour
        peakSeconds = value.peakSeconds
        points = value.points.map { AgentAnalyticsLinePoint(hour: $0.hour, seconds: $0.seconds, isFuture: $0.isFuture) }
    }
}

struct AgentAnalyticsLinePoint: Codable, Equatable, Sendable {
    let hour: Int
    let seconds: TimeInterval
    let isFuture: Bool
}

struct AgentFocusSessionDTO: Codable, Equatable, Sendable {
    let id: UUID
    let taskId: UUID?
    let listId: UUID?
    let taskTitle: String?
    let startDate: Date
    let endDate: Date
    let source: String

    init(_ value: FocusSession) {
        id = value.id
        taskId = value.taskId
        listId = value.listId
        taskTitle = value.taskTitle
        startDate = value.startDate
        endDate = value.endDate
        source = value.source.rawValue
    }
}

struct AgentFreeSlot: Codable, Equatable, Sendable {
    let start: Date
    let end: Date
}

// MARK: - Plans

private struct PlanEffects {
    var createdTasks: [LocalTask] = []
    var updatedTasks: [LocalTask] = []
    var deletedTasks: [LocalTask] = []
    var createdEvents: [LocalEvent] = []
    var updatedEvents: [LocalEvent] = []
    var deletedEvents: [LocalEvent] = []
    var createdBlocks: [LocalTimeBlock] = []
    var updatedBlocks: [LocalTimeBlock] = []
    var deletedBlocks: [LocalTimeBlock] = []
}

private struct PlanOutcome {
    var effects = PlanEffects()
    var refs: [String: UUID] = [:]
    var conflicts: [AgentConflictWarning] = []
    var warnings: [String] = []
    var operationsPlanned = 0
}

extension MarginAgentService {
    func planPreview(_ params: [String: JSONValue]) throws -> AgentDispatchResult {
        let outcome = try simulatePlan(params)
        let data: JSONValue = .object([
            "valid": .bool(outcome.conflicts.isEmpty),
            "operationsPlanned": .int(outcome.operationsPlanned),
            "resolvedRefs": .object(outcome.refs.mapValues { .string($0.uuidString) }),
            "conflicts": .array(outcome.conflicts.compactMap { try? json($0) }),
            "warnings": .array(outcome.warnings.map { .string($0) })
        ])
        return AgentDispatchResult(
            makeResponse(data: data, warnings: outcome.warnings),
            conflicts: outcome.conflicts
        )
    }

    func planApply(_ params: [String: JSONValue], actor: String) throws -> AgentDispatchResult {
        let summary = try optionalString(params, "summary") ?? "Agent plan"
        let requestID = try optionalUUID(params, "requestId")
        let operationID = requestID ?? UUID()
        let fingerprint = try requestID.map { _ in
            var body = params
            body.removeValue(forKey: "requestId")
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            return Data(SHA256.hash(data: try encoder.encode(body))).base64EncodedString()
        }
        // Look up and record the receipt in the same SQLite transaction as the
        // workspace changes. A lost response or restart cannot result in a second write.
        let committed: (result: AgentDispatchResult, changes: WorkspaceChange) = try localWorkspaceStore.mutate(changesForResult: { $0.changes }) {
            if let fingerprint, let existing = try operationStore.operation(with: operationID) {
                guard existing.actor == actor, existing.method == "plan.apply",
                      let receipt = existing.planReceipt, receipt.fingerprint == fingerprint else {
                    throw invalid("requestId is already in use for a different operation or plan")
                }
                guard existing.undoneAt == nil else {
                    throw AgentServiceError(code: .invalidState, message: "This plan was already applied and undone",
                                            hint: "Review history; start a new plan only if the user asks to apply it again.")
                }
                return (receipt.result, [])
            }
            let outcome = try simulatePlan(params)
            let journal = AgentUndoJournal()
            var plannedChanges: WorkspaceChange = []
            if !outcome.effects.deletedBlocks.isEmpty || !outcome.effects.createdBlocks.isEmpty || !outcome.effects.updatedBlocks.isEmpty { plannedChanges.insert(.timeBlocks) }
            if !outcome.effects.deletedEvents.isEmpty || !outcome.effects.createdEvents.isEmpty || !outcome.effects.updatedEvents.isEmpty { plannedChanges.insert(.events) }
            if !outcome.effects.deletedTasks.isEmpty || !outcome.effects.createdTasks.isEmpty || !outcome.effects.updatedTasks.isEmpty { plannedChanges.insert(.tasks) }

            // FK-safe deletions first: blocks and events, then tasks.
            for block in outcome.effects.deletedBlocks {
                journal.capture(table: .blocks, recordId: block.id,
                                beforePayload: try record(table: "blocks", id: block.id))
                try localWorkspaceStore.database.execute(
                    "DELETE FROM blocks WHERE id=?", [.text(block.id.uuidString)]
                )
            }
            for event in outcome.effects.deletedEvents {
                let files = try localWorkspaceStore.database.noteFiles(task: false, id: event.id)
                journal.capture(table: .events, recordId: event.id,
                                beforePayload: try record(table: "events", id: event.id),
                                beforeNoteFiles: files.isEmpty ? nil : files)
                try localWorkspaceStore.database.execute(
                    "DELETE FROM events WHERE id=?", [.text(event.id.uuidString)]
                )
            }
            for task in outcome.effects.deletedTasks {
                let files = try localWorkspaceStore.database.noteFiles(task: true, id: task.id)
                journal.capture(table: .tasks, recordId: task.id,
                                beforePayload: try record(table: "tasks", id: task.id),
                                beforeNoteFiles: files.isEmpty ? nil : files)
                try localWorkspaceStore.database.execute(
                    "DELETE FROM tasks WHERE id=?", [.text(task.id.uuidString)]
                )
            }
            // Parents before children on insertion/update.
            for task in outcome.effects.updatedTasks {
                journal.capture(table: .tasks, recordId: task.id,
                                beforePayload: try record(table: "tasks", id: task.id))
                try localWorkspaceStore.database.execute(
                    "UPDATE tasks SET payload=? WHERE id=?",
                    [.text(try payloadString(task)), .text(task.id.uuidString)]
                )
            }
            for task in outcome.effects.createdTasks {
                journal.capture(table: .tasks, recordId: task.id, beforePayload: nil)
                try localWorkspaceStore.database.execute(
                    "INSERT INTO tasks(id,payload) VALUES (?,?)",
                    [.text(task.id.uuidString), .text(try payloadString(task))]
                )
            }
            for event in outcome.effects.updatedEvents {
                journal.capture(table: .events, recordId: event.id,
                                beforePayload: try record(table: "events", id: event.id))
                try localWorkspaceStore.database.execute(
                    "UPDATE events SET payload=? WHERE id=?",
                    [.text(try payloadString(event)), .text(event.id.uuidString)]
                )
            }
            for event in outcome.effects.createdEvents {
                journal.capture(table: .events, recordId: event.id, beforePayload: nil)
                try localWorkspaceStore.database.execute(
                    "INSERT INTO events(id,payload) VALUES (?,?)",
                    [.text(event.id.uuidString), .text(try payloadString(event))]
                )
            }
            for block in outcome.effects.updatedBlocks {
                journal.capture(table: .blocks, recordId: block.id,
                                beforePayload: try record(table: "blocks", id: block.id))
                try localWorkspaceStore.database.execute(
                    "UPDATE blocks SET payload=? WHERE id=?",
                    [.text(try payloadString(block)), .text(block.id.uuidString)]
                )
            }
            for block in outcome.effects.createdBlocks {
                journal.capture(table: .blocks, recordId: block.id, beforePayload: nil)
                try localWorkspaceStore.database.execute(
                    "INSERT INTO blocks(id,payload) VALUES (?,?)",
                    [.text(block.id.uuidString), .text(try payloadString(block))]
                )
            }
            let data: JSONValue = .object([
                "applied": .bool(true),
                "operationId": .string(operationID.uuidString),
                "operationsPlanned": .int(outcome.operationsPlanned),
                "resolvedRefs": .object(outcome.refs.mapValues { .string($0.uuidString) }),
                "conflicts": .array(outcome.conflicts.compactMap { try? json($0) })
            ])
            let result = AgentDispatchResult(
                makeResponse(data: data, warnings: outcome.warnings, operationId: operationID),
                conflicts: outcome.conflicts
            )
            let receipt = fingerprint.map { AgentPlanReceipt(fingerprint: $0, result: result) }
            _ = try commit(journal: journal, actor: actor, method: "plan.apply", summary: summary,
                           operationID: operationID, planReceipt: receipt)
            return (result, plannedChanges)
        }
        return committed.result
    }

    /// Validates every operation against a mutable in-memory projection of the
    /// workspace. No SQLite write happens here; `apply` replays the resulting
    /// effects inside one transaction.
    private func simulatePlan(_ params: [String: JSONValue]) throws -> PlanOutcome {
        guard let operations = params["operations"]?.arrayValue else { throw invalid("operations must be an array") }
        let policy = try optionalPolicy(params)
        var outcome = PlanOutcome()
        var completionChanges = Set<UUID>()
        var tasks = Dictionary(uniqueKeysWithValues: try localWorkspaceStore.taskSnapshot().map { ($0.id, $0) })
        var blocks = Dictionary(uniqueKeysWithValues: try localWorkspaceStore.all(LocalTimeBlock.self).map { ($0.id, $0) })
        var events = Dictionary(uniqueKeysWithValues: try localWorkspaceStore.all(LocalEvent.self).map { ($0.id, $0) })
        let collections = Dictionary(uniqueKeysWithValues: try localWorkspaceStore.collectionSnapshot().map { ($0.id, $0) })
        let date = now

        func planUUID(_ op: [String: JSONValue], _ key: String) throws -> UUID {
            try requireUUID(op, key)
        }
        func planOptionalUUID(_ op: [String: JSONValue], _ key: String) throws -> UUID? {
            try optionalUUID(op, key)
        }
        func planDate(_ op: [String: JSONValue], _ key: String) throws -> Date {
            try requireDate(op, key)
        }
        func planOptionalDate(_ op: [String: JSONValue], _ key: String) throws -> Date? {
            try optionalDate(op, key)
        }
        func resolveTask(_ op: [String: JSONValue]) throws -> UUID {
            if let id = try planOptionalUUID(op, "taskId") { return id }
            if let ref = try optionalString(op, "taskRef"), let id = outcome.refs[ref] { return id }
            throw invalid("taskId or a known taskRef is required")
        }
        func expectRevision(_ op: [String: JSONValue], _ updatedAt: Date) throws {
            try validateRevision(updatedAt, try optionalString(op, "ifMatch"))
        }
        func registerCreate(_ op: [String: JSONValue], _ id: UUID) throws {
            if let ref = try optionalString(op, "ref") {
                guard !ref.isEmpty, outcome.refs[ref] == nil else { throw invalid("ref must be non-empty and unique") }
                outcome.refs[ref] = id
            }
        }
        // Writes are only recorded when they differ from the original row.
        func stageTask(_ value: LocalTask, original: LocalTask?, created: Bool) {
            if created {
                outcome.effects.createdTasks.append(value)
            } else if let original, original != value {
                if let index = outcome.effects.updatedTasks.firstIndex(where: { $0.id == value.id }) {
                    outcome.effects.updatedTasks[index] = value
                } else {
                    outcome.effects.updatedTasks.append(value)
                }
                outcome.effects.createdTasks.removeAll { $0.id == value.id }
            }
            tasks[value.id] = value
        }
        func stageBlock(_ value: LocalTimeBlock, original: LocalTimeBlock?, created: Bool) {
            if created {
                outcome.effects.createdBlocks.append(value)
            } else if let original, original != value {
                if let index = outcome.effects.createdBlocks.firstIndex(where: { $0.id == value.id }) {
                    outcome.effects.createdBlocks[index] = value
                } else if let index = outcome.effects.updatedBlocks.firstIndex(where: { $0.id == value.id }) {
                    outcome.effects.updatedBlocks[index] = value
                } else {
                    outcome.effects.updatedBlocks.append(value)
                }
            }
            blocks[value.id] = value
        }
        func stageEvent(_ value: LocalEvent, original: LocalEvent?, created: Bool) {
            if created {
                outcome.effects.createdEvents.append(value)
            } else if let original, original != value {
                if let index = outcome.effects.updatedEvents.firstIndex(where: { $0.id == value.id }) {
                    outcome.effects.updatedEvents[index] = value
                } else {
                    outcome.effects.updatedEvents.append(value)
                }
            }
            events[value.id] = value
        }

        for raw in operations {
            guard let op = raw.objectValue else { throw invalid("Each operation must be an object") }
            let type = try requireString(op, "type")
            switch type {
            case "createTask":
                let listId = try planOptionalUUID(op, "listId") ?? defaultListID(.taskList)
                guard let list = collections[listId], list.kind == .taskList else {
                    throw invalid("listId must reference a task list")
                }
                let order = (tasks.values.filter { $0.collectionId == listId }.map(\.sortOrder).max() ?? -1) + 1
                let value = LocalTask(
                    collectionId: listId, title: try requireString(op, "title"),
                    notes: try optionalString(op, "notes"),
                    dueDate: try planOptionalDate(op, "dueDate"),
                    isAllDayDue: try optionalBool(op, "isAllDayDue"),
                    sortOrder: order, createdAt: date, updatedAt: date
                )
                try registerCreate(op, value.id)
                stageTask(value, original: nil, created: true)

            case "updateTask":
                let id = try planUUID(op, "id")
                guard var value = tasks[id] else { throw AgentServiceError(code: .notFound, message: "Task \(id) not found") }
                try expectRevision(op, value.updatedAt)
                if let title = try optionalString(op, "title") { value.title = title }
                if let notes = try optionalString(op, "notes") { value.notes = notes }
                if try optionalBool(op, "clearNotes") { value.notes = nil }
                if let listId = try planOptionalUUID(op, "listId") {
                    guard let list = collections[listId], list.kind == .taskList else { throw invalid("listId must be a task list") }
                    value.collectionId = listId
                    value.sortOrder = (tasks.values.filter { $0.collectionId == listId }.map(\.sortOrder).max() ?? -1) + 1
                }
                if let due = try planOptionalDate(op, "dueDate") { value.dueDate = due }
                if let allDay = op["isAllDayDue"], !allDay.isNull {
                    guard let flag = allDay.boolValue else { throw invalid("isAllDayDue must be a boolean") }
                    value.isAllDayDue = flag
                }
                if try optionalBool(op, "clearDueDate") { value.dueDate = nil; value.isAllDayDue = false }
                value.updatedAt = date
                stageTask(value, original: tasks[id], created: false)

            case "setTaskCompleted":
                let id = try planUUID(op, "id")
                completionChanges.insert(id)
                guard var task = tasks[id] else { throw AgentServiceError(code: .notFound, message: "Task \(id) not found") }
                try expectRevision(op, task.updatedAt)
                let completed = try completionState(op)
                task.isCompleted = completed
                task.completedAt = completed ? date : nil
                task.updatedAt = date
                stageTask(task, original: tasks[id], created: false)
                for var block in blocks.values where block.taskId == id {
                    let original = block
                    block.isCompleted = completed
                    block.updatedAt = date
                    stageBlock(block, original: original, created: false)
                }

            case "createTimeBlock":
                let taskId = try resolveTask(op)
                guard let task = tasks[taskId] else { throw AgentServiceError(code: .notFound, message: "Task \(taskId) not found") }
                let start = try planDate(op, "startDate")
                let end = try planDate(op, "endDate")
                try validateInterval(start, end, minimum: 300, hint: "Time blocks require at least 5 minutes")
                let value = LocalTimeBlock(
                    taskId: taskId, startDate: start, endDate: end,
                    alertOffset: try optionalDouble(op, "alertOffset"),
                    createdAt: date, updatedAt: date
                )
                try registerCreate(op, value.id)
                stageBlock(value, original: nil, created: true)
                _ = task

            case "moveTimeBlock":
                let id = try planUUID(op, "id")
                guard var value = blocks[id] else { throw AgentServiceError(code: .notFound, message: "Time block \(id) not found") }
                try expectRevision(op, value.updatedAt)
                let start = try planDate(op, "startDate")
                let end = try planDate(op, "endDate")
                try validateInterval(start, end, minimum: 300, hint: "Time blocks require at least 5 minutes")
                value.startDate = start
                value.endDate = end
                value.updatedAt = date
                stageBlock(value, original: blocks[id], created: false)

            case "deleteTimeBlock":
                let id = try planUUID(op, "id")
                guard let value = blocks[id] else { throw AgentServiceError(code: .notFound, message: "Time block \(id) not found") }
                try expectRevision(op, value.updatedAt)
                blocks.removeValue(forKey: id)
                outcome.effects.deletedBlocks.append(value)
                outcome.effects.createdBlocks.removeAll { $0.id == id }
                outcome.effects.updatedBlocks.removeAll { $0.id == id }

            case "createEvent":
                let listId = try planOptionalUUID(op, "listId") ?? defaultListID(.calendar)
                guard let list = collections[listId], list.kind == .calendar else { throw invalid("listId must be a calendar") }
                let start = try planDate(op, "startDate")
                let end = try planDate(op, "endDate")
                try validateInterval(start, end, minimum: 1, hint: "endDate must be after startDate")
                let value = LocalEvent(
                    collectionId: listId, title: try requireString(op, "title"),
                    startDate: start, endDate: end,
                    isAllDay: try optionalBool(op, "isAllDay"),
                    location: try optionalString(op, "location"),
                    url: try safeURL(try optionalString(op, "url")),
                    notes: try optionalString(op, "notes"),
                    alertOffset: try optionalDouble(op, "alertOffset"),
                    timeZoneIdentifier: dateProvider.calendar.timeZone.identifier,
                    createdAt: date, updatedAt: date
                )
                try registerCreate(op, value.id)
                stageEvent(value, original: nil, created: true)

            case "updateEvent":
                let id = try planUUID(op, "id")
                guard var value = events[id] else { throw AgentServiceError(code: .notFound, message: "Event \(id) not found") }
                try expectRevision(op, value.updatedAt)
                if let title = try optionalString(op, "title") { value.title = title }
                if let listId = try planOptionalUUID(op, "listId") {
                    guard let list = collections[listId], list.kind == .calendar else { throw invalid("listId must be a calendar") }
                    value.collectionId = listId
                }
                if let start = try planOptionalDate(op, "startDate") { value.startDate = start }
                if let end = try planOptionalDate(op, "endDate") { value.endDate = end }
                try validateInterval(value.startDate, value.endDate, minimum: 1, hint: "endDate must be after startDate")
                if let allDay = op["isAllDay"], !allDay.isNull {
                    guard let flag = allDay.boolValue else { throw invalid("isAllDay must be a boolean") }
                    value.isAllDay = flag
                }
                if let location = try optionalString(op, "location") { value.location = location }
                if try optionalBool(op, "clearLocation") { value.location = nil }
                if let urlText = try optionalString(op, "url") { value.url = try safeURL(urlText) }
                if try optionalBool(op, "clearUrl") { value.url = nil }
                if let notes = try optionalString(op, "notes") { value.notes = notes }
                if try optionalBool(op, "clearNotes") { value.notes = nil }
                if let alert = try optionalDouble(op, "alertOffset") { value.alertOffset = alert }
                if try optionalBool(op, "clearAlert") { value.alertOffset = nil }
                value.updatedAt = date
                stageEvent(value, original: events[id], created: false)

            case "deleteEvent":
                let id = try planUUID(op, "id")
                guard let value = events[id] else { throw AgentServiceError(code: .notFound, message: "Event \(id) not found") }
                try expectRevision(op, value.updatedAt)
                events.removeValue(forKey: id)
                outcome.effects.deletedEvents.append(value)
                outcome.effects.createdEvents.removeAll { $0.id == id }
                outcome.effects.updatedEvents.removeAll { $0.id == id }

            default:
                throw invalid("Unknown plan operation type: \(type)")
            }
            outcome.operationsPlanned += 1
        }

        // Final-state schedule conflicts cover both external overlaps and
        // overlaps introduced inside the batch itself. Candidates are the
        // transactions that remain after the batch (skipping completed blocks
        // and expanding all-day events to their calendar days).
        let calendar = dateProvider.calendar
        var finalCandidates: [ScheduleCandidate] = []
        var completedTargets: [ScheduleCandidate] = []
        let changedIDs = Set((outcome.effects.createdBlocks + outcome.effects.updatedBlocks).map(\.id))
            .union((outcome.effects.createdEvents + outcome.effects.updatedEvents).map(\.id))
        for block in blocks.values {
            let completed = block.isCompleted == true
                || (block.isCompleted == nil && tasks[block.taskId]?.isCompleted == true)
            // As with blocks.create/move, check requested slots even for previously
            // completed tasks. Explicitly finishing a task in this plan releases them.
            if completed && (!changedIDs.contains(block.id) || completionChanges.contains(block.taskId)) { continue }
            let title = tasks[block.taskId]?.title ?? "Time block"
            let candidate = ScheduleCandidate(id: block.id, kind: "timeBlock", title: title,
                                              start: block.startDate, end: block.endDate)
            if completed { completedTargets.append(candidate) }
            else { finalCandidates.append(candidate) }
        }
        for event in events.values {
            let range = effectiveEventInterval(start: event.startDate, end: event.endDate,
                                               isAllDay: event.isAllDay, calendar: calendar)
            finalCandidates.append(ScheduleCandidate(id: event.id, kind: "event", title: event.title,
                                                start: range.start, end: range.end))
        }
        let targets = finalCandidates.filter { changedIDs.contains($0.id) } + completedTargets
        for target in targets {
            for other in finalCandidates where other.id != target.id {
                let seconds = overlapSeconds(target.start, target.end, other)
                guard seconds > 0 else { continue }
                outcome.conflicts.append(AgentConflictWarning(
                    itemId: other.id, kind: other.kind, title: other.title,
                    startDate: other.start, endDate: other.end,
                    overlapSeconds: seconds, targetRef: target.id.uuidString
                ))
            }
        }
        // De-duplicate symmetric pairs reported from both changed rows.
        var seen = Set<String>()
        outcome.conflicts = outcome.conflicts.filter { conflict in
            let key = [conflict.itemId.uuidString, conflict.targetRef ?? ""].sorted().joined(separator: "|")
            return seen.insert(key).inserted
        }
        let resolved = try resolve(conflicts: outcome.conflicts, policy: policy)
        outcome.warnings = resolved.warnings
        return outcome
    }
}
