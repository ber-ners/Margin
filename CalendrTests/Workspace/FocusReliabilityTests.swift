import AppKit
import Foundation
import RxSwift
import Testing
@testable import Calendr

@Suite(.serialized)
struct FocusReliabilityTests {
    private let now = Date.make(year: 2026, month: 12, day: 15, hour: 12, timeZone: .utc)
    private let calendar = Calendar.gregorian.with(timeZone: .utc)
    private let lists = InMemoryWorkspaceDataProvider.defaultLists()

    private final class Clock {
        var now: Date
        init(_ now: Date) { self.now = now }
    }

    private final class ManualScheduler: PomodoroScheduling {
        func schedule(interval: TimeInterval, repeats: Bool, with fire: @escaping (Timer) -> Void) -> Timer {
            Timer(timeInterval: interval, repeats: repeats, block: fire)
        }
    }

    private func makeTimer(duration: TimeInterval = 1500, notifications: NotificationCenter = NotificationCenter())
        throws -> (Clock, LocalWorkspaceStore, FocusStore, PomodoroTimer) {
        let clock = Clock(now)
        let store = try LocalWorkspaceStore(database: LocalDatabase(path: ":memory:"), now: { clock.now })
        let focus = FocusStore(store: store, scheduler: ConcurrentMainScheduler.instance)
        let suite = "FocusReliabilityTests.ephemeral"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let timer = PomodoroTimer(recorder: focus, focusDuration: duration, now: { clock.now },
                                  defaults: defaults,
                                  notificationCenter: notifications, workspaceNotificationCenter: notifications,
                                  timerScheduler: ManualScheduler())
        return (clock, store, focus, timer)
    }

    private func date(_ hour: Int, _ minute: Int = 0, day: Int = 15) -> Date {
        .make(year: 2026, month: 12, day: day, hour: hour, minute: minute, timeZone: .utc)
    }

    @Test @MainActor func relaunchClosesBeforeRecoveryAndCanResumeAfterFailure() throws {
        let (clock, store, focus, timer) = try makeTimer()
        timer.start()
        clock.now = now.addingTimeInterval(360)
        let restore = try timer.prepareForRelaunch()
        timer.resume()
        #expect(try focus.allSessions().map(\.duration) == [360])
        #expect(FocusStore(store: store).recoveredInterruptedSessionCount == 0)
        clock.now = now.addingTimeInterval(400)
        restore()
        #expect(timer.state.lastValue()?.isRunning == true)
        clock.now = now.addingTimeInterval(760)
        timer.pause()
        let restorePaused = try timer.prepareForRelaunch()
        restorePaused()
        #expect(timer.state.lastValue()?.isRunning == false)
        #expect(try focus.allSessions().map(\.duration) == [360, 360])
    }

    @Test @MainActor func aFailedPauseIsRetryableAndNeverCreditsTheBreak() throws {
        let (clock, store, focus, timer) = try makeTimer()
        timer.start()
        try store.database.execute(
            "CREATE TRIGGER qa_pause BEFORE UPDATE ON focus_sessions BEGIN SELECT RAISE(ABORT, 'failed pause'); END"
        )
        let pauseAt = now.addingTimeInterval(360)
        clock.now = pauseAt
        timer.pause()
        #expect(timer.state.lastValue()?.hasPendingSave == true)
        #expect(timer.state.lastValue()?.isRunning == false)
        #expect(try focus.allSessions().map(\.duration) == [0])

        try store.database.execute("DROP TRIGGER qa_pause")
        clock.now = now.addingTimeInterval(620)
        timer.toggle() // Retry completion of the frozen pause, not resume yet.
        #expect(timer.state.lastValue()?.hasPendingSave == false)
        #expect(timer.state.lastValue()?.isRunning == false)
        #expect(try focus.allSessions().map(\.endDate) == [pauseAt])
        timer.toggle()
        #expect(timer.state.lastValue()?.isRunning == true)

        clock.now = now.addingTimeInterval(970)
        timer.reset()
        let records = try focus.allSessions()
        #expect(records.map(\.duration) == [360, 350])
        #expect(Set(records.map(\.groupId)).count == 1)
    }

    @Test @MainActor func aFailedStopKeepsTheOriginalEndUntilRetrySucceeds() throws {
        let (clock, store, focus, timer) = try makeTimer()
        timer.start()
        try store.database.execute(
            "CREATE TRIGGER qa_stop BEFORE UPDATE ON focus_sessions BEGIN SELECT RAISE(ABORT, 'failed stop'); END"
        )
        clock.now = now.addingTimeInterval(360)
        timer.reset()
        #expect(timer.state.lastValue()?.hasPendingSave == true)
        #expect(timer.state.lastValue()?.isRunning == false)
        timer.start(taskTitle: "Do not replace an unsaved timer")
        #expect(try focus.allSessions().count == 1)
        try store.database.execute("DROP TRIGGER qa_stop")
        clock.now = now.addingTimeInterval(600)
        timer.toggle()
        #expect(try focus.allSessions().map(\.duration) == [360])
        #expect(timer.state.lastValue()?.hasSession == false)
    }

    @Test @MainActor func pauseExactlyAtDeadlineAndResumeAfterZeroLengthPause() throws {
        let (clock, _, focus, timer) = try makeTimer(duration: 360)
        timer.start()
        clock.now = now.addingTimeInterval(360)
        timer.pause()
        #expect(timer.state.lastValue()?.hasSession == false)
        #expect(try focus.allSessions().map(\.duration) == [360])
        let task = UUID()
        timer.start(taskId: task, taskTitle: "Another task")
        let group = timer.state.lastValue()?.sessionId
        timer.pause()
        clock.now = now.addingTimeInterval(420)
        timer.resume()
        #expect(timer.state.lastValue()?.isRunning == true)
        clock.now = now.addingTimeInterval(750)
        timer.reset()
        let records = try focus.allSessions()
        #expect(records.map(\.duration) == [360, 330])
        #expect(records.last?.groupId == group)
        #expect(records.last?.taskId == task)
    }

