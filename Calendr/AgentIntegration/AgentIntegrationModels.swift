//
//  AgentIntegrationModels.swift
//  Calendr
//
//  Transport-agnostic DTOs for the local agent integration. Every value is
//  Codable, Equatable and Sendable so the same contract can be served by the
//  loopback JSON-RPC endpoint and, later, an MCP tool bridge.
//  Public macOS APIs only.
//

import Foundation

// MARK: - Policies

enum AgentAccessMode: String, Codable, Sendable {
    case readOnly
    case readWrite
}

enum AgentConflictPolicy: String, Codable, Sendable {
    case fail
    case warn
    case allow
}

// MARK: - Errors

enum AgentErrorCode: String, Codable, CaseIterable, Sendable {
    case invalidParams = "INVALID_PARAMS"
    case methodNotFound = "METHOD_NOT_FOUND"
    case unauthorized = "UNAUTHORIZED"
    case permissionDenied = "PERMISSION_DENIED"
    case deleteNotAllowed = "DELETE_NOT_ALLOWED"
    case notFound = "NOT_FOUND"
    case invalidState = "INVALID_STATE"
    case conflictSchedule = "CONFLICT_SCHEDULE"
    case conflictStaleVersion = "CONFLICT_STALE_VERSION"
    case internalError = "INTERNAL_ERROR"

    /// JSON-RPC 2.0 numeric code carried on the wire.
    var rpcCode: Int {
        switch self {
        case .invalidParams: return -32602
        case .methodNotFound: return -32601
        case .internalError: return -32603
        case .unauthorized: return -32001
        case .permissionDenied: return -32003
        case .deleteNotAllowed: return -32004
        case .notFound: return -32005
        case .invalidState: return -32006
        case .conflictSchedule: return -32009
        case .conflictStaleVersion: return -32010
        }
    }

    var description: String {
        switch self {
        case .invalidParams: return "Invalid method parameters"
        case .methodNotFound: return "Unknown RPC method"
        case .unauthorized: return "Bearer token is missing or invalid"
        case .permissionDenied: return "Agent access mode does not allow this operation"
        case .deleteNotAllowed: return "Delete operations are disabled"
        case .notFound: return "Requested record or operation was not found"
        case .invalidState: return "Operation is not valid in the current state"
        case .conflictSchedule: return "Schedule overlaps another event or time block"
        case .conflictStaleVersion: return "Record changed since it was read"
        case .internalError: return "Internal agent service error"
        }
    }
}

struct AgentServiceError: Error, LocalizedError, Sendable {
    let code: AgentErrorCode
    let message: String
    let retryable: Bool
    let hint: String?
    let details: JSONValue?

    init(code: AgentErrorCode, message: String, retryable: Bool = false,
         hint: String? = nil, details: JSONValue? = nil) {
        self.code = code
        self.message = message
        self.retryable = retryable
        self.hint = hint
        self.details = details
    }

    var errorDescription: String? { message }
}

// MARK: - Flexible JSON value

/// A lossless, strongly typed JSON tree. Dictionaries use string keys, which
/// lets MCP schema and RPC payloads share one wire representation.
enum JSONValue: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(_ value: Bool) { self = .bool(value) }
    init(_ value: Int) { self = .int(value) }
    init(_ value: Double) { self = .double(value) }
    init(_ value: String) { self = .string(value) }
    init(_ value: JSONValue?) { self = value ?? .null }

    var isNull: Bool {
        if case .null = self { return true }
        return false
    }

    var stringValue: String? {
        if case .string(let text) = self { return text }
        return nil
    }

    var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    var intValue: Int? {
        switch self {
        case .int(let value): return value
        case .double(let value): return Int(exactly: value)
        default: return nil
        }
    }

    var doubleValue: Double? {
        switch self {
        case .int(let value): return Double(value)
        case .double(let value): return value
        default: return nil
        }
    }

    var arrayValue: [JSONValue]? {
        if case .array(let values) = self { return values }
        return nil
    }

    var objectValue: [String: JSONValue]? {
        if case .object(let values) = self { return values }
        return nil
    }

    subscript(key: String) -> JSONValue? { objectValue?[key] }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else {
            throw DecodingError.typeMismatch(
                JSONValue.self,
                .init(codingPath: decoder.codingPath, debugDescription: "Unsupported JSON value")
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .double(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }
}

extension JSONValue {
    static func object(_ pairs: [String: JSONValue?]) -> JSONValue {
        .object(pairs.reduce(into: [:]) { result, pair in result[pair.0] = pair.1 ?? .null })
    }

    static func array(_ values: [String]) -> JSONValue { .array(values.map { .string($0) }) }

    /// Encodes any Encodable value through JSONEncoder/JSONDecoder so domain
    /// snapshots can be embedded in a response without hand-built dictionaries.
    static func from<T: Encodable>(_ value: T) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value))
    }
}

