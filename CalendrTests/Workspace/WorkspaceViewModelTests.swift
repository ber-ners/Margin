//
//  WorkspaceViewModelTests.swift
//  CalendrTests
//
//  Tests for MarginTheme color tokens, TimelineLayout geometry/overlap,
//  and WorkspaceViewModel (capture, multi-block scheduling, unschedule, undo/redo).
//

import AppKit
import Foundation
import RxSwift
import Testing
@testable import Calendr

@Suite("Workspace & Time-Blocking")
struct WorkspaceViewModelTests {

    private func makeTestContext() -> (
        provider: InMemoryWorkspaceDataProvider,
        dateProvider: MockDateProvider,
        viewModel: WorkspaceViewModel
    ) {
        let calendar = Calendar(identifier: .gregorian)
        var comps = DateComponents(year: 2026, month: 12, day: 15, hour: 10, minute: 30)
        comps.timeZone = TimeZone(secondsFromGMT: 0)
        let now = calendar.date(from: comps)!

        let dateProvider = MockDateProvider(calendar: calendar, now: now)
        let provider = InMemoryWorkspaceDataProvider()
        let viewModel = WorkspaceViewModel(
            dataProvider: provider,
            dateProvider: dateProvider,
            undoManager: UndoManager(),
            scheduler: MainScheduler.instance
        )
        return (provider, dateProvider, viewModel)
    }

    @Test func marginThemeColorTokensAndContrastFallback() {
        let baseDark = MarginTheme.canvasBackground(isDark: true)
        #expect(baseDark.usingColorSpace(.sRGB)?.redComponent ?? 0 > 0.18)

        let study = MarginTheme.color(fromHex: "#4285f4")!
        let readable = MarginTheme.readableAccent(study, isDark: true)
        #expect(MarginTheme.hexString(from: readable) == "#4285f4")

        // Very dark accent over #303438 must fall back to readable soft-white text
        let tooDark = MarginTheme.color(fromHex: "#202224")!
        let fallback = MarginTheme.readableAccent(tooDark, isDark: true)
        #expect(fallback == MarginTheme.primaryText(isDark: true))

        #expect(MarginTheme.trackFill(accent: study).alphaComponent == 0.16)
        #expect(MarginTheme.ringTrack(accent: study).alphaComponent == 0.20)
        #expect(MarginTheme.glowColor(accent: study).alphaComponent == 0.55)
    }

    @Test func quickCaptureAndMultipleTimeBlocksPerTask() throws {
        let (provider, dateProvider, vm) = makeTestContext()

        let task = try #require(vm.quickCaptureTask(title: "复习生理学"))
        #expect(task.isUnscheduled)
        #expect(task.scheduledBlockCount == 0)

        let start1 = dateProvider.calendar.date(bySettingHour: 8, minute: 0, second: 0, of: dateProvider.now)!
        let start2 = dateProvider.calendar.date(byAdding: .day, value: 2, to: start1)!

        let block1 = try #require(vm.scheduleTask(taskId: task.id, startDate: start1, duration: 5400)) // 1.5h
        let block2 = try #require(vm.scheduleTask(taskId: task.id, startDate: start2, duration: 7200)) // 2h

        let latestTasks = try #require(provider.tasks.take(1).lastValue())
        let updatedTask = try #require(latestTasks.first { $0.id == task.id })
        #expect(updatedTask.scheduledBlockCount == 2)
        #expect(updatedTask.scheduledDuration == 12600) // 3.5h total
        #expect(!updatedTask.isUnscheduled)

        // Unscheduling one TimeBlock keeps the other block and NEVER deletes the Task
        vm.unscheduleTimeBlock(blockId: block1.id)
        let afterUnscheduleTasks = try #require(provider.tasks.take(1).lastValue())
        let afterTask = try #require(afterUnscheduleTasks.first { $0.id == task.id })
        #expect(afterTask.scheduledBlockCount == 1)
        #expect(afterTask.scheduledDuration == 7200)

        // Unscheduling the last TimeBlock returns task to Unscheduled
        vm.unscheduleTimeBlock(blockId: block2.id)
        let finalTasks = try #require(provider.tasks.take(1).lastValue())
        let finalTask = try #require(finalTasks.first { $0.id == task.id })
        #expect(finalTask.isUnscheduled)
        #expect(finalTask.scheduledBlockCount == 0)
    }

