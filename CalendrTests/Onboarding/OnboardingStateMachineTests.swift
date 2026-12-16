//
//  OnboardingStateMachineTests.swift
//  CalendrTests
//
//  Owner A — deterministic tests for the pure onboarding state machine.
//

import Foundation
import Testing
@testable import Calendr

// MARK: - Fixtures

private let fixedDate = Date(timeIntervalSince1970: 1_000)

private func event(_ kind: OnboardingEvent.Kind) -> OnboardingEvent {
    OnboardingEvent(kind: kind, date: fixedDate)
}

private func event(_ kind: OnboardingEvent.Kind, at offset: TimeInterval) -> OnboardingEvent {
    OnboardingEvent(kind: kind, date: fixedDate.addingTimeInterval(offset))
}

private func step(
    _ id: String,
    target: OnboardingTarget,
    completion: OnboardingEvent.Kind?,
    advancesOn: [OnboardingEvent.Kind]? = nil,
    isOptional: Bool = false
) -> OnboardingStep {
    OnboardingStep(
        id: id,
        target: target,
        titleKey: "onboarding.step.\(id).title",
        messageKey: "onboarding.step.\(id).message",
        completion: completion,
        advancesOn: advancesOn ?? completion.map { [$0] } ?? [],
        isOptional: isOptional
    )
}

/// Three event-driven steps: statusItem -> workspace -> edgeDock.
private func threeStepFlow() -> OnboardingFlow {
    OnboardingFlow(
        id: "test",
        titleKey: "onboarding.intro.title",
        steps: [
            step("status-item", target: .statusItem, completion: .statusItemClicked),
            step("workspace", target: .workspaceWindow, completion: .workspaceOpened),
            step("edge-dock", target: .edgeDock, completion: .edgeDockRevealed)
        ]
    )
}

private func running(_ flow: OnboardingFlow, index: Int = 0) -> OnboardingStateMachine {
    OnboardingStateMachine(input: OnboardingStateMachineInput(flow: flow, stepIndex: index, phase: .running))
}

// MARK: - Tests

@Suite("OnboardingStateMachine")
struct OnboardingStateMachineTests {

    // MARK: Happy path

    @Test("A matching business event advances to the next step")
    func matchingEventAdvances() {
        var machine = running(threeStepFlow())
        #expect(machine.currentStep?.id == "status-item")

        let transitions = machine.advance(event(.statusItemClicked))

        #expect(transitions == [.stepChanged(index: 1)])
        #expect(machine.input.stepIndex == 1)
        #expect(machine.input.phase == .running)
        #expect(machine.currentStep?.id == "workspace")
    }

    @Test("A non-matching event is a noop and leaves the run untouched")
    func unknownEventIsNoop() {
        var machine = running(threeStepFlow())

        let transitions = machine.advance(event(.timeAnalyticsOpened))

        #expect(transitions == [.noop])
        #expect(machine.input.stepIndex == 0)
        #expect(machine.input.phase == .running)
        #expect(machine.currentStep?.target == .statusItem)
    }

    @Test("Each step advances only on its own event")
    func perStepEvents() {
        var machine = running(threeStepFlow())

        #expect(machine.advance(event(.workspaceOpened)) == [.noop])
        #expect(machine.advance(event(.statusItemClicked)) == [.stepChanged(index: 1)])
        #expect(machine.advance(event(.statusItemClicked)) == [.noop])
        #expect(machine.advance(event(.workspaceOpened)) == [.stepChanged(index: 2)])
        #expect(machine.advance(event(.edgeDockRevealed)) == [.finished(abandoned: false)])
        #expect(machine.input.phase == .finished)
    }

    @Test("Completing the last step finishes without abandonment")
    func lastStepFinishes() {
        var machine = running(threeStepFlow(), index: 2)

        let transitions = machine.advance(event(.edgeDockRevealed))

        #expect(transitions == [.finished(abandoned: false)])
        #expect(machine.input.phase == .finished)
        #expect(machine.input.stepIndex == 2)
    }

