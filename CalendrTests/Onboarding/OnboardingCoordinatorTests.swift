//
//  OnboardingCoordinatorTests.swift
//  CalendrTests
//

import Foundation
import AppKit
import Testing
import RxSwift
import RxCocoa
@testable import Calendr

// MARK: - Stubs

@MainActor
private final class StubTargetLocator: OnboardingTargetLocating {
    var views: [OnboardingTarget: NSView] = [:]

    func view(for target: OnboardingTarget) -> NSView? {
        views[target]
    }
}

@MainActor
private final class StubOverlay: OnboardingOverlaying {
    struct Present: Equatable {
        let stepId: String
        let progress: Int
        let total: Int
        let hasHighlight: Bool
    }

    private(set) var presents: [Present] = []
    private(set) var dismissCount = 0

    func present(highlight: OnboardingHighlight?, step: OnboardingStep, progress: (Int, Int), on screen: NSScreen) {
        presents.append(Present(stepId: step.id, progress: progress.0, total: progress.1, hasHighlight: highlight != nil))
    }

    func dismiss() {
        dismissCount += 1
    }

    func updateHighlight(_ highlight: OnboardingHighlight?) {}
}

// MARK: - Fixtures

private func makeStep(
    _ id: String,
    target: OnboardingTarget,
    advancesOn: [OnboardingEvent.Kind],
    completion: OnboardingEvent.Kind? = nil
) -> OnboardingStep {
    OnboardingStep(
        id: id,
        target: target,
        titleKey: "step.\(id).title",
        messageKey: "step.\(id).message",
        completion: completion,
        advancesOn: advancesOn,
        isOptional: false
    )
}

private func makeFlow(
    id: String = OnboardingFlow.full.id,
    steps: [OnboardingStep]
) -> OnboardingFlow {
    OnboardingFlow(id: id, titleKey: "intro.title", steps: steps)
}

private let start = Date(timeIntervalSince1970: 1_000)

@MainActor
private struct Harness {
    let store = InMemoryOnboardingStore()
    let locator = StubTargetLocator()
    let overlay = StubOverlay()
    let scheduler: HistoricalScheduler
    let window: NSWindow
    let coordinator: OnboardingCoordinator
    let disposeBag = DisposeBag()

    init(window: NSWindow) {
        self.window = window
        self.scheduler = HistoricalScheduler(initialClock: start)
        coordinator = OnboardingCoordinator(
            store: store,
            locator: locator,
            overlay: overlay,
            clock: { start },
            scheduler: scheduler
        )
    }
}

/// Creates a fresh offscreen window per test (never ordered on screen).
private func makeWindow() -> NSWindow {
    // Keep windows alive for the duration of the test (view.window must stay non-nil).
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
        styleMask: [.borderless],
        backing: .buffered,
        defer: false
    )
    retainedWindows.append(window)
    return window
}

private var retainedWindows: [NSWindow] = []

@MainActor
private func addView(for target: OnboardingTarget, in window: NSWindow, locator: StubTargetLocator) {
    let view = NSView(frame: NSRect(x: 10, y: 10, width: 50, height: 40))
    window.contentView?.addSubview(view)
    locator.views[target] = view
}

private func send(_ kind: OnboardingEvent.Kind, to harness: Harness, at time: RxTimeInterval = .seconds(1)) {
    let scheduler = harness.scheduler
    scheduler.scheduleRelative((), dueTime: time) { _ -> Disposable in
        harness.coordinator.events.onNext(OnboardingEvent(kind: kind, date: start))
        return Disposables.create()
    }.disposed(by: harness.disposeBag)
}

/// Advances the virtual clock to `start + 1s + seconds` (the coordinator's zero-delay work ticks
/// on `start + 0`, and `send` schedules events relative to `start`).
private func run(_ harness: Harness, until time: RxTimeInterval) {
    harness.scheduler.advanceTo(start.addingTimeInterval(1_000 + time.timeInterval))
}

private func run(_ harness: Harness) {
    run(harness, until: .seconds(5))
}