// MARK: - Dates

/// Shared ISO-8601 conventions for every agent-visible date. Input accepts
/// fractional and whole-second offsets, `Z`, and plain `YYYY-MM-DD`; output is
/// always UTC with millisecond precision.
enum AgentDateCodec {
    private static let lock = NSLock()

    static let outputFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }()

    private static let fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private static let whole: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()
    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }()
    private static let utcCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return calendar
    }()

    static func string(from date: Date) -> String {
        lock.withLock { outputFormatter.string(from: date) }
    }

    static func date(from string: String, calendar: Calendar) -> Date? {
        if let date = lock.withLock({ fractional.date(from: string) ?? whole.date(from: string) }) {
            return date
        }
        guard string.count == 10, let utcDay = lock.withLock({ dayFormatter.date(from: string) }) else { return nil }
        // Interpret a bare calendar day at midnight in the app's calendar without shifting across UTC midnight.
        let parts = utcCalendar.dateComponents([.year, .month, .day], from: utcDay)
        return calendar.date(from: parts)
    }
}

// MARK: - Wire envelope

struct AgentServiceResponse: Codable, Equatable, Sendable {
    let apiVersion: String
    let operationId: UUID?
    let data: JSONValue
    let warnings: [String]

    init(apiVersion: String = "1", operationId: UUID? = nil,
         data: JSONValue = .object([:]), warnings: [String] = []) {
        self.apiVersion = apiVersion
        self.operationId = operationId
        self.data = data
        self.warnings = warnings
    }
}

struct AgentDispatchResult: Codable, Equatable, Sendable {
    let response: AgentServiceResponse
    let conflicts: [AgentConflictWarning]

    init(_ response: AgentServiceResponse, conflicts: [AgentConflictWarning] = []) {
        self.response = response
        self.conflicts = conflicts
    }
}

struct AgentConflictWarning: Codable, Equatable, Sendable {
    let itemId: UUID
    let kind: String // "event" | "timeBlock"
    let title: String
    let startDate: Date
    let endDate: Date
    let overlapSeconds: TimeInterval
    let targetRef: String?

    init(itemId: UUID, kind: String, title: String, startDate: Date, endDate: Date,
         overlapSeconds: TimeInterval, targetRef: String? = nil) {
        self.itemId = itemId
        self.kind = kind
        self.title = title
        self.startDate = startDate
        self.endDate = endDate
        self.overlapSeconds = overlapSeconds
        self.targetRef = targetRef
    }
}

// MARK: - Mutable DTOs

/// Every DTO carries a revision derived from the row's `updatedAt`, so
/// `ifMatch` can detect stale writers without an extra version column.
enum AgentRevision {
    static func forUpdatedAt(_ updatedAt: Date) -> String {
        String(Int64((updatedAt.timeIntervalSince1970 * 1000.0).rounded()))
    }
}

struct ListDTO: Codable, Equatable, Sendable {
    let id: UUID
    let kind: String
    var title: String
    var colorHex: String
    var sortOrder: Int
    var isDefault: Bool
    var isPinned: Bool
    var isVisible: Bool
    var createdAt: Date
    var updatedAt: Date
    var revision: String

    init(id: UUID, kind: String, title: String, colorHex: String, sortOrder: Int,
         isDefault: Bool, isPinned: Bool, isVisible: Bool, createdAt: Date, updatedAt: Date) {
        self.id = id
        self.kind = kind
        self.title = title
        self.colorHex = colorHex
        self.sortOrder = sortOrder
        self.isDefault = isDefault
        self.isPinned = isPinned
        self.isVisible = isVisible
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        revision = AgentRevision.forUpdatedAt(updatedAt)
    }
}

struct TaskDTO: Codable, Equatable, Sendable {
    let id: UUID
    var listId: UUID
    var title: String
    var notes: String?
    var isCompleted: Bool
    var completedAt: Date?
    var dueDate: Date?
    var isAllDayDue: Bool
    var sortOrder: Int
    var createdAt: Date
    var updatedAt: Date
    var revision: String

    init(id: UUID, listId: UUID, title: String, notes: String?, isCompleted: Bool,
         completedAt: Date?, dueDate: Date?, isAllDayDue: Bool, sortOrder: Int,
         createdAt: Date, updatedAt: Date) {
        self.id = id
        self.listId = listId
        self.title = title
        self.notes = notes
        self.isCompleted = isCompleted
        self.completedAt = completedAt
        self.dueDate = dueDate
        self.isAllDayDue = isAllDayDue
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        revision = AgentRevision.forUpdatedAt(updatedAt)
    }
}