    @Test("taskCreated with an id matches the task-input completion kind")
    func taskCreatedMatchesByKind() {
        let flow = OnboardingFlow(
            id: "test",
            titleKey: "onboarding.intro.title",
            steps: [
                step("task-input", target: .taskInput, completion: .taskCreated(""), isOptional: true),
                step("timeline", target: .timeline, completion: .timeBlockSaved, isOptional: true)
            ]
        )
        var machine = running(flow)

        let transitions = machine.advance(event(.taskCreated("task-42")))

        #expect(transitions == [.stepChanged(index: 1)])
        #expect(machine.currentStep?.id == "timeline")
    }

    // MARK: Back

    @Test("userBack goes to the previous step")
    func backGoesToPreviousStep() {
        var machine = running(threeStepFlow(), index: 2)

        let transitions = machine.advance(event(.userBack))

        #expect(transitions == [.stepChanged(index: 1)])
        #expect(machine.currentStep?.id == "workspace")
    }

    @Test("userBack at the first step is a noop")
    func backAtFirstStepIsNoop() {
        var machine = running(threeStepFlow(), index: 0)

        let transitions = machine.advance(event(.userBack))

        #expect(transitions == [.noop])
        #expect(machine.input.stepIndex == 0)
    }

    @Test("userBack resumes a paused run on the previous step")
    func backResumesFromPause() {
        var machine = running(threeStepFlow(), index: 1)
        #expect(machine.advance(event(.windowClosed(.workspaceWindow))) == [.paused(reason: .targetWindowClosed)])
        #expect(machine.input.phase == .paused(reason: .targetWindowClosed))

        let transitions = machine.advance(event(.userBack))

        #expect(transitions == [.stepChanged(index: 0)])
        #expect(machine.input.phase == .running)
    }

    // MARK: Skip / finish

    @Test("userSkipped finishes the run as abandoned")
    func skipFinishesAbandoned() {
        var machine = running(threeStepFlow(), index: 1)

        let transitions = machine.advance(event(.userSkipped))

        #expect(transitions == [.finished(abandoned: true)])
        #expect(machine.input.phase == .finished)
    }

    @Test("userSkipped while paused also finishes as abandoned")
    func skipWhilePausedFinishesAbandoned() {
        var machine = running(threeStepFlow())
        _ = machine.advance(event(.windowClosed(.statusItem)))

        let transitions = machine.advance(event(.userSkipped))

        #expect(transitions == [.finished(abandoned: true)])
        #expect(machine.input.phase == .finished)
    }

    // MARK: Pause / resume

    @Test("windowClosed for the current target pauses and remembers the index")
    func windowClosedPausesCurrentTarget() {
        var machine = running(threeStepFlow(), index: 1)

        let transitions = machine.advance(event(.windowClosed(.workspaceWindow)))

        #expect(transitions == [.paused(reason: .targetWindowClosed)])
        #expect(machine.input.phase == .paused(reason: .targetWindowClosed))
        #expect(machine.input.stepIndex == 1)
        #expect(machine.currentStep?.target == .workspaceWindow)
    }

    @Test("windowClosed for another target is a noop")
    func windowClosedOtherTargetIsNoop() {
        var machine = running(threeStepFlow(), index: 1)

        let transitions = machine.advance(event(.windowClosed(.statusItem)))

        #expect(transitions == [.noop])
        #expect(machine.input.phase == .running)
    }

    @Test("A matching completion while paused resumes and advances")
    func matchingEventResumesAndAdvances() {
        var machine = running(threeStepFlow(), index: 1)
        _ = machine.advance(event(.windowClosed(.workspaceWindow)))

        let transitions = machine.advance(event(.workspaceOpened))

        #expect(transitions == [.resumed, .stepChanged(index: 2)])
        #expect(machine.input.phase == .running)
        #expect(machine.input.stepIndex == 2)
    }

    @Test("A non-matching event while paused keeps the run paused")
    func unrelatedEventWhilePausedKeepsPaused() {
        var machine = running(threeStepFlow(), index: 1)
        _ = machine.advance(event(.windowClosed(.workspaceWindow)))

        let transitions = machine.advance(event(.statusItemClicked))

        #expect(transitions == [.noop])
        #expect(machine.input.phase == .paused(reason: .targetWindowClosed))
        #expect(machine.input.stepIndex == 1)
    }

    @Test("A matching completion while paused on the last step finishes")
    func matchingEventOnLastStepWhilePausedFinishes() {
        var machine = running(threeStepFlow(), index: 2)
        _ = machine.advance(event(.windowClosed(.edgeDock)))

        let transitions = machine.advance(event(.edgeDockRevealed))

        // Finishing is terminal: no `.resumed` precedes the terminal transition.
        #expect(transitions == [.finished(abandoned: false)])
        #expect(machine.input.phase == .finished)
    }

