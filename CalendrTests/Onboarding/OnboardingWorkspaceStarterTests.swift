import AppKit
import Foundation
import RxSwift
import Testing
@testable import Calendr

@Suite("Workspace getting started")
struct OnboardingWorkspaceStarterTests {
    @Test @MainActor func onlyRealOperationsAdvanceTheFiveSteps() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let provider = InMemoryWorkspaceDataProvider()
        let model = WorkspaceViewModel(dataProvider: provider, dateProvider: MockDateProvider(now: date))
        let store = InMemoryOnboardingStore()
        let wiring = OnboardingWiring(store: store)
        var step: OnboardingWorkspaceStarter.Step?
        var opened: [OnboardingWorkspaceStarter.Step] = []
        wiring.renderWorkspaceStarter = { step = $0 }
        wiring.showWorkspaceStarter = { opened.append($0) }
        model.onTimeBlocksScheduled = { wiring.timeBlocksWereSaved($0) }
        model.onTimeBlockDurationChanged = { wiring.timeBlockDurationDidChange($0) }

        let unrelated = try provider.tryCreateTask(title: "Unrelated", listId: nil, dueDate: nil)
        wiring.inviteIfFirstLaunch(isUITesting: false, isTesting: false, isPreview: false, isFreshWorkspace: false)
        #expect(opened.isEmpty)
        wiring.start(.full)
        _ = try #require(model.scheduleTask(taskId: unrelated.id, startDate: date))
        #expect(step == .capture)

        let task = try #require(model.quickCaptureTask(title: "My own task"))
        wiring.taskWasCreated(task)
        let schedule = OnboardingWorkspaceStarter.Step.schedule(taskID: task.id, title: task.title)
        wiring.start(.full)
        #expect(opened == [.capture, schedule])
        #expect(step == schedule)

        let wrong = try #require(model.scheduleTask(taskId: unrelated.id, startDate: date))
        #expect(step == schedule)
        let plan = WorkspaceTimeBlockItem(
            id: UUID(), taskId: task.id, listId: task.listId, title: task.title,
            startDate: date, endDate: date.addingTimeInterval(1_800), isCompleted: false, notes: nil
        )
        let saved = try #require(model.scheduleBlocks([plan]).first)
        let adjust = OnboardingWorkspaceStarter.Step.adjust(blockID: saved.id)
        #expect(step == adjust)
        model.moveOrResize(item: .timeBlock(wrong), toStart: wrong.startDate, endDate: wrong.endDate.addingTimeInterval(900))
        #expect(step == adjust)
        model.moveOrResize(item: .timeBlock(saved), toStart: date, endDate: saved.endDate)
        #expect(step == adjust)
        model.moveOrResize(item: .timeBlock(saved), toStart: date.addingTimeInterval(900),
                           endDate: saved.endDate.addingTimeInterval(900))
        #expect(step == adjust)
        let moved = try #require(provider.timeBlock(id: saved.id))
        model.moveOrResize(item: .timeBlock(moved), toStart: moved.startDate,
                           endDate: moved.endDate.addingTimeInterval(900))
        #expect(step == .focus)
        #expect(provider.timeBlock(id: saved.id)?.endDate == moved.endDate.addingTimeInterval(900))