/// Advances virtual time by `interval` relative to the scheduler's current virtual time.
private func advance(_ harness: Harness, by interval: RxTimeInterval) {
    harness.scheduler.advanceTo(harness.scheduler.now.addingTimeInterval(interval.timeInterval))
}

/// Three-step flow: statusItem (advances on statusItemClicked) -> popover (advances on popoverOpened) -> edgeDock (advances on edgeDockRevealed).
private func threeStepFlow() -> OnboardingFlow {
    makeFlow(steps: [
        makeStep("status_item", target: .statusItem, advancesOn: [.statusItemClicked], completion: .statusItemClicked),
        makeStep("popover", target: .popover, advancesOn: [.popoverOpened], completion: .popoverOpened),
        makeStep("edge_dock", target: .edgeDock, advancesOn: [.edgeDockRevealed], completion: .edgeDockRevealed)
    ])
}

// MARK: - Tests

@MainActor
struct OnboardingCoordinatorTests {

    @Test func startRecordsFlowAndPresentsFirstStep() {
        let harness = Harness(window: makeWindow())
        addView(for: .statusItem, in: harness.window, locator: harness.locator)
        addView(for: .popover, in: harness.window, locator: harness.locator)
        addView(for: .edgeDock, in: harness.window, locator: harness.locator)

        var states: [OnboardingRunState] = []
        var running: [Bool] = []
        var steps: [OnboardingStep?] = []
        let bag = DisposeBag()
        harness.coordinator.state.subscribe(onNext: { states.append($0) }).disposed(by: bag)
        harness.coordinator.isRunning.skip(1).subscribe(onNext: { running.append($0) }).disposed(by: bag)
        harness.coordinator.currentStep.subscribe(onNext: { steps.append($0) }).disposed(by: bag)

        let flow = threeStepFlow()
        harness.coordinator.start(flow)
        run(harness)

        #expect(harness.store.lastFlowId == flow.id)
        #expect(harness.store.completed == false)
        #expect(harness.store.markCompletedCount == 0)
        #expect(running == [true])
        #expect(steps.last == flow.steps[0])
        #expect(states.last == OnboardingRunState(flow: flow, stepIndex: 0, phase: .running))
        #expect(harness.overlay.presents == [.init(stepId: "status_item", progress: 1, total: 3, hasHighlight: true)])
    }

    @Test func realEventsAdvanceStepsAndComplete() {
        let harness = Harness(window: makeWindow())
        addView(for: .statusItem, in: harness.window, locator: harness.locator)
        addView(for: .popover, in: harness.window, locator: harness.locator)
        addView(for: .edgeDock, in: harness.window, locator: harness.locator)

        let flow = threeStepFlow()
        var current: OnboardingStep?
        var lastState: OnboardingRunState?
        var running: [Bool] = []
        let bag = DisposeBag()
        harness.coordinator.currentStep.subscribe(onNext: { current = $0 }).disposed(by: bag)
        harness.coordinator.state.subscribe(onNext: { lastState = $0 }).disposed(by: bag)
        harness.coordinator.isRunning.skip(1).subscribe(onNext: { running.append($0) }).disposed(by: bag)

        harness.coordinator.start(flow)
        send(.statusItemClicked, to: harness, at: .seconds(1))
        send(.popoverOpened, to: harness, at: .seconds(2))
        send(.edgeDockRevealed, to: harness, at: .seconds(3))
        run(harness, until: .seconds(4))

        #expect(harness.overlay.presents.map(\.stepId) == ["status_item", "popover", "edge_dock"])
        #expect(harness.overlay.presents.map(\.progress) == [1, 2, 3])
        #expect(current == nil)
        #expect(lastState == OnboardingRunState(flow: flow, stepIndex: 2, phase: .finished))
        // `isRunning` starts as `false`, becomes `true` while the run is active (it re-emits on each
        // state publish) and returns to `false` on completion.
        #expect(running.first == true)
        #expect(running.last == false)
        #expect(running.dropLast().allSatisfy { $0 })
        #expect(harness.store.completed)
        #expect(harness.store.postponed == false)
        #expect(harness.store.markCompletedCount == 1)
        #expect(harness.overlay.dismissCount >= 1)
    }

