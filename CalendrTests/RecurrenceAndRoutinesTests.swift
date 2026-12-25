//
//  RecurrenceAndRoutinesTests.swift
//  CalendrTests
//

import Foundation
import Testing
@testable import Calendr

struct RecurrenceAndRoutinesTests {

    private var utcCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    @Test func recurrenceEngine_computesNextDateForAllFrequencies() {
        let friday = Date.make(year: 2026, month: 12, day: 25, hour: 9, minute: 30)

        let daily = RecurrenceEngine.nextDate(after: friday, rule: .daily, calendar: utcCalendar)
        #expect(daily == Date.make(year: 2026, month: 12, day: 26, hour: 9, minute: 30))

        // Friday -> Monday (skips Saturday and Sunday)
        let weekday = RecurrenceEngine.nextDate(after: friday, rule: .weekdays, calendar: utcCalendar)
        #expect(weekday == Date.make(year: 2026, month: 12, day: 28, hour: 9, minute: 30))

        let weekly = RecurrenceEngine.nextDate(after: friday, rule: .weekly, calendar: utcCalendar)
        #expect(weekly == Date.make(year: 2027, month: 1, day: 1, hour: 9, minute: 30))

        let monthly = RecurrenceEngine.nextDate(after: friday, rule: .monthly, calendar: utcCalendar)
        #expect(monthly == Date.make(year: 2027, month: 1, day: 25, hour: 9, minute: 30))

        // Custom weekly days (Mon=2, Wed=4, Fri=6): from Friday -> next Monday
        let mwf = LocalRecurrenceRule(frequency: .weekly, interval: 1, weekdays: [2, 4, 6])
        let nextMWF = RecurrenceEngine.nextDate(after: friday, rule: mwf, calendar: utcCalendar)
        #expect(nextMWF == Date.make(year: 2026, month: 12, day: 28, hour: 9, minute: 30))

        // Respects endDate cutoff
        let capped = LocalRecurrenceRule(
            frequency: .daily,
            endDate: Date.make(year: 2026, month: 12, day: 25, hour: 23, minute: 59)
        )
        #expect(RecurrenceEngine.nextDate(after: friday, rule: capped, calendar: utcCalendar) == nil)
    }

    @Test func completingRecurringTask_spawnsNextOccurrenceOnceWithoutDuplicates() throws {
        let now = Date.make(year: 2026, month: 12, day: 25, hour: 9, minute: 0)
        let database = try LocalDatabase(path: ":memory:")
        let store = try LocalWorkspaceStore(database: database, now: { now })

        let task = try store.createTask(
            title: "Daily Standup Prep",
            collectionId: nil,
            notes: "Check PRs",
            dueDate: Date.make(year: 2026, month: 12, day: 25, hour: 0, minute: 0),
            isAllDayDue: true
        )
        try store.setTaskRecurrence(id: task.id, rule: .weekdays)
        _ = try store.createTimeBlock(
            taskId: task.id,
            startDate: Date.make(year: 2026, month: 12, day: 25, hour: 9, minute: 30),
            endDate: Date.make(year: 2026, month: 12, day: 25, hour: 10, minute: 0)
        )

        try store.setTaskCompleted(id: task.id, completed: true, at: now, calendar: utcCalendar)

        let allTasks = try store.taskSnapshot()
        #expect(allTasks.count == 2)
        let nextTask = try #require(allTasks.first { $0.id != task.id })
        #expect(nextTask.title == "Daily Standup Prep")
        #expect(nextTask.notes == "Check PRs")
        #expect(!nextTask.isCompleted)
        #expect(nextTask.recurrenceRule == .weekdays)
        // Friday -> Monday
        #expect(nextTask.dueDate == Date.make(year: 2026, month: 12, day: 28, hour: 0, minute: 0))

        let nextBlocks = try store.all(LocalTimeBlock.self, "WHERE task_id = ?", [.text(nextTask.id.uuidString)])
        #expect(nextBlocks.count == 1)
        #expect(nextBlocks[0].startDate == Date.make(year: 2026, month: 12, day: 28, hour: 9, minute: 30))
        #expect(nextBlocks[0].endDate == Date.make(year: 2026, month: 12, day: 28, hour: 10, minute: 0))

        // Unchecking and rechecking the original completed task must not create duplicates.
        try store.setTaskCompleted(id: task.id, completed: false, at: now, calendar: utcCalendar)
        try store.setTaskCompleted(id: task.id, completed: true, at: now, calendar: utcCalendar)
        #expect(try store.taskSnapshot().count == 2)
    }

    @Test func routineTimeBlocks_expandUpdateAndDeleteByScope() throws {
        let now = Date.make(year: 2026, month: 12, day: 25, hour: 8, minute: 0)
        let database = try LocalDatabase(path: ":memory:")
        let store = try LocalWorkspaceStore(database: database, now: { now })

        let task = try store.createTask(title: "Deep Work Routine")
        let anchor = try store.createTimeBlock(
            taskId: task.id,
            startDate: Date.make(year: 2026, month: 12, day: 25, hour: 9, minute: 0),
            endDate: Date.make(year: 2026, month: 12, day: 25, hour: 10, minute: 0)
        )

        let series = try store.applyRoutineRecurrence(
            blockId: anchor.id,
            rule: .daily,
            horizonDays: 5,
            calendar: utcCalendar
        )
        // Anchor (Dec 25) + Dec 26, 27, 28, 29, 30 = 6 occurrences
        #expect(series.count == 6)
        let seriesId = try #require(series.first?.routineSeriesId)
        #expect(series.allSatisfy { $0.routineSeriesId == seriesId && $0.recurrenceRule == .daily })

        // Shift occurrence #2 (Dec 26) and all future occurrences by +1 hour
        let second = series[1]
        try store.updateRoutineTimeBlock(
            id: second.id,
            startDate: Date.make(year: 2026, month: 12, day: 26, hour: 10, minute: 0),
            endDate: Date.make(year: 2026, month: 12, day: 26, hour: 11, minute: 30),
            alertOffset: -300,
            scope: .thisAndFuture
        )

        let afterShift = try store.all(LocalTimeBlock.self, "WHERE task_id = ? ORDER BY start", [.text(task.id.uuidString)])
        #expect(afterShift[0].startDate == Date.make(year: 2026, month: 12, day: 25, hour: 9, minute: 0)) // untouched
        #expect(afterShift[1].startDate == Date.make(year: 2026, month: 12, day: 26, hour: 10, minute: 0))
        #expect(afterShift[1].endDate == Date.make(year: 2026, month: 12, day: 26, hour: 11, minute: 30))
        #expect(afterShift[5].startDate == Date.make(year: 2026, month: 12, day: 30, hour: 10, minute: 0))
        #expect(afterShift[5].alertOffset == -300)

        // Delete occurrence #3 (Dec 27) only
        try store.deleteRoutineTimeBlock(id: afterShift[2].id, scope: .thisOnly)
        #expect(try store.all(LocalTimeBlock.self, "WHERE task_id = ?", [.text(task.id.uuidString)]).count == 5)

        // Delete occurrence #4 (Dec 28) and all future occurrences (Dec 28, 29, 30 -> 3 removed, 2 left)
        try store.deleteRoutineTimeBlock(id: afterShift[3].id, scope: .thisAndFuture)
        #expect(try store.all(LocalTimeBlock.self, "WHERE task_id = ?", [.text(task.id.uuidString)]).count == 2)
    }
}
