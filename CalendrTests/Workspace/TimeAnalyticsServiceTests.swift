//
//  TimeAnalyticsServiceTests.swift
//  CalendrTests
//
//  Pure-aggregation tests for TimeAnalyticsService.makeSnapshot. The trend
//  chart colors its plan bars from `plannedByCategory`; those parts must add
//  up to the authoritative `plannedSeconds` behind the headline number.
//

import Foundation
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

        // The tooltip gets the real, ordered task names of the scheduled blocks.
        #expect(hour9.plannedItems.map(\.title) == ["复习遗传学", "写论文"])
        #expect(abs(hour9.plannedItems[0].seconds - 3600) < 0.001)
        #expect(hour9.plannedItems[0].colorHex == "#4285f4")
    }

    @Test func subMinuteSessionsAreExcludedFromAnalytics() {
        let ctx = makeContext()
        var calendar = ctx.calendar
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
}