    @Test func unrelatedEventsDoNotAdvance() {
        let harness = Harness(window: makeWindow())
        addView(for: .statusItem, in: harness.window, locator: harness.locator)
        let flow = makeFlow(steps: [makeStep("status_item", target: .statusItem, advancesOn: [.statusItemClicked])])

        harness.coordinator.start(flow)
        send(.popoverOpened, to: harness, at: .seconds(1))
        send(.edgeDockRevealed, to: harness, at: .seconds(2))
        run(harness, until: .seconds(3))

        #expect(harness.overlay.presents.count == 1)
        #expect(harness.store.completed == false)
    }

    @Test func windowClosedPausesAndRetryResumesWhenTargetReturns() {
        let harness = Harness(window: makeWindow())
        addView(for: .statusItem, in: harness.window, locator: harness.locator)
        let flow = makeFlow(steps: [
            makeStep("status_item", target: .statusItem, advancesOn: [.statusItemClicked]),
            makeStep("popover", target: .popover, advancesOn: [.popoverOpened])
        ])

        var lastState: OnboardingRunState?
        var presentedSteps: [String] = []
        let bag = DisposeBag()
        harness.coordinator.state.subscribe(onNext: { lastState = $0 }).disposed(by: bag)
        harness.coordinator.currentStep.subscribe(onNext: { if let s = $0 { presentedSteps.append(s.id) } }).disposed(by: bag)

        harness.coordinator.start(flow)
        run(harness)

        // Window closes for the current target (statusItem). The event is delivered on the
        // coordinator's scheduler, so advance past the zero-delay tick before asserting.
        harness.coordinator.events.onNext(OnboardingEvent(kind: .windowClosed(.statusItem), date: start))
        advance(harness, by: .milliseconds(1))

        #expect(lastState == OnboardingRunState(flow: flow, stepIndex: 0, phase: .paused(reason: .targetWindowClosed)))
        #expect(harness.overlay.dismissCount == 1)
        #expect(harness.overlay.presents.count == 1)

        // Retry ticks while target is missing: no re-present. (The view is gone from the
        // locator, so the 250ms retry loop keeps rescheduling without presenting.)
        harness.locator.views.removeValue(forKey: .statusItem)
        advance(harness, by: .milliseconds(300))
        advance(harness, by: .milliseconds(300))
        advance(harness, by: .milliseconds(300))
        advance(harness, by: .milliseconds(300))
        #expect(harness.overlay.presents.count == 1)

        // Target becomes available again; the next 250ms retry tick re-presents.
        addView(for: .statusItem, in: harness.window, locator: harness.locator)
        advance(harness, by: .milliseconds(500))

        #expect(lastState?.phase == .running)
        #expect(harness.overlay.presents.count == 2)
        #expect(harness.overlay.presents.last?.stepId == "status_item")
        #expect(presentedSteps.last == "status_item")
        #expect(harness.store.completed == false)
    }

    @Test func windowClosedForOtherTargetIsIgnored() {
        let harness = Harness(window: makeWindow())
        addView(for: .statusItem, in: harness.window, locator: harness.locator)
        let flow = makeFlow(steps: [makeStep("status_item", target: .statusItem, advancesOn: [.statusItemClicked])])

        harness.coordinator.start(flow)
        run(harness)
        send(.windowClosed(.popover), to: harness, at: .seconds(1))
        run(harness, until: .seconds(2))

        #expect(harness.overlay.dismissCount == 0)
        #expect(harness.overlay.presents.count == 1)
    }

