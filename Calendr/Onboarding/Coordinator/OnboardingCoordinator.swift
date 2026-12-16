//
//  OnboardingCoordinator.swift
//  Calendr
//
//  Drives the interactive onboarding: feeds real events into the flow state,
//  resolves highlighted views, presents the overlay and persists completion.
//

import Foundation
import AppKit
import RxSwift
import RxCocoa

/// Host that draws the highlight cut-out and coach-mark card. Implemented by `OnboardingOverlayController`.
@MainActor
protocol OnboardingOverlaying: AnyObject {
    func present(highlight: OnboardingHighlight?, step: OnboardingStep, progress: (Int, Int), on screen: NSScreen)
    func dismiss()
    func updateHighlight(_ highlight: OnboardingHighlight?)
}

final class OnboardingCoordinator {

    /// Wiring code feeds real business events here. Always observed on `scheduler`.
    let events = PublishSubject<OnboardingEvent>()

    var state: Observable<OnboardingRunState> { stateRelay.skip(1).compactMap { $0 } }
    var currentStep: Observable<OnboardingStep?> { currentStepRelay.asObservable() }
    /// True only while the guide is actually on screen (`.running`). A paused
    /// run has no coach mark, so it must not lock the Guide settings' start
    /// buttons: the user needs a way out of a pause whose target never appears.
    var isRunning: Observable<Bool> { isRunningRelay.asObservable() }

    private let store: OnboardingStore
    private let locator: OnboardingTargetLocating
    private let overlay: OnboardingOverlaying
    /// Injected time source; kept for time-based steps and contract compatibility.
    private let clock: () -> Date
    private let scheduler: SchedulerType

    private let disposeBag = DisposeBag()

    private let stateRelay = BehaviorRelay<OnboardingRunState?>(value: nil)
    private let currentStepRelay = BehaviorRelay<OnboardingStep?>(value: nil)
    private let isRunningRelay = BehaviorRelay<Bool>(value: false)

    // All mutable run state below is confined to `scheduler`.
    private var flow: OnboardingFlow?
    private var stepIndex = 0
    private var phase: OnboardingPhase = .idle
    private var isUserSkipped = false
    private var isDismissed = true
    private var retryDisposable: Disposable?
    /// Pending "the step's real state is already satisfied" check.
    private var satisfiedAdvanceDisposable: Disposable?
    /// False after Back so a restored step stays put even if its real state still holds.
    private var allowsSatisfiedAdvance = true

    private let retryInterval: RxTimeInterval = .milliseconds(250)

    /// Optional host probe: returns `true` when the real state a step waits for is
    /// already satisfied (e.g. the Workspace is already open). The coordinator then
    /// advances the step immediately instead of waiting for an event that will never
    /// arrive because the state was reached before the step was shown.
    var isStepSatisfied: ((OnboardingStep) -> Bool)?

    @MainActor
    init(
        store: OnboardingStore,
        locator: OnboardingTargetLocating,
        overlay: OnboardingOverlaying,
        clock: @escaping () -> Date,
        scheduler: SchedulerType
    ) {
        self.store = store
        self.locator = locator
        self.overlay = overlay
        self.clock = clock
        self.scheduler = scheduler

        // Deferred so the subscription is created after `self` is fully initialized.
        Observable.deferred { [weak self] in self?.events ?? .empty() }
            .observe(on: scheduler)
            .subscribe(onNext: { [weak self] event in
                self?.handle(event.kind)
            })
            .disposed(by: disposeBag)
    }

    // MARK: - Public API

    func start(_ flow: OnboardingFlow) {
        performOnScheduler { [weak self] in
            self?.begin(flow)
        }
    }

    func skip() {
        performOnScheduler { [weak self] in
            self?.handle(.userSkipped)
        }
    }

    func back() {
        performOnScheduler { [weak self] in
            self?.handle(.userBack)
        }
    }

    func restart() {
        performOnScheduler { [weak self] in
            guard let self, let flow = self.flow, self.phase != .idle else { return }
            self.begin(flow)
        }
    }

    func stop() {
        performOnScheduler { [weak self] in
            guard let self else { return }
            self.cancelRetry()
            self.cancelSatisfiedAdvance()
            self.dismissOverlay()
            self.currentStepRelay.accept(nil)
            self.isRunningRelay.accept(false)
            guard let flow = self.flow else { return }
            self.phase = .idle
            self.stepIndex = 0
            self.isUserSkipped = false
            self.stateRelay.accept(OnboardingRunState(flow: flow, stepIndex: 0, phase: .idle))
        }
    }

    // MARK: - Lifecycle

