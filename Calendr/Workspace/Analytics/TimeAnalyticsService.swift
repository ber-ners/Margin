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

    let snapshot: Observable<AnalyticsSnapshot>
    let period: Observable<AnalyticsPeriod>
    let selectedDate: Observable<Date>
    let filterCategoryId: Observable<UUID?>
    let bottomMode: Observable<AnalyticsBottomMode>

    private struct Selection: Equatable {
        var period: AnalyticsPeriod
        var date: Date
        var category: UUID?
    }

    private let selection: BehaviorSubject<Selection>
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
        self.selection = BehaviorSubject(value: Selection(
            period: .week, date: dateProvider.calendar.startOfDay(for: dateProvider.now)
        ))

        period = selection.map(\.period).distinctUntilChanged()
        selectedDate = selection.map(\.date).distinctUntilChanged()
        filterCategoryId = selection.map(\.category).distinctUntilChanged()
        bottomMode = bottomModeSubject.asObservable()

        let state = Observable.combineLatest(selection.distinctUntilChanged(), refreshSubject.startWith(()))
            .map { value, _ in value }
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
                period: state.period,
                selected: state.date,
                filterId: state.category,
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

    private func changeSelection(_ update: (inout Selection) -> Void) {
        guard var value = try? selection.value() else { return }
        update(&value)
        selection.onNext(value)
    }

    func setPeriod(_ period: AnalyticsPeriod) { changeSelection { $0.period = period } }

    func refreshTime() { refreshSubject.onNext(()) }

    func selectDate(_ date: Date) {
        changeSelection { $0.date = dateProvider.calendar.startOfDay(for: date) }
    }

    func stepDay(_ delta: Int) {
        let current = (try? selection.value().date) ?? dateProvider.now
        guard let next = dateProvider.calendar.date(byAdding: .day, value: delta, to: current) else { return }
        selectDate(next)
    }

    func goToday() { selectDate(dateProvider.now) }

    func selectCategory(_ id: UUID?) { changeSelection { $0.category = id } }

    func openFocus(period: AnalyticsPeriod) {
        let today = dateProvider.calendar.startOfDay(for: dateProvider.now)
        // One value: no intermediate "today but with yesterday's filter" redraw.
        selection.onNext(Selection(period: period, date: today))
    }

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
        calendar: Calendar,
        includeCompletedEstimates: Bool = false
    ) -> AnalyticsSnapshot {
        let range = self.range(for: period, selected: selected, calendar: calendar)
        let selectedDay = calendar.startOfDay(for: selected)
        let heatDays = (-6...0).map { offset in
            let date = calendar.date(byAdding: .day, value: offset, to: selectedDay) ?? selectedDay
            return self.range(for: .day, selected: date, calendar: calendar)
        }
        let heatStart = heatDays[0].start
        let heatEnd = heatDays[6].end
        let start = min(range.start, heatStart)
        let end = max(range.end, heatEnd)
        let blocks = blocks.filter { $0.endDate > start && $0.startDate < end }
        let categories = self.categories(from: lists)
        let byId = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0) })

        func categoryID(_ listID: UUID?) -> UUID {
            listID.flatMap { byId[$0]?.id } ?? AnalyticsCategory.uncategorized.id
        }
        func matches(_ listID: UUID?) -> Bool {
            filterId.map { $0 == categoryID(listID) } ?? true
        }

        let recorded = FocusTimeAccounting.recorded(sessions, before: now, in: DateInterval(start: start, end: end))
        // The legacy Agent API can still opt in to inferred time. The UI and
        // Dock never treat checking off a plan as a measurement.
        let estimates = includeCompletedEstimates ? completedTaskEstimates(blocks: blocks, now: now) : []
        let focusSlices = FocusTimeAccounting.slices(recorded: recorded, estimates: estimates, categoryID: categoryID)

        func totals(from lower: Date, to upper: Date) -> [UUID: TimeInterval] {
            var result: [UUID: TimeInterval] = [:]
            for slice in focusSlices where slice.start < upper && slice.end > lower {
                let perList = slice.secondsPerShare(from: lower, to: upper)
                for share in slice.shares where filterId == nil || share.categoryID == filterId {
                    result[share.categoryID, default: 0] += perList
                }
            }
            return result
        }

        let filteredBlocks = blocks.filter { matches($0.listId) }
        let plannedBlocks = filteredBlocks.filter { $0.endDate > range.start && $0.startDate < range.end }

        // Every chart uses the same normalized wall-clock slices and distinct
        // list shares. Filtering shows a list's share rather than re-counting
        // the same clock time for each list independently.
        let distributionTotals = totals(from: range.start, to: range.end)
        let effective = distributionTotals.values.reduce(0, +)
        let dayCount = max(1, calendar.dateComponents([.day], from: range.start, to: range.end).day ?? 1)
        let average = effective / Double(dayCount)

        let distribution = categories.compactMap { category -> AnalyticsCategoryTotal? in
            guard let seconds = distributionTotals[category.id], seconds > 0 else { return nil }
            return AnalyticsCategoryTotal(
                category: category,
                seconds: seconds,
                ratio: effective > 0 ? seconds / effective : 0
            )
        }
        .sorted { $0.seconds == $1.seconds ? $0.id.uuidString < $1.id.uuidString : $0.seconds > $1.seconds }

        let trend = buckets(for: period, range: range, calendar: calendar).map { bucket in
            let perCategory = totals(from: bucket.start, to: bucket.end)
            let pointTotal = perCategory.values.reduce(0, +)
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
        var dates = [Date]()
        let hoursByDay = heatDays.enumerated().map { offset, day in
            var cells = Array<Date?>(repeating: nil, count: 24)
            let hours = hourlyIntervals(in: day, calendar: calendar).map { interval in
                let hour = calendar.component(.hour, from: interval.start)
                if cells[hour] == nil { cells[hour] = interval.start }
                return (interval, offset * 24 + hour)
            }
            // Keep a slot for skipped wall hours and use the first occurrence
            // of a repeated hour for the chart's time label.
            for (hour, date) in cells.enumerated() {
                dates.append(date ?? calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day.start) ?? day.start)
            }
            return hours
        }
        func visitHours(from start: Date, to end: Date, _ visit: (DateInterval, Int) -> Void) {
            for (offset, day) in heatDays.enumerated() where day.start < end && day.end > start {
                for (interval, index) in hoursByDay[offset] where interval.start < end && interval.end > start {
                    visit(interval, index)
                }
            }
        }
        for slice in focusSlices {
            visitHours(from: slice.start, to: slice.end) { hour, index in
                let seconds = slice.secondsPerShare(from: hour.start, to: hour.end)
                for share in slice.shares where filterId == nil || share.categoryID == filterId {
                    focusHours.add(seconds, category: share.categoryID, at: index)
                    for title in share.titles { focusHours.addTitle(title, at: index) }
                }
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
            plannedTaskCount: Set(plannedBlocks.map(\.taskId)).count,
            completedPlannedSeconds: plannedTime(
                from: range.start, to: range.end, blocks: plannedBlocks.filter(\.isCompleted), categories: byId
            ).total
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

    /// Inferred coverage for backward compatibility with Agent API clients.
    /// Not stored and never included in the workbench's recorded focus.
    private static func completedTaskEstimates(
        blocks: [WorkspaceTimeBlockItem], now: Date
    ) -> [FocusSession] {
        blocks.compactMap { block in
            let end = min(block.endDate, now)
            guard block.isCompleted, end > block.startDate else { return nil }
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

    static func range(
        for period: AnalyticsPeriod, selected: Date, calendar: Calendar
    ) -> DateInterval {
        let day = calendar.startOfDay(for: selected)
        switch period {
        case .day:
            return calendar.dateInterval(of: .day, for: day) ?? DateInterval(start: day, end: day)
        case .week:
            var mondayFirst = calendar
            mondayFirst.firstWeekday = 2
            return mondayFirst.dateInterval(of: .weekOfYear, for: day) ?? DateInterval(start: day, end: day)
        case .month:
            return calendar.dateInterval(of: .month, for: day)
                ?? DateInterval(start: day, end: day)
        }
    }

    // After a half-hour DST jump Foundation can return an hour whose
    // start overlaps the previous interval. Advance only by its end.
    private static func hourlyIntervals(in day: DateInterval, calendar: Calendar) -> [DateInterval] {
        var hours: [DateInterval] = []
        var cursor = day.start
        while cursor < day.end, let end = calendar.dateInterval(of: .hour, for: cursor)?.end, end > cursor {
            let next = min(end, day.end)
            hours.append(DateInterval(start: cursor, end: next))
            cursor = next
        }
        return hours
    }

    private static func buckets(
        for period: AnalyticsPeriod, range: DateInterval, calendar: Calendar
    ) -> [Bucket] {
        switch period {
        case .day:
            let id = dayId(range.start, calendar: calendar)
            return hourlyIntervals(in: range, calendar: calendar).map { interval in
                let hour = calendar.component(.hour, from: interval.start)
                return Bucket(
                    id: "\(id)-\(hour)-\(calendar.timeZone.secondsFromGMT(for: interval.start))",
                    label: String(format: "%02d", hour),
                    date: interval.start,
                    start: interval.start,
                    end: interval.end
                )
            }
        case .week:
            var result: [Bucket] = []
            var cursor = range.start
            let posixWeekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
            while cursor < range.end {
                guard let next = calendar.dateInterval(of: .day, for: cursor)?.end, next > cursor else { break }
                let wd = (calendar.component(.weekday, from: cursor) - 1 + 7) % 7
                result.append(Bucket(
                    id: dayId(cursor, calendar: calendar),
                    label: posixWeekdays[wd],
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
                guard let next = calendar.dateInterval(of: .day, for: cursor)?.end, next > cursor else { break }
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