    @Test func undoAndRedoForScheduleMoveResizeAndUnschedule() throws {
        let (provider, dateProvider, vm) = makeTestContext()
        let task = try #require(vm.quickCaptureTask(title: "整理学习笔记"))

        let start = dateProvider.calendar.date(bySettingHour: 12, minute: 0, second: 0, of: dateProvider.now)!
        let block = try #require(vm.scheduleTask(taskId: task.id, startDate: start, duration: 7200))

        // Move & resize
        let movedStart = start.addingTimeInterval(3600)
        let movedEnd = movedStart.addingTimeInterval(5400)
        vm.moveOrResize(item: .timeBlock(block), toStart: movedStart, endDate: movedEnd)

        var blocks = try #require(provider.timeBlocks.take(1).lastValue())
        #expect(blocks.first?.startDate == movedStart)
        #expect(blocks.first?.endDate == movedEnd)

        // Undo move/resize
        #expect(vm.undoManager.canUndo)
        vm.undoManager.undo()
        blocks = try #require(provider.timeBlocks.take(1).lastValue())
        #expect(blocks.first?.startDate == start)
        #expect(blocks.first?.endDate == start.addingTimeInterval(7200))

        // Undo schedule
        vm.undoManager.undo()
        blocks = try #require(provider.timeBlocks.take(1).lastValue())
        #expect(blocks.isEmpty)

        // Redo schedule
        vm.undoManager.redo()
        blocks = try #require(provider.timeBlocks.take(1).lastValue())
        #expect(blocks.count == 1)
    }

    @Test func reorderTasksPersistsOrder() throws {
        let (provider, _, vm) = makeTestContext()
        let t1 = try #require(vm.quickCaptureTask(title: "A"))
        let t2 = try #require(vm.quickCaptureTask(title: "B"))
        let t3 = try #require(vm.quickCaptureTask(title: "C"))

        // Initially inserted at top: C, B, A
        vm.reorderVisibleTasks(movingIds: [t1.id], beforeTargetId: t3.id)

        let reordered = try #require(provider.tasks.take(1).lastValue())
        #expect(reordered.map(\.id) == [t1.id, t3.id, t2.id])
    }

    @Test func weekDatesAndTimelineOverlapLayout() throws {
        let (_, dateProvider, _) = makeTestContext()
        let cal = dateProvider.calendar

        let fiveDays = WorkspaceViewModel.computeVisibleDates(
            focus: dateProvider.now,
            mode: .week,
            includeWeekend: false,
            calendar: cal
        )
        #expect(fiveDays.count == 5) // Mon-Fri

        let sevenDays = WorkspaceViewModel.computeVisibleDates(
            focus: dateProvider.now,
            mode: .week,
            includeWeekend: true,
            calendar: cal
        )
        #expect(sevenDays.count == 7)

        // Snapping to 15-min intervals
        #expect(WorkspaceViewModel.snapMinutes(67, interval: .fifteenMinutes) == 60)
        #expect(WorkspaceViewModel.snapMinutes(68, interval: .fifteenMinutes) == 75)

        // Overlapping blocks share columns
        let listId = UUID()
        let dayStart = cal.startOfDay(for: fiveDays[1])
        let ev1 = WorkspaceCalendarEventItem(
            id: UUID(), listId: listId, title: "Block 1",
            startDate: dayStart.addingTimeInterval(9 * 3600),
            endDate: dayStart.addingTimeInterval(11 * 3600),
            isAllDay: false, location: nil, url: nil, notes: nil
        )
        let ev2 = WorkspaceCalendarEventItem(
            id: UUID(), listId: listId, title: "Block 2",
            startDate: dayStart.addingTimeInterval(10 * 3600),
            endDate: dayStart.addingTimeInterval(12 * 3600),
            isAllDay: false, location: nil, url: nil, notes: nil
        )
        let positioned = TimelineLayout.layout(
            items: [.event(ev1), .event(ev2)],
            days: fiveDays,
            canvasWidth: 800,
            calendar: cal
        )
        #expect(positioned.count == 2)
        #expect(positioned.allSatisfy { $0.columnCount == 2 })
        #expect(Set(positioned.map(\.columnIndex)) == [0, 1])
    }

