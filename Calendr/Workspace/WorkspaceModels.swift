//
//  WorkspaceModels.swift
//  Calendr
//
//  UI-facing domain models and data protocol for Margin's 2-column Workspace.
//  Decoupled from persistence so Frontend can be tested and evolved independently,
//  then bound directly to LocalWorkspaceStore.
//

import AppKit
import RxSwift

enum WorkspaceBucket: String, CaseIterable, Equatable, Sendable {
    case inbox
    case today
    case scheduled
    case completed
}

enum WorkspaceCalendarMode: Int, CaseIterable, Equatable, Sendable {
    case day = 0
    case week = 1
    case month = 2
}

struct WorkspaceSnapInterval: Equatable, Sendable {
    /// Snap step in minutes. 0 means free placement (no snapping), max is 60 (1 hour).
    let minutes: Int

    init(minutes: Int) {
        self.minutes = max(0, min(60, minutes))
    }

    var timeInterval: TimeInterval { TimeInterval(minutes * 60) }

    static let zero = WorkspaceSnapInterval(minutes: 0)
    static let fifteenMinutes = WorkspaceSnapInterval(minutes: 15)
}

struct WorkspaceListItem: Equatable, Identifiable, Sendable {
    let id: UUID
    var title: String
    var colorHex: String
    var sortOrder: Int
    var isDefault: Bool
    var isPinned = false

    var color: NSColor {
        MarginTheme.color(fromHex: colorHex) ?? NSColor.systemBlue
    }
}

struct WorkspaceTaskItem: Equatable, Identifiable, Sendable {
    let id: UUID
    var listId: UUID
    var title: String
    var notes: String?
    var isCompleted: Bool
    var dueDate: Date?
    var sortOrder: Int
    var scheduledBlockCount: Int
    var scheduledDuration: TimeInterval
    var createdAt: Date

    var isUnscheduled: Bool {
        scheduledBlockCount == 0 && dueDate == nil
    }
}

struct WorkspaceTaskSchedule: Equatable {
    let task: WorkspaceTaskItem
    let sessions: [WorkspaceTimeBlockItem]

    // Keep the filtered sidebar order. Include sessions outside the visible calendar period.
    static func group(tasks: [WorkspaceTaskItem], blocks: [WorkspaceTimeBlockItem]) -> [Self] {
        let byTask = Dictionary(grouping: blocks, by: \.taskId)
        return tasks.map { task in
            let sessions = (byTask[task.id] ?? []).sorted {
                if $0.startDate != $1.startDate { return $0.startDate < $1.startDate }
                return $0.id.uuidString < $1.id.uuidString
            }
            return Self(task: task, sessions: sessions)
        }
    }
}

struct WorkspaceTimeBlockItem: Equatable, Identifiable, Sendable {
    let id: UUID
    let taskId: UUID
    var listId: UUID
    var title: String
    var startDate: Date
    var endDate: Date
    var isCompleted: Bool
    var notes: String?
    var alertOffset: TimeInterval? = nil
}

/// Input for an atomic multi-block scheduling batch. No identity is supplied:
/// persistence creates the rows (and their IDs) only after every draft validates.
struct WorkspaceTimeBlockDraft: Equatable, Sendable {
    let taskId: UUID
    let startDate: Date
    let endDate: Date
    let alertOffset: TimeInterval?
}

struct WorkspaceCalendarEventItem: Equatable, Identifiable, Sendable {
    let id: UUID
    var listId: UUID
    var title: String
    var startDate: Date
    var endDate: Date
    var isAllDay: Bool
    var location: String?
    var url: URL?
    var notes: String?
    var alertOffset: TimeInterval? = nil
}

struct WorkspaceFocusBlockItem: Equatable, Identifiable, Sendable {
    let id: UUID
    var listId: UUID?
    var taskId: UUID?
    var title: String
    var startDate: Date
    var endDate: Date
    var isActive: Bool
    var notes: String?
}

enum WorkspaceCalendarItem: Equatable, Identifiable, Sendable {
    case timeBlock(WorkspaceTimeBlockItem)
    case event(WorkspaceCalendarEventItem)
    case focusSession(WorkspaceFocusBlockItem)

    var id: String {
        switch self {
        case .timeBlock(let block): return "tb:\(block.id.uuidString)"
        case .event(let event): return "ev:\(event.id.uuidString)"
        case .focusSession(let focus): return focus.isActive ? "fs-live:\(focus.id.uuidString)" : "fs:\(focus.id.uuidString)"
        }
    }

