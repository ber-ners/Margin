//
//  TimeAnalyticsModels.swift
//  Calendr
//
//  Shared contract for the Time Analytics workspace.
//  Both the data layer (FocusStore / TimeAnalyticsService) and the UI layer
//  compile against these types. Public macOS APIs only.
//

import Foundation
import AppKit
import RxSwift

// MARK: - Persistence record

enum FocusSessionSource: String, Codable, Sendable {
    case pomodoro
    case manual
    case calendarImport

    var label: String {
        switch self {
        case .pomodoro: return Strings.focusSourcePomodoro
        case .manual: return Strings.focusSourceManual
        case .calendarImport: return Strings.focusSourceCalendar
        }
    }
}

/// One contiguous interval of *real* focus. Pausing ends a segment and resuming
/// starts a new one, so pause / break / sleep time is never represented here.
/// `listId` and `taskTitle` are snapshots captured at record time so history
/// survives task deletion or reassignment.
struct FocusSession: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var groupId: UUID? = nil
    var taskId: UUID?
    var listId: UUID?
    var taskTitle: String?
    var startDate: Date
    var endDate: Date
    var source: FocusSessionSource
    var createdAt: Date
    var updatedAt: Date

    var duration: TimeInterval { max(0, endDate.timeIntervalSince(startDate)) }

    static func make(
        id: UUID = UUID(),
        groupId: UUID? = nil,
        taskId: UUID? = nil,
        listId: UUID? = nil,
        taskTitle: String? = nil,
        start: Date,
        end: Date,
        source: FocusSessionSource = .pomodoro,
        now: Date = Date()
    ) -> FocusSession {
        FocusSession(
            id: id, groupId: groupId, taskId: taskId, listId: listId, taskTitle: taskTitle,
            startDate: start, endDate: end, source: source, createdAt: now, updatedAt: now
        )
    }
}

// MARK: - Period & bottom mode

enum AnalyticsPeriod: String, CaseIterable, Identifiable, Sendable {
    case day, week, month
    var id: Self { self }

    var title: String {
        switch self {
        case .day: return Strings.Workspace.View.day
        case .week: return Strings.Workspace.View.week
        case .month: return Strings.Workspace.View.month
        }
    }
}

enum AnalyticsMetric: CaseIterable {
    case plan, focus

    var title: String {
        self == .plan ? Strings.Workspace.Analytics.plan : Strings.Workspace.Analytics.focus
    }

    var emptyMessage: String {
        self == .plan ? Strings.Workspace.Analytics.noPlan : Strings.Workspace.Analytics.noFocus
    }
}

enum AnalyticsBottomMode: String, CaseIterable, Identifiable, Sendable {
    case heatmap
    case dailyLine
    var id: Self { self }
}

// MARK: - Category

/// `id == UUID.zero` is the "Uncategorized" bucket (free focus or a task whose
/// list was deleted). Keeps a stable identity for filtering and color mapping.
struct AnalyticsCategory: Equatable, Identifiable, Sendable {
    let id: UUID
    let name: String
    let colorHex: String

    static let uncategorized = AnalyticsCategory(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000000")!,
        name: Strings.focusUncategorized,
        colorHex: "#8A93A0"
    )
}

struct AnalyticsCategoryTotal: Equatable, Identifiable, Sendable {
    let category: AnalyticsCategory
    let seconds: TimeInterval
    /// 0...1. Guaranteed 0 when the owning total is 0 (no divide-by-zero).
    let ratio: Double
    var id: UUID { category.id }
}

// MARK: - Trend (stacked bars)

/// One scheduled block's contribution to a trend bucket, with its real name.
struct AnalyticsPlannedItem: Equatable, Sendable {
    let title: String
    let seconds: TimeInterval
    let colorHex: String
}

struct AnalyticsTrendPoint: Equatable, Identifiable, Sendable {
    /// Stable bucket identity: yyyy-MM-dd / yyyy-'W'ww / yyyy-MM.
    let id: String
    /// Short axis label (e.g. "Mon", "13", "Dec").
    let label: String
    /// Bucket start, used for click-to-select linkage.
    let date: Date
    let plannedSeconds: TimeInterval
    /// Planned time split by list. The parts are normalized to sum to
    /// `plannedSeconds`, so the colored stack never disagrees with the headline.
    let plannedByCategory: [AnalyticsCategoryTotal]
    /// Real scheduled blocks in this bucket, each with its own name, duration
    /// and list color. Used by the tooltip to name the actual arrangement.
    let plannedItems: [AnalyticsPlannedItem]
    let effectiveByCategory: [AnalyticsCategoryTotal]