    @Test func closingSingleFeatureReturnsControlToSettings() {
        for (target, closed) in [(OnboardingTarget.quickCapture, OnboardingTarget.quickCapture), (.timeline, .workspaceWindow)] {
            let harness = Harness(window: makeWindow())
            addView(for: target, in: harness.window, locator: harness.locator)
            var running = false
            var phase: OnboardingPhase?
            harness.coordinator.isRunning.subscribe(onNext: { running = $0 }).disposed(by: harness.disposeBag)
            harness.coordinator.state.subscribe(onNext: { phase = $0.phase }).disposed(by: harness.disposeBag)

            harness.coordinator.start(.single(target))
            run(harness)
            #expect(running)
            send(.windowClosed(closed), to: harness)
            advance(harness, by: .seconds(2))
            #expect(!running)
            #expect(phase == .idle)
            #expect(harness.overlay.dismissCount == 1)
            #expect(harness.overlay.presents.count == 1)
        }
    }

    @Test func missingTargetPausesAndRetriesUntilAvailable() {
        let harness = Harness(window: makeWindow())
        let flow = makeFlow(steps: [makeStep("status_item", target: .statusItem, advancesOn: [.statusItemClicked])])

        var lastState: OnboardingRunState?
        let bag = DisposeBag()
        harness.coordinator.state.subscribe(onNext: { lastState = $0 }).disposed(by: bag)

        harness.coordinator.start(flow)
        run(harness)

        #expect(lastState?.phase == .paused(reason: .targetUnavailable))
        #expect(harness.overlay.presents.isEmpty)

        // Still missing after a tick.
        advance(harness, by: .seconds(1))
        #expect(harness.overlay.presents.isEmpty)
        #expect(lastState?.phase == .paused(reason: .targetUnavailable))

        addView(for: .statusItem, in: harness.window, locator: harness.locator)
        advance(harness, by: .milliseconds(500))

        #expect(lastState?.phase == .running)
        #expect(harness.overlay.presents.map(\.stepId) == ["status_item"])
    }

    @Test func skipPostponesAndDoesNotMarkCompleted() {
        let harness = Harness(window: makeWindow())
        addView(for: .statusItem, in: harness.window, locator: harness.locator)
        addView(for: .popover, in: harness.window, locator: harness.locator)
        addView(for: .edgeDock, in: harness.window, locator: harness.locator)
        let flow = threeStepFlow()

        var lastState: OnboardingRunState?
        var current: OnboardingStep? = flow.steps.last
        var isRunning = true
        let bag = DisposeBag()
        harness.coordinator.state.subscribe(onNext: { lastState = $0 }).disposed(by: bag)
        harness.coordinator.currentStep.subscribe(onNext: { current = $0 }).disposed(by: bag)
        harness.coordinator.isRunning.subscribe(onNext: { isRunning = $0 }).disposed(by: bag)

        harness.coordinator.start(flow)
        run(harness)
        harness.coordinator.skip()
        run(harness)

        #expect(harness.store.postponed)
        #expect(harness.store.completed == false)
        #expect(harness.store.markCompletedCount == 0)
        #expect(lastState?.phase == .finished)
        #expect(current == nil)
        #expect(isRunning == false)
    }

    @Test func skipOnFullFlowNeverMarksCompleted() {
        let harness = Harness(window: makeWindow())
        let flow = threeStepFlow()
        #expect(flow.id == OnboardingFlow.full.id)

        harness.coordinator.start(flow)
        run(harness)
        harness.coordinator.skip()
        run(harness)

        #expect(harness.store.postponed)
        #expect(harness.store.completed == false)
    }

    @Test func backGoesToPreviousStepAndRePresents() {
        let harness = Harness(window: makeWindow())
        addView(for: .statusItem, in: harness.window, locator: harness.locator)
        addView(for: .popover, in: harness.window, locator: harness.locator)
        addView(for: .edgeDock, in: harness.window, locator: harness.locator)
        let flow = threeStepFlow()

        var lastState: OnboardingRunState?
        let bag = DisposeBag()
        harness.coordinator.state.subscribe(onNext: { lastState = $0 }).disposed(by: bag)

        harness.coordinator.start(flow)
        send(.statusItemClicked, to: harness, at: .seconds(1))
        run(harness, until: .seconds(2))
        #expect(lastState?.stepIndex == 1)

        harness.coordinator.back()
        run(harness)

        #expect(lastState?.stepIndex == 0)
        #expect(lastState?.phase == .running)
        #expect(harness.overlay.presents.map(\.stepId) == ["status_item", "popover", "status_item"])
        #expect(harness.overlay.presents.last?.progress == 1)
    }

