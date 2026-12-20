//
//  OnboardingFirstLaunch.swift
//  Calendr
//
//  Pure first-launch invitation decision table, kept free of AppKit so it is
//  unit-tested headlessly.
//

import Foundation

enum OnboardingFirstLaunch {

    /// Decides whether Margin should offer the Workspace onboarding on launch.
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
}
