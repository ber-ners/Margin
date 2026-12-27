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

private final class EmptyFocusStore: FocusStoring {
    var sessions: Observable<[FocusSession]> { .just([]) }
    func allSessions() throws -> [FocusSession] { [] }
    func sessions(from start: Date, to end: Date) throws -> [FocusSession] { [] }
    @discardableResult func create(_ session: FocusSession) throws -> FocusSession { session }
    func update(_ session: FocusSession) throws {}
    func delete(id: UUID) throws {}
}

@Suite("Workspace & Time-Blocking")
struct WorkspaceViewModelTests {

    private func makeTestContext(scheduler: SchedulerType = MainScheduler.instance) -> (
        provider: InMemoryWorkspaceDataProvider,
        dateProvider: MockDateProvider,
        viewModel: WorkspaceViewModel
    ) {
        let calendar = Calendar(identifier: .gregorian).with(timeZone: .utc)
        var comps = DateComponents(year: 2026, month: 12, day: 15, hour: 10, minute: 30)
        comps.timeZone = TimeZone(secondsFromGMT: 0)
        let now = calendar.date(from: comps)!

        let dateProvider = MockDateProvider(calendar: calendar, now: now)
        let provider = InMemoryWorkspaceDataProvider()
        let viewModel = WorkspaceViewModel(
            dataProvider: provider,
            dateProvider: dateProvider,
            undoManager: UndoManager(),
            scheduler: scheduler
        )
        return (provider, dateProvider, viewModel)
    }

    @Test @MainActor func searchLimitsMatchesAcrossTasksAndBlocksInProviderOrder() throws {
        let (provider, dates, vm) = makeTestContext(scheduler: ConcurrentMainScheduler.instance)
        let tasks = try (1...29).map { try provider.tryCreateTask(title: "Plan \($0)", listId: nil, dueDate: nil) }
        for task in tasks.prefix(2) {
            _ = try provider.tryCreateTimeBlock(taskId: task.id, startDate: dates.now, endDate: dates.now + 1800)
        }
        _ = try provider.tryCreateTask(title: "Other", listId: nil, dueDate: nil)
        var matches: [WorkspaceViewModel.SearchResult] = []
        let token = vm.searchResults.subscribe(onNext: { matches = $0 })
        defer { token.dispose() }
        vm.searchQuery.onNext("  PLAN ")
        let current = try #require(provider.tasks.take(1).lastValue())
        let blocks = try #require(provider.timeBlocks.take(1).lastValue())
        let first = try #require(blocks.first)
        #expect(matches == current.dropFirst().map(WorkspaceViewModel.SearchResult.task) + [.calendarItem(.timeBlock(first))])
    }

    @Test @MainActor func pinnedListsKeepTheirOrderAndDoNotChangeCalendars() throws {
        let (_, dates, _) = makeTestContext()
        let database = try LocalDatabase(path: ":memory:")
        let store = try LocalWorkspaceStore(database: database, now: { dates.now })
        let adapter = LocalWorkspaceDataAdapter(store: store, scheduler: ConcurrentMainScheduler.instance)
        let vm = WorkspaceViewModel(dataProvider: adapter, dateProvider: dates)
        let calendars = try store.collectionSnapshot().filter { $0.kind == .calendar }
        func snapshot() throws -> [WorkspaceListItem] {
            try #require(adapter.lists.take(1).lastValue())
        }

        let initial = try snapshot()
        try #require(initial.count == 3)
        let ids = initial.map(\.id)
        try vm.moveList(id: ids[2], to: nil, in: initial)
        let pinned = try snapshot()
        #expect(pinned.map(\.id) == [ids[2], ids[0], ids[1]])
        #expect(pinned.first?.isPinned == true)
        try vm.moveList(id: ids[1], to: 0, in: pinned)
        #expect(try snapshot() == pinned)
        try vm.moveList(id: ids[0], to: 3, in: pinned)
        let reopened = try LocalWorkspaceStore(database: database, now: { dates.now })
        let lists = try reopened.collectionSnapshot().filter { $0.kind == .taskList }
        #expect(lists.map(\.id) == [ids[2], ids[1], ids[0]])
        #expect(lists.first?.isPinned == true)
        #expect(try reopened.collectionSnapshot().filter { $0.kind == .calendar } == calendars)
        try vm.moveList(id: ids[2], to: nil, in: snapshot())
        #expect(try snapshot().allSatisfy { !$0.isPinned })
    }

    @Test func marginThemeColorTokensAndContrastFallback() {
        let baseDark = MarginTheme.canvasBackground(isDark: true)
        #expect(baseDark.usingColorSpace(.sRGB)?.redComponent ?? 0 > 0.13)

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

        #expect(MarginTheme.glassBlurAlpha(-5) == 0)
        #expect(MarginTheme.glassBlurAlpha(0) == 0)
        #expect(abs(MarginTheme.glassBlurAlpha(40) - 0.40) < 0.001)
        #expect(MarginTheme.glassBlurAlpha(120) == 1)
        #expect(abs(MarginTheme.canvasGlassTint(isDark: true, opacity: 25).alphaComponent - 0.25) < 0.001)
    }

    @Test @MainActor func completedBucketRetainsSessionsAndSupportsReopening() throws {
        // This test reads each emission synchronously on the main actor.
        let (_, dates, vm) = makeTestContext(scheduler: ConcurrentMainScheduler.instance)
        let bag = DisposeBag()
        var rows: [WorkspaceTaskSchedule] = []
        var counts: WorkspaceBucketCounts?
        vm.sidebarSchedules.subscribe(onNext: { rows = $0 }).disposed(by: bag)
        vm.bucketCounts.subscribe(onNext: { counts = $0 }).disposed(by: bag)
        let task = try #require(vm.quickCaptureTask(title: "Review"))
        let block = try #require(vm.scheduleTask(taskId: task.id, startDate: dates.now, duration: 3600))
        vm.selectedBucket.onNext(.scheduled)
        #expect(rows.map { $0.task.id } == [task.id])
        vm.toggleSessionCompleted(block)
        #expect(rows.isEmpty)
        #expect(counts?.completed == 1)
        #expect(counts?.scheduled == 0)
        vm.selectedBucket.onNext(.completed)
        #expect(rows.first?.sessions.first?.id == block.id)
        #expect(rows.first?.task.isCompleted == true)
        vm.selectedListFilterId.onNext(UUID())
        #expect(rows.isEmpty)
        vm.selectedListFilterId.onNext(nil)
        vm.toggleTaskCompleted(id: task.id, isCompleted: false)
        #expect(rows.isEmpty)
        #expect(counts?.completed == 0)
        vm.selectedBucket.onNext(.scheduled)
        #expect(rows.first?.sessions.first?.id == block.id)
    }

    @Test @MainActor func narrowTimelineLabelsClearTheCompletionCircle() throws {
        let (_, dates, vm) = makeTestContext()
        let task = try #require(vm.quickCaptureTask(title: "Review"))
        let block = try #require(vm.scheduleTask(taskId: task.id, startDate: dates.now))
        let item = WorkspaceCalendarItem.timeBlock(block)
        let canvas = TimelineCanvasView(frame: .zero)
        func card(_ width: CGFloat, height: CGFloat = 28) -> CGRect {
            CGRect(x: 100, y: 100, width: width, height: height)
        }

        #expect(!canvas.showsCompletion(item: item, rect: card(63)))
        #expect(canvas.showsCompletion(item: item, rect: card(64)))
        canvas.hoveredItemId = item.id
        #expect(!canvas.showsCompletion(item: item, rect: card(43)))
        #expect(canvas.showsCompletion(item: item, rect: card(44)))
        #expect(!canvas.showsCompletion(item: item, rect: card(64, height: 25)))

        let compact = card(64)
        let circle = canvas.completionHitRect(for: compact)
        let compactTime = TimelineCanvasView.twoLineTimeRect(
            in: compact, top: compact.minY + 14, height: 12, completionRect: circle
        )
        #expect(compactTime.minX > circle.maxX)
        #expect(compact.maxX - compactTime.maxX == 4)
        #expect(!compactTime.intersects(circle))

        let tall = card(64, height: 44)
        let tallTime = TimelineCanvasView.twoLineTimeRect(
            in: tall, top: tall.minY + 22, height: 14, completionRect: canvas.completionHitRect(for: tall)
        )
        #expect(tallTime.minX == tall.minX + 9)
    }