    @Test func backAtFirstStepDoesNothing() {
        let harness = Harness(window: makeWindow())
        addView(for: .statusItem, in: harness.window, locator: harness.locator)
        let flow = makeFlow(steps: [
            makeStep("status_item", target: .statusItem, advancesOn: [.statusItemClicked]),
            makeStep("popover", target: .popover, advancesOn: [.popoverOpened])
        ])

        harness.coordinator.start(flow)
        run(harness)
        harness.coordinator.back()
        run(harness)

        #expect(harness.overlay.presents.map(\.stepId) == ["status_item"])
    }

    @Test func restartBeginsSameFlowFromFirstStep() {
        let harness = Harness(window: makeWindow())
        addView(for: .statusItem, in: harness.window, locator: harness.locator)
        addView(for: .popover, in: harness.window, locator: harness.locator)
        addView(for: .edgeDock, in: harness.window, locator: harness.locator)
        let flow = threeStepFlow()

        var lastState: OnboardingRunState?
        var current: OnboardingStep?
        let bag = DisposeBag()
        harness.coordinator.state.subscribe(onNext: { lastState = $0 }).disposed(by: bag)
        harness.coordinator.currentStep.subscribe(onNext: { current = $0 }).disposed(by: bag)

        harness.coordinator.start(flow)
        send(.statusItemClicked, to: harness, at: .seconds(1))
        send(.popoverOpened, to: harness, at: .seconds(2))
        run(harness, until: .seconds(3))
        #expect(lastState?.stepIndex == 2)

        harness.coordinator.restart()
        run(harness)

        #expect(lastState == OnboardingRunState(flow: flow, stepIndex: 0, phase: .running))
        #expect(current == flow.steps[0])
        #expect(harness.overlay.presents.last?.stepId == "status_item")
        #expect(harness.overlay.presents.last?.progress == 1)
        #expect(harness.store.lastFlowId == flow.id)
    }

    @Test func restartAfterCompletionDoesNotReMarkCompleted() {
        let harness = Harness(window: makeWindow())
        addView(for: .statusItem, in: harness.window, locator: harness.locator)
        let flow = makeFlow(id: OnboardingFlow.full.id, steps: [
            makeStep("status_item", target: .statusItem, advancesOn: [.statusItemClicked])
        ])

        harness.coordinator.start(flow)
        send(.statusItemClicked, to: harness, at: .seconds(1))
        run(harness, until: .seconds(2))
        #expect(harness.store.markCompletedCount == 1)
        #expect(harness.store.completed)

        harness.coordinator.restart()
        run(harness)
        #expect(harness.store.markCompletedCount == 1)
        #expect(harness.overlay.presents.last?.stepId == "status_item")
    }

    @Test func singleTargetFlowCompletionDoesNotMarkFullCompletion() {
        let harness = Harness(window: makeWindow())
        addView(for: .pomodoro, in: harness.window, locator: harness.locator)
        let flow = makeFlow(id: "pomodoro", steps: [
            makeStep("pomodoro", target: .pomodoro, advancesOn: [.pomodoroStarted])
        ])

        harness.coordinator.start(flow)
        send(.pomodoroStarted, to: harness, at: .seconds(1))
        run(harness, until: .seconds(2))

        #expect(harness.store.completed == false)
        #expect(harness.store.markCompletedCount == 0)
        #expect(harness.store.lastFlowId == "pomodoro")
    }

