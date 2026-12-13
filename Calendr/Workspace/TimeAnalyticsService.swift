//
//  TimeAnalyticsService.swift
//  Calendr
//
//  Produces one internally consistent AnalyticsSnapshot from real focus
//  sessions and scheduled time blocks. UI never touches storage directly.
//  Public macOS APIs only.
//

import Foundation
import RxSwift

final class TimeAnalyticsService: TimeAnalyticsProviding {

    /// Segments shorter than a minute are timer mis-taps, not real focus.
    static let minimumFocusSeconds: TimeInterval = 60

    let snapshot: Observable<AnalyticsSnapshot>
    let period: Observable<AnalyticsPeriod>
    let selectedDate: Observable<Date>
    let filterCategoryId: Observable<UUID?>
    let bottomMode: Observable<AnalyticsBottomMode>

    private let periodSubject = BehaviorSubject<AnalyticsPeriod>(value: .week)
    private let selectedDateSubject: BehaviorSubject<Date>
    private let filterSubject = BehaviorSubject<UUID?>(value: nil)
    private let bottomModeSubject = BehaviorSubject<AnalyticsBottomMode>(value: .heatmap)

    private let refreshSubject = PublishSubject<Void>()
    private let focusStore: FocusStoring
    private let dataProvider: WorkspaceDataProviding
    private let dateProvider: DateProviding

    init(
        focusStore: FocusStoring,
        dataProvider: WorkspaceDataProviding,
        dateProvider: DateProviding,
        scheduler: SchedulerType = MainScheduler.instance
    ) {
        self.focusStore = focusStore
        self.dataProvider = dataProvider
        self.dateProvider = dateProvider
        self.selectedDateSubject = BehaviorSubject(
            value: dateProvider.calendar.startOfDay(for: dateProvider.now)
        )

        period = periodSubject.asObservable()
        selectedDate = selectedDateSubject.asObservable()
        filterCategoryId = filterSubject.asObservable()
        bottomMode = bottomModeSubject.asObservable()

        let state = Observable.combineLatest(
            periodSubject.distinctUntilChanged(), selectedDateSubject.distinctUntilChanged(),
            filterSubject.distinctUntilChanged(), refreshSubject.startWith(())
        )
        let calendar = dateProvider.calendarUpdated.startWith(dateProvider.calendar)

        snapshot = Observable.combineLatest(
            state,
            focusStore.sessions,
            dataProvider.timeBlocks,
            dataProvider.lists,
            calendar
        )
        .map { [dateProvider] state, sessions, blocks, lists, cal in
            Self.makeSnapshot(
                period: state.0,
                selected: state.1,
                filterId: state.2,
                sessions: sessions,
                blocks: blocks,
                lists: lists,
                now: dateProvider.now,
                calendar: cal
            )
        }
        .distinctUntilChanged()
        .observe(on: scheduler)
        .share(replay: 1)
    }

    // MARK: - TimeAnalyticsProviding

    func setPeriod(_ period: AnalyticsPeriod) { periodSubject.onNext(period) }

    func refreshTime() { refreshSubject.onNext(()) }

    func selectDate(_ date: Date) {
        selectedDateSubject.onNext(dateProvider.calendar.startOfDay(for: min(date, dateProvider.now)))
    }

    func stepDay(_ delta: Int) {
        let current = (try? selectedDateSubject.value()) ?? dateProvider.now
        guard let next = dateProvider.calendar.date(byAdding: .day, value: delta, to: current) else { return }
        selectDate(next)
    }

    func goToday() {
        selectedDateSubject.onNext(dateProvider.calendar.startOfDay(for: dateProvider.now))
    }

    func selectCategory(_ id: UUID?) { filterSubject.onNext(id) }

    func setBottomMode(_ mode: AnalyticsBottomMode) { bottomModeSubject.onNext(mode) }

    // MARK: - Pure aggregation

    private struct Bucket {
        let id: String
        let label: String
        let date: Date
        let start: Date
        let end: Date
    }

