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
        selectedDateSubject.onNext(dateProvider.calendar.startOfDay(for: date))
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
        // Clip completed-task intervals by any recorded focus, rather than
        // discarding an entire task because a short Pomodoro overlapped it.
        let clipped = unionIntervals(subtractIntervals(completed, covering: recorded))
            .filter { $0.duration >= minimumFocusSeconds }
        let sessions = recorded + clipped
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
        let filteredBlocks = blocks.filter { matches($0.listId) }
        let plannedBlocks = filteredBlocks.filter { $0.endDate > range.start && $0.startDate < range.end }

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
            let plan = plannedTime(from: bucket.start, to: bucket.end, blocks: scheduled, categories: byId)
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
                    let pointTotal = segments.reduce(0) {
                        $0 + overlap($1.startDate, $1.endDate, bucket.start, bucket.end)
                    }
                    return AnalyticsCategoryTotal(
                        category: category,
                        seconds: seconds,
                        ratio: pointTotal > 0 ? seconds / pointTotal : 0
                    )
                }
            )
        }

        // Index by actual hour before folding repeated wall hours into one cell.
        // This keeps the schedule union identical to the trend across DST changes.
        var focusHours = HourlyTotals()
        var scheduledHours = HourlyTotals()
        var blocksByHour: [DateInterval: (index: Int, blocks: [WorkspaceTimeBlockItem])] = [:]
        func visitHours(from start: Date, to end: Date, _ visit: (DateInterval, Int) -> Void) {
            var cursor = max(heatStart, start)
            let limit = min(heatEnd, end)
            while cursor < limit {
                guard let interval = calendar.dateInterval(of: .hour, for: cursor),
                      interval.end > cursor else { break }
                let day = calendar.startOfDay(for: cursor)
                let offset = calendar.dateComponents([.day], from: heatStart, to: day).day ?? -1
                guard (0..<7).contains(offset) else { break }
                visit(interval, offset * 24 + calendar.component(.hour, from: cursor))
                cursor = interval.end
            }
        }
        for session in sessions where matches(session.listId) {
            let id = category(of: session).id
            visitHours(from: session.startDate, to: session.endDate) { hour, index in
                let seconds = overlap(session.startDate, session.endDate, hour.start, hour.end)
                focusHours.add(seconds, category: id, at: index)
                focusHours.addTitle(session.taskTitle, at: index)
            }
        }
        for block in filteredBlocks {
            visitHours(from: block.startDate, to: block.endDate) { hour, index in
                blocksByHour[hour, default: (index, [])].blocks.append(block)
                scheduledHours.addTitle(block.title, at: index)
            }
        }
        for (hour, scheduled) in blocksByHour {
            let plan = plannedTime(from: hour.start, to: hour.end, blocks: scheduled.blocks, categories: byId)
            for (id, value) in plan.seconds { scheduledHours.add(value, category: id, at: scheduled.index) }
        }
        let dates = (0..<168).map { index -> Date in
            let day = calendar.date(byAdding: .day, value: index / 24, to: heatStart) ?? heatStart
            return calendar.date(bySettingHour: index % 24, minute: 0, second: 0, of: day) ?? day
        }
        let focus = focusHours.detail(dates: dates, selectedDay: selectedDay, categories: categories, cutoff: now)
        let schedule = scheduledHours.detail(dates: dates, selectedDay: selectedDay, categories: categories, cutoff: nil)
        let planned = trend.reduce(0) { $0 + $1.plannedSeconds }
        return AnalyticsSnapshot(
            period: period,
            range: range,
            selectedDate: selected,
            filterCategoryId: filterId,
            effectiveSeconds: effective,
            plannedSeconds: planned,
            dailyAverageSeconds: average,
            trend: trend,
            distribution: distribution,
            heatmap: focus.heatmap,
            daily: focus.daily,
            plannedHeatmap: schedule.heatmap,
            plannedDaily: schedule.daily,
            plannedAverageSeconds: planned / Double(dayCount),
            plannedTaskCount: Set(plannedBlocks.map(\.taskId)).count
        )
    }

    private struct HourlyTotals {
        var totals = Array(repeating: [UUID: TimeInterval](), count: 168)
        var titles = Array(repeating: [String](), count: 168)

        mutating func add(_ seconds: TimeInterval, category: UUID, at index: Int) {
            totals[index][category, default: 0] += seconds
        }

        mutating func addTitle(_ title: String?, at index: Int) {
            if let title, !title.isEmpty, !titles[index].contains(title) { titles[index].append(title) }
        }

        func detail(dates: [Date], selectedDay: Date, categories: [AnalyticsCategory], cutoff: Date?)
            -> (heatmap: [AnalyticsHourCell], daily: AnalyticsDailyDetail) {
            let heatmap = dates.enumerated().map { index, date in
                let values = totals[index]
                let seconds = values.values.reduce(0, +)
                return AnalyticsHourCell(
                    date: date, hour: index % 24, seconds: seconds, taskTitles: titles[index],
                    categories: seconds == 0 ? [] : categories.compactMap { category in
                        guard let value = values[category.id] else { return nil }
                        return AnalyticsCategoryTotal(category: category, seconds: value, ratio: value / seconds)
                    }
                )
            }
            let points = heatmap.suffix(24).map { cell in
                AnalyticsLinePoint(hour: cell.hour, seconds: cell.seconds, isFuture: cutoff.map { cell.date > $0 } ?? false)
            }
            let peak = points.max { $0.seconds < $1.seconds }
            let daily = AnalyticsDailyDetail(
                date: selectedDay, points: points, totalSeconds: points.reduce(0) { $0 + $1.seconds },
                peakHour: (peak?.seconds ?? 0) > 0 ? peak?.hour : nil, peakSeconds: peak?.seconds ?? 0
            )
            return (heatmap, daily)
        }
    }

    /// Completed scheduled tasks count as effective time even when no Pomodoro
    /// ran. They are derived on the fly (never persisted), clipped to `now`, and
    /// skipped when a real focus session for the same task already covers them,
    /// so the same work is not counted twice.
    private static func completedTaskSessions(
        blocks: [WorkspaceTimeBlockItem], sessions: [FocusSession], now: Date
    ) -> [FocusSession] {
        guard !blocks.isEmpty else { return [] }
        return blocks.compactMap { block in
            let end = min(block.endDate, now)
            guard end > block.startDate else { return nil }
            return FocusSession(
                id: block.id, taskId: block.taskId, listId: block.listId,
                taskTitle: block.title, startDate: block.startDate, endDate: end,
                source: .manual, createdAt: block.startDate, updatedAt: block.startDate
            )
        }
    }

    /// Subtract focus intervals from derived completed-task intervals.
    /// Collapse overlapping derived intervals so simultaneous scheduled work
    /// is counted once. Recorded focus is kept separate to preserve its own
    /// list attribution.
    private static func unionIntervals(_ intervals: [FocusSession]) -> [FocusSession] {
        guard let first = intervals.max(by: { $0.startDate < $1.startDate }) else { return [] }
        var merged: [FocusSession] = []
        var current = first
        for interval in intervals.sorted(by: { $0.startDate < $1.startDate }).dropFirst() {
            if interval.startDate <= current.endDate {
                current.endDate = max(current.endDate, interval.endDate)
            } else {
                merged.append(current)
                current = interval
            }
        }
        merged.append(current)
        return merged
    }

    private static func subtractIntervals(
        _ intervals: [FocusSession], covering sessions: [FocusSession]
    ) -> [FocusSession] {
        let merged: [(Date, Date)] = {
            guard let first = sessions.max(by: { $0.startDate < $1.startDate }) else { return [] }
            var result: [(Date, Date)] = []
            var current = (first.startDate, first.endDate)
            for session in sessions.sorted(by: { $0.startDate < $1.startDate }).dropFirst() {
                if session.startDate <= current.1 {
                    current.1 = max(current.1, session.endDate)
                } else {
                    result.append(current)
                    current = (session.startDate, session.endDate)
                }
            }
            result.append(current)
            return result
        }()
        return intervals.flatMap { interval -> [FocusSession] in
            var pieces: [(Date, Date)] = [(interval.startDate, interval.endDate)]
            for cover in merged where cover.1 > interval.startDate && cover.0 < interval.endDate {
                pieces = pieces.flatMap { start, end -> [(Date, Date)] in
                    guard cover.1 > start, cover.0 < end else { return [(start, end)] }
                    var remaining: [(Date, Date)] = []
                    if start < cover.0 { remaining.append((start, cover.0)) }
                    if cover.1 < end { remaining.append((cover.1, end)) }
                    return remaining
                }
            }
            return pieces.compactMap { start, end in
                guard end > start else { return nil }
                var result = interval
                result.id = UUID()
                result.startDate = start
                result.endDate = end
                return result
            }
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
        from lower: Date, to upper: Date, blocks: [WorkspaceTimeBlockItem], categories: [UUID: AnalyticsCategory]
    ) -> (total: TimeInterval, seconds: [UUID: TimeInterval]) {
        var edges: [(date: Date, id: UUID, delta: Int)] = []
        for block in blocks {
            let start = max(block.startDate, lower)
            let end = min(block.endDate, upper)
            guard end > start else { continue }
            let id = categories[block.listId]?.id ?? AnalyticsCategory.uncategorized.id
            edges.append((start, id, 1))
            edges.append((end, id, -1))
        }
        var active: [UUID: Int] = [:]
        var seconds: [UUID: TimeInterval] = [:]
        var total: TimeInterval = 0
        var previous = lower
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