    @Test @MainActor func pausedGroupIsProtectedAndHistoryUndoRestoresTheGroup() throws {
        let (clock, _, focus, timer) = try makeTimer()
        let dates = MockDateProvider(calendar: calendar, now: now)
        let vm = WorkspaceViewModel(dataProvider: InMemoryWorkspaceDataProvider(lists: lists),
                                    dateProvider: dates, scheduler: ConcurrentMainScheduler.instance,
                                    focusStore: focus, pomodoroTimer: timer)
        let originalList = lists[0].id
        let task = UUID()
        timer.start(taskId: task, listId: originalList, taskTitle: "Read")
        clock.now = now.addingTimeInterval(360)
        dates.now = clock.now
        timer.pause()
        let first = try #require(focus.allSessions().first)
        let item = try #require(vm.calendarItemForSelection(id: "fs:\(first.id.uuidString)"))
        #expect(!vm.canInspect(item))
        vm.deleteCalendarItem(item)
        #expect(try focus.allSessions().count == 1)
        #expect(!vm.undoManager.canUndo)
        #expect(throws: FocusRecordingError.self) {
            try vm.updateCalendarItemDetails(item, title: "Rename", listId: lists[1].id,
                                             startDate: first.startDate, endDate: first.endDate, notes: nil)
        }

        clock.now = now.addingTimeInterval(620)
        timer.resume()
        clock.now = now.addingTimeInterval(970)
        dates.now = clock.now
        timer.reset()
        let finished = try focus.allSessions()
        #expect(finished.map(\.duration) == [360, 350])
        #expect(finished.allSatisfy { $0.taskId == task && $0.listId == originalList })
        #expect(vm.canInspect(item))