    var rawUUID: UUID {
        switch self {
        case .timeBlock(let block): return block.id
        case .event(let event): return event.id
        case .focusSession(let focus): return focus.id
        }
    }

    var listId: UUID {
        switch self {
        case .timeBlock(let block): return block.listId
        case .event(let event): return event.listId
        case .focusSession(let focus): return focus.listId ?? AnalyticsCategory.uncategorized.id
        }
    }

    var title: String {
        switch self {
        case .timeBlock(let block): return block.title
        case .event(let event): return event.title
        case .focusSession(let focus): return focus.title
        }
    }

    var startDate: Date {
        switch self {
        case .timeBlock(let block): return block.startDate
        case .event(let event): return event.startDate
        case .focusSession(let focus): return focus.startDate
        }
    }

    var endDate: Date {
        switch self {
        case .timeBlock(let block): return block.endDate
        case .event(let event): return event.endDate
        case .focusSession(let focus): return focus.endDate
        }
    }

    var isAllDay: Bool {
        switch self {
        case .timeBlock, .focusSession: return false
        case .event(let event): return event.isAllDay
        }
    }

    var isCompleted: Bool {
        switch self {
        case .timeBlock(let block): return block.isCompleted
        case .event, .focusSession: return false
        }
    }

    var notes: String? {
        switch self {
        case .timeBlock(let block): return block.notes
        case .event(let event): return event.notes
        case .focusSession(let focus): return focus.notes
        }
    }

    var isTimeBlock: Bool {
        if case .timeBlock = self { return true }
        return false
    }

    var isFocusSession: Bool {
        if case .focusSession = self { return true }
        return false
    }

    var isActiveFocus: Bool {
        if case .focusSession(let focus) = self { return focus.isActive }
        return false
    }

    var alertOffset: TimeInterval? {
        switch self {
        case .timeBlock(let block): return block.alertOffset
        case .event(let event): return event.alertOffset
        case .focusSession: return nil
        }
    }
}

struct WorkspaceBucketCounts: Equatable, Sendable {
    let inbox: Int
    let today: Int
    let scheduled: Int
    let completed: Int
}

struct NoteFile: Codable, Equatable, Sendable {
    let name: String
    let data: Data
    // UTF-16 position in plain notes. Older attachments have no position.
    var textOffset: Int? = nil
    static let byteLimit = 20 * 1024 * 1024
}

struct CalendarItemEdit {
    let title: String
    let listId: UUID
    let start: Date
    let end: Date
    let notes: String?
    let alert: TimeInterval?
    let files: [NoteFile]?
}

protocol WorkspaceDataProviding: AnyObject {
    func noteFiles(for item: WorkspaceCalendarItem) throws -> [NoteFile]
    func saveDetails(_ edit: CalendarItemEdit, for item: WorkspaceCalendarItem) throws
    var lists: Observable<[WorkspaceListItem]> { get }
    var allCollectionColors: Observable<[UUID: NSColor]> { get }
    var tasks: Observable<[WorkspaceTaskItem]> { get }
    var timeBlocks: Observable<[WorkspaceTimeBlockItem]> { get }
    var events: Observable<[WorkspaceCalendarEventItem]> { get }

    /// Non-fatal persistence diagnostics (transient read failures, compatibility
    /// shims). Throwing write APIs report failures directly to their caller.
    var persistenceErrors: Observable<Error> { get }
    func reportPersistenceError(_ error: Error)

    // Canonical write API: every failure is thrown before any caller records
    // an undo action or a selection.
    @discardableResult func tryCreateList(title: String, colorHex: String) throws -> WorkspaceListItem
    func tryUpdateList(id: UUID, title: String?, colorHex: String?) throws
    func tryDeleteList(id: UUID) throws
    func arrangeLists(ids: [UUID], pinned: Set<UUID>) throws

    @discardableResult func tryCreateTask(title: String, listId: UUID?, dueDate: Date?) throws -> WorkspaceTaskItem
    func tryUpdateTask(id: UUID, title: String?, notes: String?, listId: UUID?, dueDate: Date??) throws
    func trySetTaskCompleted(id: UUID, isCompleted: Bool) throws
    func trySetTimeBlockCompleted(id: UUID, isCompleted: Bool) throws
    func tryReorderTasks(orderedIds: [UUID]) throws
    func tryDeleteTask(id: UUID) throws