    @Test @MainActor func eventPickersSaveTheChosenCalendarAndKeepAnExistingReminder() throws {
        let (_, dates, _) = makeTestContext()
        let store = try LocalWorkspaceStore(database: LocalDatabase(path: ":memory:"), now: { dates.now })
        let other = try store.createCollection(kind: .calendar, title: "Research", colorHex: "#4285F4")
        let adapter = LocalWorkspaceDataAdapter(store: store, scheduler: ConcurrentMainScheduler.instance)
        let vm = WorkspaceViewModel(dataProvider: adapter, dateProvider: dates, scheduler: ConcurrentMainScheduler.instance)
        let lists = try #require(vm.lists.take(1).lastValue())
        let calendars = try #require(vm.eventCalendars.take(1).lastValue())
        func controls(_ view: NSView) -> [NSView] {
            [view] + view.subviews.flatMap { controls($0) }
        }
        vm.selectedListFilterId.onNext(lists.first?.id)
        let create = QuickRangeCreatePopoverViewController(
            start: dates.now, end: dates.now + 1800, lists: lists, eventCalendars: calendars, calendar: dates.calendar
        ) { title, id, asTask, _ in
            #expect(!asTask)
            vm.createStandaloneEvent(title: title, listId: id, startDate: dates.now, endDate: dates.now + 1800, alertOffset: -600)
        }
        let elements = controls(create.view)
        let picker = try #require(elements.compactMap { $0 as? NSPopUpButton }.first { $0.itemTitles.contains(other.title) })
        let buttons = elements.compactMap { $0 as? NSButton }
        let toggle = try #require(buttons.first { $0.title == Strings.Workspace.saveAsTask })
        toggle.performClick(nil)
        #expect(picker.itemTitles == lists.map(\.title))
        toggle.performClick(nil)
        #expect(picker.itemTitles == calendars.map(\.title))
        picker.selectItem(withTitle: other.title)
        let field = try #require(elements.compactMap { $0 as? NSTextField }.first { $0.isEditable })
        field.stringValue = "Event"
        try #require(buttons.first { $0.title == Strings.Workspace.create }).performClick(nil)
        let event = try #require(try store.all(LocalEvent.self).first)
        #expect(event.collectionId == other.id)
        #expect(try vm.selectedListFilterId.value() == nil)
        let item = try #require(adapter.calendarItem(id: "ev:\(event.id.uuidString)"))
        let inspector = CalendarItemInspectorViewController(
            item: item, files: [], lists: calendars, calendar: dates.calendar,
            onSave: { title, id, start, end, notes, offset, files in
                try vm.updateCalendarItemDetails(item, title: title, listId: id, startDate: start, endDate: end,
                                                 notes: notes, alertOffset: offset, files: files)
            }, onDelete: {}
        )
        let fields = controls(inspector.view)
        let title = try #require(fields.compactMap { $0 as? NSTextField }.first { $0.stringValue == "Event" })
        title.stringValue = "Edited"
        let save = try #require(fields.compactMap { $0 as? NSButton }.first { $0.title == Strings.Workspace.save })
        save.performClick(nil)
        let saved = try store.record(LocalEvent.self, event.id)
        #expect(saved.title == "Edited")
        #expect(saved.alertOffset == -600)
        #expect(saved.collectionId == other.id)
    }

    @Test @MainActor func quickRangePickersAreCompactAlignedAndBoundedByThePopover() throws {
        let (_, dates, _) = makeTestContext()
        func subviews(of view: NSView) -> [NSView] {
            view.subviews + view.subviews.flatMap { subviews(of: $0) }
        }
        func pickerWidth(listTitle: String) throws -> CGFloat {
            let list = WorkspaceListItem(
                id: UUID(), title: listTitle, colorHex: "#4285f4", sortOrder: 0, isDefault: true
            )
            let controller = QuickRangeCreatePopoverViewController(
                start: dates.now, end: dates.now.addingTimeInterval(1800), lists: [list], eventCalendars: [list],
                calendar: dates.calendar
            ) { _, _, _, _ in }
            let view = controller.view
            view.layoutSubtreeIfNeeded()
            let pickers = subviews(of: view).compactMap { $0 as? NSPopUpButton }
            try #require(pickers.count == 2)
            #expect(pickers[0].titleOfSelectedItem == listTitle)
            let a = pickers[0].convert(pickers[0].bounds, to: view)
            let b = pickers[1].convert(pickers[1].bounds, to: view)
            #expect(abs(a.width - b.width) < 0.5)
            #expect(abs(a.minX - b.minX) < 0.5)
            #expect(abs(a.minX - 14) < 0.5)
            #expect(a.width >= 112 && a.maxX <= view.bounds.maxX - 14 + 0.5)
            return a.width
        }

        let compact = try pickerWidth(listTitle: "Lab")
        let long = try pickerWidth(listTitle: "Afternoon reading and laboratory notes for the whole semester")
        #expect(compact < long)
    }