    var effectiveSeconds: TimeInterval {
        effectiveByCategory.reduce(0) { $0 + $1.seconds }
    }
}

// MARK: - Hourly aggregation (shared by heatmap + daily line)

struct AnalyticsHourCell: Equatable, Sendable {
    /// Start of the hour bucket.
    let date: Date
    let hour: Int
    let seconds: TimeInterval
    let taskTitles: [String]
    let categories: [AnalyticsCategoryTotal]
}

struct AnalyticsLinePoint: Equatable, Sendable {
    let hour: Int
    let seconds: TimeInterval
    /// True for hours after "now" on the current day — UI must leave them blank.
    let isFuture: Bool
}

struct AnalyticsDailyDetail: Equatable, Sendable {
    let date: Date
    let points: [AnalyticsLinePoint]
    let totalSeconds: TimeInterval
    let peakHour: Int?
    let peakSeconds: TimeInterval
}

// MARK: - Snapshot

/// One immutable, internally consistent view of the data. Every chart renders
/// from the same snapshot, so all modules agree for a given period/filter.
struct AnalyticsSnapshot: Equatable, Sendable {
    let period: AnalyticsPeriod
    let range: DateInterval
    let selectedDate: Date
    let filterCategoryId: UUID?

    let effectiveSeconds: TimeInterval
    let plannedSeconds: TimeInterval
    let dailyAverageSeconds: TimeInterval

    let trend: [AnalyticsTrendPoint]
    let distribution: [AnalyticsCategoryTotal]
    /// Focus and schedule share the same rolling seven-day window.
    let heatmap: [AnalyticsHourCell]
    let daily: AnalyticsDailyDetail
    let plannedHeatmap: [AnalyticsHourCell]
    let plannedDaily: AnalyticsDailyDetail
    let plannedAverageSeconds: TimeInterval
    let plannedTaskCount: Int
    let completedPlannedSeconds: TimeInterval
    /// Precomputed once per snapshot from the same normalized plan segments as `trend`.
    let plannedDistribution: [AnalyticsCategoryTotal]

    init(
        period: AnalyticsPeriod,
        range: DateInterval,
        selectedDate: Date,
        filterCategoryId: UUID?,
        effectiveSeconds: TimeInterval,
        plannedSeconds: TimeInterval,
        dailyAverageSeconds: TimeInterval,
        trend: [AnalyticsTrendPoint],
        distribution: [AnalyticsCategoryTotal],
        heatmap: [AnalyticsHourCell],
        daily: AnalyticsDailyDetail,
        plannedHeatmap: [AnalyticsHourCell],
        plannedDaily: AnalyticsDailyDetail,
        plannedAverageSeconds: TimeInterval,
        plannedTaskCount: Int,
        completedPlannedSeconds: TimeInterval
    ) {
        self.period = period
        self.range = range
        self.selectedDate = selectedDate
        self.filterCategoryId = filterCategoryId
        self.effectiveSeconds = effectiveSeconds
        self.plannedSeconds = plannedSeconds
        self.dailyAverageSeconds = dailyAverageSeconds
        self.trend = trend
        self.distribution = distribution
        self.heatmap = heatmap
        self.daily = daily
        self.plannedHeatmap = plannedHeatmap
        self.plannedDaily = plannedDaily
        self.plannedAverageSeconds = plannedAverageSeconds
        self.plannedTaskCount = plannedTaskCount
        self.completedPlannedSeconds = completedPlannedSeconds

        if plannedSeconds > 0 {
            let groups = Dictionary(grouping: trend.flatMap(\.plannedByCategory), by: \.id)
            self.plannedDistribution = groups.values.compactMap { parts -> AnalyticsCategoryTotal? in
                guard let category = parts.first?.category else { return nil }
                let seconds = parts.reduce(0) { $0 + $1.seconds }
                return AnalyticsCategoryTotal(category: category, seconds: seconds, ratio: seconds / plannedSeconds)
            }.sorted { $0.seconds == $1.seconds ? $0.category.name < $1.category.name : $0.seconds > $1.seconds }
        } else {
            self.plannedDistribution = []
        }
    }
}

