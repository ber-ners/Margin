//
//  OnboardingStep.swift
//  Calendr
//
//  Owner A — core onboarding domain.
//  A single, immutable onboarding step.
//

import Foundation

/// One step of an onboarding flow: highlights one `target` and completes when one
/// of its `advancesOn` events arrives.
///
/// An informational step has `completion == nil`; it never advances on a business
/// event and is only left through `userAdvanced` (or back/skip).
struct OnboardingStep: Equatable, Sendable {
    /// Stable, unique id within the flow (e.g. "status-item").
    let id: String
    /// The real Margin control this step highlights.
    let target: OnboardingTarget
    /// Localization key for the step title.
    let titleKey: String
    /// Localization key for the step message.
    let messageKey: String
    /// The primary completion event, or `nil` for an informational step.
    let completion: OnboardingEvent.Kind?
    /// Any of these events completes the step.
    let advancesOn: [OnboardingEvent.Kind]
    /// Optional steps are still shown, but can be skipped freely without a real event.
    let isOptional: Bool

    init(
        id: String,
        target: OnboardingTarget,
        titleKey: String,
        messageKey: String,
        completion: OnboardingEvent.Kind?,
        advancesOn: [OnboardingEvent.Kind],
        isOptional: Bool
    ) {
        self.id = id
        self.target = target
        self.titleKey = titleKey
        self.messageKey = messageKey
        self.completion = completion
        self.advancesOn = advancesOn
        self.isOptional = isOptional
    }
}

extension OnboardingStep {
    /// Whether `kind` completes this step.
    ///
    /// `userAdvanced` completes any step: the coach mark always offers a way
    /// forward, so a user is never stuck when a real event cannot happen (for
    /// example the Workspace window is already open).
    /// `windowClosed` is a lifecycle event, never a completion event.
    func advances(on kind: OnboardingEvent.Kind) -> Bool {
        if case .windowClosed = kind { return false }
        if case .userSkipped = kind { return false }
        if case .userBack = kind { return false }
        if case .userRestart = kind { return false }
        if kind == .userAdvanced {
            return true
        }
        if advancesOn.contains(where: { Self.sameEventKind($0, kind) }) {
            return true
        }
        return completion.map { Self.sameEventKind($0, kind) } ?? false
    }

    /// Event kinds that carry a payload (e.g. `.taskCreated(String)`) match by
    /// kind, not by payload value: any created task completes the step.
    private static func sameEventKind(_ lhs: OnboardingEvent.Kind, _ rhs: OnboardingEvent.Kind) -> Bool {
        switch (lhs, rhs) {
        case (.taskCreated, .taskCreated):
            return true
        case (.windowClosed(let a), .windowClosed(let b)):
            return a == b
        default:
            return lhs == rhs
        }
    }

    /// Whether the step advances on a real business event.
    var isEventDriven: Bool {
        completion != nil || advancesOn.contains { !$0.isCommand }
    }
}
