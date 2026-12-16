//
//  OnboardingStateMachine.swift
//  Calendr
//
//  Owner A — core onboarding domain.
//  Pure, value-type state machine for walking an onboarding flow. No AppKit,
//  no clocks, no side effects: every transition is deterministic and unit-testable.
//

import Foundation

// MARK: - State machine input

/// Everything one `advance` call needs to decide a transition: the event plus
/// where the run currently is.
struct OnboardingStateMachineInput: Equatable, Sendable {
    /// The flow being walked. `nil` while idle.
    var flow: OnboardingFlow?
    /// Index of the current step within `flow.steps`.
    var stepIndex: Int
    /// Current phase.
    var phase: OnboardingPhase

    init(flow: OnboardingFlow? = nil, stepIndex: Int = 0, phase: OnboardingPhase = .idle) {
        self.flow = flow
        self.stepIndex = stepIndex
        self.phase = phase
    }
}

// MARK: - State machine

/// Pure transition function for an onboarding run.
///
/// Contract surface:
/// ```swift
/// var machine = OnboardingStateMachine(input: OnboardingStateMachineInput(flow: .full))
/// let transitions = machine.advance(event)
/// ```
/// The machine never stores the flow: the caller owns it and hands it in with
/// the input. `advance` is total: every `(input, event)` pair produces a
/// transition list and a new `input`, never a crash.
struct OnboardingStateMachine: Equatable, Sendable {

    /// Current input. Read it after `advance` to persist the new position.
    var input: OnboardingStateMachineInput

    init(input: OnboardingStateMachineInput = OnboardingStateMachineInput()) {
        self.input = input
    }

    init(flow: OnboardingFlow? = nil, stepIndex: Int = 0, phase: OnboardingPhase = .idle) {
        self.input = OnboardingStateMachineInput(flow: flow, stepIndex: stepIndex, phase: phase)
    }

    /// The current step, if the run has a flow and a valid index.
    var currentStep: OnboardingStep? {
        guard let flow = input.flow, flow.steps.indices.contains(input.stepIndex) else { return nil }
        return flow.steps[input.stepIndex]
    }

    /// Whether a run is active (running or paused).
    var isActive: Bool {
        Self.isActive(input.phase)
    }

    // MARK: Advance

    /// Applies `event` to the current input, mutating it, and returns the
    /// transitions it produced. The list contains exactly one element for every
    /// outcome above the no-op level; `.noop` means the event was irrelevant.
    @discardableResult
    mutating func advance(_ event: OnboardingEvent) -> [OnboardingTransition] {
        let result = Self.step(event, from: input)
        input = result.input
        return result.transitions
    }

    /// Static form for callers that persist `input` themselves (e.g. a relay
    /// holding the run state). Returns the transitions and the next input.
    static func advance(
        _ event: OnboardingEvent,
        input: OnboardingStateMachineInput
    ) -> (transitions: [OnboardingTransition], input: OnboardingStateMachineInput) {
        let result = step(event, from: input)
        return (result.transitions, result.input)
    }

    // MARK: Core

    private static func isActive(_ phase: OnboardingPhase) -> Bool {
        switch phase {
        case .running, .paused: return true
        case .idle, .finished: return false
        }
    }

    private static func step(
        _ event: OnboardingEvent,
        from input: OnboardingStateMachineInput
    ) -> (transitions: [OnboardingTransition], input: OnboardingStateMachineInput) {
        var next = input

        // Command events are meaningful in any active phase. `windowClosed` is
        // a lifecycle event too: only the shell/coordinator raises it.
        switch event.kind {
        case .userSkipped:
            return finish(&next, abandoned: true)
        case .userBack:
            return back(&next)
        case .windowClosed(let target):
            return windowClosed(target, &next)
        default:
            break
        }

        // Everything else needs an active run; idle/finished is a no-op.
        guard let flow = next.flow, flow.steps.indices.contains(next.stepIndex), isActive(next.phase) else {
            return ([.noop], next)
        }
        let step = flow.steps[next.stepIndex]

        switch event.kind {
        case .userRestart:
            // Restart is owned by the coordinator; the machine ignores it so the
            // coordinator can detect it and re-begin the flow from step 0.
            return ([.noop], next)

        case .userAdvanced:
            // Every step accepts a generic advance request so the coach mark's
            // Next button can never trap the user; real events remain the
            // primary path and complete the step just the same.
            guard step.advances(on: .userAdvanced) else { return ([.noop], next) }
            return complete(step, in: flow, &next)

        default:
            guard step.advances(on: event.kind) else { return ([.noop], next) }
            return complete(step, in: flow, &next)
        }
    }

    private static func complete(
        _ step: OnboardingStep,
        in flow: OnboardingFlow,
        _ next: inout OnboardingStateMachineInput
    ) -> (transitions: [OnboardingTransition], input: OnboardingStateMachineInput) {
        let wasPaused: Bool
        if case .paused = next.phase { wasPaused = true } else { wasPaused = false }

        let last = flow.steps.count - 1
        if next.stepIndex >= last {
            next.phase = .finished
            return ([.finished(abandoned: false)], next)
        }

        next.stepIndex += 1
        next.phase = .running
        var transitions: [OnboardingTransition] = []
        if wasPaused { transitions.append(.resumed) }
        transitions.append(.stepChanged(index: next.stepIndex))
        return (transitions, next)
    }

    private static func back(
        _ next: inout OnboardingStateMachineInput
    ) -> (transitions: [OnboardingTransition], input: OnboardingStateMachineInput) {
        guard let flow = next.flow, isActive(next.phase), flow.steps.indices.contains(next.stepIndex) else {
            return ([.noop], next)
        }
        let target = max(0, next.stepIndex - 1)
        guard target != next.stepIndex else { return ([.noop], next) }
        next.stepIndex = target
        next.phase = .running
        return ([.stepChanged(index: target)], next)
    }

    private static func windowClosed(
        _ closed: OnboardingTarget,
        _ next: inout OnboardingStateMachineInput
    ) -> (transitions: [OnboardingTransition], input: OnboardingStateMachineInput) {
        guard next.phase == .running,
              let flow = next.flow,
              flow.steps.indices.contains(next.stepIndex),
              flow.steps[next.stepIndex].target == closed else {
            return ([.noop], next)
        }
        next.phase = .paused(reason: .targetWindowClosed)
        return ([.paused(reason: .targetWindowClosed)], next)
    }

    private static func finish(
        _ next: inout OnboardingStateMachineInput,
        abandoned: Bool
    ) -> (transitions: [OnboardingTransition], input: OnboardingStateMachineInput) {
        guard let flow = next.flow, flow.steps.indices.contains(next.stepIndex), isActive(next.phase) else {
            return ([.noop], next)
        }
        next.phase = .finished
        return ([.finished(abandoned: abandoned)], next)
    }
}