        var openCallbacks: [() -> Void] = []
        var panelsClosed = 0
        wiring.openPomodoroGuideTarget = { onStart in openCallbacks.append(onStart); return true }
        wiring.closePomodoroGuideTarget = { panelsClosed += 1 }
        #expect(wiring.openFocusForWorkspaceGuide())
        #expect(openCallbacks.count == 1)
        wiring.pomodoroDidStart()
        wiring.timeAnalyticsDidOpen()
        #expect(step == .focus && store.markCompletedCount == 0)
        wiring.workspaceDidHide()
        #expect(step == .focus && panelsClosed == 1 && !store.postponed)
        openCallbacks.first?()
        wiring.workspaceDidShow()
        wiring.start(.full)
        #expect(step == .focus && opened.last == .focus)
        #expect(wiring.openFocusForWorkspaceGuide())
        wiring.goBackInWorkspaceStarter()
        #expect(step == adjust && panelsClosed == 2)
        openCallbacks[1]() // Late event from the previously closed presentation.
        #expect(step == adjust)
        wiring.continueWorkspaceStarterReview()
        #expect(step == .focus && wiring.openFocusForWorkspaceGuide())
        openCallbacks.first?()
        #expect(step == .focus)
        openCallbacks.last?()
        #expect(step == .statistics && store.markCompletedCount == 0 && panelsClosed == 3)
        wiring.timeAnalyticsDidOpen()
        #expect(step == nil && store.markCompletedCount == 1)
    }

    @Test @MainActor func skippingStopsTheGuideButLeavesTheUsersTaskAndManualEntryAvailable() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let provider = InMemoryWorkspaceDataProvider()
        let model = WorkspaceViewModel(dataProvider: provider, dateProvider: MockDateProvider(now: date))
        let store = InMemoryOnboardingStore()
        let wiring = OnboardingWiring(store: store)
        var lastStep: OnboardingWorkspaceStarter.Step?
        var openCount = 0
        wiring.renderWorkspaceStarter = { lastStep = $0 }
        wiring.showWorkspaceStarter = { _ in openCount += 1 }
        model.onTimeBlocksScheduled = { wiring.timeBlocksWereSaved($0) }

        wiring.inviteIfFirstLaunch(isUITesting: false, isTesting: false, isPreview: false, isFreshWorkspace: true)
        let task = try #require(model.quickCaptureTask(title: "My actual task"))
        wiring.taskWasCreated(task)
        wiring.skipWorkspaceStarter()
        #expect(lastStep == nil)
        #expect(store.postponed)
        #expect(!store.completed)
        // The task still exists and can be scheduled normally, with no guide completion.
        let placed = try #require(model.scheduleTask(taskId: task.id, startDate: date))
        #expect(provider.timeBlock(id: placed.id)?.title == "My actual task")
        #expect(!store.completed)

        wiring.inviteIfFirstLaunch(isUITesting: false, isTesting: false, isPreview: false, isFreshWorkspace: true)
        #expect(openCount == 1)
        wiring.start(.full)
        #expect(lastStep == .capture)
        #expect(openCount == 2)
    }
    @Test @MainActor func reviewingRealStepsReusesTheSameTaskAndBlockWithoutWriting() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let provider = InMemoryWorkspaceDataProvider()
        let model = WorkspaceViewModel(dataProvider: provider, dateProvider: MockDateProvider(now: date))
        let store = InMemoryOnboardingStore()
        let wiring = OnboardingWiring(store: store)
        var step: OnboardingWorkspaceStarter.Step?
        var navigated: [OnboardingWorkspaceStarter.Step] = []
        var taskIDs: [UUID] = []
        var blockIDs: [UUID] = []
        let tasks = provider.tasks.subscribe(onNext: { taskIDs = $0.map(\.id) })
        let blocks = provider.timeBlocks.subscribe(onNext: { blockIDs = $0.map(\.id) })
        defer { tasks.dispose(); blocks.dispose() }
        wiring.renderWorkspaceStarter = { step = $0 }
        wiring.showWorkspaceStarter = { navigated.append($0) }
        wiring.workspaceStarterBlockExists = { provider.timeBlock(id: $0) != nil }
        model.onTimeBlocksScheduled = { wiring.timeBlocksWereSaved($0) }
        model.onTimeBlockDurationChanged = { wiring.timeBlockDurationDidChange($0) }
        wiring.start(.full)
        wiring.goBackInWorkspaceStarter()
        wiring.continueWorkspaceStarterReview()
        #expect(navigated == [.capture])
        #expect(step == .capture && !wiring.workspaceStarterCanContinue)

        let task = try #require(model.quickCaptureTask(title: "Real task"))
        wiring.taskWasCreated(task)
        let schedule = OnboardingWorkspaceStarter.Step.schedule(taskID: task.id, title: task.title)
        wiring.goBackInWorkspaceStarter()
        #expect(step == .capture && wiring.workspaceStarterCanContinue)
        wiring.continueWorkspaceStarterReview()
        #expect(step == schedule && !wiring.workspaceStarterCanContinue)
        let saved = try #require(model.scheduleTask(taskId: task.id, startDate: date))
        let adjust = OnboardingWorkspaceStarter.Step.adjust(blockID: saved.id)
        #expect(step == adjust)
        let end = saved.endDate.addingTimeInterval(900)
        model.moveOrResize(item: .timeBlock(saved), toStart: saved.startDate, endDate: end)
        #expect(step == .focus)
        var startFocus: (() -> Void)?
        wiring.openPomodoroGuideTarget = { startFocus = $0; return true }
        #expect(wiring.openFocusForWorkspaceGuide())
        startFocus?()
        #expect(step == .statistics)

        for expected in [OnboardingWorkspaceStarter.Step.focus, adjust, schedule, .capture] {
            wiring.goBackInWorkspaceStarter()
            #expect(step == expected && wiring.workspaceStarterCanContinue)
        }
        for expected in [schedule, adjust, .focus, .statistics] {
            wiring.continueWorkspaceStarterReview()
            #expect(step == expected)
        }
        #expect(!wiring.workspaceStarterCanContinue)
        #expect(taskIDs == [task.id] && blockIDs == [saved.id])
        #expect(provider.timeBlock(id: saved.id)?.endDate == end)
        #expect(store.markCompletedCount == 0 && !store.postponed)
        wiring.timeAnalyticsDidOpen()
        #expect(step == nil && store.markCompletedCount == 1)
    }

    @Test @MainActor func aBlockDeletedWhileReviewingIsNotRestoredOrMistakenForAValidTarget() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let provider = InMemoryWorkspaceDataProvider()
        let model = WorkspaceViewModel(dataProvider: provider, dateProvider: MockDateProvider(now: date))
        let wiring = OnboardingWiring(store: InMemoryOnboardingStore())
        var step: OnboardingWorkspaceStarter.Step?
        wiring.renderWorkspaceStarter = { step = $0 }
        wiring.showWorkspaceStarter = { _ in }
        wiring.workspaceStarterBlockExists = { provider.timeBlock(id: $0) != nil }
        model.onTimeBlocksScheduled = { wiring.timeBlocksWereSaved($0) }
        wiring.start(.full)
        let task = try #require(model.quickCaptureTask(title: "Real task"))
        wiring.taskWasCreated(task)
        let block = try #require(model.scheduleTask(taskId: task.id, startDate: date))
        wiring.goBackInWorkspaceStarter()
        try provider.tryDeleteTimeBlock(id: block.id) // Simulate the user's own explicit deletion.
        wiring.continueWorkspaceStarterReview()
        #expect(step == .schedule(taskID: task.id, title: task.title))
        #expect(!wiring.workspaceStarterCanContinue && provider.timeBlock(id: block.id) == nil)
    }

    @Test @MainActor func returningTheGuidedBlockToInboxRepairsTheCueWithoutRecreatingAnything() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let provider = InMemoryWorkspaceDataProvider()
        let model = WorkspaceViewModel(dataProvider: provider, dateProvider: MockDateProvider(now: date))
        let store = InMemoryOnboardingStore()
        let wiring = OnboardingWiring(store: store)
        var step: OnboardingWorkspaceStarter.Step?
        wiring.renderWorkspaceStarter = { step = $0 }
        wiring.showWorkspaceStarter = { _ in }
        wiring.workspaceStarterTaskExists = model.hasWorkspaceGuideTask
        wiring.workspaceStarterBlockExists = model.hasWorkspaceGuideBlock
        model.onWorkspaceGuideTargetsChanged = { wiring.workspaceStarterTargetsDidChange() }
        model.onTimeBlocksScheduled = { wiring.timeBlocksWereSaved($0) }
        wiring.start(.full)
        let task = try #require(model.quickCaptureTask(title: "Practice schedule"))
        wiring.taskWasCreated(task)
        let first = try #require(model.scheduleTask(taskId: task.id, startDate: date))
        #expect(step == .adjust(blockID: first.id))

        // Same successful storage path as PR #19's real calendar drag-back.
        model.unscheduleTimeBlock(blockId: first.id)
        #expect(step == .schedule(taskID: task.id, title: task.title))
        #expect(!wiring.workspaceStarterCanContinue && provider.timeBlock(id: first.id) == nil)
        let replacement = try #require(model.scheduleTask(taskId: task.id, startDate: date.addingTimeInterval(3600)))
        #expect(step == .adjust(blockID: replacement.id))
        try provider.tryDeleteTask(id: task.id)
        #expect(step == .capture && !wiring.workspaceStarterCanContinue)
        #expect(!store.postponed && !store.completed)
    }

    @Test @MainActor func cuesMoveFromInputToTheActualTaskAndClearAfterSkip() async throws {
        let dates = MockDateProvider(now: Date(timeIntervalSince1970: 1_800_000_000))
        let provider = InMemoryWorkspaceDataProvider()
        let model = WorkspaceViewModel(dataProvider: provider, dateProvider: dates)
        let sidebar = WorkspaceLeftSidebarViewController(viewModel: model)
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 250, height: 680))
        let page = sidebar.view
        page.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(page)
        NSLayoutConstraint.activate([
            page.topAnchor.constraint(equalTo: host.topAnchor),
            page.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            page.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            page.trailingAnchor.constraint(equalTo: host.trailingAnchor)
        ])
        func element(_ key: String, in view: NSView) -> NSView? {
            if view.accessibilityIdentifier() == key { return view }
            return view.subviews.lazy.compactMap { element(key, in: $0) }.first
        }
        let captureID = "workspace.onboarding.starter.capture.card"
        let scheduleID = "workspace.onboarding.starter.schedule.card"
        let adjustID = "workspace.onboarding.starter.adjust.card"
        let focusID = "workspace.onboarding.starter.focus.card"
        let statisticsID = "workspace.onboarding.starter.statistics.card"
        let backID = "workspace.onboarding.starter.back"
        let nextID = "workspace.onboarding.starter.next"
        let exitID = "workspace.onboarding.starter.exit"
        sidebar.showWorkspaceStarterStep(.capture)
        host.layoutSubtreeIfNeeded()
        let input = try #require(sidebar.onboardingTaskInputView)
        let captureCard = try #require(element(captureID, in: page))
        #expect(element(scheduleID, in: page)?.isHiddenOrHasHiddenAncestor ?? true)
        #expect(!captureCard.isHiddenOrHasHiddenAncestor)
        #expect(element(backID, in: captureCard) == nil)
        #expect(element(nextID, in: captureCard)?.isHiddenOrHasHiddenAncestor == true)
        #expect(element(exitID, in: captureCard)?.isHiddenOrHasHiddenAncestor == false)
        #expect(captureCard.layer?.borderWidth == 1)
        #expect(captureCard.frame.height >= 36)
        let captureGap = input.convert(input.bounds, to: page).minY - captureCard.convert(captureCard.bounds, to: page).maxY
        #expect(captureGap >= 0 && captureGap <= 12)

        let old = try #require(model.quickCaptureTask(title: "Existing task"))
        let guided = try #require(model.quickCaptureTask(title: "Guided task"))
        sidebar.showWorkspaceStarterStep(.schedule(taskID: guided.id, title: guided.title))
        for _ in 0..<16 where sidebar.tableView.numberOfRows < 2 {
            try await Task.sleep(for: .milliseconds(5))
        }
        host.layoutSubtreeIfNeeded()
        let scheduleCard = try #require(element(scheduleID, in: page))
        #expect(!scheduleCard.isHiddenOrHasHiddenAncestor)
        let scheduleBack = try #require(element(backID, in: scheduleCard) as? NSButton)
        #expect(scheduleBack.title == OnboardingL10n.string("onboarding.action.back"))
        #expect(element(nextID, in: scheduleCard)?.isHiddenOrHasHiddenAncestor == true)
        var backPresses = 0
        var continuePresses = 0
        sidebar.onBackWorkspaceStarter = { backPresses += 1 }
        sidebar.onContinueWorkspaceStarter = { continuePresses += 1 }
        scheduleBack.performClick(nil)
        #expect(backPresses == 1)

        sidebar.showWorkspaceStarterStep(.capture, canContinue: true)
        let captureNext = try #require(element(nextID, in: captureCard) as? NSButton)
        #expect(!captureNext.isHiddenOrHasHiddenAncestor)
        captureNext.performClick(nil)
        #expect(continuePresses == 1)
        sidebar.showWorkspaceStarterStep(.schedule(taskID: guided.id, title: guided.title))
        host.layoutSubtreeIfNeeded()
        #expect(element(captureID, in: page)?.isHiddenOrHasHiddenAncestor ?? true)
        let tableScroll = try #require(sidebar.tableView.enclosingScrollView)
        let scheduleGap = scheduleCard.convert(scheduleCard.bounds, to: page).minY
            - tableScroll.convert(tableScroll.bounds, to: page).maxY
        #expect(scheduleGap >= 0 && scheduleGap <= 12)
        let targetRow = try #require(sidebar.currentTasks.firstIndex { $0.id == guided.id })
        let oldRow = try #require(sidebar.currentTasks.firstIndex { $0.id == old.id })
        let targetCell = try #require(
            sidebar.tableView.view(atColumn: 0, row: targetRow, makeIfNecessary: true) as? WorkspaceTaskRowView
        )
        let oldCell = try #require(
            sidebar.tableView.view(atColumn: 0, row: oldRow, makeIfNecessary: true) as? WorkspaceTaskRowView
        )
        #expect(targetCell.isWorkspaceStarterTarget)
        #expect(!oldCell.isWorkspaceStarterTarget)

        let adjustStep = OnboardingWorkspaceStarter.Step.adjust(blockID: UUID())
        sidebar.showWorkspaceStarterStep(adjustStep)
        host.layoutSubtreeIfNeeded()
        let adjustCard = try #require(element(adjustID, in: page))
        #expect(!adjustCard.isHiddenOrHasHiddenAncestor)
        #expect(element(scheduleID, in: page)?.isHiddenOrHasHiddenAncestor ?? true)
        #expect(!targetCell.isWorkspaceStarterTarget)

        var openedPomodoro = false
        sidebar.onOpenWorkspaceStarterFocus = { openedPomodoro = true; return true }
        sidebar.showWorkspaceStarterStep(.focus)
        let focusCard = try #require(element(focusID, in: page))
        let open = try #require(element("workspace.onboarding.starter.openPomodoro", in: focusCard) as? NSButton)
        open.performClick(nil)
        #expect(openedPomodoro)
        #expect(!focusCard.isHiddenOrHasHiddenAncestor)
        #expect(adjustCard.isHiddenOrHasHiddenAncestor)

        sidebar.showWorkspaceStarterStep(.statistics)
        let stats = try #require(element(statisticsID, in: page))
        #expect(!stats.isHiddenOrHasHiddenAncestor)
        for (stage, card) in [(adjustStep, adjustCard), (.focus, focusCard), (.statistics, stats)] {
            sidebar.showWorkspaceStarterStep(stage)
            let back = try #require(element(backID, in: card) as? NSButton)
            #expect(back.title == OnboardingL10n.string("onboarding.action.back"))
            #expect(!back.isHiddenOrHasHiddenAncestor)
            back.performClick(nil)
            #expect(element(exitID, in: card)?.isHiddenOrHasHiddenAncestor == false)
        }
        #expect(backPresses == 4)
        #expect(focusCard.isHiddenOrHasHiddenAncestor)
        sidebar.showWorkspaceStarterStep(nil)
        #expect(stats.isHiddenOrHasHiddenAncestor)

    }

}
