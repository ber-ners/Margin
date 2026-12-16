//
//  OnboardingFirstLaunch.swift
//  Calendr
//
//  Owner D — host wiring for interactive onboarding.
//  Pure first-launch invitation decision + the invite flow, kept free of AppKit so
//  the decision table is unit-tested headlessly.
//
//  Public macOS APIs only.
//

import Foundation

enum OnboardingFirstLaunch {

    /// Decides whether Margin should offer the interactive onboarding on launch.
    ///
    /// Never invites while running tests, UI tests or Xcode previews. Otherwise the
    /// guide is only offered for a new workspace, never an existing data store,
    /// and never after the user has completed or skipped it.
    static func shouldInvite(
        store: OnboardingStore,
        isUITesting: Bool,
        isTesting: Bool,
        isPreview: Bool,
        isFreshWorkspace: Bool = true
    ) -> Bool {
        guard isFreshWorkspace, !isUITesting, !isTesting, !isPreview else { return false }
        if store.completed { return false }
        if store.postponed { return false }
        return true
    }

    /// The flow started by the first-launch invite (or by "Restart full guide").
    static func inviteFlow() -> OnboardingFlow { .full }
}

extension OnboardingFlow {

    /// Alias for the first-launch / "restart full guide" flow.
    static var invite: OnboardingFlow { .full }
}