    /// Runs `work` synchronously on MainScheduler, or on the next (zero-delay) tick of an injected scheduler.
    private func performOnScheduler(_ work: @escaping () -> Void) {
        if scheduler is MainScheduler {
            work()
        } else {
            let disposable = scheduler.scheduleRelative((), dueTime: .nanoseconds(0)) { _ -> Disposable in
                work()
                return Disposables.create()
            }
            disposable.disposed(by: disposeBag)
        }
    }

    private func begin(_ flow: OnboardingFlow) {
        cancelRetry()
        cancelSatisfiedAdvance()
        isUserSkipped = false
        store.lastFlowId = flow.id
        self.flow = flow
        stepIndex = 0
        phase = .running
        allowsSatisfiedAdvance = true
        publish()
        presentCurrentStep(allowSatisfiedAdvance: true)
    }

    // MARK: - Events

    private func handle(_ kind: OnboardingEvent.Kind) {
        guard let flow, phase != .idle else { return }

        switch kind {
        case .userSkipped:
            store.postponed = true
            isUserSkipped = true
            finish()
            return

        case .userRestart:
            begin(flow)
            return

        case .userBack:
            guard stepIndex > 0, phase != .finished else { return }
            cancelRetry()
            cancelSatisfiedAdvance()
            stepIndex -= 1
            phase = .running
            // Going back must land on the previous step even when that step's
            // real state is still present (Workspace open, Edge Dock revealed).
            // Auto-advancing here would immediately bounce the user forward again.
            allowsSatisfiedAdvance = false
            publish()
            presentCurrentStep(allowSatisfiedAdvance: false)
            return

        case .windowClosed(let target):
            guard phase == .running, flow.steps.indices.contains(stepIndex) else { return }
            let currentTarget = flow.steps[stepIndex].target
            let isWorkspaceChild = currentTarget == .timeline || currentTarget == .taskInput || currentTarget == .timeAnalytics
            guard currentTarget == target || target == .workspaceWindow && isWorkspaceChild else { return }
            // A guide explicitly launched from Settings has one target. Closing
            // it should return control to Settings, not leave a paused overlay
            // waiting for a panel that the user just dismissed.
            if flow.id == currentTarget.rawValue && flow.steps.count == 1 {
                stop()
                return
            }
            // The pending "already satisfied" check belongs to the step that just
            // went away; it must not advance the paused flow behind the user's back.
            cancelSatisfiedAdvance()
            phase = .paused(reason: .targetWindowClosed)
            dismissOverlay()
            publish()
            startRetry()
            return

        default:
            break
        }

        guard phase == .running || phase == .paused(reason: .targetUnavailable) else { return }

        let last = flow.steps.count - 1
        guard flow.steps.indices.contains(stepIndex), flow.steps[stepIndex].advances(on: kind) else { return }

        if stepIndex == last {
            finish()
            return
        }

        // Any pending "already satisfied" check belongs to the step we are
        // leaving. Clear it so the new step can schedule its own check.
        cancelSatisfiedAdvance()
        stepIndex += 1
        allowsSatisfiedAdvance = true
        publish()
        if phase == .running {
            presentCurrentStep(allowSatisfiedAdvance: true)
        }
        // When paused for an unavailable target, the retry loop presents the new step once it appears.
    }

    private func finish() {
        cancelRetry()
        cancelSatisfiedAdvance()
        guard let flow else { return }
        phase = .finished
        dismissOverlay()
        currentStepRelay.accept(nil)
        isRunningRelay.accept(false)
        stateRelay.accept(OnboardingRunState(flow: flow, stepIndex: stepIndex, phase: .finished))
        if flow.id == OnboardingFlow.full.id && !isUserSkipped {
            store.markCompleted()
        }
    }

    private func publish() {
        guard let flow else { return }
        stateRelay.accept(OnboardingRunState(flow: flow, stepIndex: stepIndex, phase: phase))
        let step = flow.steps.indices.contains(stepIndex) ? flow.steps[stepIndex] : nil
        currentStepRelay.accept(step)
        // Only a presented step should disable the Guide's start buttons. A
        // paused flow is still active (it retries and can be resumed), but no
        // overlay is on screen, so leaving the buttons disabled would strand
        // the user without a way to restart the guide.
        isRunningRelay.accept(phase == .running)
    }

    // MARK: - Presentation