    @Test func stopDismissesOverlayAndReturnsToIdle() {
        let harness = Harness(window: makeWindow())
        addView(for: .statusItem, in: harness.window, locator: harness.locator)
        let flow = makeFlow(steps: [makeStep("status_item", target: .statusItem, advancesOn: [.statusItemClicked])])

        var lastState: OnboardingRunState?
        var current: OnboardingStep? = flow.steps[0]
        var isRunning = true
        let bag = DisposeBag()
        harness.coordinator.state.subscribe(onNext: { lastState = $0 }).disposed(by: bag)
        harness.coordinator.currentStep.subscribe(onNext: { current = $0 }).disposed(by: bag)
        harness.coordinator.isRunning.subscribe(onNext: { isRunning = $0 }).disposed(by: bag)

        harness.coordinator.start(flow)
        run(harness)
        harness.coordinator.stop()
        run(harness)

        #expect(harness.overlay.dismissCount == 1)
        #expect(lastState?.phase == .idle)
        #expect(current == nil)
        #expect(isRunning == false)

        // Events after stop are ignored.
        send(.statusItemClicked, to: harness, at: .seconds(1))
        run(harness, until: .seconds(2))
        #expect(lastState?.phase == .idle)
        #expect(harness.overlay.presents.count == 1)
    }

    @Test func userAdvancedEventAdvancesInformationalStep() {
        let harness = Harness(window: makeWindow())
        addView(for: .quickCapture, in: harness.window, locator: harness.locator)
        addView(for: .timeAnalytics, in: harness.window, locator: harness.locator)
        let flow = makeFlow(steps: [
            makeStep("quick_capture", target: .quickCapture, advancesOn: [.userAdvanced]),
            makeStep("analytics", target: .timeAnalytics, advancesOn: [.timeAnalyticsOpened])
        ])

        var lastState: OnboardingRunState?
        let bag = DisposeBag()
        harness.coordinator.state.subscribe(onNext: { lastState = $0 }).disposed(by: bag)

        harness.coordinator.start(flow)
        send(.userAdvanced, to: harness, at: .seconds(1))
        run(harness, until: .seconds(2))

        #expect(lastState?.stepIndex == 1)
        #expect(harness.overlay.presents.map(\.stepId) == ["quick_capture", "analytics"])
    }

    @Test func defaultRequestedEventAdvancesToNextStep() {
        // Adapter stub: production steps usually have `completion == nil` for informational steps.
        let harness = Harness(window: makeWindow())
        addView(for: .quickCapture, in: harness.window, locator: harness.locator)
        let flow = makeFlow(steps: [
            makeStep("quick_capture", target: .quickCapture, advancesOn: [.userAdvanced])
        ])

        var lastState: OnboardingRunState?
        let bag = DisposeBag()
        harness.coordinator.state.subscribe(onNext: { lastState = $0 }).disposed(by: bag)

        harness.coordinator.start(flow)
        send(.userAdvanced, to: harness, at: .seconds(1))
        run(harness, until: .seconds(2))

        #expect(lastState?.phase == .finished)
    }

    @Test func retryLoopStopsAfterSkip() {
        let harness = Harness(window: makeWindow())
        let flow = makeFlow(steps: [makeStep("status_item", target: .statusItem, advancesOn: [.statusItemClicked])])

        harness.coordinator.start(flow)
        run(harness)
        harness.coordinator.skip()
        run(harness)

        addView(for: .statusItem, in: harness.window, locator: harness.locator)
        run(harness, until: .seconds(5))

        #expect(harness.overlay.presents.isEmpty)
    }

    // MARK: - Already-satisfied state

    @Test func stepAdvancesWhenItsRealStateAlreadyExists() {
        let harness = Harness(window: makeWindow())
        addView(for: .popover, in: harness.window, locator: harness.locator)
        addView(for: .edgeDock, in: harness.window, locator: harness.locator)
        let flow = makeFlow(steps: [
            makeStep("popover", target: .popover, advancesOn: [.popoverOpened]),
            makeStep("edge_dock", target: .edgeDock, advancesOn: [.edgeDockRevealed])
        ])
        harness.coordinator.isStepSatisfied = { $0.target == .popover }

        var lastState: OnboardingRunState?
        let bag = DisposeBag()
        harness.coordinator.state.subscribe(onNext: { lastState = $0 }).disposed(by: bag)

        harness.coordinator.start(flow)
        run(harness)

        #expect(harness.overlay.presents.map(\.stepId) == ["popover", "edge_dock"])
        #expect(lastState?.stepIndex == 1)
        #expect(lastState?.phase == .running)
    }

