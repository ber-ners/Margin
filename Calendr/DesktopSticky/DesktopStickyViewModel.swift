//
//  DesktopStickyViewModel.swift
//  Calendr
//
//  Single-source-of-truth RxSwift ViewModel projecting local SQLite workspace
//  tasks, time blocks, events, FocusStore history, and PomodoroTimer state into
//  Margin's native Desktop Sticky widget.
//

import Foundation
import RxSwift

final class DesktopStickyViewModel {

    let snapshot: Observable<DesktopStickySnapshot>

    private let dataProvider: WorkspaceDataProviding
    private let focusStore: FocusStoring
    private let pomodoroTimer: PomodoroTimer
    private let dateProvider: DateProviding
    private let disposeBag = DisposeBag()

    private var latestBlocks: [WorkspaceTimeBlockItem] = []
    private var latestEvents: [WorkspaceCalendarEventItem] = []

    init(
        dataProvider: WorkspaceDataProviding,
        focusStore: FocusStoring,
        pomodoroTimer: PomodoroTimer,
        dateProvider: DateProviding,
        dailyGoalMinutes: Observable<Int>,
        showLunar: Observable<Bool>,
        isEnabled: Observable<Bool>,
        scheduler: SchedulerType = MainScheduler.instance
    ) {
        self.dataProvider = dataProvider
        self.focusStore = focusStore
        self.pomodoroTimer = pomodoroTimer
        self.dateProvider = dateProvider

        let minuteTick = Observable.merge(
            Observable<Int>.interval(.seconds(30), scheduler: scheduler).map { _ in () },
            dateProvider.calendarUpdated.void()
        )
        .startWith(())

        let sharedBlocks = dataProvider.timeBlocks
            .catch { _ in .just([]) }
            .share(replay: 1)
        let sharedEvents = dataProvider.events
            .catch { _ in .just([]) }
            .share(replay: 1)
        let sharedTasks = dataProvider.tasks
            .catch { _ in .just([]) }
            .share(replay: 1)
        let sharedLists = Observable.combineLatest(
            dataProvider.lists.catch { _ in .just([]) },
            dataProvider.eventCalendars.catch { _ in .just([]) }
        )
        .map { $0 + $1 }
        .share(replay: 1)

        let baseProjection = Observable.combineLatest(
            sharedTasks,
            sharedBlocks,
            sharedEvents,
            sharedLists,
            focusStore.sessions.catch { _ in .just([]) },
            dailyGoalMinutes.distinctUntilChanged(),
            showLunar.distinctUntilChanged(),
            minuteTick
        )
        .map { tasks, blocks, events, lists, sessions, goalMinutes, showLunar, _ in
            Self.buildBase(
                now: dateProvider.now,
                calendar: dateProvider.calendar,
                tasks: tasks,
                blocks: blocks,
                events: events,
                lists: lists,
                sessions: sessions,
                dailyGoalMinutes: max(15, goalMinutes),
                showLunar: showLunar
            )
        }
        .share(replay: 1)

        let combined = Observable.combineLatest(baseProjection, pomodoroTimer.state)
            .map { base, pomodoro -> DesktopStickySnapshot in
                // Include live running focus segment seconds smoothly in the daily focus ring,
                // clamped to today's start so cross-midnight sessions never overcount yesterday's minutes.
                var liveSeconds = base.todayFocusSeconds
                if pomodoro.phase == .focus, pomodoro.isRunning, let segStart = pomodoro.segmentStartDate {
                    let todayStart = dateProvider.calendar.startOfDay(for: dateProvider.now)
                    let clampedStart = max(segStart, todayStart)
                    let liveElapsed = max(0, dateProvider.now.timeIntervalSince(clampedStart))
                    liveSeconds += liveElapsed
                }
                let goalSeconds = Double(base.dailyGoalMinutes * 60)
                let ringProgress = goalSeconds > 0 ? min(1.0, liveSeconds / goalSeconds) : 0
                return DesktopStickySnapshot(
                    dateHeading: base.dateHeading,
                    lunarSubtitle: base.lunarSubtitle,
                    todayFocusSeconds: liveSeconds,
                    dailyGoalMinutes: base.dailyGoalMinutes,
                    focusRingProgress: ringProgress,
                    todayFocusText: AnalyticsFormat.duration(liveSeconds),
                    goalText: Strings.DesktopSticky.goalProgress(
                        AnalyticsFormat.duration(liveSeconds),
                        AnalyticsFormat.duration(goalSeconds)
                    ),
                    pomodoro: pomodoro,
                    timelineRows: base.timelineRows,
                    taskRows: base.taskRows,
                    completedTodayCount: base.completedTodayCount,
                    totalTodayCount: base.totalTodayCount,
                    activeItemProgress: base.activeItemProgress
                )
            }
            .distinctUntilChanged()
            .observe(on: scheduler)
            .share(replay: 1)

        self.snapshot = isEnabled
            .distinctUntilChanged()
            .flatMapLatest { $0 ? combined : .empty() }

        isEnabled
            .distinctUntilChanged()
            .flatMapLatest { $0 ? sharedBlocks : .empty() }
            .observe(on: scheduler)
            .subscribe(onNext: { [weak self] in self?.latestBlocks = $0 })
            .disposed(by: disposeBag)

        isEnabled
            .distinctUntilChanged()
            .flatMapLatest { $0 ? sharedEvents : .empty() }
            .observe(on: scheduler)
            .subscribe(onNext: { [weak self] in self?.latestEvents = $0 })
            .disposed(by: disposeBag)
    }