    @MainActor
    @Test func localWorkspaceAdapterSharesSingleSourceOfTruthWithCalendarService() async throws {
        let calendar = Calendar(identifier: .gregorian)
        var comps = DateComponents(year: 2026, month: 12, day: 15, hour: 9, minute: 0)
        comps.timeZone = TimeZone(secondsFromGMT: 0)
        let now = calendar.date(from: comps)!
        let dateProvider = MockDateProvider(calendar: calendar, now: now)

        let database = try LocalDatabase(path: ":memory:")
        let store = try LocalWorkspaceStore(database: database, now: { now })
        let adapter = LocalWorkspaceDataAdapter(store: store, scheduler: MainScheduler.instance)
        let calendarService = LocalCalendarServiceProvider(store: store, dateProvider: dateProvider)

        let vm = WorkspaceViewModel(
            dataProvider: adapter,
            dateProvider: dateProvider,
            undoManager: UndoManager(),
            scheduler: MainScheduler.instance
        )

        #expect(calendarService.hasAccess(to: .event))
        #expect(calendarService.hasAccess(to: .reminder))

        let task = try #require(vm.quickCaptureTask(title: "开发 Margin"))
        let blockStart = now.addingTimeInterval(3600)
        let block = try #require(vm.scheduleTask(taskId: task.id, startDate: blockStart, duration: 5400, alertOffset: -900))
        #expect(adapter.timeBlock(id: block.id)?.alertOffset == -900)
        #expect(adapter.calendarItem(id: "tb:\(block.id.uuidString)")?.alertOffset == -900)

        let alertsBeforeUpdate = try store.upcomingAlerts(after: now, through: now.addingTimeInterval(7200))
        #expect(alertsBeforeUpdate.contains { $0.title == "开发 Margin" && $0.date == blockStart.addingTimeInterval(-900) })

        vm.updateCalendarItemDetails(
            .timeBlock(block),
            title: "开发 Margin v2",
            listId: block.listId,
            startDate: blockStart,
            endDate: blockStart.addingTimeInterval(5400),
            notes: "Updated notes",
            alertOffset: -300
        )
        #expect(adapter.timeBlock(id: block.id)?.alertOffset == -300)

        let alertsAfterUpdate = try store.upcomingAlerts(after: now, through: now.addingTimeInterval(7200))
        #expect(alertsAfterUpdate.contains { $0.title == "开发 Margin v2" && $0.date == blockStart.addingTimeInterval(-300) })

        let allCalendarIds = try await singleValue(calendarService.calendars()).map(\.id)
        let dayInterval = calendar.dateInterval(of: .day, for: now)!
        let projectedEvents = try await singleValue(
            calendarService.calendarEvents(from: dayInterval.start, to: dayInterval.end, calendars: allCalendarIds)
        )
        #expect(projectedEvents.contains { $0.id == "timeblock:\(block.id.uuidString)" && $0.title == "开发 Margin v2" })

        // Unschedule synchronously reads LocalWorkspaceDataAdapter and removes the TimeBlock while preserving the Task
        vm.unscheduleTimeBlock(blockId: block.id)
        #expect(adapter.timeBlock(id: block.id) == nil)
        let remainingEvents = try await singleValue(
            calendarService.calendarEvents(from: dayInterval.start, to: dayInterval.end, calendars: allCalendarIds)
        )
        #expect(!remainingEvents.contains { $0.id == "timeblock:\(block.id.uuidString)" })
        #expect(try store.taskSnapshot().contains { $0.id == task.id })

        // Undo unschedule restores TimeBlock and alertOffset
        vm.undoManager.undo()
        #expect(adapter.timeBlock(id: block.id)?.alertOffset == -300)
    }

    @Test func weekendTodayAutoEnablesSevenDayWeek() throws {
        var comps = DateComponents(year: 2026, month: 12, day: 12, hour: 11, minute: 0) // Saturday
        comps.timeZone = TimeZone(secondsFromGMT: 0)
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2 // Monday
        let saturday = calendar.date(from: comps)!

        let weekendDateProvider = MockDateProvider(calendar: calendar, now: saturday)
        let weekendVM = WorkspaceViewModel(
            dataProvider: InMemoryWorkspaceDataProvider(),
            dateProvider: weekendDateProvider,
            undoManager: UndoManager(),
            scheduler: MainScheduler.instance
        )
        #expect(weekendVM.showWeekend.take(1).lastValue() == true)

        // Starting on Tuesday defaults to 5D week, navigating to Saturday auto-enables 7D week
        let tuesday = calendar.date(byAdding: .day, value: 3, to: saturday)!
        let weekdayDateProvider = MockDateProvider(calendar: calendar, now: tuesday)
        let weekdayVM = WorkspaceViewModel(
            dataProvider: InMemoryWorkspaceDataProvider(),
            dateProvider: weekdayDateProvider,
            undoManager: UndoManager(),
            scheduler: MainScheduler.instance
        )
        #expect(weekdayVM.showWeekend.take(1).lastValue() == false)
        weekdayVM.navigate(date: saturday, mode: .week)
        #expect(weekdayVM.showWeekend.take(1).lastValue() == true)
    }

    private func singleValue<T>(_ single: Single<T>) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            var disposable: Disposable?
            disposable = single.subscribe(
                onSuccess: { value in
                    continuation.resume(returning: value)
                    disposable?.dispose()
                },
                onFailure: { error in
                    continuation.resume(throwing: error)
                    disposable?.dispose()
                }
            )
        }
    }
}