    /// Resolves and presents the current step. When the real state the step waits
    /// for already exists, advances on the next scheduler tick so the presented
    /// step is visible first (`allowSatisfiedAdvance == false` for Back/Restart).
    private func presentCurrentStep(allowSatisfiedAdvance: Bool) {
        guard let flow, phase == .running, flow.steps.indices.contains(stepIndex) else { return }

        let step = flow.steps[stepIndex]
        guard let presentation = resolvePresentation(for: step.target) else {
            phase = .paused(reason: .targetUnavailable)
            dismissOverlay()
            publish()
            startRetry()
            return
        }

        let progress = (stepIndex + 1, flow.steps.count)
        let overlay = self.overlay
        performOnMainActor {
            overlay.present(highlight: presentation.highlight, step: step, progress: progress, on: presentation.screen)
        }
        isDismissed = false
        guard allowSatisfiedAdvance else { return }
        scheduleSatisfiedAdvanceIfNeeded(for: step, at: stepIndex)
    }

    /// Schedules the satisfied-state check for a freshly presented step. Called by
    /// both the regular presentation path and the retry loop (a target that appears
    /// later may already satisfy the step).
    private func scheduleSatisfiedAdvanceIfNeeded(for step: OnboardingStep, at index: Int) {
        guard satisfiedAdvanceDisposable == nil, isStepSatisfied?(step) == true else { return }
        let disposable = scheduler.scheduleRelative((), dueTime: .milliseconds(1)) { [weak self] _ -> Disposable in
            self?.advanceFromSatisfiedState(expectedIndex: index)
            return Disposables.create()
        }
        satisfiedAdvanceDisposable = disposable
    }

    private func advanceFromSatisfiedState(expectedIndex: Int) {
        satisfiedAdvanceDisposable = nil
        guard phase == .running, let flow, flow.steps.indices.contains(stepIndex),
              stepIndex == expectedIndex else { return }
        let step = flow.steps[stepIndex]
        guard isStepSatisfied?(step) == true else { return }
        guard flow.steps[stepIndex].advances(on: .userAdvanced) else { return }
        handle(.userAdvanced)
    }

    private func dismissOverlay() {
        guard !isDismissed else { return }
        let overlay = self.overlay
        performOnMainActor { overlay.dismiss() }
        isDismissed = true
    }

    /// Resolves the highlighted view into a window-base-coordinate highlight and its screen.
    /// The locator and overlay are main-actor AppKit APIs; in production the coordinator is driven
    /// by MainScheduler and in tests scheduler ticks run on the main thread.
    private func resolvePresentation(for target: OnboardingTarget) -> (highlight: OnboardingHighlight, screen: NSScreen)? {
        MainActor.assumeIsolated {
            guard let view = locator.view(for: target), let window = view.window,
                  let screen = window.screen ?? NSScreen.main ?? NSScreen.screens.first else {
                return nil
            }
            let rect = view.convert(view.bounds, to: nil)
            return (OnboardingHighlight(window: window, rectInWindow: rect), screen)
        }
    }

    private func performOnMainActor(_ work: @escaping @MainActor () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { work() }
        } else {
            DispatchQueue.main.async { work() }
        }
    }

    // MARK: - Retry loop (only while the run is active and paused)

    private func startRetry() {
        guard retryDisposable == nil else { return }
        let disposable = scheduler.scheduleRelative((), dueTime: retryInterval) { [weak self] _ -> Disposable in
            guard let self else { return Disposables.create() }
            self.retryDisposable = nil
            self.retryTick()
            return Disposables.create()
        }
        retryDisposable = disposable
    }

    private func retryTick() {
        guard phase != .idle, phase != .finished, phase != .running, let flow,
              flow.steps.indices.contains(stepIndex) else { return }

        let target = flow.steps[stepIndex].target

        if let presentation = resolvePresentation(for: target) {
            phase = .running
            publish()
            let step = flow.steps[stepIndex]
            let progress = (stepIndex + 1, flow.steps.count)
            let overlay = self.overlay
            performOnMainActor {
                overlay.present(highlight: presentation.highlight, step: step, progress: progress, on: presentation.screen)
            }
            isDismissed = false
            // The target appeared after the step was already paused; its real
            // state may have been satisfied all along (e.g. Pomodoro already
            // running when its bubble reopens). Advance instead of stalling,
            // unless the user just went Back to this step.
            if allowsSatisfiedAdvance {
                scheduleSatisfiedAdvanceIfNeeded(for: step, at: stepIndex)
            }
        } else {
            startRetry()
        }
    }

    private func cancelRetry() {
        retryDisposable?.dispose()
        retryDisposable = nil
    }

    private func cancelSatisfiedAdvance() {
        satisfiedAdvanceDisposable?.dispose()
        satisfiedAdvanceDisposable = nil
    }
}