struct EventDTO: Codable, Equatable, Sendable {
    let id: UUID
    var listId: UUID
    var title: String
    var startDate: Date
    var endDate: Date
    var isAllDay: Bool
    var location: String?
    var url: String?
    var notes: String?
    var alertOffset: TimeInterval?
    var timeZoneIdentifier: String?
    var createdAt: Date
    var updatedAt: Date
    var revision: String

    init(id: UUID, listId: UUID, title: String, startDate: Date, endDate: Date,
         isAllDay: Bool, location: String?, url: String?, notes: String?,
         alertOffset: TimeInterval?, timeZoneIdentifier: String?, createdAt: Date, updatedAt: Date) {
        self.id = id
        self.listId = listId
        self.title = title
        self.startDate = startDate
        self.endDate = endDate
        self.isAllDay = isAllDay
        self.location = location
        self.url = url
        self.notes = notes
        self.alertOffset = alertOffset
        self.timeZoneIdentifier = timeZoneIdentifier
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        revision = AgentRevision.forUpdatedAt(updatedAt)
    }
}

struct TimeBlockDTO: Codable, Equatable, Sendable {
    let id: UUID
    var taskId: UUID
    var startDate: Date
    var endDate: Date
    var alertOffset: TimeInterval?
    var isCompleted: Bool
    var createdAt: Date
    var updatedAt: Date
    var revision: String

    init(id: UUID, taskId: UUID, startDate: Date, endDate: Date,
         alertOffset: TimeInterval?, isCompleted: Bool, createdAt: Date, updatedAt: Date) {
        self.id = id
        self.taskId = taskId
        self.startDate = startDate
        self.endDate = endDate
        self.alertOffset = alertOffset
        self.isCompleted = isCompleted
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        revision = AgentRevision.forUpdatedAt(updatedAt)
    }
}

struct CaptureDTO: Codable, Equatable, Sendable {
    let id: UUID
    var text: String
    var tags: [String]
    var status: String
    var convertedKind: String?
    var createdAt: Date
    var updatedAt: Date
    var revision: String

    init(id: UUID, text: String, tags: [String], status: String, convertedKind: String?,
         createdAt: Date, updatedAt: Date) {
        self.id = id
        self.text = text
        self.tags = tags
        self.status = status
        self.convertedKind = convertedKind
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        revision = AgentRevision.forUpdatedAt(updatedAt)
    }
}

extension ListDTO {
    init(_ value: LocalCollection) {
        self.init(id: value.id, kind: value.kind.rawValue, title: value.title,
                  colorHex: value.colorHex, sortOrder: value.sortOrder,
                  isDefault: value.isDefault, isPinned: value.isPinned ?? false,
                  isVisible: value.isVisible, createdAt: value.createdAt, updatedAt: value.updatedAt)
    }
}

extension TaskDTO {
    init(_ value: LocalTask) {
        self.init(id: value.id, listId: value.collectionId, title: value.title, notes: value.notes,
                  isCompleted: value.isCompleted, completedAt: value.completedAt, dueDate: value.dueDate,
                  isAllDayDue: value.isAllDayDue, sortOrder: value.sortOrder,
                  createdAt: value.createdAt, updatedAt: value.updatedAt)
    }
}

extension EventDTO {
    init(_ value: LocalEvent) {
        self.init(id: value.id, listId: value.collectionId, title: value.title,
                  startDate: value.startDate, endDate: value.endDate, isAllDay: value.isAllDay,
                  location: value.location, url: value.url?.absoluteString, notes: value.notes,
                  alertOffset: value.alertOffset, timeZoneIdentifier: value.timeZoneIdentifier,
                  createdAt: value.createdAt, updatedAt: value.updatedAt)
    }
}

extension TimeBlockDTO {
    init(_ value: LocalTimeBlock, taskCompleted: Bool) {
        self.init(id: value.id, taskId: value.taskId, startDate: value.startDate,
                  endDate: value.endDate, alertOffset: value.alertOffset,
                  isCompleted: value.isCompleted ?? taskCompleted,
                  createdAt: value.createdAt, updatedAt: value.updatedAt)
    }
}

extension CaptureDTO {
    init(_ value: CaptureItem) {
        self.init(id: value.id, text: value.text, tags: value.tags, status: value.status.rawValue,
                  convertedKind: value.convertedKind?.rawValue,
                  createdAt: value.createdAt, updatedAt: value.updatedAt)
    }
}