    // MARK: Payload-bearing events

    @Test("taskCreated matches the task-input step by kind, whatever the task id")
    func taskCreatedMatchesAnyId() {
        let step = OnboardingFlow.full.steps.first { $0.target == .taskInput }
        #expect(step?.advances(on: .taskCreated("any-id")) == true)
        #expect(step?.advances(on: .taskCreated("another-id")) == true)
        #expect(step?.advances(on: .taskCreated("")) == true)
        #expect(step?.advances(on: .pomodoroStarted) == false)
    }

    // MARK: Informational / optional steps

    @Test("An informational step advances with userAdvanced")
    func informationalStepAdvancesOnUserAdvanced() {
        let flow = OnboardingFlow(
            id: "test",
            titleKey: "onboarding.intro.title",
            steps: [
                step("intro", target: .popover, completion: nil),
                step("workspace", target: .workspaceWindow, completion: .workspaceOpened)
            ]
        )
        var machine = running(flow)

        #expect(machine.advance(event(.statusItemClicked)) == [.noop])
        #expect(machine.advance(event(.userAdvanced)) == [.stepChanged(index: 1)])
        #expect(machine.currentStep?.id == "workspace")
    }

    @Test("userAdvanced completes any step so the guide never traps the user")
    func userAdvancedCompletesAnyStep() {
        var machine = running(threeStepFlow())

        let transitions = machine.advance(event(.userAdvanced))

        #expect(transitions == [.stepChanged(index: 1)])
        #expect(machine.input.stepIndex == 1)
    }

    @Test("A real event still completes its step after userAdvanced is available")
    func realEventStillCompletesItsStep() {
        var machine = running(threeStepFlow())

        #expect(machine.advance(event(.statusItemClicked)) == [.stepChanged(index: 1)])
        #expect(machine.currentStep?.id == "workspace")
    }

    @Test("An optional step advances on its real event and on userAdvanced")
    func optionalStepAdvancesOnItsEventAndUserAdvanced() {
        let flow = OnboardingFlow(
            id: "test",
            titleKey: "onboarding.intro.title",
            steps: [
                step("pomodoro", target: .pomodoro, completion: .pomodoroStarted, isOptional: true),
                step("analytics", target: .timeAnalytics, completion: .timeAnalyticsOpened)
            ]
        )
        var machine = running(flow)

        #expect(machine.currentStep?.isOptional == true)
        #expect(machine.advance(event(.pomodoroStopped)) == [.noop])
        #expect(machine.advance(event(.pomodoroStarted)) == [.stepChanged(index: 1)])
        #expect(machine.currentStep?.id == "analytics")

        var second = running(flow)
        #expect(second.advance(event(.userAdvanced)) == [.stepChanged(index: 1)])
    }

    @Test("advancesOn accepts any listed completion kind")
    func multipleAdvancesOnKinds() {
        let flow = OnboardingFlow(
            id: "test",
            titleKey: "onboarding.intro.title",
            steps: [
                step(
                    "quick-capture",
                    target: .quickCapture,
                    completion: .quickCaptureSaved,
                    advancesOn: [.quickCaptureOpened, .quickCaptureSaved]
                ),
                step("analytics", target: .timeAnalytics, completion: .timeAnalyticsOpened)
            ]
        )
        var machine = running(flow)

        #expect(machine.advance(event(.quickCaptureOpened)) == [.stepChanged(index: 1)])
        #expect(machine.currentStep?.id == "analytics")
    }

    @Test("windowClosed is never treated as a completion event")
    func windowClosedIsNotCompletion() {
        let flow = OnboardingFlow(
            id: "test",
            titleKey: "onboarding.intro.title",
            steps: [
                step("step", target: .statusItem, completion: .statusItemClicked, advancesOn: [.windowClosed(.popover)])
            ]
        )
        var machine = running(flow)

        #expect(machine.advance(event(.windowClosed(.popover))) == [.noop])
        #expect(machine.input.phase == .running)
    }

    // MARK: Commands owned elsewhere

