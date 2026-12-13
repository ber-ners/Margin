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
            periodSubject, selectedDateSubject, filterSubject, bottomModeSubject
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

    func selectDate(_ date: Date) { selectedDateSubject.onNext(date) }

    func stepDay(_ delta: Int) {
        let current = (try? selectedDateSubject.value()) ?? dateProvider.now
        guard let next = dateProvider.calendar.date(byAdding: .day, value: delta, to: current) else { return }
        selectedDateSubject.onNext(next)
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
        // Sub-minute segments are timer mis-taps, not real focus. Drop them at
        // the single aggregation entry point so every chart and the headline
        // agree; the original records stay intact in storage.
        let sessions = (sessions + completedTaskSessions(blocks: blocks, sessions: sessions, now: now))
            .filter { $0.duration >= Self.minimumFocusSeconds }
        let range = self.range(for: period, selected: selected, calendar: calendar)
        let categories = self.categories(from: lists)
        let byId = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0) })

        func category(of session: FocusSession) -> AnalyticsCategory {
            guard let id = session.listId, let match = byId[id] else { return .uncategorized }
            return match
        }

        let inRange = sessions.filter { $0.endDate > range.start && $0.startDate < range.end }
        let relevant = filterId == nil ? inRange : inRange.filter { $0.listId == filterId }
        let plannedBlocks = blocks.filter {
            $0.endDate > range.start && $0.startDate < range.end &&
            (filterId == nil || $0.listId == filterId)
        }

        // Core totals use the same range-clipped overlap as the trend buckets,
        // so a single snapshot never reports a headline number that disagrees
        // with the sum of its own buckets.
        let effective = relevant.reduce(0) {
            $0 + overlap($1.startDate, $1.endDate, range.start, range.end)
        }
        // Calendar occupied time is the union of scheduled intervals: overlapping
        // blocks are merged first so they are never counted twice. Both the
        // headline and each trend bucket read from this same merged set.
        let plannedIntervals = Self.mergedIntervals(
            plannedBlocks.map { (start: $0.startDate, end: $0.endDate) }
        )
        let planned = plannedIntervals.reduce(0) {
            $0 + overlap($1.start, $1.end, range.start, range.end)
        }
        // Planned time per list, merged within each list so overlapping blocks
        // of the same list are never counted twice. This is only used to color
        // the plan bars; `plannedIntervals` above stays the authoritative total.
        var plannedByList: [UUID: [WorkspaceTimeBlockItem]] = [:]
        for block in plannedBlocks {
            let id = byId[block.listId]?.id ?? AnalyticsCategory.uncategorized.id
            plannedByList[id, default: []].append(block)
        }
        let plannedIntervalsByList = plannedByList.mapValues {
            Self.mergedIntervals($0.map { (start: $0.startDate, end: $0.endDate) })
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
            let bucketPlanned = plannedIntervals.reduce(0) {
                $0 + overlap($1.start, $1.end, bucket.start, bucket.end)
            }
            var rawPlanned: [UUID: TimeInterval] = [:]
            for (id, intervals) in plannedIntervalsByList {
                let seconds = intervals.reduce(0) {
                    $0 + overlap($1.start, $1.end, bucket.start, bucket.end)
                }
                if seconds > 0 { rawPlanned[id] = seconds }
            }
            // The per-list unions may overlap each other, so their sum can exceed
            // the global union. Scale back to the authoritative bucket total so
            // the stacked colors add up to exactly `plannedSeconds`.
            let rawTotal = rawPlanned.values.reduce(0, +)
            let scale = rawTotal > 0 ? bucketPlanned / rawTotal : 0

            // Real scheduled blocks in this bucket, longest first, each with
            // its own overlap duration and list color for the tooltip.
            var seenTitles: Set<String> = []
            let plannedItems = plannedBlocks
                .filter { $0.endDate > bucket.start && $0.startDate < bucket.end }
                .sorted {
                    $0.endDate.timeIntervalSince($0.startDate) > $1.endDate.timeIntervalSince($1.startDate)
                }
                .compactMap { block -> AnalyticsPlannedItem? in
                    let title = block.title.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !title.isEmpty, seenTitles.insert(title).inserted else { return nil }
                    let seconds = overlap(block.startDate, block.endDate, bucket.start, bucket.end)
                    guard seconds > 0 else { return nil }
                    let cat = byId[block.listId] ?? .uncategorized
                    return AnalyticsPlannedItem(title: title, seconds: seconds, colorHex: cat.colorHex)
                }

            return AnalyticsTrendPoint(
                id: bucket.id,
                label: bucket.label,
                date: bucket.date,
                plannedSeconds: bucketPlanned,
                plannedByCategory: categories.compactMap { category in
                    guard let seconds = rawPlanned[category.id], seconds > 0 else { return nil }
                    let scaled = seconds * scale
                    return AnalyticsCategoryTotal(
                        category: category,
                        seconds: scaled,
                        ratio: bucketPlanned > 0 ? scaled / bucketPlanned : 0
                    )
                },
                plannedItems: plannedItems,
                effectiveByCategory: categories.compactMap { category in
                    guard let seconds = perCategory[category.id], seconds > 0 else { return nil }
                    return AnalyticsCategoryTotal(category: category, seconds: seconds, ratio: 0)
                }
            )
        }

        let selectedDay = calendar.startOfDay(for: selected)
        let heatEnd = calendar.date(byAdding: .day, value: 1, to: selectedDay) ?? selectedDay
        let heatStart = calendar.date(byAdding: .day, value: -6, to: selectedDay) ?? selectedDay
        // The heatmap always covers the 7 days ending on the selected day,
        // independent of the trend period. Draw its sessions from that window
        // rather than the period-scoped `relevant` set, otherwise days outside
        // a day/week period would render blank despite having focus records.
        let heatSessions = sessions.filter { $0.endDate > heatStart && $0.startDate < heatEnd }
        let heatRelevant = filterId == nil ? heatSessions : heatSessions.filter { $0.listId == filterId }
        var heatmap: [AnalyticsHourCell] = []
        var day = heatStart
        while day < heatEnd {
            for hour in 0..<24 {
                guard let hourStart = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day),
                      let hourEnd = calendar.date(byAdding: .hour, value: 1, to: hourStart)
                else { continue }
                let cells = heatRelevant.filter { $0.endDate > hourStart && $0.startDate < hourEnd }
                var perCategory: [UUID: TimeInterval] = [:]
                for session in cells {
                    perCategory[category(of: session).id, default: 0] += overlap(
                        session.startDate, session.endDate, hourStart, hourEnd
                    )
                }
                let seconds = perCategory.values.reduce(0, +)
                heatmap.append(AnalyticsHourCell(
                    date: hourStart,
                    hour: hour,
                    seconds: seconds,
                    taskTitles: cells.compactMap(\.taskTitle),
                    categories: categories.compactMap { category in
                        guard let value = perCategory[category.id], value > 0 else { return nil }
                        return AnalyticsCategoryTotal(
                            category: category,
                            seconds: value,
                            ratio: seconds > 0 ? value / seconds : 0
                        )
                    }
                ))
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }

        let isToday = calendar.isDate(selected, inSameDayAs: now)
        var points: [AnalyticsLinePoint] = []
        for hour in 0..<24 {
            guard let hourStart = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: selectedDay),
                  let hourEnd = calendar.date(byAdding: .hour, value: 1, to: hourStart)
            else { continue }
            let seconds = relevant.reduce(0) {
                $0 + overlap($1.startDate, $1.endDate, hourStart, hourEnd)
            }
            points.append(AnalyticsLinePoint(
                hour: hour,
                seconds: seconds,
                isFuture: isToday && hourStart > now
            ))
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
            plannedSeconds: planned,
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
        blocks.compactMap { block in
            guard block.isCompleted else { return nil }
            let end = min(block.endDate, now)
            guard end > block.startDate else { return nil }
            let covered = sessions.contains {
                $0.taskId == block.taskId && $0.endDate > block.startDate && $0.startDate < end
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

    /// Non-overlapping union of scheduled intervals, sorted by start. Touching
    /// intervals are merged too, so adjacent blocks are not double counted.
    private static func mergedIntervals(
        _ intervals: [(start: Date, end: Date)]
    ) -> [(start: Date, end: Date)] {
        let sorted = intervals.sorted {
            $0.start != $1.start ? $0.start < $1.start : $0.end < $1.end
        }
        var result: [(start: Date, end: Date)] = []
        for interval in sorted {
            guard let last = result.last, interval.start <= last.end else {
                result.append(interval)
                continue
            }
            if interval.end > last.end {
                result[result.count - 1] = (start: last.start, end: interval.end)
            }
        }
        return result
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
                    id: "\(dayId(range.start, calendar: calendar))-\(hour)",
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
            var formatter = DateFormatter(format: "EEE", calendar: calendar)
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
        var formatter = DateFormatter(format: "yyyy-MM-dd", calendar: calendar)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: date)
    }
}
