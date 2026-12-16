//
//  OnboardingFlow.swift
//  Calendr
//
//  Owner A — core onboarding domain.
//  Ordered steps for the full interactive tour and for each single-feature flow.
//

import Foundation

/// A named, ordered sequence of onboarding steps.
struct OnboardingFlow: Equatable, Sendable {
    /// Stable flow id: "full" or the single target's raw value.
    let id: String
    /// Localization key for the flow title (intro/settings).
    let titleKey: String
    /// Ordered steps to walk through.
    let steps: [OnboardingStep]

    init(id: String, titleKey: String, steps: [OnboardingStep]) {
        self.id = id
        self.titleKey = titleKey
        self.steps = steps
    }
}

// MARK: - Built-in flows

extension OnboardingFlow {

    /// The full interactive tour, in product order.
    static let full = OnboardingFlow(
        id: "full",
        titleKey: "onboarding.intro.title",
        steps: [
            makeStep(
                target: .statusItem,
                targetKey: "status_item",
                completion: .statusItemClicked
            ),
            makeStep(
                target: .popover,
                targetKey: "popover",
                completion: .popoverOpened
            ),
            makeStep(
                target: .workspaceWindow,
                targetKey: "workspace",
                completion: .workspaceOpened
            ),
            makeStep(
                target: .taskInput,
                targetKey: "task_input",
                completion: .taskCreated(""),
                isOptional: true
            ),
            makeStep(
                target: .timeline,
                targetKey: "timeline",
                completion: .timeBlockSaved,
                isOptional: true
            ),
            makeStep(
                target: .edgeDock,
                targetKey: "edge_dock",
                completion: .edgeDockRevealed
            ),
            makeStep(
                target: .quickCapture,
                targetKey: "quick_capture",
                completion: .quickCaptureSaved
            ),
            makeStep(
                target: .pomodoro,
                targetKey: "pomodoro",
                completion: .pomodoroStarted,
                isOptional: true
            ),
            makeStep(
                target: .timeAnalytics,
                targetKey: "time_analytics",
                completion: .timeAnalyticsOpened
            )
        ]
    )

    /// A one-step flow for a single target. The step is the full tour's step for
    /// that target, so ids and localization keys stay identical.
    static func single(_ target: OnboardingTarget) -> OnboardingFlow {
        let step = full.steps.first { $0.target == target } ?? makeStep(target: target)
        return OnboardingFlow(
            id: target.rawValue,
            titleKey: full.titleKey,
            steps: [step]
        )
    }

    /// The one-step flow for `target`; same as `single(_:)`.
    static func step(for target: OnboardingTarget) -> OnboardingFlow {
        single(target)
    }
}

// MARK: - Step factory

extension OnboardingFlow {

    private static func makeStep(
        target: OnboardingTarget,
        targetKey: String? = nil,
        completion: OnboardingEvent.Kind?,
        isOptional: Bool = false
    ) -> OnboardingStep {
        let targetKey = targetKey ?? target.rawValue
        return OnboardingStep(
            id: targetKey.replacingOccurrences(of: "_", with: "-"),
            target: target,
            titleKey: "onboarding.step.\(targetKey).title",
            messageKey: "onboarding.step.\(targetKey).message",
            completion: completion,
            advancesOn: completion.map { [$0] } ?? [],
            isOptional: isOptional
        )
    }

    private static func makeStep(target: OnboardingTarget) -> OnboardingStep {
        switch target {
        case .statusItem:
            return makeStep(target: target, completion: .statusItemClicked)
        case .popover:
            return makeStep(target: target, completion: .popoverOpened)
        case .workspaceWindow:
            return makeStep(target: target, targetKey: "workspace", completion: .workspaceOpened)
        case .taskInput:
            return makeStep(target: target, completion: .taskCreated(""), isOptional: true)
        case .timeline:
            return makeStep(target: target, completion: .timeBlockSaved, isOptional: true)
        case .edgeDock:
            return makeStep(target: target, completion: .edgeDockRevealed)
        case .quickCapture:
            return makeStep(target: target, completion: .quickCaptureSaved)
        case .pomodoro:
            return makeStep(target: target, completion: .pomodoroStarted, isOptional: true)
        case .timeAnalytics:
            return makeStep(target: target, completion: .timeAnalyticsOpened)
        }
    }
}