    @discardableResult func tryCreateTimeBlock(taskId: UUID, startDate: Date, endDate: Date, alertOffset: TimeInterval?) throws -> WorkspaceTimeBlockItem
    @discardableResult func tryCreateTimeBlocks(_ drafts: [WorkspaceTimeBlockDraft]) throws -> [WorkspaceTimeBlockItem]
    func tryRestoreTimeBlock(_ block: WorkspaceTimeBlockItem) throws
    func tryMoveOrResizeTimeBlock(id: UUID, startDate: Date, endDate: Date) throws
    func tryUpdateTimeBlockAlert(id: UUID, alertOffset: TimeInterval?) throws
    func tryDeleteTimeBlock(id: UUID) throws

    @discardableResult func tryCreateEvent(title: String, listId: UUID?, startDate: Date, endDate: Date, isAllDay: Bool, notes: String?, alertOffset: TimeInterval?) throws -> WorkspaceCalendarEventItem
    func tryRestoreEvent(_ event: WorkspaceCalendarEventItem, files: [NoteFile]) throws
    func tryUpdateEvent(id: UUID, title: String?, listId: UUID?, startDate: Date?, endDate: Date?, notes: String?, alertOffset: TimeInterval??) throws
    func tryDeleteEvent(id: UUID) throws

    func timeBlock(id: UUID) -> WorkspaceTimeBlockItem?
    func calendarItem(id: String) -> WorkspaceCalendarItem?
    func syncPendingCapturesIfNeeded(from inboxURL: URL)
}

extension WorkspaceDataProviding {
    var allCollectionColors: Observable<[UUID: NSColor]> {
        lists.map { Dictionary(uniqueKeysWithValues: $0.map { ($0.id, $0.color) }) }
    }

    var persistenceErrors: Observable<Error> { Observable<Error>.empty() }
    func reportPersistenceError(_ error: Error) {}

    @discardableResult
    func tryCreateTimeBlock(taskId: UUID, startDate: Date, endDate: Date) throws -> WorkspaceTimeBlockItem {
        try tryCreateTimeBlock(taskId: taskId, startDate: startDate, endDate: endDate, alertOffset: nil)
    }

    @discardableResult
    func tryCreateEvent(title: String, listId: UUID?, startDate: Date, endDate: Date, isAllDay: Bool, notes: String?) throws -> WorkspaceCalendarEventItem {
        try tryCreateEvent(title: title, listId: listId, startDate: startDate, endDate: endDate,
                           isAllDay: isAllDay, notes: notes, alertOffset: nil)
    }
    func syncPendingCapturesIfNeeded(from inboxURL: URL) {}

    // MARK: Temporary compatibility shims
    //
    // Wave 2 migrates Edge Dock and the remaining pre-existing callers to the
    // throwing API, after which these wrappers are deleted. They never hide a
    // failure: they publish it on `persistenceErrors` for the attached UI.

    @available(*, deprecated, message: "Use throwing try* API")
    @discardableResult
    func createList(title: String, colorHex: String) -> WorkspaceListItem {
        do { return try tryCreateList(title: title, colorHex: colorHex) }
        catch {
            reportPersistenceError(error)
            return WorkspaceListItem(id: UUID(), title: title, colorHex: colorHex, sortOrder: 0, isDefault: false)
        }
    }

    @available(*, deprecated, message: "Use throwing try* API")
    func updateList(id: UUID, title: String?, colorHex: String?) {
        do { try tryUpdateList(id: id, title: title, colorHex: colorHex) }
        catch { reportPersistenceError(error) }
    }

    @available(*, deprecated, message: "Use throwing try* API")
    func deleteList(id: UUID) {
        do { try tryDeleteList(id: id) }
        catch { reportPersistenceError(error) }
    }

    @available(*, deprecated, message: "Use throwing try* API")
    @discardableResult
    func createTask(title: String, listId: UUID?, dueDate: Date? = nil) -> WorkspaceTaskItem {
        do { return try tryCreateTask(title: title, listId: listId, dueDate: dueDate) }
        catch {
            reportPersistenceError(error)
            return WorkspaceTaskItem(
                id: UUID(), listId: listId ?? UUID(), title: title, notes: nil,
                isCompleted: false, dueDate: dueDate, sortOrder: 0,
                scheduledBlockCount: 0, scheduledDuration: 0, createdAt: Date()
            )
        }
    }

