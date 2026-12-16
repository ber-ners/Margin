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
    var createdAt = Date()
    var updatedAt = Date()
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
