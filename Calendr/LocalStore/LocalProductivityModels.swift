import Foundation

enum LocalCollectionKind: String, Codable, Identifiable, Sendable {
    case taskList, calendar
    var id: Self { self }
}

struct LocalCollection: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var kind: LocalCollectionKind
    var title: String
    var colorHex: String
    var sortOrder = 0
    var isDefault = false
    var isPinned: Bool? // Older collections omit this key.
    var isHoliday = false
    var isVisible = true
    /// Non-nil when this calendar collection mirrors an external Apple Calendar (inbound sync).
    var externalCalendarId: String? = nil
    var createdAt = Date()
    var updatedAt = Date()
}

enum LocalRecurrenceFrequency: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case daily
    case weekdays
    case weekly
    case monthly
}

struct LocalRecurrenceRule: Codable, Equatable, Hashable, Sendable {
    var frequency: LocalRecurrenceFrequency
    var interval: Int
    /// Calendar weekday numbers (`1` = Sunday ... `7` = Saturday), used when `frequency == .weekly`.
    var weekdays: [Int]?
    var endDate: Date?

    init(
        frequency: LocalRecurrenceFrequency,
        interval: Int = 1,
        weekdays: [Int]? = nil,
        endDate: Date? = nil
    ) {
        self.frequency = frequency
        self.interval = max(1, interval)
        self.weekdays = weekdays?.filter { (1...7).contains($0) }.sorted()
        self.endDate = endDate
    }

    static let daily = LocalRecurrenceRule(frequency: .daily)
    static let weekdays = LocalRecurrenceRule(frequency: .weekdays)
    static let weekly = LocalRecurrenceRule(frequency: .weekly)
    static let monthly = LocalRecurrenceRule(frequency: .monthly)
}

enum RecurrenceEditScope: Equatable, Sendable {
    case thisOnly
    case thisAndFuture
}

struct LocalTask: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var collectionId: UUID
    var title: String
    var notes: String?
    var isCompleted = false
    var completedAt: Date?
    var dueDate: Date?
    var isAllDayDue = false
    var sortOrder = 0
    var sourceCaptureId: UUID?
    var recurrenceRule: LocalRecurrenceRule? = nil
    /// Prevents unchecking & rechecking a completed recurring task from spawning duplicates.
    var recurrenceGeneratedNext: Bool? = nil
    var createdAt = Date()
    var updatedAt = Date()
}

struct LocalTimeBlock: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var taskId: UUID
    var startDate: Date
    var endDate: Date
    var alertOffset: TimeInterval?
    /// Per-session completion; `nil` follows the task (records created before sessions tracked it).
    var isCompleted: Bool?
    var routineSeriesId: UUID? = nil
    var recurrenceRule: LocalRecurrenceRule? = nil
    var createdAt = Date()
    var updatedAt = Date()
}

struct LocalEvent: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var collectionId: UUID
    var title: String
    var startDate: Date
    var endDate: Date
    var isAllDay = false
    var location: String?
    var url: URL?
    var notes: String?
    var alertOffset: TimeInterval?
    var timeZoneIdentifier: String?
    /// Non-nil when imported from an external Apple Calendar occurrence (prevents outbound ping-pong).
    var externalEventKey: String? = nil
    var createdAt = Date()
    var updatedAt = Date()
}

enum WorkspaceSidebarBucket: String, Codable, Identifiable, Sendable {
    case inbox, today, scheduled
    var id: Self { self }
}

struct TaskScheduleSummary: Codable, Equatable, Identifiable, Sendable {
    var id: UUID { taskId }
    let taskId: UUID
    var blockCount: Int
    var totalDuration: TimeInterval
}

/// One contiguous interval of *real* focus. `groupId` links every segment
/// produced by pause/resume of a single pomodoro run; each row is an
/// independent interval, so break / pause / sleep time is never persisted.
struct LocalFocusSession: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var groupId: UUID
    var taskId: UUID?
    var listId: UUID?
    var taskTitle: String?
    var startDate: Date
    var endDate: Date
    var source: FocusSessionSource
    var createdAt = Date()
    var updatedAt = Date()

    var asFocusSession: FocusSession {
        FocusSession(
            id: id, groupId: groupId, taskId: taskId, listId: listId, taskTitle: taskTitle,
            startDate: startDate, endDate: endDate, source: source,
            createdAt: createdAt, updatedAt: updatedAt
        )
    }
}