    @available(*, deprecated, message: "Use throwing try* API")
    func updateTask(id: UUID, title: String?, notes: String?, listId: UUID?, dueDate: Date??) {
        do { try tryUpdateTask(id: id, title: title, notes: notes, listId: listId, dueDate: dueDate) }
        catch { reportPersistenceError(error) }
    }

    @available(*, deprecated, message: "Use throwing try* API")
    func setTaskCompleted(id: UUID, isCompleted: Bool) {
        do { try trySetTaskCompleted(id: id, isCompleted: isCompleted) }
        catch { reportPersistenceError(error) }
    }

    @available(*, deprecated, message: "Use throwing try* API")
    func setTimeBlockCompleted(id: UUID, isCompleted: Bool) {
        do { try trySetTimeBlockCompleted(id: id, isCompleted: isCompleted) }
        catch { reportPersistenceError(error) }
    }

    @available(*, deprecated, message: "Use throwing try* API")
    func reorderTasks(orderedIds: [UUID]) {
        do { try tryReorderTasks(orderedIds: orderedIds) }
        catch { reportPersistenceError(error) }
    }

    @available(*, deprecated, message: "Use throwing try* API")
    func deleteTask(id: UUID) {
        do { try tryDeleteTask(id: id) }
        catch { reportPersistenceError(error) }
    }

    @available(*, deprecated, message: "Use throwing try* API")
    @discardableResult
    func createTimeBlock(taskId: UUID, startDate: Date, endDate: Date, alertOffset: TimeInterval? = nil) -> WorkspaceTimeBlockItem? {
        do { return try tryCreateTimeBlock(taskId: taskId, startDate: startDate, endDate: endDate, alertOffset: alertOffset) }
        catch {
            reportPersistenceError(error)
            return nil
        }
    }

    @available(*, deprecated, message: "Use throwing try* API")
    func restoreTimeBlock(_ block: WorkspaceTimeBlockItem) {
        do { try tryRestoreTimeBlock(block) }
        catch { reportPersistenceError(error) }
    }

    @available(*, deprecated, message: "Use throwing try* API")
    func moveOrResizeTimeBlock(id: UUID, startDate: Date, endDate: Date) {
        do { try tryMoveOrResizeTimeBlock(id: id, startDate: startDate, endDate: endDate) }
        catch { reportPersistenceError(error) }
    }

    @available(*, deprecated, message: "Use throwing try* API")
    func updateTimeBlockAlert(id: UUID, alertOffset: TimeInterval?) {
        do { try tryUpdateTimeBlockAlert(id: id, alertOffset: alertOffset) }
        catch { reportPersistenceError(error) }
    }

    @available(*, deprecated, message: "Use throwing try* API")
    func deleteTimeBlock(id: UUID) {
        do { try tryDeleteTimeBlock(id: id) }
        catch { reportPersistenceError(error) }
    }

    @available(*, deprecated, message: "Use throwing try* API")
    @discardableResult
    func createEvent(title: String, listId: UUID?, startDate: Date, endDate: Date, isAllDay: Bool, notes: String?, alertOffset: TimeInterval? = nil) -> WorkspaceCalendarEventItem {
        do {
            return try tryCreateEvent(title: title, listId: listId, startDate: startDate,
                                      endDate: endDate, isAllDay: isAllDay, notes: notes, alertOffset: alertOffset)
        } catch {
            reportPersistenceError(error)
            return WorkspaceCalendarEventItem(
                id: UUID(), listId: listId ?? UUID(), title: title, startDate: startDate,
                endDate: endDate, isAllDay: isAllDay, location: nil, url: nil,
                notes: notes, alertOffset: alertOffset
            )
        }
    }

    @available(*, deprecated, message: "Use throwing try* API")
    func restoreEvent(_ event: WorkspaceCalendarEventItem, files: [NoteFile]) {
        do { try tryRestoreEvent(event, files: files) }
        catch { reportPersistenceError(error) }
    }

    @available(*, deprecated, message: "Use throwing try* API")
    func updateEvent(id: UUID, title: String?, listId: UUID?, startDate: Date?, endDate: Date?, notes: String?, alertOffset: TimeInterval??) {
        do {
            try tryUpdateEvent(id: id, title: title, listId: listId, startDate: startDate,
                               endDate: endDate, notes: notes, alertOffset: alertOffset)
        } catch { reportPersistenceError(error) }
    }

    @available(*, deprecated, message: "Use throwing try* API")
    func deleteEvent(id: UUID) {
        do { try tryDeleteEvent(id: id) }
        catch { reportPersistenceError(error) }
    }
}