        try vm.updateCalendarItemDetails(item, title: "Edited", listId: lists[1].id,
                                         startDate: first.startDate, endDate: first.endDate, notes: nil)
        #expect(try focus.allSessions().first?.listId == lists[1].id)
        vm.undoManager.undo()
        #expect(try focus.allSessions().first?.listId == originalList)
        vm.deleteCalendarItem(item)
        #expect(try focus.allSessions().count == 1)
        vm.undoManager.undo()
        #expect(try focus.allSessions().map(\.groupId) == finished.map(\.groupId))
        #expect(throws: FocusRecordingError.self) {
            try vm.updateCalendarItemDetails(item, title: "Future", listId: originalList,
                                             startDate: date(13), endDate: date(14), notes: nil)
        }
        #expect(try focus.allSessions().map(\.endDate) == finished.map(\.endDate))
    }

    @Test func actualOverlapAndFilteredSharesConserveWallClockTime() {
        let a = FocusSession.make(listId: lists[0].id, start: date(9), end: date(10), source: .manual)
        let b = FocusSession.make(listId: lists[1].id, start: date(9, 30), end: date(10, 30), source: .manual)
        let duplicate = FocusSession.make(listId: lists[1].id, start: date(9, 45), end: date(10, 15))
        func snapshot(_ period: AnalyticsPeriod, filter: UUID? = nil) -> AnalyticsSnapshot {
            TimeAnalyticsService.makeSnapshot(period: period, selected: now, filterId: filter,
                                              sessions: [a, b, duplicate], blocks: [], lists: lists,
                                              now: now, calendar: calendar)
        }
        for period in AnalyticsPeriod.allCases {
            let s = snapshot(period)
            #expect(s.effectiveSeconds == 5400)
            #expect(s.trend.reduce(0) { $0 + $1.effectiveSeconds } == 5400)
            #expect(s.distribution.map(\.seconds) == [2700, 2700])
            #expect(s.daily.points[9].seconds == 3600)
            #expect(s.heatmap.reduce(0) { $0 + $1.seconds } == 5400)
            for list in lists.prefix(2) {
                let filtered = snapshot(period, filter: list.id)
                #expect(filtered.effectiveSeconds == 2700)
                #expect(filtered.daily.totalSeconds == 2700)
                #expect(filtered.distribution.map(\.id) == [list.id])
            }
        }
    }

    @Test func combinedTimerFragmentsMeetThresholdAndFutureRecordsAreClipped() {
        let group = UUID()
        let start = date(9)
        let a = FocusSession.make(groupId: group, start: start, end: start.addingTimeInterval(45))
        let b = FocusSession.make(groupId: group, start: date(9, 20), end: date(9, 20).addingTimeInterval(45))
        let c = FocusSession.make(start: date(9, 30), end: date(9, 30).addingTimeInterval(20))
        let partial = FocusSession.make(start: date(11, 55), end: date(12, 30), source: .manual)
        let future = FocusSession.make(start: date(12, 30), end: date(13), source: .manual)
        let s = TimeAnalyticsService.makeSnapshot(period: .day, selected: now, filterId: nil,
                                                 sessions: [a, b, c, partial, future], blocks: [], lists: lists,
                                                 now: now, calendar: calendar)
        #expect(s.effectiveSeconds == 390)
        #expect(s.daily.points[9].seconds == 90)
        #expect(s.daily.points[11].seconds == 300)
        #expect(s.daily.points[12].seconds == 0)
    }

    @Test func completedPlanAcrossDaysIsSeparateFromMeasuredAndLegacyKeepsBothIntervals() {
        let task = UUID()
        let blocks = [14, 15].map { day in
            WorkspaceTimeBlockItem(id: UUID(), taskId: task, listId: lists[0].id, title: "Read",
                                   startDate: date(9, day: day), endDate: date(9, 30, day: day),
                                   isCompleted: true, notes: nil)
        }
        let a = FocusSession.make(taskId: task, listId: lists[0].id, start: date(9, 10), end: date(9, 11))
        let s = TimeAnalyticsService.makeSnapshot(period: .week, selected: now, filterId: nil,
                                                 sessions: [a], blocks: blocks, lists: lists,
                                                 now: now, calendar: calendar)
        #expect(s.plannedSeconds == 3600)
        #expect(s.completedPlannedSeconds == 3600)
        #expect(s.plannedTaskCount == 1)
        #expect(s.effectiveSeconds == 60)
        let legacy = TimeAnalyticsService.makeSnapshot(period: .week, selected: now, filterId: nil,
                                                      sessions: [a], blocks: blocks, lists: lists,
                                                      now: now, calendar: calendar, includeCompletedEstimates: true)
        #expect(legacy.effectiveSeconds == 3600)
        #expect(legacy.trend.filter { $0.effectiveSeconds > 0 }.map(\.effectiveSeconds) == [1800, 1800])
    }

    @Test @MainActor func reopeningAnalyticsRepaintsTheCachedSnapshot() async throws {
        let (_, _, focus, timer) = try makeTimer()
        let dates = MockDateProvider(calendar: calendar, now: now)
        let provider = InMemoryWorkspaceDataProvider(lists: lists)
        let scheduler = ConcurrentMainScheduler.instance
        let vm = WorkspaceViewModel(dataProvider: provider, dateProvider: dates, scheduler: scheduler,
                                    focusStore: focus, pomodoroTimer: timer)
        let analytics = TimeAnalyticsService(focusStore: focus, dataProvider: provider, dateProvider: dates, scheduler: scheduler)
        let controller = AnalyticsWorkspaceViewController(provider: analytics, dateProvider: dates, appearance: .just(.glass))
        let pane = WorkspaceRightPaneViewController(calendarViewController: WorkspaceCalendarViewController(viewModel: vm),
                                                     analyticsViewController: controller)
        _ = pane.view
        pane.showFocusAnalytics(period: .day)
        let bottom = try #require(controller.view.subviews.compactMap { $0 as? BottomSwitcherView }.first)
        #expect(bottom.dailyLineView.detail?.totalSeconds == 0)

        pane.show(.calendar)
        let snapshot = expectation(description: "Recorded focus arrived while hidden")
        let token = analytics.snapshot.filter { $0.effectiveSeconds == 1200 }.take(1)
            .subscribe(onNext: { _ in snapshot.fulfill() })
        defer { token.dispose() }
        try focus.create(.make(start: date(10), end: date(10, 20)))
        await fulfillment(of: [snapshot])
        #expect(controller.view.isHidden)
        pane.show(.analytics)
        #expect(bottom.dailyLineView.detail?.totalSeconds == 1200)
    }

    @Test @MainActor func dockPeriodOpensTodayUnfilteredWithActualFocusSelected() throws {
        let (_, _, focus, timer) = try makeTimer()
        let dates = MockDateProvider(calendar: calendar, now: now)
        let plan = WorkspaceTimeBlockItem(id: UUID(), taskId: UUID(), listId: lists[0].id, title: "Planned",
                                          startDate: date(9), endDate: date(10), isCompleted: true, notes: nil)
        try focus.create(.make(listId: lists[1].id, start: date(10), end: date(10, 10)))
        let data = InMemoryWorkspaceDataProvider(lists: lists, timeBlocks: [plan])
        let scheduler = ConcurrentMainScheduler.instance
        let vm = WorkspaceViewModel(dataProvider: data, dateProvider: dates, scheduler: scheduler,
                                    focusStore: focus, pomodoroTimer: timer)
        let analytics = TimeAnalyticsService(focusStore: focus, dataProvider: data, dateProvider: dates, scheduler: scheduler)
        let split = WorkspaceSplitViewController(viewModel: vm, analyticsProvider: analytics)
        func bottom(in root: NSView) -> BottomSwitcherView? {
            if let view = root as? BottomSwitcherView { return view }
            return root.subviews.lazy.compactMap { bottom(in: $0) }.first
        }
        let chart = try #require(bottom(in: split.view))
        var latest: AnalyticsSnapshot?
        let token = analytics.snapshot.subscribe(onNext: { latest = $0 })
        defer { token.dispose() }
        analytics.selectDate(date(12, day: 14))
        analytics.selectCategory(lists[0].id)
        split.showCalendar()
        let pane = try #require(split.splitViewItems.compactMap { $0.viewController as? WorkspaceRightPaneViewController }.first)
        pane.show(.analytics)
        #expect(latest?.selectedDate == date(0, day: 14))
        #expect(latest?.filterCategoryId == lists[0].id)

        for period in AnalyticsPeriod.allCases {
            analytics.selectDate(date(12, day: 14))
            analytics.selectCategory(lists[0].id)
            split.showAnalytics(period: period)
            #expect(latest?.period == period)
            #expect(latest?.selectedDate == calendar.startOfDay(for: now))
            #expect(latest?.filterCategoryId == nil)
            #expect(chart.metric == .focus)
            #expect(chart.dailyLineView.detail?.totalSeconds == 600)
        }
    }

    @Test @MainActor func linkedLiveCardPauseResumeAndStopNeverDuplicateTheRealSegment() throws {
        let (clock, _, focus, timer) = try makeTimer()
        let dates = MockDateProvider(calendar: calendar, now: now)
        let task = UUID()
        let block = WorkspaceTimeBlockItem(id: UUID(), taskId: task, listId: lists[0].id, title: "Review",
                                           startDate: now, endDate: now.addingTimeInterval(3600), isCompleted: false, notes: nil)
        let data = InMemoryWorkspaceDataProvider(lists: lists, timeBlocks: [block])
        let vm = WorkspaceViewModel(dataProvider: data, dateProvider: dates, scheduler: ConcurrentMainScheduler.instance,
                                    focusStore: focus, pomodoroTimer: timer)
        let canvas = TimelineCanvasView(frame: .init(x: 0, y: 0, width: 300, height: 1440))
        var duplicatedDuringWrite = false
        var pausing = false
        var blankDuringPause = false
        let frames = vm.calendarItems.subscribe(onNext: { items in
            let segments = items.compactMap { item -> WorkspaceFocusBlockItem? in
                guard case .focusSession(let entry) = item else { return nil }
                return entry
            }
            if pausing && segments.isEmpty { blankDuringPause = true }
            if let live = segments.first(where: \.isActive),
               segments.contains(where: { !$0.isActive && $0.groupId == live.id && $0.startDate == live.startDate }) {
                duplicatedDuringWrite = true
            }
        })
        defer { frames.dispose() }
        func focusItems(_ elapsed: TimeInterval, _ action: () -> Void) -> [WorkspaceCalendarItem] {
            clock.now = now.addingTimeInterval(elapsed)
            dates.now = clock.now
            action()
            let items = vm.calendarItems.lastValue() ?? []
            canvas.configure(days: [now], items: items, calendar: calendar, weights: [1])
            return items.filter(\.isFocusSession)
        }
        let first = focusItems(0) { timer.start(taskId: task, listId: lists[0].id, taskTitle: block.title) }
        let active = try #require(first.first)
        let initialBlue = try #require(canvas.frame(forItemId: WorkspaceCalendarItem.timeBlock(block).id))
        let initialGreen = try #require(canvas.frame(forItemId: active.id))
        #expect(first.count == 1 && active.isActiveFocus)
        #expect(initialBlue.maxX < initialGreen.minX)
        #expect(TimelineCanvasView.liveFocusElapsed(start: active.startDate, now: clock.now) == "00:00")
        #expect(TimelineCanvasView.liveFocusElapsed(start: active.startDate, now: clock.now.addingTimeInterval(153)) == "02:33")
        #expect(try focus.allSessions().map(\.duration) == [0])

        let paused = focusItems(365) {
            pausing = true
            defer { pausing = false }
            timer.pause()
        }
        #expect(paused.count == 1 && paused.allSatisfy { !$0.isActiveFocus })
        #expect(canvas.frame(forItemId: active.id) == nil)
        let pausedCard = try #require(paused.first)
        let parked = try #require(canvas.frame(forItemId: pausedCard.id))
        #expect(parked.minX == initialGreen.minX)
        #expect(try focus.allSessions().map(\.duration) == [365])

        let resumed = focusItems(455) { timer.resume() }
        #expect(Set(resumed.map(\.id)).count == 2)
        #expect(resumed.filter(\.isActiveFocus).count == 1)
        #expect(resumed.first { $0.isActiveFocus }?.startDate == clock.now)
        #expect(canvas.frame(forItemId: pausedCard.id) == parked)
        if let nextLive = resumed.first(where: \.isActiveFocus),
           let nextFrame = canvas.frame(forItemId: nextLive.id) {
            #expect(!parked.intersects(nextFrame))
        }

        let ended = focusItems(780) { timer.reset() }
        #expect(Set(ended.map(\.id)).count == 2)
        #expect(ended.allSatisfy { !$0.isActiveFocus })
        #expect(try focus.allSessions().map(\.duration) == [365, 325])
        #expect(!duplicatedDuringWrite)
        #expect(!blankDuringPause)
    }

    @Test @MainActor func earlyStopRetainsOnlyAnIndividualSegmentAtLeastThreeMinutesLong() throws {
        for elapsed: TimeInterval in [0, 179, 179.999, 180, 181] {
            let (clock, _, focus, timer) = try makeTimer()
            let dates = MockDateProvider(calendar: calendar, now: now)
            let task = UUID()
            let plan = WorkspaceTimeBlockItem(id: UUID(), taskId: task, listId: lists[0].id, title: "Review",
                startDate: now, endDate: now.addingTimeInterval(1800), isCompleted: false, notes: nil)
            let vm = WorkspaceViewModel(
                dataProvider: InMemoryWorkspaceDataProvider(lists: lists, timeBlocks: [plan]),
                dateProvider: dates, scheduler: ConcurrentMainScheduler.instance, focusStore: focus, pomodoroTimer: timer
            )
            timer.start(taskId: task, listId: lists[0].id, taskTitle: plan.title)
            let before = (vm.calendarItems.lastValue() ?? []).filter(\.isFocusSession)
            #expect(before.count == 1 && before.first?.isActiveFocus == true)
            #expect(try focus.allSessions().map(\.duration) == [0])

            clock.now = now.addingTimeInterval(elapsed)
            dates.now = clock.now
            timer.reset()
            let kept = elapsed >= 180
            let records = try focus.allSessions()
            #expect(records.map(\.duration) == (kept ? [elapsed] : []))
            #expect(timer.state.lastValue()?.hasSession == false)
            let after = vm.calendarItems.lastValue() ?? []
            let saved = after.filter(\.isFocusSession)
            #expect(saved.count == (kept ? 1 : 0))
            #expect(saved.allSatisfy { !$0.isActiveFocus })
            let stats = TimeAnalyticsService.makeSnapshot(period: .day, selected: clock.now, filterId: nil,
                sessions: records, blocks: [plan], lists: lists, now: clock.now, calendar: calendar)
            #expect(stats.effectiveSeconds == (kept ? elapsed : 0))
            #expect(stats.plannedSeconds == 1800)

            if kept {
                let card = try #require(saved.first)
                let view = TimelineCanvasView(frame: .init(x: 0, y: 0, width: 260, height: 1440))
                view.configure(days: [now], items: after, calendar: calendar, weights: [1])
                let frame = try #require(view.frame(forItemId: card.id))
                let blue = try #require(view.frame(forItemId: WorkspaceCalendarItem.timeBlock(plan).id))
                #expect(frame.minX > blue.maxX)
                #expect(frame.height >= 16 && TimelineLayout.showsFocusCardText(frame))
                #expect(view.hitTestItem(at: .init(x: frame.midX, y: frame.midY))?.item.id == card.id)
                #expect(WorkspaceViewModel.formattedRecordedFocusDuration(elapsed) == (elapsed == 180 ? "3m" : "3m1s"))
                #expect(records.first?.endDate == clock.now)
            }
        }
    }

    @Test @MainActor func freeFocusPauseResumeAppliesTheRuleToEachSegmentIndependently() throws {
        for (first, second, expected): (TimeInterval, TimeInterval, [TimeInterval]) in [
            (100, 100, []), (180, 40, [180]), (40, 181, [181]), (180, 181, [180, 181]),
        ] {
            let (clock, _, focus, timer) = try makeTimer()
            timer.start()
            let group = timer.state.lastValue()?.sessionId
            clock.now = now.addingTimeInterval(first)
            timer.pause()
            #expect(try focus.allSessions().map(\.duration) == (first >= 180 ? [first] : []))
            #expect(timer.state.lastValue()?.hasSession == true)
            clock.now = now.addingTimeInterval(first + 700)
            timer.resume()
            #expect(timer.state.lastValue()?.isRunning == true)
            #expect(timer.state.lastValue()?.sessionId == group)

            clock.now = now.addingTimeInterval(first + 700 + second)
            timer.reset()
            let saved = try focus.allSessions()
            #expect(saved.map(\.duration) == expected)
            #expect(saved.allSatisfy { $0.taskId == nil && $0.groupId == group })
            let stats = TimeAnalyticsService.makeSnapshot(period: .day, selected: now, filterId: nil,
                sessions: saved, blocks: [], lists: lists, now: clock.now, calendar: calendar)
            #expect(stats.effectiveSeconds == expected.reduce(0, +))
        }
    }

    @Test @MainActor func stoppingAnAlreadyPausedTimerDoesNotExtendTheSavedSegmentIntoTheBreak() throws {
        let (clock, _, focus, timer) = try makeTimer()
        timer.start()
        clock.now = now.addingTimeInterval(180)
        timer.pause()
        let saved = try focus.allSessions()
        #expect(saved.map(\.duration) == [180])
        clock.now = now.addingTimeInterval(1100)
        timer.reset()
        #expect(try focus.allSessions() == saved)
        #expect(timer.state.lastValue()?.hasSession == false)
    }

    @Test @MainActor func failedShortSegmentDiscardRetriesAtTheOriginalStopTime() throws {
        let (clock, store, focus, timer) = try makeTimer()
        timer.start()
        try store.database.execute(
            "CREATE TRIGGER qa_discard BEFORE DELETE ON focus_sessions BEGIN SELECT RAISE(ABORT, 'failed discard'); END"
        )
        clock.now = now.addingTimeInterval(179)
        timer.reset()
        #expect(timer.state.lastValue()?.hasPendingSave == true)
        #expect(try focus.allSessions().map(\.duration) == [0])
        try store.database.execute("DROP TRIGGER qa_discard")
        clock.now = now.addingTimeInterval(800)
        timer.toggle()
        #expect(timer.state.lastValue()?.hasSession == false)
        #expect(try focus.allSessions().isEmpty)
    }

    @Test @MainActor func naturalFinishUsesActualDeadlineAndKeepsLegacyHistory() throws {
        for length: TimeInterval in [179, 180, 181] {
            let (clock, _, focus, timer) = try makeTimer(duration: length)
            let legacy = try focus.create(.make(start: now.addingTimeInterval(-120), end: now))
            timer.start()
            clock.now = now.addingTimeInterval(length + 100)
            timer.tickForTesting()
            #expect(timer.state.lastValue()?.hasSession == false)
            let records = try focus.allSessions()
            #expect(records.first == legacy)
            #expect(records.map(\.duration) == (length >= 180 ? [120, length] : [120]))
            if length >= 180 { #expect(records.last?.endDate == now.addingTimeInterval(length)) }
        }
    }

    @Test @MainActor func gracefulExitAppliesThreeMinuteThresholdAndRetriesAtTheFrozenTime() throws {
        for elapsed: TimeInterval in [179, 180, 181] {
            let notifications = NotificationCenter()
            let (clock, _, focus, timer) = try makeTimer(notifications: notifications)
            timer.start()
            clock.now = now.addingTimeInterval(elapsed)
            notifications.post(name: NSApplication.willTerminateNotification, object: nil)
            #expect(timer.state.lastValue()?.hasSession == false)
            #expect(try focus.allSessions().map(\.duration) == (elapsed < 180 ? [] : [elapsed]))
        }
        let notifications = NotificationCenter()
        let (clock, store, focus, timer) = try makeTimer(notifications: notifications)
        timer.start()
        try store.database.execute(
            "CREATE TRIGGER qa_failed_pause BEFORE UPDATE ON focus_sessions BEGIN SELECT RAISE(ABORT, 'failed pause'); END"
        )
        clock.now = now.addingTimeInterval(200)
        timer.pause()
        #expect(timer.state.lastValue()?.hasPendingSave == true)
        try store.database.execute("DROP TRIGGER qa_failed_pause")
        clock.now = now.addingTimeInterval(440)
        notifications.post(name: NSApplication.willTerminateNotification, object: nil)
        #expect(timer.state.lastValue()?.hasSession == false)
        #expect(try focus.allSessions().map(\.duration) == [200])
    }

    @Test @MainActor func oneContinuousQualifyingSegmentMayContributeLessThanThreeMinutesOnEachDate() throws {
        let (clock, _, focus, timer) = try makeTimer()
        let start = date(23, 58)
        clock.now = start
        timer.start()
        clock.now = start.addingTimeInterval(181)
        timer.reset()
        let records = try focus.allSessions()
        #expect(records.map(\.duration) == [181])
        let splits = [start, clock.now].map { day in
            TimeAnalyticsService.makeSnapshot(period: .day, selected: day, filterId: nil,
                sessions: records, blocks: [], lists: lists, now: clock.now, calendar: calendar).effectiveSeconds
        }
        #expect(splits == [120, 61])
    }

    // These canvas tests use only synthetic items and a detached NSView.
    private func focusCard(start: Date, end: Date, active: Bool = false) -> WorkspaceCalendarItem {
        .focusSession(.init(id: UUID(), listId: lists[0].id, taskId: nil, title: "A recorded interval",
                            startDate: start, endDate: end, isActive: active, notes: nil))
    }

    private func planCard(start: Date, end: Date) -> WorkspaceCalendarItem {
        .timeBlock(.init(id: UUID(), taskId: UUID(), listId: lists[0].id, title: "A planned interval",
                         startDate: start, endDate: end, isCompleted: false, notes: nil))
    }

    @Test func compactFocusCardsKeepTheirTimeAndNeverCoverThePlan() throws {
        let day = calendar.startOfDay(for: now)
        let plan = planCard(start: now, end: now.addingTimeInterval(3600))
        let base = now.addingTimeInterval(1800)
        let pieces = [(0, 62), (63, 64), (65, 71)].map { start, end in
            focusCard(start: base.addingTimeInterval(Double(start)), end: base.addingTimeInterval(Double(end)))
        }
        let placed = TimelineLayout.layout(items: [plan] + pieces, days: [day], canvasWidth: 420, calendar: calendar)
        let actual = placed.filter { $0.item.isFocusSession }
        let blue = try #require(placed.first { !$0.item.isFocusSession })
        #expect(actual.count == 3)
        #expect(actual.allSatisfy { $0.frame.height >= 16 && !$0.frame.intersects(blue.frame) })
        #expect(actual.allSatisfy { TimelineLayout.showsFocusCardText($0.frame) })
        #expect(Set(actual.map(\.frame.minX)).count == 1)
        #expect(actual.map(\.item.startDate) == pieces.map(\.startDate))
        for (i, first) in actual.enumerated() {
            for later in actual.dropFirst(i + 1) { #expect(!first.frame.intersects(later.frame)) }
        }

        let immediatelyAfter = planCard(start: base.addingTimeInterval(4), end: now.addingTimeInterval(3600))
        let tiny = focusCard(start: base, end: base.addingTimeInterval(1))
        let boundary = TimelineLayout.layout(items: [tiny, immediatelyAfter], days: [day], canvasWidth: 420, calendar: calendar)
        #expect(boundary.count == 2)
        if boundary.count == 2 { #expect(!boundary[0].frame.intersects(boundary[1].frame)) }
    }

    @Test func sameStartFocusCardsStackInTheOneGreenColumn() throws {
        let day = calendar.startOfDay(for: now)
        let plan = planCard(start: now, end: now.addingTimeInterval(3600))
        let base = now.addingTimeInterval(600)
        let records = [0.05, 0.05, 0.65].map {
            focusCard(start: base.addingTimeInterval($0), end: base.addingTimeInterval(1800 + $0))
        }
        let single = TimelineLayout.layout(items: [plan, records[0]], days: [day], canvasWidth: 420, calendar: calendar)
        let priorBlue = try #require(single.first { !$0.item.isFocusSession })
        let priorGreen = try #require(single.first { $0.item.isFocusSession })
        let layouts = TimelineLayout.layout(items: [plan] + records, days: [day], canvasWidth: 420, calendar: calendar)
        let blue = try #require(layouts.first { !$0.item.isFocusSession })
        #expect(blue.frame == priorBlue.frame)
        let greens = layouts.filter { $0.item.isFocusSession }
        #expect(greens.count == 3)
        #expect(Set(greens.map(\.frame.minY)).count == 3)
        #expect(Set(greens.map(\.frame.minX)).count == 1)
        #expect(Set(greens.map(\.frame.width)).count == 1)
        #expect(greens.map(\.item.startDate) == records.map(\.startDate))
        for (i, green) in greens.enumerated() {
            #expect(green.frame.minX >= priorGreen.frame.minX)
            #expect(green.frame.maxX <= priorGreen.frame.maxX + 0.0001)
            #expect(TimelineLayout.showsFocusCardText(green.frame))
            for later in greens.dropFirst(i + 1) { #expect(!green.frame.intersects(later.frame)) }
        }
    }

    @Test func ordinaryConsecutiveFocusStaysOneLaneAndMidnightSplitsCleanly() throws {
        let day = calendar.startOfDay(for: now)
        let nextDay = try #require(calendar.date(byAdding: .day, value: 1, to: day))
        let ordinary = [
            focusCard(start: now, end: now.addingTimeInterval(1200)),
            focusCard(start: now.addingTimeInterval(1200), end: now.addingTimeInterval(2700))
        ]
        let normal = TimelineLayout.layout(items: ordinary, days: [day], canvasWidth: 420, calendar: calendar)
        #expect(normal.count == 2)
        #expect(Set(normal.map(\.frame.minX)).count == 1)
        #expect(normal.allSatisfy { TimelineLayout.showsFocusCardText($0.frame) })
        if normal.count == 2 { #expect(!normal[0].frame.intersects(normal[1].frame)) }

        let cross = focusCard(start: nextDay.addingTimeInterval(-3600), end: nextDay.addingTimeInterval(1200))
        let split = TimelineLayout.layout(items: [cross], days: [day, nextDay], canvasWidth: 560, calendar: calendar)
        #expect(split.map(\.dayIndex) == [0, 1])
        #expect(split.map(\.frame.height) == [58, 18])
        let justOver = now.addingTimeInterval(301)
        let nearby = [
            focusCard(start: now, end: justOver),
            focusCard(start: justOver, end: justOver.addingTimeInterval(315))
        ]
        let nearbyFrames = TimelineLayout.layout(items: nearby, days: [day], canvasWidth: 420, calendar: calendar)
        #expect(nearbyFrames.count == 2)
        #expect(Set(nearbyFrames.map(\.frame.minX)).count == 1)
        #expect(nearbyFrames.allSatisfy { $0.frame.height >= 16 && TimelineLayout.showsFocusCardText($0.frame) })
        if nearbyFrames.count == 2 { #expect(!nearbyFrames[0].frame.intersects(nearbyFrames[1].frame)) }

        let smallCross = focusCard(start: nextDay.addingTimeInterval(-20), end: nextDay.addingTimeInterval(20))
        let small = TimelineLayout.layout(items: [smallCross], days: [day, nextDay], canvasWidth: 560, calendar: calendar)
        #expect(small.map(\.frame.height) == [16, 16])
        let beforeMidnight = try #require(small.first)
        #expect(beforeMidnight.frame.minY < TimelineLayout.totalHeight)
        #expect(TimelineLayout.documentHeight(for: small) > beforeMidnight.frame.maxY)

        let liveCard = TimelineLayout.focusVerticalSpan(
            start: cross.startDate, end: cross.endDate, day: .init(start: day, end: nextDay),
            calendar: calendar, inset: 1, isLive: true
        )
        #expect(liveCard.y == 1381)
        #expect(liveCard.height == 58)

        let latePlan = planCard(start: nextDay.addingTimeInterval(-3600), end: nextDay.addingTimeInterval(-75))
        let lateFocus = focusCard(start: nextDay.addingTimeInterval(-10), end: nextDay)
        let adjacent = TimelineLayout.layout(items: [latePlan, lateFocus], days: [day], canvasWidth: 420, calendar: calendar)
        #expect(adjacent.count == 2)
        if adjacent.count == 2 { #expect(!adjacent[0].frame.intersects(adjacent[1].frame)) }
    }

    @Test @MainActor func startingSixSecondAdjacentFocusKeepsTheOldCardAndItsTimeLabelUnchanged() throws {
        let start = date(13, 58).addingTimeInterval(23)
        let day = calendar.startOfDay(for: start)
        let plan = planCard(start: date(13, 45), end: date(14, 45))
        let old = focusCard(start: date(13, 54), end: start.addingTimeInterval(-4))
        let live = focusCard(start: start, end: start.addingTimeInterval(1494), active: true)
        let view = TimelineCanvasView(frame: .init(x: 0, y: 0, width: 420, height: 1440))
        view.nowProvider = { start.addingTimeInterval(6) }
        view.workspaceAppearance = .opaque

        func croppedPixels(of rect: CGRect) throws -> Data {
            let size = view.bounds.size
            let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width),
                pixelsHigh: Int(size.height), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            let context = try #require(NSGraphicsContext(bitmapImageRep: bitmap))
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = context
            let bytes = try #require(bitmap.bitmapData)
            let byteCount = bitmap.bytesPerRow * bitmap.pixelsHigh
            bytes.initialize(repeating: 0, count: byteCount)
            context.cgContext.clip(to: rect)
            view.render(in: rect)
            return Data(bytes: bytes, count: byteCount)
        }
        view.configure(days: [day], items: [plan, old], calendar: calendar, weights: [1])
        let oldFrame = try #require(view.frame(forItemId: old.id))
        #expect(oldFrame.height >= 16 && TimelineLayout.showsFocusCardText(oldFrame))
        let oldPixels = try croppedPixels(of: oldFrame)
        view.configure(days: [day], items: [plan], calendar: calendar, weights: [1])
        #expect(try croppedPixels(of: oldFrame) != oldPixels)
        view.configure(days: [day], items: [plan, old, live], calendar: calendar, weights: [1])
        let green = try #require(view.frame(forItemId: live.id))
        let blue = try #require(view.frame(forItemId: plan.id))
        #expect(view.frame(forItemId: old.id) == oldFrame)
        #expect(try croppedPixels(of: oldFrame) == oldPixels)
        #expect(green.minX > blue.maxX && green.minY > oldFrame.maxY)
        #expect(green.height >= 28 && !oldFrame.intersects(green))
        #expect(green.minX == oldFrame.minX && green.width == oldFrame.width)
        #expect(TimelineCanvasView.liveFocusStartTime(live.startDate, calendar: calendar) == "13:58:23")
        #expect(TimelineCanvasView.liveFocusElapsed(start: live.startDate, now: view.nowProvider()) == "00:06")
        for (item, frame) in [(old, oldFrame), (live, green)] {
            #expect(view.hitTestItem(at: .init(x: frame.midX, y: frame.midY))?.item.id == item.id)
        }
    }

    @Test func startingFreeFocusNearMidnightPreservesHistoryWithNoPlanColumn() throws {
        let day = calendar.startOfDay(for: now)
        let midnight = try #require(calendar.date(byAdding: .day, value: 1, to: day))
        let old = focusCard(start: midnight.addingTimeInterval(-222), end: midnight.addingTimeInterval(-23))
        let live = focusCard(start: midnight.addingTimeInterval(-17), end: midnight.addingTimeInterval(1483), active: true)
        let before = TimelineLayout.layout(items: [old], days: [day, midnight], canvasWidth: 380, calendar: calendar)
        let after = TimelineLayout.layout(items: [old, live], days: [day, midnight], canvasWidth: 380, calendar: calendar)
        let prior = try #require(before.first)
        #expect(after.first { $0.item.id == old.id } == prior)
        let liveDays = after.filter { $0.item.id == live.id }
        #expect(liveDays.map(\.dayIndex) == [0, 1])
        #expect(liveDays.allSatisfy { $0.frame.height >= 28 && $0.frame.maxY < TimelineLayout.documentHeight(for: after) })
        if let firstLive = liveDays.first { #expect(!prior.frame.intersects(firstLive.frame)) }
    }

    @Test func fullyOccupiedTimelineContinuesDownTheSameColumnNotASecondLane() throws {
        let day = calendar.startOfDay(for: now)
        let midnight = try #require(calendar.date(byAdding: .day, value: 1, to: day))
        let old = focusCard(start: day, end: midnight)
        let live = focusCard(start: now, end: now.addingTimeInterval(1500), active: true)
        let placed = TimelineLayout.layout(items: [old, live], days: [day], canvasWidth: 420, calendar: calendar)
        let oldFrame = try #require(placed.first { $0.item.id == old.id }?.frame)
        let liveFrame = try #require(placed.first { $0.item.id == live.id })
        #expect(liveFrame.frame.minX == oldFrame.minX && liveFrame.frame.width == oldFrame.width)
        #expect(liveFrame.frame.minY > oldFrame.maxY && !liveFrame.frame.intersects(oldFrame))
        #expect(liveFrame.frame.height >= 28)
        #expect(TimelineLayout.documentHeight(for: placed) > liveFrame.frame.maxY)
    }

    @Test @MainActor func denseNarrowWeekShowsEveryGreenCardAndExpandsWithoutInventingTimes() throws {
        let day = calendar.startOfDay(for: now)
        let days = try (0..<7).map { try #require(calendar.date(byAdding: .day, value: $0, to: day)) }
        let weights = Array(repeating: CGFloat(1), count: days.count)
        let start = date(23, 45)
        let plan = planCard(start: date(23, 30), end: date(23, 59))
        let records = (0..<14).map { index in
            focusCard(start: start, end: start.addingTimeInterval(Double(180 + index)))
        }
        let live = focusCard(start: date(23, 48), end: date(23, 58), active: true)
        let items = [plan] + records
        let old = TimelineLayout.layout(items: items, days: days, canvasWidth: 620, calendar: calendar)
        let after = TimelineLayout.layout(items: items + [live], days: days, canvasWidth: 620, calendar: calendar)
        let green = after.filter { $0.item.isFocusSession }
        let blue = try #require(after.first { !$0.item.isFocusSession })
        #expect(green.count == 15 && green.allSatisfy { $0.frame.minX > blue.frame.maxX })
        #expect(Set(green.map(\.frame.minX)).count == 1)
        #expect(Set(green.map(\.frame.width)).count == 1)
        #expect(green.allSatisfy { $0.frame.height >= 16 && TimelineLayout.showsFocusCardText($0.frame) })
        for (previous, next) in zip(green, green.dropFirst()) {
            #expect(next.frame.minY > previous.frame.maxY)
        }
        for previous in old where previous.item.isFocusSession {
            #expect(after.first { $0.item.id == previous.item.id } == previous)
        }
        #expect(green.dropLast().allSatisfy { $0.item.startDate == start })
        #expect(green.last?.item.startDate == live.startDate)
        let view = TimelineCanvasView(frame: .init(x: 0, y: 0, width: 620, height: TimelineLayout.totalHeight))
        var extents: [CGFloat] = []
        view.onDocumentHeightChange = { extents.append($0) }
        view.configure(days: days, items: items + [live], calendar: calendar, weights: weights)
        let extent = try #require(extents.last)
        let last = try #require(view.frame(forItemId: live.id))
        #expect(extent > last.maxY && last.minY > TimelineLayout.totalHeight)
        #expect(!TimelineLayout.canSchedule(atY: last.midY))
        #expect(view.hitTestItem(at: .init(x: last.midX, y: last.midY))?.item.id == live.id)
        view.configure(days: days, items: [], calendar: calendar, weights: weights)
        #expect(extents.last == TimelineLayout.totalHeight)
    }

    @Test @MainActor func focusMarkersStaySelectableDuringColumnInterpolation() throws {
        let day = calendar.startOfDay(for: now)
        let nextDay = try #require(calendar.date(byAdding: .day, value: 1, to: day))
        let pieces = [
            focusCard(start: now, end: now.addingTimeInterval(1)),
            focusCard(start: now.addingTimeInterval(2), end: now.addingTimeInterval(3))
        ]
        let view = TimelineCanvasView(frame: .init(x: 0, y: 0, width: 310, height: 1440))
        view.configure(days: [day, nextDay], items: pieces, calendar: calendar, weights: [1, 1])
        for weights: [CGFloat] in [[1, 1], [1, 2], [1, 8], [1, 0]] {
            view.interpolateColumns(weights)
            let a = try #require(view.frame(forItemId: pieces[0].id))
            let b = try #require(view.frame(forItemId: pieces[1].id))
            #expect(b.minY - a.maxY >= 5 && !a.intersects(b))
            for (piece, frame) in zip(pieces, [a, b]) {
                #expect(view.hitTestItem(at: .init(x: frame.midX, y: frame.midY))?.item.id == piece.id)
            }
        }

        let hiddenDayItems = [
            focusCard(start: now.addingTimeInterval(86400), end: now.addingTimeInterval(86401)),
            focusCard(start: now.addingTimeInterval(86402), end: now.addingTimeInterval(86403))
        ]
        view.configure(days: [day, nextDay], items: hiddenDayItems, calendar: calendar, weights: [1, 0])
        let hiddenFrame = try #require(view.frame(forItemId: hiddenDayItems[0].id))
        #expect(hiddenFrame.width == 0)
        view.interpolateColumns([1, 1])
        let revealed = try hiddenDayItems.map { try #require(view.frame(forItemId: $0.id)) }
        if revealed.count == 2 { #expect(!revealed[0].intersects(revealed[1])) }
    }

    @Test @MainActor func neighboringHistoryUsesOnlyDurationAndKeepsVisibleSpacing() throws {
        let day = calendar.startOfDay(for: now)
        let week = try (0..<7).map { try #require(calendar.date(byAdding: .day, value: $0, to: day)) }
        let base = date(13, 45)
        let plans = [planCard(start: date(13, 23), end: date(15, 30))]
        let starts = [base, date(13, 58), date(14, 3)]
        let durations: [TimeInterval] = [557, 193, 260]
        let labels = ["9m17s", "3m13s", "4m20s"]
        let records = zip(starts, durations).map { start, elapsed in
            focusCard(start: start, end: start.addingTimeInterval(elapsed))
        }
        let live = focusCard(start: date(14, 8), end: date(14, 33), active: true)
        let view = TimelineCanvasView(frame: .init(x: 0, y: 0, width: 420, height: 1440))
        view.calendar = calendar
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 8, weight: .medium)]
        for (days, width, zoom) in [([day], 420.0, 60.0), (week, 620.0, 60.0), ([day], 420.0, 40.0), ([day], 420.0, 85.0)] {
            let old = TimelineLayout.layout(items: plans + records, days: days, canvasWidth: width,
                                            hourHeight: zoom, calendar: calendar)
            let running = TimelineLayout.layout(items: plans + records + [live], days: days, canvasWidth: width,
                                                hourHeight: zoom, calendar: calendar)
            let greens = running.filter(\.item.isFocusSession)
            let saved = greens.filter { !$0.item.isActiveFocus }
            #expect(saved == old.filter(\.item.isFocusSession))
            #expect(saved.map(\.item.startDate) == starts)
            #expect(Set(greens.map(\.frame.minX)).count == 1)
            #expect(running.filter { !$0.item.isFocusSession } == old.filter { !$0.item.isFocusSession })
            for (first, second) in zip(greens, greens.dropFirst()) {
                #expect(second.frame.minY - first.frame.maxY >= 5)
            }
            for (card, expected) in zip(saved, labels) {
                #expect(card.frame.height >= 16)
                let drawn = view.bestTimeLabel(for: card.item, now: now, maxWidth: card.frame.width - 2,
                                               attributes: attrs, showsStart: true)
                #expect(drawn?.text == expected)
            }
        }
        let actualStartRemainsForLive = view.bestTimeLabel(for: live, now: date(14, 8).addingTimeInterval(6),
            maxWidth: 250, attributes: attrs, showsStart: true)
        #expect(actualStartRemainsForLive?.text == "14:08:00 · 00:06")
    }

    @Test @MainActor func emptyFocusFrameCannotPaintTextOrStealHit() throws {
        let view = TimelineCanvasView(frame: .init(x: 0, y: 0, width: 300, height: 160))
        view.nowProvider = { now }
        view.workspaceAppearance = .opaque
        let item = focusCard(start: now, end: now.addingTimeInterval(20))
        func pixels() throws -> Data {
            let raster = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 300, pixelsHigh: 160,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            let target = try #require(NSGraphicsContext(bitmapImageRep: raster))
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = target
            view.render(in: view.bounds)
            return Data(bytes: try #require(raster.bitmapData), count: raster.bytesPerRow * raster.pixelsHigh)
        }
        let baseline = try pixels()
        view.renderedItems[item.id] = item
        view.renderOrder = [item.id]
        view.displayedAlpha[item.id] = 1
        let empty = CGRect(x: 100, y: 40, width: 130, height: 0)
        view.displayedFrames[item.id] = empty
        view.destination[item.id] = empty
        #expect(try pixels() == baseline)
        #expect(view.hitTestItem(at: .init(x: 134, y: 40)) == nil)

        let marker = CGRect(x: 100, y: 40, width: 130, height: 3)
        view.displayedFrames[item.id] = marker
        view.destination[item.id] = marker
        #expect(try pixels() != baseline)
        #expect(view.hitTestItem(at: .init(x: 134, y: 41))?.item.id == item.id)
    }
}
