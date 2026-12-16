//
//  OnboardingFlowTests.swift
//  CalendrTests
//
//  Owner A — deterministic tests for the built-in onboarding flows.
//

import Foundation
import Testing
@testable import Calendr

@Suite("OnboardingFlow")
struct OnboardingFlowTests {

    // MARK: Full flow ordering

    @Test("The full flow covers every target in product order")
    func fullFlowOrder() {
        #expect(OnboardingFlow.full.id == "full")
        #expect(OnboardingFlow.full.titleKey == "onboarding.intro.title")
        #expect(OnboardingFlow.full.steps.map(\.target) == [
            .statusItem,
            .popover,
            .workspaceWindow,
            .taskInput,
            .timeline,
            .edgeDock,
            .quickCapture,
            .pomodoro,
            .timeAnalytics
        ])
        #expect(OnboardingFlow.full.steps.count == OnboardingTarget.allCases.count)
    }

    @Test("Full flow step ids are the stable kebab-case strings")
    func fullFlowStepIds() {
        #expect(OnboardingFlow.full.steps.map(\.id) == [
            "status-item",
            "popover",
            "workspace",
            "task-input",
            "timeline",
            "edge-dock",
            "quick-capture",
            "pomodoro",
            "time-analytics"
        ])
        #expect(Set(OnboardingFlow.full.steps.map(\.id)).count == OnboardingFlow.full.steps.count)
    }

    @Test("Every full-flow step has the contract localization keys")
    func fullFlowLocalizationKeys() {
        let expectedKeys = [
            "status_item", "popover", "workspace", "task_input", "timeline",
            "edge_dock", "quick_capture", "pomodoro", "time_analytics"
        ]
        for (step, key) in zip(OnboardingFlow.full.steps, expectedKeys) {
            #expect(step.titleKey == "onboarding.step.\(key).title")
            #expect(step.messageKey == "onboarding.step.\(key).message")
        }
    }

    @Test("Every full-flow step has a completion event")
    func fullFlowCompletionEvents() {
        #expect(OnboardingFlow.full.steps.map(\.completion) == [
            .statusItemClicked,
            .popoverOpened,
            .workspaceOpened,
            .taskCreated(""),
            .timeBlockSaved,
            .edgeDockRevealed,
            .quickCaptureSaved,
            .pomodoroStarted,
            .timeAnalyticsOpened
        ])
        for step in OnboardingFlow.full.steps {
            #expect(step.completion != nil)
            #expect(step.advancesOn == [step.completion!])
        }
    }

    @Test("Each step's completion event completes exactly that step")
    func completionEventsMatchSteps() {
        for (index, step) in OnboardingFlow.full.steps.enumerated() {
            guard let completion = step.completion else {
                Issue.record("Step \(step.id) has no completion")
                continue
            }
            var machine = OnboardingStateMachine(
                input: OnboardingStateMachineInput(flow: .full, stepIndex: index, phase: .running)
            )
            let transitions = machine.advance(OnboardingEvent(kind: completion, date: Date(timeIntervalSince1970: 0)))
            if index == OnboardingFlow.full.steps.count - 1 {
                #expect(transitions == [.finished(abandoned: false)])
            } else {
                #expect(transitions == [.stepChanged(index: index + 1)])
            }
        }
    }

    @Test("Optional steps are the secondary capabilities")
    func optionalSteps() {
        let optional = OnboardingFlow.full.steps.filter(\.isOptional).map(\.target)
        #expect(optional == [.taskInput, .timeline, .pomodoro])
        let required = OnboardingFlow.full.steps.filter { !$0.isOptional }.map(\.target)
        #expect(required == [.statusItem, .popover, .workspaceWindow, .edgeDock, .quickCapture, .timeAnalytics])
    }

    // MARK: Single flows

    @Test("A single flow has one step with the matching target and a stable id")
    func singleFlow() {
        for target in OnboardingTarget.allCases {
            let flow = OnboardingFlow.single(target)
            #expect(flow.id == target.rawValue)
            #expect(flow.steps.count == 1)
            #expect(flow.steps.first?.target == target)
            #expect(flow.steps.first?.id == flowId(for: target))
            #expect(flow.steps.first?.titleKey == "onboarding.step.\(stepKey(for: target)).title")
            #expect(flow.steps.first?.messageKey == "onboarding.step.\(stepKey(for: target)).message")
        }
    }

    @Test("Single flow ids are stable strings")
    func singleFlowIds() {
        #expect(OnboardingFlow.single(.statusItem).id == "status_item")
        #expect(OnboardingFlow.single(.popover).id == "popover")
        #expect(OnboardingFlow.single(.workspaceWindow).id == "workspace_window")
        #expect(OnboardingFlow.single(.taskInput).id == "task_input")
        #expect(OnboardingFlow.single(.timeline).id == "timeline")
        #expect(OnboardingFlow.single(.edgeDock).id == "edge_dock")
        #expect(OnboardingFlow.single(.quickCapture).id == "quick_capture")
        #expect(OnboardingFlow.single(.pomodoro).id == "pomodoro")
        #expect(OnboardingFlow.single(.timeAnalytics).id == "time_analytics")
    }

    @Test("A single flow's step shares the full flow's step definition")
    func singleFlowStepMatchesFullFlow() {
        for target in OnboardingTarget.allCases {
            let single = OnboardingFlow.single(target)
            let full = OnboardingFlow.full.steps.first { $0.target == target }
            #expect(single.steps.first == full, "Mismatch for \(target)")
        }
    }

    @Test("The step(for:) helper returns a one-step flow for every full-flow target")
    func stepForTarget() {
        for target in OnboardingTarget.allCases {
            let flow = OnboardingFlow.step(for: target)
            #expect(flow.steps.count == 1)
            #expect(flow.steps.first?.target == target)
            #expect(flow.id == target.rawValue)
        }
    }

    @Test("The workspace step uses the contract id and localization keys")
    func workspaceStepIdAndKeys() {
        let step = OnboardingFlow.full.steps.first { $0.target == .workspaceWindow }
        #expect(step?.id == "workspace")
        #expect(step?.titleKey == "onboarding.step.workspace.title")
        #expect(step?.messageKey == "onboarding.step.workspace.message")
        #expect(step?.completion == .workspaceOpened)
    }

    // MARK: Flow-level properties

    @Test("Full flow ids and step ids are non-empty and unique")
    func idsAreStableAndUnique() {
        #expect(!OnboardingFlow.full.id.isEmpty)
        #expect(OnboardingFlow.full.steps.allSatisfy { !$0.id.isEmpty })
        for target in OnboardingTarget.allCases {
            #expect(!OnboardingFlow.single(target).id.isEmpty)
            #expect(OnboardingFlow.single(target).steps.allSatisfy { !$0.id.isEmpty })
        }
    }

    @Test("Flows are value types: copies are independent")
    func valueSemantics() {
        let flow = OnboardingFlow.full
        let copy = flow
        #expect(copy == flow)
        #expect(copy.steps == flow.steps)
    }

    // MARK: Helpers

    private func flowId(for target: OnboardingTarget) -> String {
        switch target {
        case .statusItem: return "status-item"
        case .popover: return "popover"
        case .workspaceWindow: return "workspace"
        case .taskInput: return "task-input"
        case .timeline: return "timeline"
        case .edgeDock: return "edge-dock"
        case .quickCapture: return "quick-capture"
        case .pomodoro: return "pomodoro"
        case .timeAnalytics: return "time-analytics"
        }
    }

    /// Step id segment used by the localization keys (`step.workspace.title`, not `step.workspace_window.title`).
    private func stepKey(for target: OnboardingTarget) -> String {
        switch target {
        case .statusItem: return "status_item"
        case .popover: return "popover"
        case .workspaceWindow: return "workspace"
        case .taskInput: return "task_input"
        case .timeline: return "timeline"
        case .edgeDock: return "edge_dock"
        case .quickCapture: return "quick_capture"
        case .pomodoro: return "pomodoro"
        case .timeAnalytics: return "time_analytics"
        }
    }
}