    @MainActor private func mouse(_ type: NSEvent.EventType, on canvas: TimelineCanvasView,
                                  at point: NSPoint, flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        let window = try #require(canvas.window)
        return try #require(NSEvent.mouseEvent(
            with: type, location: canvas.convert(point, to: nil), modifierFlags: flags,
            timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1,
            clickCount: 1, pressure: 1
        ))
    }

    @Test @MainActor func completionClickImmediatelyUpdatesBothDaysAndCanReverseBeforeRefresh() throws {
        let (_, dates, _) = makeTestContext()
        let database = try LocalDatabase(path: ":memory:")
        let store = try LocalWorkspaceStore(database: database, now: { dates.now })
        let task = try store.createTask(title: "Overnight")
        let start = Date.make(year: 2026, month: 12, day: 15, hour: 23, timeZone: .utc)
        let next = Date.make(year: 2026, month: 12, day: 16, timeZone: .utc)
        let end = Date.make(year: 2026, month: 12, day: 16, hour: 1, timeZone: .utc)
        let block = try store.createTimeBlock(taskId: task.id, startDate: start, endDate: end)
        let adapter = LocalWorkspaceDataAdapter(store: store, scheduler: ConcurrentMainScheduler.instance)
        let vm = WorkspaceViewModel(dataProvider: adapter, dateProvider: dates, scheduler: ConcurrentMainScheduler.instance)
        let canvas = TimelineCanvasView(frame: CGRect(x: 0, y: 0, width: 464, height: 1440))
        let window = NSWindow(contentRect: canvas.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = canvas
        canvas.configure(days: [dates.now, next], items: [.timeBlock(try #require(adapter.timeBlock(id: block.id)))],
                         calendar: dates.calendar, weights: [1, 1])
        canvas.onToggleCompletion = vm.toggleCalendarItemCompletion
        let frames = canvas.displayedFrames
        let segments = frames.values.sorted { $0.minX < $1.minX }
        try #require(segments.count == 2)
        func click(_ frame: CGRect) throws {
            let circle = canvas.completionHitRect(for: frame)
            let point = NSPoint(x: circle.midX, y: circle.midY)
            canvas.mouseMoved(with: try mouse(.mouseMoved, on: canvas, at: point))
            #expect(canvas.hoverCardActiveKey == nil)
            canvas.mouseDown(with: try mouse(.leftMouseDown, on: canvas, at: point))
            canvas.mouseUp(with: try mouse(.leftMouseUp, on: canvas, at: point))
        }

        try click(segments[0])
        #expect(canvas.renderedItems.values.allSatisfy { $0.isCompleted })
        #expect(try store.record(LocalTask.self, task.id).isCompleted)
        try click(segments[1])
        #expect(canvas.renderedItems.values.allSatisfy { !$0.isCompleted })
        #expect(try store.record(LocalTimeBlock.self, block.id).isCompleted == false)
        #expect(try store.record(LocalTask.self, task.id).completedAt == nil)
        #expect(canvas.displayedFrames == frames)
        #expect(!canvas.motionRunner.isAnimating(canvas.reflowKey))

        try database.execute("CREATE TRIGGER fail_parent BEFORE UPDATE ON tasks BEGIN SELECT RAISE(ABORT, 'rollback'); END")
        var errors = 0
        let token = vm.persistenceErrors.subscribe(onNext: { _ in errors += 1 })
        defer { token.dispose() }
        try click(segments[0])
        #expect(errors == 1)
        #expect(canvas.renderedItems.values.allSatisfy { !$0.isCompleted })
        #expect(try store.record(LocalTimeBlock.self, block.id).isCompleted == false)
    }

    @Test @MainActor func overnightDragKeepsTheGrabbedSegmentAndDuration() throws {
        let (_, dates, vm) = makeTestContext()
        let task = try #require(vm.quickCaptureTask(title: "Review"))
        let start = Date.make(year: 2026, month: 12, day: 15, hour: 23, timeZone: .utc)
        let next = Date.make(year: 2026, month: 12, day: 16, timeZone: .utc)
        let block = try #require(vm.scheduleTask(taskId: task.id, startDate: start, duration: 7200))
        let canvas = TimelineCanvasView(frame: CGRect(x: 0, y: 0, width: 464, height: 1440))
        let window = NSWindow(contentRect: canvas.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = canvas
        canvas.configure(days: [start, next], items: [.timeBlock(block)], calendar: dates.calendar, weights: [1, 1])
        let first = try #require(canvas.displayedFrames.values.first { $0.minX < 264 })
        #expect(first.maxY == 1439)
        let point = NSPoint(x: 350, y: 2)
        canvas.mouseDown(with: try mouse(.leftMouseDown, on: canvas, at: point))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, on: canvas, at: NSPoint(x: 350, y: 32)))
        let preview = try #require(canvas.dragPreview)
        #expect(preview.startDate == Date.make(year: 2026, month: 12, day: 15, hour: 23, minute: 30, timeZone: .utc))
        #expect(preview.endDate == Date.make(year: 2026, month: 12, day: 16, hour: 1, minute: 30, timeZone: .utc))
        canvas.cancelOperation(nil)
        #expect(canvas.dragPreview == nil)
    }

    @Test @MainActor func invalidReleaseCancelsAndLateOptionCopiesWithoutReusingSourceID() throws {
        let (_, dates, vm) = makeTestContext()
        let task = try #require(vm.quickCaptureTask(title: "Review"))
        let block = try #require(vm.scheduleTask(taskId: task.id, startDate: dates.now))
        let canvas = TimelineCanvasView(frame: CGRect(x: 0, y: 0, width: 300, height: 1440))
        let window = NSWindow(contentRect: canvas.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = canvas
        canvas.configure(days: [dates.now], items: [.timeBlock(block)], calendar: dates.calendar, weights: [1])
        var copies = [WorkspaceTimeBlockItem]()
        canvas.onScheduleTasks = { plan in
            copies = plan
            return plan.compactMap { vm.scheduleTask(taskId: $0.taskId, startDate: $0.startDate) }
        }
        var moves = 0
        canvas.onMoveOrResizeItem = { _, _, _ in moves += 1 }
        let start = NSPoint(x: 150, y: 660)
        let target = NSPoint(x: 150, y: 690)
        func drag() throws {
            canvas.mouseDown(with: try mouse(.leftMouseDown, on: canvas, at: start))
            canvas.mouseDragged(with: try mouse(.leftMouseDragged, on: canvas, at: target))
            #expect(canvas.dragPreview != nil)
        }
        try drag()
        canvas.mouseUp(with: try mouse(.leftMouseUp, on: canvas, at: NSPoint(x: 301, y: 690)))
        #expect(moves == 0)
        #expect(canvas.dragPreview == nil)
        try drag()
        canvas.mouseUp(with: try mouse(.leftMouseUp, on: canvas, at: target, flags: .option))
        #expect(moves == 0)
        #expect(copies.count == 1)
        #expect(copies.first?.id != block.id)
        #expect(copies.first?.taskId == task.id)
    }

    @Test @MainActor func movingWithinOneDayClampsToTargetDayButResizingCanReachMidnight() throws {
        let (_, dates, vm) = makeTestContext()
        let task = try #require(vm.quickCaptureTask(title: "Review"))
        let block = try #require(vm.scheduleTask(taskId: task.id, startDate: dates.now, duration: 3600))
        let canvas = TimelineCanvasView(frame: CGRect(x: 0, y: 0, width: 464, height: 1440))
        let window = NSWindow(contentRect: canvas.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = canvas
        let next = Date.make(year: 2026, month: 12, day: 16, timeZone: .utc)
        let end = Date.make(year: 2026, month: 12, day: 17, timeZone: .utc)
        canvas.configure(days: [dates.now, next], items: [.timeBlock(block)], calendar: dates.calendar, weights: [1, 1])
        canvas.mouseDown(with: try mouse(.leftMouseDown, on: canvas, at: NSPoint(x: 150, y: 660)))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, on: canvas, at: NSPoint(x: 150, y: 661)))
        #expect(canvas.dragPreview == nil)
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, on: canvas, at: NSPoint(x: 350, y: 1)))
        #expect(canvas.dragPreview?.startDate == next)
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, on: canvas, at: NSPoint(x: 350, y: 1439)))
        #expect(canvas.dragPreview?.endDate == end)
        canvas.cancelOperation(nil)
        canvas.mouseDown(with: try mouse(.leftMouseDown, on: canvas, at: NSPoint(x: 150, y: 688)))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, on: canvas, at: NSPoint(x: 150, y: 1439)))
        #expect(canvas.dragPreview?.startDate == dates.now)
        #expect(canvas.dragPreview?.endDate == next)
    }

    @Test func midnightIsAnEndBoundaryAndNotAStartSlot() {
        #expect(TimelineLayout.endMinutes(forY: 1439, snap: .fifteenMinutes) == 1440)
        #expect(TimelineLayout.snappedMinutes(forY: 1440, snap: .zero) == 1439)
        #expect(TimelineLayout.snappedMinutes(forY: 1439, snap: .fifteenMinutes) == 1425)
    }

    @Test @MainActor func midnightTransitionKeepsTomorrowOutOfToday() throws {
        let (_, dates, vm) = makeTestContext(scheduler: ConcurrentMainScheduler.instance)
        let zone = try #require(TimeZone(identifier: "America/Sao_Paulo"))
        dates.m_calendar.timeZone = zone
        dates.now = Date.make(year: 2018, month: 11, day: 4, hour: 12, timeZone: zone)
        let bag = DisposeBag()
        var counts: WorkspaceBucketCounts?
        var rows: [WorkspaceTaskSchedule] = []
        vm.bucketCounts.subscribe(onNext: { counts = $0 }).disposed(by: bag)
        vm.sidebarSchedules.subscribe(onNext: { rows = $0 }).disposed(by: bag)
        dates.notifyCalendarUpdated()
        let task = try #require(vm.quickCaptureTask(title: "Tomorrow"))
        let start = Date.make(year: 2018, month: 11, day: 5, minute: 30, timeZone: zone)
        _ = try #require(vm.scheduleTask(taskId: task.id, startDate: start))
        vm.selectedBucket.onNext(.today)
        #expect(rows.isEmpty)
        #expect(counts?.today == 0)
        #expect(counts?.scheduled == 1)

        let days = WorkspaceViewModel.computeVisibleDates(
            focus: dates.now, mode: .week, includeWeekend: false, calendar: dates.calendar
        )
        let first = try #require(days.first)
        #expect(days.dropFirst().first == dates.calendar.startOfDay(for: start))
        #expect(TimelineLayout.yOffset(for: dates.now, dayStart: first, calendar: dates.calendar) == 720)
    }

    @Test func timelineSlotsFollowWallTimeOnBothClockChanges() throws {
        let zone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let calendar = Calendar.gregorian.with(timeZone: zone)
        for (month, day) in [(3, 8), (11, 1)] {
            let start = Date.make(year: 2026, month: month, day: day, timeZone: zone)
            let morning = TimelineLayout.date(day: start, minutes: 540, calendar: calendar)
            #expect(morning == Date.make(year: 2026, month: month, day: day, hour: 9, timeZone: zone))
            #expect(TimelineLayout.yOffset(for: morning, dayStart: start, calendar: calendar) == 540)
            let end = TimelineLayout.date(day: start, minutes: 1440, calendar: calendar)
            #expect(end == Date.make(year: 2026, month: month, day: day + 1, timeZone: zone))
        }
    }

    @Test @MainActor func dayRolloverRefreshesTodayWithoutMovingTheCalendar() {
        let (_, dates, vm) = makeTestContext(scheduler: ConcurrentMainScheduler.instance)
        var frames: [WorkspaceViewModel.CalendarPresentation] = []
        let token = vm.calendarPresentation.subscribe(onNext: { frames.append($0) })
        defer { token.dispose() }
        dates.add(1, .day)
        dates.notifyCalendarUpdated()
        #expect(frames.map(\.today) == [Date.make(year: 2026, month: 12, day: 15),
                                        Date.make(year: 2026, month: 12, day: 16)])
        #expect(frames.first?.dates == frames.last?.dates)
    }

    @Test @MainActor func closingColumnsKeepTheLatestCompletion() throws {
        let (_, dates, vm) = makeTestContext(scheduler: ConcurrentMainScheduler.instance)
        let task = try #require(vm.quickCaptureTask(title: "Plan"))
        let block = try #require(vm.scheduleTask(taskId: task.id, startDate: dates.now))
        let canvas = TimelineCanvasView(frame: NSRect(x: 0, y: 0, width: 800, height: 1440))
        let today = dates.calendar.startOfDay(for: dates.now)
        let yesterday = Date.make(year: 2026, month: 12, day: 14)
        canvas.configure(days: [yesterday, today], items: [.timeBlock(block)], calendar: dates.calendar, weights: [1, 1])
        canvas.interpolateColumns([0, 1])
        canvas.displayCompletion(true, for: block.id)
        canvas.finishColumnTransition(days: [today], weights: [1])
        let hit = try #require(canvas.hitTestItem(at: NSPoint(x: 300, y: 640)))
        guard case .timeBlock(let current) = hit.item else { Issue.record("Expected a time block"); return }
        #expect(current.isCompleted)
        #expect(hit.dayIndex == 0)
    }

    @Test @MainActor func workspaceFillsResizedWindowAndRestoresItsInitialSize() throws {
        let (provider, dates, vm) = makeTestContext(scheduler: ConcurrentMainScheduler.instance)
        let analytics = TimeAnalyticsService(focusStore: EmptyFocusStore(), dataProvider: provider, dateProvider: dates)
        let controller = WorkspaceWindowController(viewModel: vm, analyticsProvider: analytics, frameAutosaveName: nil)
        let window = try #require(controller.window)
        let root = try #require(window.contentView)
        let split = try #require(root.subviews.compactMap { $0 as? NSSplitView }.first)
        let scroll = try #require(controller.onboardingTimelineView as? NSScrollView)
        #expect(window.styleMask.contains(.resizable))
        #expect(window.collectionBehavior.contains(.fullScreenPrimary))
        window.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        // Start at a user-selected size so even a short display can restore
        // the same window after AppKit constrains the larger frames below.
        window.setContentSize(NSSize(width: 960, height: 640))
        root.layoutSubtreeIfNeeded()
        let original = window.contentRect(forFrameRect: window.frame).size
        #expect(original.width == 960)
        #expect(root.frame.size == original)
        for size in [WorkspaceSplitViewController.initialSize, NSSize(width: 1430, height: 820),
                     NSSize(width: 1920, height: 1080), original] {
            window.setContentSize(size)
            root.layoutSubtreeIfNeeded()
            // Windowed mode can cap the height to the current monitor's visible frame.
            let actual = window.contentRect(forFrameRect: window.frame).size
            #expect(abs(actual.width - size.width) < 1)
            #expect(root.frame.size == actual)
            #expect(split.frame == root.bounds)
            #expect(scroll.documentView?.frame.width == scroll.contentView.bounds.width)
            #expect(scroll.frame.width >= actual.width - 341)
            #expect(scroll.frame.height >= actual.height - 180)
        }
        #expect(root.frame.size == original)
        withExtendedLifetime(controller) {}
    }

    @Test @MainActor func analyticsVisibilityOnlyNotifiesAfterTheRealPaneIsShown() throws {
        let (provider, dates, vm) = makeTestContext(scheduler: ConcurrentMainScheduler.instance)
        let analytics = TimeAnalyticsService(focusStore: EmptyFocusStore(), dataProvider: provider, dateProvider: dates)
        let split = WorkspaceSplitViewController(viewModel: vm, analyticsProvider: analytics)
        _ = split.view
        var visibility: [Bool] = []
        split.onAnalyticsVisibilityChanged = { visible in
            if visible {
                #expect(split.onboardingAnalyticsView?.isHidden == false)
                #expect(split.onboardingAnalyticsView?.alphaValue == 1)
            }
            visibility.append(visible)
        }
        split.showAnalytics(period: .day)
        #expect(visibility == [true])
        split.showCalendar()
        #expect(visibility == [true, false])
    }

    @Test @MainActor func deleteRequiresAVisibleCalendarSelection() throws {
        let (_, dates, vm) = makeTestContext(scheduler: ConcurrentMainScheduler.instance)
        let task = try #require(vm.quickCaptureTask(title: "Keep"))
        let block = try #require(vm.scheduleTask(taskId: task.id, startDate: dates.now))
        let id = WorkspaceCalendarItem.timeBlock(block).id
        let controller = WorkspaceCalendarViewController(viewModel: vm)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 640),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = controller.view
        window.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        controller.view.layoutSubtreeIfNeeded()
        let scroll = try #require(controller.onboardingTimelineView as? NSScrollView)
        let canvas = try #require(scroll.documentView as? TimelineCanvasView)
        let frame = try #require(canvas.frame(forItemId: id))
        canvas.scrollToVisible(frame)
        #expect(controller.canDeleteSelection(id: id))
        controller.setAnalyticsActive(true, animated: false)
        #expect(!controller.canDeleteSelection(id: id))
        controller.setAnalyticsActive(false, animated: false)
        #expect(controller.canDeleteSelection(id: id))
        vm.nextPeriod()
        #expect(!controller.canDeleteSelection(id: id))
        vm.previousPeriod()
        vm.setCalendarMode(.month)
        #expect(!controller.canDeleteSelection(id: id))
    }

    @Test @MainActor func calendarDragToSidebarUnschedulesOnReleaseAndSupportsUndo() throws {
        let (provider, dates, vm) = makeTestContext(scheduler: ConcurrentMainScheduler.instance)
        let task = try #require(vm.quickCaptureTask(title: "Review"))
        let block = try #require(vm.scheduleTask(taskId: task.id, startDate: dates.now, duration: 3600))
        let analytics = TimeAnalyticsService(focusStore: EmptyFocusStore(), dataProvider: provider, dateProvider: dates)
        let split = WorkspaceSplitViewController(viewModel: vm, analyticsProvider: analytics)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 720),
                              styleMask: .borderless, backing: .buffered, defer: false)
        let root = try #require(window.contentView)
        split.view.frame = root.bounds
        root.addSubview(split.view)
        // AppKit dispatches the mouse sequence only to an ordered window.
        window.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        root.layoutSubtreeIfNeeded()
        func descendants(_ view: NSView) -> [NSView] {
            view.subviews + view.subviews.flatMap { descendants($0) }
        }
        let sidebar = split.sidebarViewController.view
        let canvas = try #require(descendants(split.calendarViewController.view).compactMap { $0 as? TimelineCanvasView }.first)
        #expect(canvas.sidebarDropTarget === sidebar)
        let item = WorkspaceCalendarItem.timeBlock(block)
        canvas.configure(days: [dates.now], items: [item], calendar: dates.calendar, weights: [1])
        let source = try #require(canvas.frame(forItemId: item.id))
        canvas.scroll(NSPoint(x: 0, y: source.minY - 120))
        let start = NSPoint(x: source.midX, y: source.midY)
        let ruler = NSPoint(x: TimelineLayout.rulerWidth - 1, y: start.y)
        let inbox = try #require(descendants(sidebar).compactMap { $0 as? SidebarBucketRow }.first { $0.isSelected })
        let target = canvas.convert(NSPoint(x: inbox.bounds.midX, y: inbox.bounds.midY), from: inbox)
        #expect(target.x < 0)
        let hit = root.hitTest(canvas.convert(start, to: root.superview))
        try #require(hit === canvas)
        func begin() throws {
            window.sendEvent(try mouse(.leftMouseDown, on: canvas, at: start))
            window.sendEvent(try mouse(.leftMouseDragged, on: canvas, at: NSPoint(x: start.x, y: start.y + 45)))
            #expect(canvas.frame(forItemId: item.id) != source)
            window.sendEvent(try mouse(.leftMouseDragged, on: canvas, at: ruler))
            #expect(canvas.sidebarPreview.superview === root)
            #expect(canvas.sidebarPreview.image != nil)
            #expect(canvas.dragPreview == nil)
            #expect(canvas.sidebarDragID == item.id)
            #expect(canvas.frame(forItemId: item.id) == source)
            #expect(provider.timeBlock(id: block.id) == block)
        }

        try begin()
        window.sendEvent(try mouse(.leftMouseUp, on: canvas, at: ruler))
        #expect(canvas.sidebarPreview.superview == nil)
        #expect(provider.timeBlock(id: block.id) == block)
        try begin()
        window.sendEvent(try mouse(.leftMouseDragged, on: canvas, at: target))
        #expect(canvas.sidebarPreview.frame.contains(canvas.convert(target, to: root)))
        window.sendEvent(try mouse(.leftMouseDragged, on: canvas, at: NSPoint(x: start.x, y: start.y + 45)))
        #expect(canvas.sidebarPreview.superview == nil)
        #expect(canvas.dragPreview != nil)
        window.sendEvent(try mouse(.leftMouseDragged, on: canvas, at: target))
        canvas.cancelOperation(nil)
        window.sendEvent(try mouse(.leftMouseUp, on: canvas, at: target))
        #expect(provider.timeBlock(id: block.id) == block)
        try begin()
        window.sendEvent(try mouse(.leftMouseDragged, on: canvas, at: target, flags: .option))
        window.sendEvent(try mouse(.leftMouseUp, on: canvas, at: target, flags: .option))
        #expect(provider.timeBlock(id: block.id) == block)
        try begin()
        window.sendEvent(try mouse(.leftMouseDragged, on: canvas, at: target))
        window.sendEvent(try mouse(.leftMouseUp, on: canvas, at: target))
        #expect(canvas.sidebarPreview.superview == nil)
        #expect(canvas.sidebarDragID == nil)
        #expect(provider.timeBlock(id: block.id) == nil)
        let inboxTasks = try #require(vm.sidebarTasks.take(1).lastValue())
        #expect(inboxTasks.first?.id == task.id)
        vm.undoManager.undo()
        #expect(provider.timeBlock(id: block.id) == block)
    }

    @Test @MainActor func linkedLiveFocusHasItsOwnGreenCardFromTheStart() throws {
        let (_, dates, vm) = makeTestContext()
        let task = try #require(vm.quickCaptureTask(title: "Review"))
        let block = try #require(vm.scheduleTask(taskId: task.id, startDate: dates.now, duration: 5400))
        let plan = WorkspaceCalendarItem.timeBlock(block)
        let liveStart = block.startDate.addingTimeInterval(1500)
        var timer = WorkspaceFocusBlockItem(id: UUID(), listId: task.listId, taskId: task.id,
            title: task.title, startDate: liveStart, endDate: liveStart.addingTimeInterval(2), isActive: true, notes: nil)
        let canvas = TimelineCanvasView(frame: CGRect(x: 0, y: 0, width: 240, height: 1440))
        func show(_ items: [WorkspaceCalendarItem]) {
            canvas.configure(days: [dates.now], items: items, calendar: dates.calendar, weights: [1])
        }
        show([plan])
        let full = try #require(canvas.frame(forItemId: plan.id))
        show([plan, .focusSession(timer)])
        let blue = try #require(canvas.frame(forItemId: plan.id))
        let greenItem = WorkspaceCalendarItem.focusSession(timer)
        let green = try #require(canvas.frame(forItemId: greenItem.id))
        let day = dates.calendar.startOfDay(for: liveStart)
        #expect(blue.width < full.width)
        #expect(blue.maxX < green.minX)
        #expect(green.width == blue.width)
        #expect(green.minY == TimelineLayout.yOffset(for: liveStart, dayStart: day, calendar: dates.calendar) + 1)
        #expect(green.height >= 28 && TimelineLayout.showsFocusCardText(green))
        #expect(canvas.hitTestItem(at: .init(x: green.midX, y: green.midY))?.item.id == greenItem.id)
        #expect(canvas.renderedItems.values.filter(\.isActiveFocus).count == 1)

        // Free/unlinked focus uses the same independent right lane when it
        // overlaps a plan, but receives the normal whole width on its own.
        timer.taskId = nil
        show([plan, .focusSession(timer)])
        let freeBlue = try #require(canvas.frame(forItemId: plan.id))
        let freeGreen = try #require(canvas.frame(forItemId: greenItem.id))
        #expect(freeBlue.maxX < freeGreen.minX)
        show([.focusSession(timer)])
        #expect(try #require(canvas.frame(forItemId: greenItem.id)).width == full.width)

        timer.taskId = task.id
        timer.startDate = block.endDate.addingTimeInterval(1800)
        timer.endDate = timer.startDate.addingTimeInterval(1500)
        show([plan, .focusSession(timer)])
        #expect(canvas.frame(forItemId: plan.id) == full)
        #expect(try #require(canvas.frame(forItemId: greenItem.id)).width == full.width)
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

    @Test @MainActor func scheduledRowExpandsInPlaceAndRevealsSessionsAfterRefresh() async throws {
        let (_, dates, vm) = makeTestContext(scheduler: ConcurrentMainScheduler.instance)
        let task = try #require(vm.quickCaptureTask(title: "111"))
        let nextWeek = try #require(dates.calendar.date(byAdding: .day, value: 9, to: dates.now))
        let plan = try #require(WorkspaceViewModel.sessionPlan(task: task, sessions: [(nextWeek, 45), (dates.now, 25)]))
        let analytics = TimeAnalyticsService(
            focusStore: EmptyFocusStore(),
            dataProvider: vm.dataProvider,
            dateProvider: dates
        )
        let split = WorkspaceSplitViewController(viewModel: vm, analyticsProvider: analytics)
        split.view.setFrameSize(NSSize(width: 1100, height: 700))
        split.view.layoutSubtreeIfNeeded()
        let sidebar = split.sidebarViewController
        let calendar = split.calendarViewController.view
        calendar.setFrameSize(NSSize(width: 840, height: 700))
        calendar.layoutSubtreeIfNeeded()
        func descendants(_ view: NSView) -> [NSView] {
            view.subviews + view.subviews.flatMap { descendants($0) }
        }
        let timeline = try #require(descendants(calendar).compactMap { $0 as? NSScrollView }.first)
        #expect(timeline.frame.width == calendar.bounds.width)

        // Row expansion is driven by an async motion timer / Rx stream, and
        // NSTableView caches row heights until it lays out. Force layout each
        // turn so the assertion observes the recomputed height on every runner
        // (CI may run with Reduce Motion, which applies the final height at once).
        let table = try #require(descendants(sidebar.view).compactMap { $0 as? NSTableView }.first)
        func settle() {
            table.layoutSubtreeIfNeeded()
            sidebar.view.layoutSubtreeIfNeeded()
        }
        func drainRunLoop(_ deadline: Date) {
            RunLoop.current.run(until: deadline)
        }
        func waitUntil(_ condition: () -> Bool) async {
            for _ in 0..<150 where !condition() {
                settle()
                drainRunLoop(Date().addingTimeInterval(0.02))
                await Task.yield()
            }
            settle()
        }

        // Read the row height from the delegate rather than NSTableView's cached
        // rect(ofRow:), which is not reliably recomputed for an off-window table
        // (CI runners reproduce this consistently).
        func rowHeight() -> CGFloat {
            table.delegate?.tableView?(table, heightOfRow: 0) ?? 0
        }

        vm.selectedBucket.onNext(.scheduled)
        #expect(vm.scheduleTasks(plan))
        await waitUntil { table.numberOfRows == 1 }
        let collapsed = rowHeight()
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        #expect(table.selectedRow == 0)
        #expect(table.sendAction(table.action, to: table.target))
        await waitUntil { rowHeight() > collapsed + 1 }
        #expect(rowHeight() > collapsed + 1)
        let cell = try #require(table.view(atColumn: 0, row: 0, makeIfNecessary: true))
        let sessions = descendants(cell).compactMap { $0 as? NSButton }.filter { $0.title.contains("–") }
        #expect(sessions.count == 2)
        let later = try #require(sessions.first { $0.tag == 1 })
        later.performClick(nil)
        let focus = try vm.focusDate.value()
        #expect(dates.calendar.isDate(focus, inSameDayAs: nextWeek))
        vm.selectedBucket.onNext(.inbox)
        await waitUntil { table.numberOfRows == 0 }
        #expect(table.numberOfRows == 0)
        vm.selectedBucket.onNext(.scheduled)
        await waitUntil { table.numberOfRows == 1 && rowHeight() > collapsed + 1 }
        #expect(rowHeight() > collapsed + 1)
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        #expect(table.sendAction(table.action, to: table.target))
        await waitUntil { abs(rowHeight() - collapsed) <= 1 }
        #expect(abs(rowHeight() - collapsed) <= 1)
    }

    @Test func sidebarGroupsAcrossWeeksWithoutMixingIdenticalTitles() throws {
        let (_, dates, vm) = makeTestContext()
        var task = try #require(vm.quickCaptureTask(title: "111"))
        var other = try #require(vm.quickCaptureTask(title: "111"))
        other.listId = UUID()
        let nextWeek = try #require(dates.calendar.date(byAdding: .day, value: 9, to: dates.now))
        let plan = try #require(WorkspaceViewModel.sessionPlan(task: task, sessions: [(nextWeek, 45), (dates.now, 25)]))
        task.scheduledBlockCount = 2
        other.dueDate = dates.now
        let groups = WorkspaceTaskSchedule.group(tasks: [task, other], blocks: plan)
        #expect(groups.count == 2)
        let scheduled = try #require(groups.first { $0.task.id == task.id })
        #expect(scheduled.sessions.map(\.startDate) == [dates.now, nextWeek])
        #expect(groups.first { $0.task.id == other.id }?.sessions.isEmpty == true)
        other.isCompleted = true
        func filtered(_ showCompleted: Bool) -> [WorkspaceTaskItem] {
            WorkspaceViewModel.filterAndSortSidebarTasks(
                tasks: [task, other], blocks: plan, bucket: .scheduled, listFilterId: other.listId,
                showCompleted: showCompleted, now: dates.now, calendar: dates.calendar
            )
        }
        #expect(filtered(false).isEmpty)
        #expect(filtered(true).map(\.id) == [other.id])
    }

    @Test func oneTaskAcrossSeparateDaysSupportsIndependentRemovalAndUndo() throws {
        let (provider, dates, vm) = makeTestContext()
        let task = try #require(vm.quickCaptureTask(title: "Review"))
        let first = dates.now
        let later = try #require(dates.calendar.date(byAdding: .day, value: 3, to: first))
        let plan = try #require(WorkspaceViewModel.sessionPlan(task: task, sessions: [(first, 25), (later, 90)]))
        #expect(vm.scheduleTasks(plan))
        let tasks = try #require(provider.tasks.take(1).lastValue())
        #expect(tasks.map(\.id) == [task.id])
        #expect(tasks.first?.scheduledBlockCount == 2)
        #expect(tasks.first?.scheduledDuration == 6900)
        let blocks = try #require(provider.timeBlocks.take(1).lastValue())
        #expect(blocks.map(\.startDate) == [first, later])
        #expect(blocks.allSatisfy { $0.taskId == task.id })
        let early = try #require(blocks.first)
        vm.unscheduleTimeBlock(blockId: early.id)
        let remaining = try #require(provider.timeBlocks.take(1).lastValue())
        #expect(remaining.map(\.startDate) == [later])
        vm.undoManager.undo()
        let restored = try #require(provider.timeBlocks.take(1).lastValue())
        #expect(restored.count == 2)
        vm.undoManager.undo()
        let cleared = try #require(provider.timeBlocks.take(1).lastValue())
        #expect(cleared.isEmpty)
        let inbox = try #require(provider.tasks.take(1).lastValue())
        #expect(inbox.first?.isUnscheduled == true)
    }

    @Test func sessionPlanRejectsDuplicateAndInvalidRows() throws {
        let (_, dates, vm) = makeTestContext()
        let task = try #require(vm.quickCaptureTask(title: "Review"))
        let start = dates.now
        #expect(WorkspaceViewModel.sessionPlan(task: task, sessions: []) == nil)
        #expect(WorkspaceViewModel.sessionPlan(task: task, sessions: [(start, 25), (start, 25)]) == nil)
        #expect(WorkspaceViewModel.sessionPlan(task: task, sessions: [(start, 0)]) == nil)
        #expect(WorkspaceViewModel.sessionPlan(task: task, sessions: [(start, 1441)]) == nil)
    }

    @Test func simultaneousDropKeepsExistingBlocksAndUndoesTogether() throws {
        let (provider, dates, vm) = makeTestContext()
        let a = try #require(vm.quickCaptureTask(title: "A"))
        let b = try #require(vm.quickCaptureTask(title: "B"))
        let existing = try #require(vm.scheduleTask(taskId: a.id, startDate: dates.now))
        let plan = TaskDropOptions().plan(tasks: [a, b, a], start: dates.now, optionPressed: false)
        #expect(plan.map(\.taskId) == [a.id, b.id])
        #expect(plan.allSatisfy { $0.startDate == dates.now && $0.endDate.timeIntervalSince($0.startDate) == 3600 })
        #expect(vm.scheduleTasks(plan))
        let blocks = try #require(provider.timeBlocks.take(1).lastValue())
        #expect(blocks.count == 3)
        vm.undoManager.undo()
        let remaining = try #require(provider.timeBlocks.take(1).lastValue())
        #expect(remaining.map(\.id) == [existing.id])
        vm.undoManager.redo()
        let restored = try #require(provider.timeBlocks.take(1).lastValue())
        #expect(Set(restored.map(\.id)) == Set(blocks.map(\.id)))
    }

    @Test func failedDropRollsBackOnlyNewBlocks() throws {
        let (provider, dates, vm) = makeTestContext()
        let a = try #require(vm.quickCaptureTask(title: "A"))
        let b = try #require(vm.quickCaptureTask(title: "B"))
        let existing = try #require(vm.scheduleTask(taskId: a.id, startDate: dates.now))
        let plan = TaskDropOptions().plan(tasks: [a, b], start: dates.now, optionPressed: false)
        try provider.tryDeleteTask(id: b.id)
        #expect(!vm.scheduleTasks(plan))
        let blocks = try #require(provider.timeBlocks.take(1).lastValue())
        #expect(blocks.map(\.id) == [existing.id])
        vm.undoManager.undo()
        let remaining = try #require(provider.timeBlocks.take(1).lastValue())
        #expect(remaining.isEmpty)
    }

    @Test func optionReversesEitherModeAndShortCardsStaySelectable() throws {
        let (_, dates, vm) = makeTestContext()
        let tasks = try ["A", "B", "C"].map { title in try #require(vm.quickCaptureTask(title: title)) }
        let start = dates.calendar.startOfDay(for: dates.now)
        let options = TaskDropOptions(sequential: true, minutes: 5)
        let series = options.plan(tasks: tasks, start: start, optionPressed: false)
        #expect(series.map { $0.startDate.timeIntervalSince(start) } == [0, 300, 600])
        #expect(options.plan(tasks: tasks, start: start, optionPressed: true).allSatisfy { $0.startDate == start })
        #expect(TaskDropOptions(minutes: 5).plan(tasks: tasks, start: start, optionPressed: true) == series)
        let cards = TimelineLayout.layout(items: series.map(WorkspaceCalendarItem.timeBlock),
                                          days: [start], canvasWidth: 170, calendar: dates.calendar)
        #expect(cards.count == 3)
        for card in cards {
            #expect(card.frame.maxX <= 170)
            #expect(!cards.contains { $0.item.id != card.item.id && $0.frame.intersects(card.frame) })
        }
    }

    @Test @MainActor func droppingOnSelectedRowsPreservesTheInsertionBoundary() throws {
        let (provider, _, vm) = makeTestContext(scheduler: ConcurrentMainScheduler.instance)
        let a = try #require(vm.quickCaptureTask(title: "A"))
        let b = try #require(vm.quickCaptureTask(title: "B"))
        let c = try #require(vm.quickCaptureTask(title: "C"))
        vm.reorderVisibleTasks(movingIds: [c.id], beforeTargetId: c.id)
        vm.reorderVisibleTasks(movingIds: [c.id, b.id], beforeTargetId: b.id)
        let unchanged = try #require(provider.tasks.take(1).lastValue())
        #expect(unchanged.map(\.id) == [c.id, b.id, a.id])
        vm.reorderVisibleTasks(movingIds: [a.id, c.id], beforeTargetId: a.id)
        let moved = try #require(provider.tasks.take(1).lastValue())
        #expect(moved.map(\.id) == [b.id, c.id, a.id])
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

    @Test @MainActor func fiveDayPagingIncludesWeekendsInBothDirections() {
        var calendar = Calendar(identifier: .gregorian).with(timeZone: .utc)
        calendar.timeZone = .utc
        calendar.firstWeekday = 2
        func december(_ day: Int) -> Date { .make(year: 2026, month: 12, day: day) }
        let vm = WorkspaceViewModel(
            dataProvider: InMemoryWorkspaceDataProvider(),
            dateProvider: MockDateProvider(calendar: calendar, now: december(7)),
            scheduler: ConcurrentMainScheduler.instance
        )
        var dates: [Date] = []
        let subscription = vm.calendarPresentation.subscribe(onNext: { dates = $0.dates })
        defer { subscription.dispose() }

        vm.showWeekend.onNext(true)
        vm.toggleWeekend()
        #expect(dates == (7...11).map(december))
        vm.nextPeriod()
        #expect(dates == (12...16).map(december))
        vm.nextPeriod()
        #expect(dates == (17...21).map(december))
        vm.previousPeriod()
        #expect(dates == (12...16).map(december))
        vm.previousPeriod()
        #expect(dates == (7...11).map(december))
        vm.previousPeriod()
        #expect(dates == (2...6).map(december))

        vm.toggleWeekend()
        vm.nextPeriod()
        #expect(dates == (7...13).map(december))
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
        #expect(fiveDays.count == 5)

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

    @Test func sequentialFocusSessionsShareSingleColumnWithoutSqueezingUnrelatedEvents() throws {
        let (_, dateProvider, _) = makeTestContext()
        let cal = dateProvider.calendar
        let day = cal.startOfDay(for: dateProvider.now)
        let listId = UUID()

        func focus(_ title: String, startMin: Int, endMin: Int) -> WorkspaceCalendarItem {
            .focusSession(WorkspaceFocusBlockItem(
                id: UUID(), listId: listId, taskId: nil, title: title,
                startDate: day.addingTimeInterval(Double(startMin * 60)),
                endDate: day.addingTimeInterval(Double(endMin * 60)),
                isActive: false, notes: nil
            ))
        }

        // Unrelated event stays full width when no focus session overlaps it.
        let morningEvent = WorkspaceCalendarItem.event(WorkspaceCalendarEventItem(
            id: UUID(), listId: listId, title: "Morning",
            startDate: day.addingTimeInterval(9 * 3600),
            endDate: day.addingTimeInterval(10 * 3600),
            isAllDay: false, location: nil, url: nil, notes: nil
        ))

        // Standalone 20m + 30m back-to-back focus sessions never split into two green columns.
        let standalone20 = focus("F1", startMin: 18 * 60, endMin: 18 * 60 + 20)
        let standalone30 = focus("F2", startMin: 18 * 60 + 20, endMin: 18 * 60 + 50)

        // Evening event with three sequential short/medium focus segments stays at 2 columns total
        // (1 event column + 1 shared focus column), never 2 green columns.
        let eveningEvent = WorkspaceCalendarItem.event(WorkspaceCalendarEventItem(
            id: UUID(), listId: listId, title: "Evening",
            startDate: day.addingTimeInterval(21 * 3600),
            endDate: day.addingTimeInterval(22 * 3600),
            isAllDay: false, location: nil, url: nil, notes: nil
        ))
        let f1 = focus("P1", startMin: 21 * 60 + 5, endMin: 21 * 60 + 15)
        let f2 = focus("P2", startMin: 21 * 60 + 20, endMin: 21 * 60 + 38)
        let f3 = focus("P3", startMin: 21 * 60 + 42, endMin: 21 * 60 + 58)

        let positioned = TimelineLayout.layout(
            items: [morningEvent, standalone20, standalone30, eveningEvent, f1, f2, f3],
            days: [day],
            canvasWidth: 200,
            calendar: cal
        )

        let byId = Dictionary(uniqueKeysWithValues: positioned.map { ($0.item.id, $0) })
        #expect(byId[morningEvent.id]?.columnCount == 1)
        #expect(byId[standalone20.id]?.columnCount == 1)
        #expect(byId[standalone30.id]?.columnCount == 1)
        #expect((byId[standalone20.id]?.frame.maxY ?? .infinity) <= (byId[standalone30.id]?.frame.minY ?? -.infinity))

        #expect(byId[eveningEvent.id]?.columnCount == 2)
        #expect(byId[eveningEvent.id]?.columnIndex == 0)
        for item in [f1, f2, f3] {
            #expect(byId[item.id]?.columnCount == 2)
            #expect(byId[item.id]?.columnIndex == 1)
        }
        #expect((byId[f1.id]?.frame.maxY ?? .infinity) <= (byId[f2.id]?.frame.minY ?? -.infinity))
        #expect((byId[f2.id]?.frame.maxY ?? .infinity) <= (byId[f3.id]?.frame.minY ?? -.infinity))
    }

    @Test @MainActor func liveFocusReplacesItsStoredSegmentInsteadOfDoublingTheCard() async throws {
        let (_, dateProvider, _) = makeTestContext()
        let database = try LocalDatabase(path: ":memory:")
        let store = try LocalWorkspaceStore(database: database, now: { dateProvider.now })
        let focusStore = FocusStore(store: store, scheduler: ConcurrentMainScheduler.instance)
        let clock = dateProvider.now
        let suiteName = "WorkspaceViewModelTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let timer = PomodoroTimer(
            recorder: focusStore,
            focusDuration: 25 * 60,
            now: { clock },
            defaults: defaults
        )
        defer { timer.reset() }
        let vm = WorkspaceViewModel(
            dataProvider: InMemoryWorkspaceDataProvider(),
            dateProvider: dateProvider,
            undoManager: UndoManager(),
            scheduler: ConcurrentMainScheduler.instance,
            focusStore: focusStore,
            pomodoroTimer: timer
        )

        var timelineItems: [WorkspaceCalendarItem] = []
        let loaded = expectation(description: "live focus published")
        let token = vm.calendarItems
            .filter { items in
                let focusCards = items.filter(\.isFocusSession)
                return focusCards.count == 1 && focusCards.first?.isActiveFocus == true
            }
            .take(1)
            .subscribe(onNext: { items in
                timelineItems = items
                loaded.fulfill()
            })
        defer { token.dispose() }

        timer.start()
        #expect(try focusStore.allSessions().count == 1)
        await fulfillment(of: [loaded])

        let focusCards = timelineItems.filter { $0.isFocusSession }
        #expect(focusCards.count == 1)
        #expect(focusCards.first?.isActiveFocus == true)
        #expect(focusCards.first?.title == "1")
    }

    @Test @MainActor func shortFocusMistapIsHiddenAndFocusDeletionSupportsUndo() async throws {
        let (_, dateProvider, _) = makeTestContext()
        let database = try LocalDatabase(path: ":memory:")
        let store = try LocalWorkspaceStore(database: database, now: { dateProvider.now })
        let adapter = LocalWorkspaceDataAdapter(store: store, scheduler: ConcurrentMainScheduler.instance)
        let focusStore = FocusStore(store: store, scheduler: ConcurrentMainScheduler.instance)
        let vm = WorkspaceViewModel(
            dataProvider: adapter,
            dateProvider: dateProvider,
            undoManager: UndoManager(),
            scheduler: ConcurrentMainScheduler.instance,
            focusStore: focusStore
        )

        let shortSession = FocusSession.make(
            taskTitle: "Mis-tap",
            start: dateProvider.now.addingTimeInterval(-20),
            end: dateProvider.now
        )
        let validSession = FocusSession.make(
            taskTitle: "Deep Work",
            start: dateProvider.now.addingTimeInterval(-1500),
            end: dateProvider.now.addingTimeInterval(-300)
        )

        var timelineItems: [WorkspaceCalendarItem] = []
        let loaded = expectation(description: "focus items loaded")
        let token = vm.calendarItems
            .filter { items in items.contains(where: { $0.rawUUID == validSession.id }) }
            .take(1)
            .subscribe(onNext: { items in
                timelineItems = items
                loaded.fulfill()
            })
        defer { token.dispose() }

        try focusStore.create(shortSession)
        try focusStore.create(validSession)
        let future = try focusStore.create(.make(
            taskTitle: "Future Record", start: dateProvider.now.addingTimeInterval(60),
            end: dateProvider.now.addingTimeInterval(180)
        ))

        await fulfillment(of: [loaded])

        #expect(!timelineItems.contains(where: { $0.rawUUID == shortSession.id }))
        #expect(!timelineItems.contains(where: { $0.rawUUID == future.id }))
        let focusItem = try #require(timelineItems.first { $0.rawUUID == validSession.id })

        vm.deleteCalendarItem(focusItem)
        #expect(try focusStore.allSessions().contains(where: { $0.id == validSession.id }) == false)

        vm.undoManager.undo()
        #expect(try focusStore.allSessions().contains(where: { $0.id == validSession.id }) == true)
    }

    @MainActor
    @Test func localWorkspaceAdapterSharesSingleSourceOfTruthWithCalendarService() async throws {
        let calendar = Calendar(identifier: .gregorian).with(timeZone: .utc)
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

        try vm.updateCalendarItemDetails(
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
        var calendar = Calendar(identifier: .gregorian).with(timeZone: .utc)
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

        // Starting on Tuesday keeps 5D week when navigating to Saturday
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
        #expect(weekdayVM.showWeekend.take(1).lastValue() == false)
    }

    @Test @MainActor func scaledComponentsTrackFontAndScalingWithoutCombineLatestChains() {
        let scaling = BehaviorSubject<Double>(value: 1.0)
        let label = Label(text: "Hello", font: .systemFont(ofSize: 12), scaling: scaling)
        #expect(abs((label.font?.pointSize ?? 0) - 12.0) < 0.01)

        scaling.onNext(1.5)
        #expect(abs((label.font?.pointSize ?? 0) - 18.0) < 0.01)

        label.font = .systemFont(ofSize: 10, weight: .semibold)
        #expect(abs((label.font?.pointSize ?? 0) - 15.0) < 0.01)

        scaling.onNext(1.0)
        #expect(abs((label.font?.pointSize ?? 0) - 10.0) < 0.01)

        let dropdown = Dropdown(scaling: scaling)
        dropdown.font = .systemFont(ofSize: 11)
        scaling.onNext(1.2)
        #expect(abs((dropdown.font?.pointSize ?? 0) - 13.2) < 0.01)

        let button = TitleButton(scaling: scaling)
        button.font = .systemFont(ofSize: 14)
        #expect(abs((button.font?.pointSize ?? 0) - 16.8) < 0.01)
    }

    @Test @MainActor func timelineCanvasTimerStaysStoppedWhenNotVisibleOrNotShowingToday() {
        let (_, dates, _) = makeTestContext()
        let canvas = TimelineCanvasView(frame: CGRect(x: 0, y: 0, width: 320, height: 1440))
        canvas.nowProvider = { dates.now }
        canvas.configure(days: [dates.now], items: [], calendar: dates.calendar, weights: [1])
        // Not in any visible window -> timer must stay inactive (zero idle wakeups).
        #expect(!canvas.isCurrentTimeTimerActive)

        let hiddenWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 480),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        hiddenWindow.contentView = canvas
        canvas.syncCurrentTimeTimer()
        #expect(!canvas.isCurrentTimeTimerActive)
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
