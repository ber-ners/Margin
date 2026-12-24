//
//  TimeAnalyticsServiceTests.swift
//  CalendrTests
//
//  Pure-aggregation tests for TimeAnalyticsService.makeSnapshot. The trend
//  chart colors its plan bars from `plannedByCategory`; those parts must add
//  up to the authoritative `plannedSeconds` behind the headline number.
//

import AppKit
import Foundation
import RxSwift
import Testing
@testable import Calendr

@Suite("Time Analytics Aggregation")
struct TimeAnalyticsServiceTests {

    private func makeContext() -> (
        calendar: Calendar, now: Date, lists: [WorkspaceListItem], blocks: [WorkspaceTimeBlockItem]
    ) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let day = calendar.date(from: DateComponents(year: 2026, month: 12, day: 15))!
        let now = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day)!

        let study = WorkspaceListItem(id: UUID(), title: "Study", colorHex: "#4285f4",
                                      sortOrder: 0, isDefault: true)
        let dev = WorkspaceListItem(id: UUID(), title: "Dev", colorHex: "#9b7ede",
                                    sortOrder: 1, isDefault: false)

        func block(_ title: String, _ listId: UUID, _ startHour: Int, _ startMinute: Int,
                   _ endHour: Int, _ endMinute: Int) -> WorkspaceTimeBlockItem {
            let start = calendar.date(bySettingHour: startHour, minute: startMinute, second: 0, of: day)!
            let end = calendar.date(bySettingHour: endHour, minute: endMinute, second: 0, of: day)!
            return WorkspaceTimeBlockItem(
                id: UUID(), taskId: UUID(), listId: listId, title: title,
                startDate: start, endDate: end, isCompleted: false, notes: nil
            )
        }

        // Two overlapping lists inside the 09:00 hour. The global union is
        // 09:00–10:30 (1h30m = 5400s), not the 2h sum of the two blocks.
        let blocks = [
            block("复习遗传学", study.id, 9, 0, 10, 0),
            block("写论文", dev.id, 9, 30, 10, 30)
        ]
        return (calendar, now, [study, dev], blocks)
    }

    @Test func plannedByCategorySumsToAuthoritativePlannedSeconds() {
        let ctx = makeContext()
        let snapshot = TimeAnalyticsService.makeSnapshot(
            period: .day, selected: ctx.now, filterId: nil,
            sessions: [], blocks: ctx.blocks, lists: ctx.lists,
            now: ctx.now, calendar: ctx.calendar
        )

        // Headline is the merged union, so overlapping blocks are not double counted.
        #expect(abs(snapshot.plannedSeconds - 5400) < 0.001)

        #expect(snapshot.plannedDaily.totalSeconds == snapshot.plannedSeconds)
        #expect(snapshot.plannedDaily.points[9].seconds == 3600)
        #expect(snapshot.plannedDaily.points[10].seconds == 1800)
        #expect(snapshot.plannedHeatmap.last(where: { $0.hour == 9 })?.taskTitles.count == 2)
        #expect(snapshot.plannedDistribution.count == 2)
        #expect(snapshot.plannedDistribution.reduce(0) { $0 + $1.seconds } == 5400)
        let bucketSum = snapshot.trend.reduce(0) { $0 + $1.plannedSeconds }
        let coloredSum = snapshot.trend.reduce(0) {
            $0 + $1.plannedByCategory.reduce(0) { $0 + $1.seconds }
        }
        #expect(abs(bucketSum - snapshot.plannedSeconds) < 0.001)
        #expect(abs(coloredSum - snapshot.plannedSeconds) < 0.001)

        // The 09:00 bucket is split across both lists, and its colors still
        // add up to that bucket's plan height.
        let hour9 = snapshot.trend.first { ctx.calendar.component(.hour, from: $0.date) == 9 }!
        #expect(hour9.plannedByCategory.count == 2)
        let hour9Colored = hour9.plannedByCategory.reduce(0) { $0 + $1.seconds }
        #expect(abs(hour9Colored - hour9.plannedSeconds) < 0.001)
        #expect(hour9Colored > 0)

        let week = TimeAnalyticsService.makeSnapshot(
            period: .week, selected: ctx.now, filterId: nil,
            sessions: [], blocks: ctx.blocks, lists: ctx.lists, now: ctx.now, calendar: ctx.calendar
        )
        #expect(snapshot.plannedDistribution == week.plannedDistribution)
        #expect(snapshot.plannedDistribution.map(\.seconds) == [2700, 2700])

        // The tooltip gets the real, ordered task names of the scheduled blocks.
        #expect(hour9.plannedItems.map(\.title) == ["复习遗传学", "写论文"])
        #expect(abs(hour9.plannedItems[0].seconds - 3600) < 0.001)
        #expect(hour9.plannedItems[0].colorHex == "#4285f4")
    }

    @Test func subMinuteSessionsAreExcludedFromAnalytics() {
        let ctx = makeContext()
        let calendar = ctx.calendar
        let day = calendar.date(from: DateComponents(year: 2026, month: 12, day: 15))!
        func session(_ title: String, _ listId: UUID?, _ seconds: TimeInterval) -> FocusSession {
            let start = calendar.date(bySettingHour: 10, minute: 0, second: 0, of: day)!
            return FocusSession.make(
                taskId: UUID(), listId: listId, taskTitle: title,
                start: start, end: start.addingTimeInterval(seconds)
            )
        }
        let studyId = ctx.lists[0].id
        let sessions = [
            session("误触", nil, 0.58),
            session("有效", studyId, 90)
        ]
        let snapshot = TimeAnalyticsService.makeSnapshot(
            period: .day, selected: ctx.now, filterId: nil,
            sessions: sessions, blocks: [], lists: ctx.lists,
            now: ctx.now, calendar: calendar
        )

        // Only the 90s session counts: the 0.58s mis-tap is dropped entirely,
        // so it cannot produce a "未分类 0s" row in the distribution.
        #expect(abs(snapshot.effectiveSeconds - 90) < 0.001)
        #expect(snapshot.distribution.count == 1)
        #expect(snapshot.distribution[0].category.id == studyId)
        #expect(snapshot.heatmap.allSatisfy { $0.taskTitles != ["误触"] })
    }

    @Test func uncategorizedIncludesMissingAndDeletedListsAcrossMidnight() {
        let ctx = makeContext()
        let midnight = Date.make(year: 2026, month: 12, day: 15)
        let sessions = [
            FocusSession.make(start: .make(year: 2026, month: 12, day: 14, hour: 23, minute: 45),
                              end: .make(year: 2026, month: 12, day: 15, minute: 15)),
            FocusSession.make(listId: UUID(), start: .make(year: 2026, month: 12, day: 15, hour: 1),
                              end: .make(year: 2026, month: 12, day: 15, hour: 2)),
            FocusSession.make(listId: ctx.lists[0].id, start: midnight, end: ctx.now)
        ]
        let snapshot = TimeAnalyticsService.makeSnapshot(
            period: .day, selected: midnight, filterId: AnalyticsCategory.uncategorized.id,
            sessions: sessions, blocks: ctx.blocks, lists: ctx.lists, now: ctx.now, calendar: ctx.calendar
        )
        #expect(snapshot.plannedSeconds == 0)
        // Both of today's uncategorized intervals overlap the classified
        // session, so their share is half. Yesterday's 15 min are unchanged.
        #expect(snapshot.effectiveSeconds == 2250)
        #expect(snapshot.daily.totalSeconds == 2250)
        #expect(snapshot.heatmap.reduce(0) { $0 + $1.seconds } == 3150)
        #expect(snapshot.distribution.map(\.id) == [AnalyticsCategory.uncategorized.id])
        #expect(snapshot.trend.reduce(0) { $0 + $1.effectiveSeconds } == 2250)
    }

    @Test func scheduledHoursRespectListFilterAndRollingWindow() {
        let ctx = makeContext()
        let study = ctx.lists[0].id
        let night = WorkspaceTimeBlockItem(
            id: UUID(), taskId: ctx.blocks[0].taskId, listId: study, title: "Review",
            startDate: .make(year: 2026, month: 12, day: 14, hour: 23, minute: 30),
            endDate: .make(year: 2026, month: 12, day: 15, minute: 15),
            isCompleted: false, notes: nil
        )
        let result = TimeAnalyticsService.makeSnapshot(
            period: .day, selected: ctx.now, filterId: study,
            sessions: [], blocks: ctx.blocks + [night], lists: ctx.lists, now: ctx.now, calendar: ctx.calendar
        )
        #expect(result.plannedTaskCount == 1)
        #expect(result.plannedSeconds == 4500)
        #expect(result.plannedAverageSeconds == 4500)
        #expect(result.plannedDaily.totalSeconds == 4500)
        #expect(result.plannedDaily.points[0].seconds == 900)
        #expect(result.plannedHeatmap.reduce(0) { $0 + $1.seconds } == 6300)
        #expect(result.plannedHeatmap.flatMap(\.categories).allSatisfy { $0.id == study })
        #expect(result.daily.totalSeconds == 0)
        #expect(result.effectiveSeconds == 0)
    }

    @Test func hourlyChartsAgreeAcrossClockChanges() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        for (month, day, hours) in [(3, 8, 23), (11, 1, 25)] {
            let start = Date.make(year: 2026, month: month, day: day, timeZone: calendar.timeZone)
            let end = Date.make(year: 2026, month: month, day: day + 1, timeZone: calendar.timeZone)
            let block = WorkspaceTimeBlockItem(
                id: UUID(), taskId: UUID(), listId: UUID(), title: "Shift", startDate: start,
                endDate: end, isCompleted: false, notes: nil
            )
            let result = TimeAnalyticsService.makeSnapshot(
                period: .day, selected: start, filterId: nil, sessions: [.make(start: start, end: end)],
                blocks: [block], lists: [], now: end, calendar: calendar
            )
            #expect(Set(result.trend.map(\.id)).count == hours)
            #expect(result.plannedDaily == result.daily)
            #expect(result.heatmap.count == 168)
            #expect(result.daily.points.count == 24)
            #expect(result.daily.totalSeconds == Double(hours * 3600))
            #expect(result.daily.points[1].seconds == (hours == 25 ? 7200 : 3600))
            #expect(result.daily.points[2].seconds == (hours == 23 ? 0 : 3600))
        }
    }

    @Test func chartsClipOvernightPlansOnPartialHourAndMidnightTransitions() throws {
        let cases = [
            ("Australia/Lord_Howe", 2026, 10, 4, 23.5),
            ("Australia/Lord_Howe", 2026, 4, 5, 24.5),
            ("America/Sao_Paulo", 2018, 11, 4, 23.0)
        ]
        for (zone, year, month, day, hours) in cases {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try #require(TimeZone(identifier: zone))
            let noon = Date.make(year: year, month: month, day: day, hour: 12, timeZone: calendar.timeZone)
            let start = calendar.startOfDay(for: noon)
            let end = Date.make(year: year, month: month, day: day + 1, hour: 2, timeZone: calendar.timeZone)
            let block = WorkspaceTimeBlockItem(
                id: UUID(), taskId: UUID(), listId: UUID(), title: "Shift", startDate: start,
                endDate: end, isCompleted: false, notes: nil
            )
            let snapshot = TimeAnalyticsService.makeSnapshot(
                period: .day, selected: noon, filterId: nil, sessions: [.make(start: start, end: end)],
                blocks: [block], lists: [], now: end, calendar: calendar
            )
            #expect(snapshot.range.duration == hours * 3600)
            #expect(snapshot.plannedSeconds == hours * 3600)
            #expect(snapshot.daily.totalSeconds == hours * 3600)
            #expect(snapshot.plannedDaily == snapshot.daily)
            #expect(snapshot.trend.reduce(0) { $0 + $1.effectiveSeconds } == hours * 3600)
        }
    }

    @Test func effectiveRatiosAndOverlapClipping() {
        let ctx = makeContext()
        let study = ctx.lists[0].id
        let snapshot = TimeAnalyticsService.makeSnapshot(
            period: .day, selected: ctx.now, filterId: nil,
            sessions: [.make(taskId: UUID(), listId: study, start: ctx.now.addingTimeInterval(-1800), end: ctx.now)],
            blocks: [], lists: ctx.lists, now: ctx.now, calendar: ctx.calendar
        )
        #expect(snapshot.distribution.count == 1)
        #expect(abs(snapshot.distribution[0].ratio - 1) < 0.0001)
        let point = snapshot.trend.first { $0.effectiveSeconds > 0 }
        #expect(point?.effectiveByCategory.first?.ratio == 1)

        let block = WorkspaceTimeBlockItem(
            id: UUID(), taskId: UUID(), listId: study, title: "Review",
            startDate: .make(year: 2026, month: 12, day: 15, hour: 9, timeZone: ctx.calendar.timeZone),
            endDate: .make(year: 2026, month: 12, day: 15, hour: 11, timeZone: ctx.calendar.timeZone),
            isCompleted: true, notes: nil
        )
        let focusStart = Date.make(year: 2026, month: 12, day: 15, hour: 9, minute: 30, timeZone: ctx.calendar.timeZone)
        let clipped = TimeAnalyticsService.makeSnapshot(
            period: .day, selected: ctx.now, filterId: nil,
            sessions: [.make(taskId: block.taskId, listId: study, start: focusStart, end: focusStart.addingTimeInterval(60))],
            blocks: [block], lists: ctx.lists, now: ctx.now, calendar: ctx.calendar
        )
        #expect(clipped.effectiveSeconds == 60)
        #expect(clipped.completedPlannedSeconds == 7200)

        let second = WorkspaceTimeBlockItem(
            id: UUID(), taskId: UUID(), listId: study, title: "Second",
            startDate: focusStart, endDate: block.endDate, isCompleted: true, notes: nil
        )
        let union = TimeAnalyticsService.makeSnapshot(
            period: .day, selected: ctx.now, filterId: nil,
            sessions: [.make(taskId: block.taskId, listId: study, start: focusStart, end: focusStart.addingTimeInterval(60))],
            blocks: [block, second], lists: ctx.lists, now: ctx.now, calendar: ctx.calendar
        )
        #expect(union.effectiveSeconds == 60)
        #expect(union.completedPlannedSeconds == 7200)
        let legacy = TimeAnalyticsService.makeSnapshot(
            period: .day, selected: ctx.now, filterId: nil,
            sessions: [.make(taskId: block.taskId, listId: study, start: focusStart, end: focusStart.addingTimeInterval(60))],
            blocks: [block, second], lists: ctx.lists, now: ctx.now, calendar: ctx.calendar,
            includeCompletedEstimates: true
        )
        #expect(legacy.effectiveSeconds == 7200)
        #expect(legacy.daily.totalSeconds == 7200)
    }

    @Test @MainActor func tooltipDoesNotInterceptEvents() {
        let tooltip = AnalyticsTooltipView(palette: AnalyticsPalette(isDark: false))
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        host.addSubview(tooltip)
        tooltip.frame = host.bounds
        #expect(tooltip.hitTest(NSPoint(x: 50, y: 50)) == nil)
    }

    @Test @MainActor func interruptedTransitionsRespectRemainingDistanceAndImmediateUpdates() {
        let timing = MarginMotion.selection
        let reverse = timing.remaining(from: 0.25, to: 0)
        #expect(reverse.duration == timing.duration / 4)
        #expect(reverse.easing(0.5) == timing.easing(0.5))
        #expect(timing.remaining(from: 1, to: 1).duration == 0)
        #expect(timing.remaining(from: 0, to: 1, animated: false).duration == 0)
        #expect(!MarginMotion.canAnimate(in: NSView()))

        let layer = CALayer()
        layer.frame = CGRect(x: 12, y: 4, width: 60, height: 20)
        layer.backgroundColor = NSColor.blue.cgColor
        layer.add(CABasicAnimation(keyPath: "position"), forKey: "position")
        layer.add(CABasicAnimation(keyPath: "backgroundColor"), forKey: "fill")
        MarginMotion.move(layer, to: layer.frame, animated: false)
        MarginMotion.fill(layer, with: .blue, timing: timing, animated: false)
        #expect(layer.animation(forKey: "position") == nil)
        #expect(layer.animation(forKey: "fill") == nil)
    }

    @Test @MainActor func bottomChartSwitchKeepsClicksAndLayoutInSync() throws {
        let bottom = BottomSwitcherView(palette: AnalyticsPalette(isDark: true))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 834, height: 276),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = bottom
        bottom.layoutSubtreeIfNeeded()
        var requests: [AnalyticsBottomMode] = []
        bottom.onModeChange = { [weak bottom] mode in
            requests.append(mode)
            bottom?.setMode(mode, animated: false)
        }

        func click(_ point: NSPoint) throws {
            let target = try #require(bottom.hitTest(bottom.convert(point, to: bottom.superview)))
            let event = try #require(NSEvent.mouseEvent(
                with: .leftMouseDown, location: bottom.convert(point, to: nil), modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                clickCount: 1, pressure: 1
            ))
            target.mouseDown(with: event)
        }

        try click(NSPoint(x: bottom.bounds.maxX - 42, y: 19))
        #expect(bottom.heatmapView.isHidden)
        #expect(!bottom.dailyLineHeaderView.isHidden)
        #expect(bottom.dailyLineView.frame.minX == 0)
        try click(NSPoint(x: bottom.bounds.maxX - 42, y: 19))
        #expect(requests == [.dailyLine])

        // Sample the same frames in both directions, including a resize between ticks.
        for progress: CGFloat in [0.25, 0.5, 0.75, 0.5, 0.25] {
            bottom.apply(position: progress)
            window.setContentSize(NSSize(width: 560 + 200 * progress, height: 240))
            bottom.layoutSubtreeIfNeeded()
            #expect(bottom.dailyLineHeaderView.isHidden == (progress <= 0.5))
            #expect(bottom.dailyLineView.annotationOpacity * bottom.heatmapView.annotationOpacity == 0)
            #expect(bottom.dailyLineView.frame.size == bottom.heatmapView.frame.size)
            #expect(bottom.dailyLineView.frame.width == bottom.bounds.width)
            #expect(bottom.dailyLineView.alphaValue > 0 || bottom.heatmapView.alphaValue > 0)
            #expect(bottom.hitTest(bottom.convert(NSPoint(x: 100, y: 100), to: bottom.superview)) === bottom)
        }
        try click(NSPoint(x: bottom.bounds.maxX - 130, y: 19))
        #expect(requests == [.dailyLine, .heatmap])
        #expect(bottom.dailyLineView.isHidden)
        #expect(bottom.dailyLineHeaderView.isHidden)
        #expect(bottom.heatmapView.alphaValue == 1)
        #expect(bottom.heatmapView.frame.minX == 0)
    }

    @Test @MainActor func sqliteChangesAndChartActionsShareOneSnapshot() async throws {
        let ctx = makeContext()
        let dates = MockDateProvider(calendar: ctx.calendar, now: ctx.now)
        let store = try LocalWorkspaceStore(database: LocalDatabase(path: ":memory:"), now: { dates.now })
        let scheduler = ConcurrentMainScheduler.instance
        let adapter = LocalWorkspaceDataAdapter(store: store, scheduler: scheduler)
        let focus = FocusStore(store: store)
        let service = TimeAnalyticsService(focusStore: focus, dataProvider: adapter, dateProvider: dates, scheduler: scheduler)
        var latest: AnalyticsSnapshot?
        let subscription = service.snapshot.subscribe(onNext: { latest = $0 })
        defer { subscription.dispose() }
        let controller = AnalyticsWorkspaceViewController(provider: service, dateProvider: dates, appearance: .just(.glass))
        let root = controller.view
        root.frame = NSRect(x: 0, y: 0, width: 870, height: 668)
        root.layoutSubtreeIfNeeded()
        let header = try #require(root.subviews.compactMap { $0 as? StatsHeaderView }.first)
        let charts = root.subviews.flatMap(\.subviews)
        let trend = try #require(charts.compactMap { $0 as? TrendChartView }.first)
        let distribution = try #require(charts.compactMap { $0 as? DistributionView }.first)
        let bottom = try #require(root.subviews.compactMap { $0 as? BottomSwitcherView }.first)

        func mutate<T>(until predicate: ((AnalyticsSnapshot) -> Bool)? = nil, _ work: () throws -> T) async throws -> T {
            let changed = expectation(description: "Workspace published the SQLite mutation")
            let updates = predicate.map { condition in
                service.snapshot.filter(condition).map { _ in () }
            } ?? store.changeObservable
            let token = updates.take(1).subscribe(onNext: { changed.fulfill() })
            defer { token.dispose() }
            let result = try work()
            await fulfillment(of: [changed])
            return result
        }

        let task = try await mutate { try adapter.tryCreateTask(title: "Study", listId: nil, dueDate: nil) }
        let start = Date.make(year: 2026, month: 12, day: 15, hour: 9)
        let end = Date.make(year: 2026, month: 12, day: 15, hour: 10)
        let block = try await mutate(until: { $0.plannedSeconds == 3600 }) {
            try adapter.tryCreateTimeBlock(taskId: task.id, startDate: start, endDate: end)
        }
        #expect(latest?.plannedSeconds == 3600)
        #expect(latest?.effectiveSeconds == 0)
        #expect(latest?.plannedDistribution.first?.id == task.listId)
        #expect(distribution.showingPlan)
        try await mutate(until: { $0.completedPlannedSeconds == 3600 }) {
            try adapter.trySetTimeBlockCompleted(id: block.id, isCompleted: true)
        }
        #expect(latest?.effectiveSeconds == 0)
        let tap = try await mutate { try focus.create(.make(taskId: task.id, start: start, end: start.addingTimeInterval(5))) }
        #expect(latest?.effectiveSeconds == 0)
        try await mutate { try focus.delete(id: tap.id) }

        // Only the Pomodoro was measured; checking the plan off still leaves
        // the planned/completed 1h visible separately.
        let session = try await mutate(until: { $0.effectiveSeconds == 1800 }) {
            try focus.create(.make(taskId: task.id, listId: task.listId, taskTitle: task.title,
                                   start: start, end: start.addingTimeInterval(1800)))
        }
        #expect(latest?.effectiveSeconds == 1800)
        #expect(latest?.daily.points[9].seconds == 1800)
        #expect(latest?.heatmap.last(where: { $0.hour == 9 })?.seconds == 1800)
        #expect(distribution.showingPlan)
        #expect(bottom.dailyLineView.detail?.totalSeconds == 3600)
        bottom.heatmapView.onSelect?(start, 9)
        #expect(!bottom.dailyLineView.isHidden)
        header.onMetric?(.focus)
        #expect(!distribution.showingPlan)
        #expect(bottom.dailyLineView.detail?.totalSeconds == 1800)
        bottom.onModeChange?(.heatmap)
        bottom.heatmapView.onSelect?(start, 9)
        #expect(!bottom.dailyLineView.isHidden)
        bottom.onModeChange?(.heatmap)
        #expect(!bottom.heatmapView.isHidden)
        distribution.onSelectCategory?(task.listId)
        #expect(latest?.filterCategoryId == task.listId)
        distribution.onSelectCategory?(nil)
        #expect(latest?.filterCategoryId == nil)
        header.onPeriod?(.month)
        #expect(latest?.trend.count == 31)
        trend.onSelectDate?(.make(year: 2026, month: 12, day: 14))
        #expect(latest?.daily.totalSeconds == 0)
        header.onToday?()
        header.onPeriod?(.day)
        trend.onSelectDate?(start)
        #expect(!bottom.dailyLineView.isHidden)
        #expect(bottom.dailyLineView.highlightHour == 9)
        trend.onSelectDate?(.make(year: 2026, month: 12, day: 15, hour: 10))
        #expect(bottom.dailyLineView.highlightHour == 10)
        bottom.onModeChange?(.heatmap)
        #expect(bottom.dailyLineView.highlightHour == nil)
        bottom.heatmapView.onSelect?(.make(year: 2026, month: 12, day: 14), 8)
        #expect(bottom.dailyLineView.detail?.date == Date.make(year: 2026, month: 12, day: 14))
        #expect(bottom.dailyLineView.detail?.totalSeconds == 0)
        #expect(bottom.dailyLineView.highlightHour == 8)
        bottom.dailyLineHeaderView.onToday?()
        #expect(bottom.dailyLineView.highlightHour == nil)
        #expect(latest?.daily.totalSeconds == 1800)
        #expect(latest?.daily.points[13].isFuture == true)
        dates.add(1, .hour)
        service.refreshTime()
        #expect(latest?.daily.points[13].isFuture == false)
        header.onStep?(-1)
        #expect(latest?.plannedSeconds == 0)
        header.onStep?(1)
        #expect(latest?.plannedSeconds == 3600)
        try await mutate(until: { $0.completedPlannedSeconds == 0 }) {
            try adapter.trySetTimeBlockCompleted(id: block.id, isCompleted: false)
        }
        #expect(latest?.effectiveSeconds == 1800)
        try await mutate(until: { $0.effectiveSeconds == 0 }) { try focus.delete(id: session.id) }
        #expect(latest?.effectiveSeconds == 0)
        header.onMetric?(.plan)
        header.onStep?(1)
        #expect(latest?.selectedDate == Date.make(year: 2026, month: 12, day: 16))
        header.onToday?()
        let evening = Date.make(year: 2026, month: 12, day: 15, hour: 18)
        try await mutate(until: { $0.plannedDaily.points[18].seconds == 2700 }) {
            try adapter.tryMoveOrResizeTimeBlock(id: block.id, startDate: evening, endDate: evening.addingTimeInterval(2700))
        }
        #expect(bottom.dailyLineView.detail?.points[9].seconds == 0)
        #expect(bottom.dailyLineView.detail?.points[18].isFuture == false)
        bottom.onModeChange?(.heatmap)
        trend.onSelectDate?(evening)
        #expect(!bottom.dailyLineView.isHidden)
        #expect(bottom.dailyLineView.detail?.totalSeconds == 2700)
        header.onMetric?(.focus)
        #expect(bottom.dailyLineView.detail?.totalSeconds == 0)
        try await mutate(until: { $0.plannedSeconds == 0 }) { try adapter.tryDeleteTimeBlock(id: block.id) }
        #expect(latest?.plannedSeconds == 0)
        #expect(!distribution.showingPlan)
        #expect(latest?.plannedHeatmap.allSatisfy { $0.seconds == 0 } == true)
    }
}