    @Test("userRestart is not handled by the machine")
    func userRestartIsNoop() {
        var machine = running(threeStepFlow(), index: 2)

        let transitions = machine.advance(event(.userRestart))

        #expect(transitions == [.noop])
        #expect(machine.input.stepIndex == 2)
        #expect(machine.input.phase == .running)
    }

    // MARK: Idle / finished safety

    @Test("Idle machine ignores every event except staying idle-safe")
    func idleMachineIsSafe() {
        var machine = OnboardingStateMachine()

        for kind in allEventKinds() {
            #expect(machine.advance(event(kind)) == [.noop])
            #expect(machine.input.phase == .idle)
        }
    }

    @Test("Idle machine with a flow still ignores business events")
    func idleWithFlowIgnoresEvents() {
        var machine = OnboardingStateMachine(flow: threeStepFlow(), stepIndex: 0, phase: .idle)

        #expect(machine.advance(event(.statusItemClicked)) == [.noop])
        #expect(machine.advance(event(.userAdvanced)) == [.noop])
        #expect(machine.advance(event(.windowClosed(.statusItem))) == [.noop])
        #expect(machine.input.phase == .idle)
    }

    @Test("Finished machine ignores every event")
    func finishedMachineIsSafe() {
        var machine = running(threeStepFlow(), index: 2)
        _ = machine.advance(event(.edgeDockRevealed))
        #expect(machine.input.phase == .finished)

        for kind in allEventKinds() {
            #expect(machine.advance(event(kind)) == [.noop])
            #expect(machine.input.phase == .finished)
        }
        #expect(machine.input.stepIndex == 2)
    }

    @Test("Out-of-range step index never crashes and is a noop")
    func outOfRangeIndexIsSafe() {
        var machine = OnboardingStateMachine(flow: threeStepFlow(), stepIndex: 99, phase: .running)

        #expect(machine.advance(event(.statusItemClicked)) == [.noop])
        #expect(machine.advance(event(.userBack)) == [.noop])
        #expect(machine.advance(event(.windowClosed(.statusItem))) == [.noop])
        #expect(machine.currentStep == nil)
    }

    @Test("Empty flow finishes immediately on skip and ignores business events")
    func emptyFlowIsSafe() {
        let flow = OnboardingFlow(id: "empty", titleKey: "onboarding.intro.title", steps: [])
        var machine = running(flow)

        #expect(machine.advance(event(.statusItemClicked)) == [.noop])
        #expect(machine.advance(event(.userSkipped)) == [.noop])
        #expect(machine.input.phase == .running)
    }

    // MARK: Static form

    @Test("Static advance returns the same transitions and next input")
    func staticAdvanceMatchesMutatingForm() {
        let flow = threeStepFlow()
        let input = OnboardingStateMachineInput(flow: flow, stepIndex: 0, phase: .running)

        let result = OnboardingStateMachine.advance(event(.statusItemClicked), input: input)

        #expect(result.transitions == [.stepChanged(index: 1)])
        #expect(result.input.stepIndex == 1)
        #expect(result.input.phase == .running)

        // An event that cannot complete the current step is the noop case.
        let noop = OnboardingStateMachine.advance(event(.workspaceOpened), input: input)
        #expect(noop.transitions == [.noop])
        #expect(noop.input == input)
    }

    @Test("advance is deterministic: same input and event give the same result")
    func deterministic() {
        let flow = threeStepFlow()
        let input = OnboardingStateMachineInput(flow: flow, stepIndex: 1, phase: .running)
        let sample = event(.workspaceOpened, at: 42)

        let first = OnboardingStateMachine.advance(sample, input: input)
        let second = OnboardingStateMachine.advance(sample, input: input)

        #expect(first.transitions == second.transitions)
        #expect(first.input == second.input)
    }
}

// MARK: - Helpers

private func allEventKinds() -> [OnboardingEvent.Kind] {
    [
        .statusItemClicked,
        .popoverOpened,
        .workspaceOpened,
        .taskCreated("t"),
        .timeBlockSaved,
        .edgeDockRevealed,
        .quickCaptureOpened,
        .quickCaptureSaved,
        .pomodoroStarted,
        .pomodoroStopped,
        .timeAnalyticsOpened,
        .windowClosed(.statusItem),
        .windowClosed(.workspaceWindow),
        .userSkipped,
        .userBack,
        .userAdvanced,
        .userRestart
    ]
}
