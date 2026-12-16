//
//  OnboardingState.swift
//  Calendr
//
//  Owner A — core onboarding domain.
//  Pure, value-type lifecycle and transition types used by the state machine.
//

import Foundation

/// Lifecycle phase of an onboarding run.
enum OnboardingPhase: Equatable, Sendable {
    case idle
    case running
    case paused(reason: OnboardingPauseReason)
    case finished
}

/// Why a run is paused. The coordinator uses this to explain the pause and to
/// decide how to resume.
enum OnboardingPauseReason: Equatable, Sendable {
    /// The window hosting the highlighted target was closed.
    case targetWindowClosed
    /// The target view could not be resolved (not on screen yet).
    case targetUnavailable
    /// The app lost focus (e.g. the user switched apps).
    case appInactive
}

/// The outward effects of one state machine event. The caller (coordinator)
/// observes these to update its relays, presentation and the store.
enum OnboardingTransition: Equatable, Sendable {
    /// The current step changed to `index`.
    case stepChanged(index: Int)
    /// The run paused for `reason`; the current step index is retained.
    case paused(reason: OnboardingPauseReason)
    /// A paused run resumed on the same step.
    case resumed
    /// The flow finished: completed normally or abandoned via skip.
    case finished(abandoned: Bool)
    /// Nothing changed.
    case noop
}