    @Test func backToASatisfiedStepStaysThereUntilTheUserMovesOn() {
        let harness = Harness(window: makeWindow())
        addView(for: .popover, in: harness.window, locator: harness.locator)
        addView(for: .edgeDock, in: harness.window, locator: harness.locator)
        addView(for: .timeAnalytics, in: harness.window, locator: harness.locator)
        let flow = makeFlow(steps: [
            makeStep("popover", target: .popover, advancesOn: [.popoverOpened]),
            makeStep("edge_dock", target: .edgeDock, advancesOn: [.edgeDockRevealed]),
            makeStep("analytics", target: .timeAnalytics, advancesOn: [.timeAnalyticsOpened])
        ])
        var edgeDockSatisfied = false
        harness.coordinator.isStepSatisfied = { step in
            switch step.target {
            case .popover: return true
            case .edgeDock: return edgeDockSatisfied
            default: return false
            }
        }

        var lastState: OnboardingRunState?
        let bag = DisposeBag()
        harness.coordinator.state.subscribe(onNext: { lastState = $0 }).disposed(by: bag)

        harness.coordinator.start(flow)
        run(harness)
        // Start: popover is satisfied -> advances to Edge Dock (not satisfied) and waits there.
        #expect(lastState?.stepIndex == 1)

        edgeDockSatisfied = true
        harness.coordinator.back()
        run(harness)
        #expect(lastState?.stepIndex == 0)
        #expect(lastState?.phase == .running)
        #expect(harness.overlay.presents.map(\.stepId) == ["popover", "edge_dock", "popover"])

        // Explicit userAdvanced from the restored step moves forward; the next
        // step is satisfied, so it advances once to Time Analytics and stays there.
        harness.coordinator.events.onNext(OnboardingEvent(kind: .userAdvanced, date: start))
        advance(harness, by: .milliseconds(1))
        advance(harness, by: .milliseconds(1))
        #expect(lastState?.stepIndex == 2)
        #expect(lastState?.phase == .running)
    }

    @Test func retryPresentationAlsoAdvancesWhenStateIsAlreadySatisfied() {
        let harness = Harness(window: makeWindow())
        addView(for: .timeAnalytics, in: harness.window, locator: harness.locator)
        let flow = makeFlow(steps: [
            makeStep("pomodoro", target: .pomodoro, advancesOn: [.pomodoroStarted]),
            makeStep("analytics", target: .timeAnalytics, advancesOn: [.timeAnalyticsOpened])
        ])
        harness.coordinator.isStepSatisfied = { $0.target == .pomodoro }

        var lastState: OnboardingRunState?
        let bag = DisposeBag()
        harness.coordinator.state.subscribe(onNext: { lastState = $0 }).disposed(by: bag)

        harness.coordinator.start(flow)
        run(harness, until: .seconds(1))
        #expect(lastState?.phase == .paused(reason: .targetUnavailable))
        #expect(harness.overlay.presents.isEmpty)

        // The Pomodoro view appears later, while its timer is already running.
        addView(for: .pomodoro, in: harness.window, locator: harness.locator)
        advance(harness, by: .milliseconds(300))
        advance(harness, by: .milliseconds(1))
        advance(harness, by: .milliseconds(1))

        #expect(harness.overlay.presents.map(\.stepId) == ["pomodoro", "analytics"])
        #expect(lastState?.stepIndex == 1)
        #expect(lastState?.phase == .running)
    }