// MARK: - Provider contract

/// Emits a fresh snapshot whenever period, selected date, category filter or
/// underlying focus/time-block data changes. UI never touches storage directly.
protocol TimeAnalyticsProviding: AnyObject {
    var snapshot: Observable<AnalyticsSnapshot> { get }
    var period: Observable<AnalyticsPeriod> { get }
    var selectedDate: Observable<Date> { get }
    var filterCategoryId: Observable<UUID?> { get }
    var bottomMode: Observable<AnalyticsBottomMode> { get }

    func refreshTime()
    func setPeriod(_ period: AnalyticsPeriod)
    func selectDate(_ date: Date)
    func stepDay(_ delta: Int)
    func goToday()
    /// Pass `nil` to clear the filter.
    func selectCategory(_ id: UUID?)
    func setBottomMode(_ mode: AnalyticsBottomMode)
    func openFocus(period: AnalyticsPeriod)
}

extension TimeAnalyticsProviding {
    func openFocus(period: AnalyticsPeriod) {
        goToday()
        selectCategory(nil)
        setPeriod(period)
    }
}

// MARK: - Recording contract

/// The target captured on start does not change when resuming the same timer.
/// It also allows a valid resume if the initial, zero-length segment was removed.
struct FocusRecordingTarget: Equatable {
    let taskId: UUID?
    let listId: UUID?
    let taskTitle: String?
}

enum FocusRecordingError: LocalizedError {
    case unsavedSegment
    case activeSession
    case invalidTimeRange

    var errorDescription: String? {
        switch self {
        case .unsavedSegment: return Strings.focusSaveFailed
        case .activeSession: return Strings.focusFinishBeforeEditing
        case .invalidTimeRange: return Strings.focusEndedTimeRequired
        }
    }
}

/// Pause/resume produce separate segments; only overlapping segments of
/// `start...end` are written, so excluded time never enters analytics.
protocol FocusRecording: AnyObject {
    @discardableResult
    func start(taskId: UUID?, listId: UUID?, taskTitle: String?, at date: Date) throws -> UUID
    func pause(sessionId: UUID, at date: Date) throws
    func resume(sessionId: UUID, at date: Date, target: FocusRecordingTarget?) throws
    func stop(sessionId: UUID, at date: Date) throws
    @discardableResult
    func recordManual(taskId: UUID?, listId: UUID?, taskTitle: String?, from start: Date, to end: Date) throws -> UUID
}

// MARK: - Store contract

protocol FocusStoring: AnyObject {
    var sessions: Observable<[FocusSession]> { get }
    func allSessions() throws -> [FocusSession]
    func sessions(from start: Date, to end: Date) throws -> [FocusSession]
    func session(id: UUID) throws -> FocusSession?
    @discardableResult
    func create(_ session: FocusSession) throws -> FocusSession
    func update(_ session: FocusSession) throws
    func delete(id: UUID) throws
}

extension FocusStoring {
    func session(id: UUID) throws -> FocusSession? {
        try allSessions().first { $0.id == id }
    }
}

// MARK: - Formatting helpers (shared UI semantics)

enum AnalyticsFormat {
    /// "18h 20m", "0m", "45s" — sub-minute real durations stay visible.
    static func duration(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite else { return "0m" }
        let total = max(0, Int(seconds.rounded(.down)))
        if total < 60 { return "\(total)s" }
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        return hours == 0 ? "\(minutes)m" : "\(hours)h \(minutes)m"
    }

    static func clock(_ hour: Int) -> String { String(format: "%02d:00", hour) }

    static func compactDuration(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite else { return "0m" }
        let total = max(0, Int(seconds.rounded(.down)))
        if total < 60 { return "\(total)s" }
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        if hours == 0 { return "\(minutes)m" }
        return minutes == 0 ? "\(hours)h" : "\(hours)h \(minutes)m"
    }
}