    // MARK: - User Actions

    func togglePomodoro() {
        if pomodoroTimer.hasActiveSession || pomodoroTimer.isBreakActive {
            pomodoroTimer.toggle()
            return
        }
        let now = dateProvider.now
        let resolved = EdgeDockViewModel.resolvePomodoroSelection(
            at: now,
            blocks: latestBlocks,
            events: latestEvents,
            preferredTargetId: nil,
            calendar: dateProvider.calendar
        )
        if let target = resolved.selectedTarget, !target.isFreeFocus {
            pomodoroTimer.start(taskId: target.taskId, listId: target.listId, taskTitle: target.title)
        } else {
            pomodoroTimer.start()
        }
    }

    func finishOrSkipPomodoro() {
        pomodoroTimer.reset()
    }

    func startOrSkipBreak() {
        if pomodoroTimer.isBreakActive {
            pomodoroTimer.skipBreak()
        } else if !pomodoroTimer.hasActiveSession {
            pomodoroTimer.startBreak()
        }
    }

    func toggleTaskCompleted(id: UUID, isCompleted: Bool) {
        do {
            try dataProvider.trySetTaskCompleted(id: id, isCompleted: isCompleted)
        } catch {
            NSLog("DesktopSticky task toggle failed: %@", error.localizedDescription)
        }
    }

    func toggleTimeBlockCompleted(id: UUID, isCompleted: Bool) {
        do {
            try dataProvider.trySetTimeBlockCompleted(id: id, isCompleted: isCompleted)
        } catch {
            NSLog("DesktopSticky time block toggle failed: %@", error.localizedDescription)
        }
    }

    // MARK: - Projection

    private struct BaseSnapshot {
        let dateHeading: String
        let lunarSubtitle: String?
        let todayFocusSeconds: TimeInterval
        let dailyGoalMinutes: Int
        let timelineRows: [DesktopStickyTimelineRow]
        let taskRows: [DesktopStickyTaskRow]
        let completedTodayCount: Int
        let totalTodayCount: Int
        let activeItemProgress: Double
    }