    @Test func stopCancelsPendingSatisfiedAdvance() {
        let harness = Harness(window: makeWindow())
        addView(for: .popover, in: harness.window, locator: harness.locator)
        addView(for: .edgeDock, in: harness.window, locator: harness.locator)
        let flow = makeFlow(steps: [
            makeStep("popover", target: .popover, advancesOn: [.popoverOpened]),
            makeStep("edge_dock", target: .edgeDock, advancesOn: [.edgeDockRevealed])
        ])
        harness.coordinator.isStepSatisfied = { $0.target == .popover }

        var lastState: OnboardingRunState?
        let bag = DisposeBag()
        harness.coordinator.state.subscribe(onNext: { lastState = $0 }).disposed(by: bag)

        harness.coordinator.start(flow)
        // stop() is scheduled on the next tick, before the 1ms satisfied check.
        harness.coordinator.stop()
        advance(harness, by: .milliseconds(5))

        #expect(lastState?.phase == .idle)
        #expect(harness.overlay.presents.map(\.stepId) == ["popover"])
    }

    @Test func windowClosedCancelsPendingSatisfiedAdvance() {
        let harness = Harness(window: makeWindow())
        addView(for: .popover, in: harness.window, locator: harness.locator)
        addView(for: .edgeDock, in: harness.window, locator: harness.locator)
        let flow = makeFlow(steps: [
            makeStep("popover", target: .popover, advancesOn: [.popoverOpened]),
            makeStep("edge_dock", target: .edgeDock, advancesOn: [.edgeDockRevealed])
        ])
        harness.coordinator.isStepSatisfied = { $0.target == .popover }

        var lastState: OnboardingRunState?
        let bag = DisposeBag()
        harness.coordinator.state.subscribe(onNext: { lastState = $0 }).disposed(by: bag)

        harness.coordinator.start(flow)
        // The target window closes before the pending 1ms satisfied check runs.
        harness.coordinator.events.onNext(OnboardingEvent(kind: .windowClosed(.popover), date: start))
        advance(harness, by: .milliseconds(5))

        #expect(lastState?.stepIndex == 0)
        #expect(lastState?.phase == .paused(reason: .targetWindowClosed))
        #expect(harness.overlay.presents.map(\.stepId) == ["popover"])
    }

    @Test func pausedRunReleasesGuideButtonsAndResumesRunningOnRetry() {
        let harness = Harness(window: makeWindow())
        let flow = makeFlow(steps: [makeStep("status_item", target: .statusItem, advancesOn: [.statusItemClicked])])

        var running: [Bool] = []
        let bag = DisposeBag()
        harness.coordinator.isRunning.skip(1).subscribe(onNext: { running.append($0) }).disposed(by: bag)

        harness.coordinator.start(flow)
        run(harness)
        // targetUnavailable: nothing is on screen, so the Guide settings must not
        // stay locked behind a coach mark the user cannot reach.
        #expect(running == [true, false])

        addView(for: .statusItem, in: harness.window, locator: harness.locator)
        advance(harness, by: .milliseconds(300))
        #expect(running.last == true)
        #expect(harness.overlay.presents.map(\.stepId) == ["status_item"])
    }

    @Test func restartFromGuideWhilePausedBeginsAgainFromTheFirstStep() {
        let harness = Harness(window: makeWindow())
        let flow = makeFlow(steps: [
            makeStep("status_item", target: .statusItem, advancesOn: [.statusItemClicked]),
            makeStep("popover", target: .popover, advancesOn: [.popoverOpened])
        ])

        var lastState: OnboardingRunState?
        var isRunning = true
        let bag = DisposeBag()
        harness.coordinator.state.subscribe(onNext: { lastState = $0 }).disposed(by: bag)
        harness.coordinator.isRunning.subscribe(onNext: { isRunning = $0 }).disposed(by: bag)

        harness.coordinator.start(flow)
        run(harness)
        #expect(lastState?.phase == .paused(reason: .targetUnavailable))
        #expect(isRunning == false)

        // The Guide settings page starts the flow again while paused, once the
        // first target (here the status item button) is available.
        addView(for: .statusItem, in: harness.window, locator: harness.locator)
        harness.coordinator.start(flow)
        run(harness)
        #expect(isRunning == true)
        #expect(lastState?.phase == .running)
        #expect(lastState?.stepIndex == 0)
        #expect(harness.overlay.presents.map(\.stepId) == ["status_item"])
    }
}