    static func makeSnapshot(
        period: AnalyticsPeriod,
        selected: Date,
        filterId: UUID?,
        sessions: [FocusSession],
        blocks: [WorkspaceTimeBlockItem],
        lists: [WorkspaceListItem],
        now: Date,
        calendar: Calendar
    ) -> AnalyticsSnapshot {
        let range = self.range(for: period, selected: selected, calendar: calendar)
        let selectedDay = calendar.startOfDay(for: selected)
        let heatEnd = calendar.date(byAdding: .day, value: 1, to: selectedDay) ?? selectedDay
        let heatStart = calendar.date(byAdding: .day, value: -6, to: selectedDay) ?? selectedDay
        let start = min(range.start, heatStart)
        let end = max(range.end, heatEnd)
        let blocks = blocks.filter { $0.endDate > start && $0.startDate < end }
        // Discard mis-taps before matching real sessions to completed work.
        // Include the entire span of a completed block crossing the window edge
        // when checking whether it has already been recorded.
        let completedBlocks = blocks.filter(\.isCompleted)
        let matchStart = min(start, completedBlocks.map(\.startDate).min() ?? start)
        let matchEnd = max(end, completedBlocks.map(\.endDate).max() ?? end)
        let recorded = sessions.filter {
            $0.endDate > matchStart && $0.startDate < matchEnd && $0.duration >= minimumFocusSeconds
        }
        let completed = completedTaskSessions(blocks: completedBlocks, sessions: recorded, now: now)
        let sessions = recorded + completed.filter { $0.duration >= minimumFocusSeconds }
        let categories = self.categories(from: lists)
        let byId = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0) })

        func matches(_ listId: UUID?) -> Bool {
            guard let filterId else { return true }
            return (listId.flatMap { byId[$0] } ?? .uncategorized).id == filterId
        }

        func category(of session: FocusSession) -> AnalyticsCategory {
            guard let id = session.listId, let match = byId[id] else { return .uncategorized }
            return match
        }

        let inRange = sessions.filter { $0.endDate > range.start && $0.startDate < range.end }
        let relevant = inRange.filter { matches($0.listId) }
        let plannedBlocks = blocks.filter {
            $0.endDate > range.start && $0.startDate < range.end &&
            matches($0.listId)
        }

        // Core totals use the same range-clipped overlap as the trend buckets,
        // so a single snapshot never reports a headline number that disagrees
        // with the sum of its own buckets.
        let effective = relevant.reduce(0) {
            $0 + overlap($1.startDate, $1.endDate, range.start, range.end)
        }
        let dayCount = max(1, calendar.dateComponents([.day], from: range.start, to: range.end).day ?? 1)
        let average = effective / Double(dayCount)

        var distributionTotals: [UUID: TimeInterval] = [:]
        for session in relevant {
            distributionTotals[category(of: session).id, default: 0] += overlap(
                session.startDate, session.endDate, range.start, range.end
            )
        }
        let distribution = categories.compactMap { category -> AnalyticsCategoryTotal? in
            guard let seconds = distributionTotals[category.id], seconds > 0 else { return nil }
            return AnalyticsCategoryTotal(
                category: category,
                seconds: seconds,
                ratio: effective > 0 ? seconds / effective : 0
            )
        }
        .sorted { $0.seconds > $1.seconds }

        let trend = buckets(for: period, range: range, calendar: calendar).map { bucket in
            let segments = relevant.filter { $0.endDate > bucket.start && $0.startDate < bucket.end }
            var perCategory: [UUID: TimeInterval] = [:]
            for session in segments {
                perCategory[category(of: session).id, default: 0] += overlap(
                    session.startDate, session.endDate, bucket.start, bucket.end
                )
            }
            let scheduled = plannedBlocks.filter { $0.endDate > bucket.start && $0.startDate < bucket.end }
            let plan = plannedTime(in: bucket, blocks: scheduled, categories: byId)
            let plannedItems = scheduled
                .compactMap { block -> AnalyticsPlannedItem? in
                    let title = block.title.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !title.isEmpty else { return nil }
                    let seconds = overlap(block.startDate, block.endDate, bucket.start, bucket.end)
                    guard seconds > 0 else { return nil }
                    let cat = byId[block.listId] ?? .uncategorized
                    return AnalyticsPlannedItem(title: title, seconds: seconds, colorHex: cat.colorHex)
                }
                .sorted { $0.seconds > $1.seconds }

            return AnalyticsTrendPoint(
                id: bucket.id,
                label: bucket.label,
                date: bucket.date,
                plannedSeconds: plan.total,
                plannedByCategory: categories.compactMap { category in
                    guard let seconds = plan.seconds[category.id], seconds > 0 else { return nil }
                    return AnalyticsCategoryTotal(
                        category: category,
                        seconds: seconds,
                        ratio: seconds / plan.total
                    )
                },
                plannedItems: plannedItems,
                effectiveByCategory: categories.compactMap { category in
                    guard let seconds = perCategory[category.id], seconds > 0 else { return nil }
                    return AnalyticsCategoryTotal(category: category, seconds: seconds, ratio: 0)
                }
            )
        }

        // Walk actual hours only where a session overlaps the rolling window.
        // Repeated wall hours share a cell and a skipped hour stays empty.
        var totals = Array(repeating: [UUID: TimeInterval](), count: 7 * 24)
        var titles = Array(repeating: [String](), count: 7 * 24)
        for session in sessions where matches(session.listId) {
            var cursor = max(heatStart, session.startDate)
            let limit = min(heatEnd, session.endDate)
            let id = category(of: session).id
            while cursor < limit {
                guard let interval = calendar.dateInterval(of: .hour, for: cursor),
                      interval.end > cursor else { break }
                let day = calendar.startOfDay(for: cursor)
                let offset = calendar.dateComponents([.day], from: heatStart, to: day).day ?? -1
                let index = offset * 24 + calendar.component(.hour, from: cursor)
                guard totals.indices.contains(index) else { break }
                let next = min(limit, interval.end)
                totals[index][id, default: 0] += next.timeIntervalSince(cursor)
                if let title = session.taskTitle, !titles[index].contains(title) {
                    titles[index].append(title)
                }
                cursor = next
            }
        }
        var heatmap: [AnalyticsHourCell] = []
        heatmap.reserveCapacity(168)
        var points: [AnalyticsLinePoint] = []
        for offset in 0..<7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: heatStart) else { continue }
            for hour in 0..<24 {
                let index = offset * 24 + hour
                let values = totals[index]
                let seconds = values.values.reduce(0, +)
                let date = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day
                heatmap.append(AnalyticsHourCell(
                    date: date, hour: hour, seconds: seconds, taskTitles: titles[index],
                    categories: seconds == 0 ? [] : categories.compactMap { category in
                        guard let value = values[category.id] else { return nil }
                        return AnalyticsCategoryTotal(category: category, seconds: value, ratio: value / seconds)
                    }
                ))
                if offset == 6 {
                    points.append(AnalyticsLinePoint(hour: hour, seconds: seconds, isFuture: date > now))
                }
            }
        }
        let peak = points.max { $0.seconds < $1.seconds }
        let daily = AnalyticsDailyDetail(
            date: selectedDay,
            points: points,
            totalSeconds: points.reduce(0) { $0 + $1.seconds },
            peakHour: (peak?.seconds ?? 0) > 0 ? peak?.hour : nil,
            peakSeconds: peak?.seconds ?? 0
        )

        return AnalyticsSnapshot(
            period: period,
            range: range,
            selectedDate: selected,
            filterCategoryId: filterId,
            effectiveSeconds: effective,
            plannedSeconds: trend.reduce(0) { $0 + $1.plannedSeconds },
            dailyAverageSeconds: average,
            trend: trend,
            distribution: distribution,
            heatmap: heatmap,
            daily: daily
        )
    }

    /// Completed scheduled tasks count as effective time even when no Pomodoro
    /// ran. They are derived on the fly (never persisted), clipped to `now`, and
    /// skipped when a real focus session for the same task already covers them,
    /// so the same work is not counted twice.
    private static func completedTaskSessions(
        blocks: [WorkspaceTimeBlockItem], sessions: [FocusSession], now: Date
    ) -> [FocusSession] {
        guard !blocks.isEmpty else { return [] }
        let byTask = Dictionary(grouping: sessions, by: \.taskId)
        return blocks.compactMap { block in
            let end = min(block.endDate, now)
            guard end > block.startDate else { return nil }
            let covered = byTask[block.taskId, default: []].contains {
                $0.endDate > block.startDate && $0.startDate < end
            }
            guard !covered else { return nil }
            return FocusSession(
                id: block.id, taskId: block.taskId, listId: block.listId,
                taskTitle: block.title, startDate: block.startDate, endDate: end,
                source: .manual, createdAt: block.startDate, updatedAt: block.startDate
            )
        }
    }

    private static func overlap(
        _ startA: Date, _ endA: Date, _ startB: Date, _ endB: Date
    ) -> TimeInterval {
        max(0, min(endA, endB).timeIntervalSince(max(startA, startB)))
    }

    /// Count occupied time once. Split only simultaneous minutes equally among
    /// active lists so changing chart granularity never changes their shares.
    private static func plannedTime(
        in bucket: Bucket, blocks: [WorkspaceTimeBlockItem], categories: [UUID: AnalyticsCategory]
    ) -> (total: TimeInterval, seconds: [UUID: TimeInterval]) {
        var edges: [(date: Date, id: UUID, delta: Int)] = []
        for block in blocks {
            let start = max(block.startDate, bucket.start)
            let end = min(block.endDate, bucket.end)
            guard end > start else { continue }
            let id = categories[block.listId]?.id ?? AnalyticsCategory.uncategorized.id
            edges.append((start, id, 1))
            edges.append((end, id, -1))
        }
        var active: [UUID: Int] = [:]
        var seconds: [UUID: TimeInterval] = [:]
        var total: TimeInterval = 0
        var previous = bucket.start
        for edge in edges.sorted(by: { $0.date < $1.date }) {
            if edge.date > previous, !active.isEmpty {
                let duration = edge.date.timeIntervalSince(previous)
                total += duration
                let share = duration / Double(active.count)
                for id in active.keys { seconds[id, default: 0] += share }
            }
            active[edge.id, default: 0] += edge.delta
            if active[edge.id] == 0 { active[edge.id] = nil }
            previous = edge.date
        }
        return (total, seconds)
    }

    private static func categories(from lists: [WorkspaceListItem]) -> [AnalyticsCategory] {
        lists.map { AnalyticsCategory(id: $0.id, name: $0.title, colorHex: $0.colorHex) }
            + [.uncategorized]
    }

    private static func range(
        for period: AnalyticsPeriod, selected: Date, calendar: Calendar
    ) -> DateInterval {
        let day = calendar.startOfDay(for: selected)
        switch period {
        case .day:
            return DateInterval(
                start: day,
                end: calendar.date(byAdding: .day, value: 1, to: day) ?? day
            )
        case .week:
            var mondayFirst = calendar
            mondayFirst.firstWeekday = 2
            let start = mondayFirst.dateInterval(of: .weekOfYear, for: day)?.start ?? day
            return DateInterval(
                start: start,
                end: mondayFirst.date(byAdding: .day, value: 7, to: start) ?? day
            )
        case .month:
            return calendar.dateInterval(of: .month, for: day)
                ?? DateInterval(start: day, end: day)
        }
    }

    private static func buckets(
        for period: AnalyticsPeriod, range: DateInterval, calendar: Calendar
    ) -> [Bucket] {
        switch period {
        case .day:
            var result: [Bucket] = []
            var cursor = range.start
            while cursor < range.end {
                guard let next = calendar.date(byAdding: .hour, value: 1, to: cursor) else { break }
                let hour = calendar.component(.hour, from: cursor)
                result.append(Bucket(
                    id: "\(dayId(range.start, calendar: calendar))-\(hour)-\(calendar.timeZone.secondsFromGMT(for: cursor))",
                    label: String(format: "%02d", hour),
                    date: cursor,
                    start: cursor,
                    end: next
                ))
                cursor = next
            }
            return result
        case .week:
            var result: [Bucket] = []
            var cursor = range.start
            let formatter = DateFormatter(format: "EEE", calendar: calendar)
            formatter.locale = Locale(identifier: "en_US_POSIX")
            while cursor < range.end {
                guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
                result.append(Bucket(
                    id: dayId(cursor, calendar: calendar),
                    label: formatter.string(from: cursor),
                    date: cursor,
                    start: cursor,
                    end: next
                ))
                cursor = next
            }
            return result
        case .month:
            var result: [Bucket] = []
            var cursor = range.start
            while cursor < range.end {
                guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
                result.append(Bucket(
                    id: dayId(cursor, calendar: calendar),
                    label: "\(calendar.component(.day, from: cursor))",
                    date: cursor,
                    start: cursor,
                    end: next
                ))
                cursor = next
            }
            return result
        }
    }

    private static func dayId(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}