    private static func buildBase(
        now: Date,
        calendar: Calendar,
        tasks: [WorkspaceTaskItem],
        blocks: [WorkspaceTimeBlockItem],
        events: [WorkspaceCalendarEventItem],
        lists: [WorkspaceListItem],
        sessions: [FocusSession],
        dailyGoalMinutes: Int,
        showLunar: Bool
    ) -> BaseSnapshot {
        let day = calendar.dateInterval(of: .day, for: now)
            ?? DateInterval(start: calendar.startOfDay(for: now), duration: 86_400)
        let colorMap = Dictionary(lists.map { ($0.id, $0.colorHex) }, uniquingKeysWith: { first, _ in first })

        let dateFormatter = DateFormatter()
        dateFormatter.calendar = calendar
        dateFormatter.locale = calendar.locale ?? .current
        dateFormatter.setLocalizedDateFormatFromTemplate("MMMdEEEE")
        let dateHeading = dateFormatter.string(from: now)

        let lunarSubtitle: String? = showLunar
            ? ChineseLunarDate(from: now, timeZone: calendar.timeZone)?.fullText
            : nil

        // Focus time recorded today (closed segments; active live segment added above)
        let recorded = FocusTimeAccounting.recorded(sessions, before: now, in: day)
        let slices = FocusTimeAccounting.slices(recorded: recorded)
        let todayFocusSeconds = slices.reduce(0.0) { $0 + $1.seconds(from: day.start, to: day.end) }

        let timeFormatter = DateFormatter()
        timeFormatter.calendar = calendar
        timeFormatter.locale = calendar.locale ?? .current
        timeFormatter.dateFormat = "HH:mm"

        // Today's time blocks
        let todayBlocks = blocks.filter { $0.endDate > day.start && $0.startDate < day.end }
        let blockRows: [DesktopStickyTimelineRow] = todayBlocks.map { block in
            let isOngoing = block.startDate <= now && block.endDate > now
            let isPast = block.endDate <= now
            let startShort = timeFormatter.string(from: block.startDate)
            return DesktopStickyTimelineRow(
                id: "tb:\(block.id.uuidString)",
                kind: .timeBlock(id: block.id, taskId: block.taskId, isCompleted: block.isCompleted),
                title: block.title,
                timeText: "\(startShort)–\(timeFormatter.string(from: block.endDate))",
                shortStartText: startShort,
                colorHex: colorMap[block.listId] ?? "#4A90E2",
                isOngoing: isOngoing,
                isPast: isPast,
                isRoutine: block.routineSeriesId != nil || block.recurrenceRule != nil,
                startDate: block.startDate,
                endDate: block.endDate
            )
        }

        // Today's non-all-day & all-day events
        let todayEvents = events.filter { $0.endDate > day.start && $0.startDate < day.end }
        let eventRows: [DesktopStickyTimelineRow] = todayEvents.map { event in
            let isOngoing = !event.isAllDay && event.startDate <= now && event.endDate > now
            let isPast = !event.isAllDay && event.endDate <= now
            let startShort = event.isAllDay ? Strings.Event.allDay : timeFormatter.string(from: event.startDate)
            let timeText = event.isAllDay
                ? Strings.Event.allDay
                : "\(startShort)–\(timeFormatter.string(from: event.endDate))"
            return DesktopStickyTimelineRow(
                id: "ev:\(event.id.uuidString)",
                kind: .event(id: event.id),
                title: event.title,
                timeText: timeText,
                shortStartText: startShort,
                colorHex: colorMap[event.listId] ?? "#F59E0B",
                isOngoing: isOngoing,
                isPast: isPast,
                isRoutine: false,
                startDate: event.startDate,
                endDate: event.endDate
            )
        }

        let sortedTimeline = (blockRows + eventRows).sorted { lhs, rhs in
            if lhs.isOngoing != rhs.isOngoing { return lhs.isOngoing }
            if lhs.isPast != rhs.isPast { return !lhs.isPast }
            return lhs.startDate < rhs.startDate
        }

        // Unscheduled tasks due today (or top inbox tasks when none are due today)
        let scheduledTaskIds = Set(todayBlocks.map(\.taskId))
        let dueTodayTasks = tasks.filter { task in
            !scheduledTaskIds.contains(task.id)
                && (task.dueDate.map { calendar.isDate($0, inSameDayAs: day.start) } ?? false)
        }
        let candidateTasks = dueTodayTasks.isEmpty
            ? tasks.filter { $0.isUnscheduled && !$0.isCompleted }
            : dueTodayTasks

        let taskRows: [DesktopStickyTaskRow] = candidateTasks
            .sorted { lhs, rhs in
                if lhs.isCompleted != rhs.isCompleted { return !lhs.isCompleted }
                return lhs.sortOrder < rhs.sortOrder
            }
            .prefix(5)
            .map { task in
                DesktopStickyTaskRow(
                    id: task.id,
                    title: task.title,
                    colorHex: colorMap[task.listId] ?? "#6B7280",
                    isCompleted: task.isCompleted,
                    isRecurring: task.recurrenceRule != nil
                )
            }

        let completedCount = todayBlocks.filter(\.isCompleted).count + dueTodayTasks.filter(\.isCompleted).count
        let totalCount = todayBlocks.count + dueTodayTasks.count
        let activeItemProgress: Double = {
            guard let ongoing = sortedTimeline.first(where: { $0.isOngoing && !$0.isCompleted }) else { return 0 }
            let span = ongoing.endDate.timeIntervalSince(ongoing.startDate)
            guard span > 0 else { return 0 }
            return min(1, max(0, now.timeIntervalSince(ongoing.startDate) / span))
        }()

        return BaseSnapshot(
            dateHeading: dateHeading,
            lunarSubtitle: lunarSubtitle,
            todayFocusSeconds: todayFocusSeconds,
            dailyGoalMinutes: dailyGoalMinutes,
            timelineRows: Array(sortedTimeline.prefix(6)),
            taskRows: taskRows,
            completedTodayCount: completedCount,
            totalTodayCount: totalCount,
            activeItemProgress: activeItemProgress
        )
    }
}
