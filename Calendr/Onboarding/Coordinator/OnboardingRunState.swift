//
//  OnboardingRunState.swift
//  Calendr
//
//  Snapshot of a run driven by `OnboardingCoordinator`.
//

import Foundation

/// Current position and lifecycle of an onboarding run.
struct OnboardingRunState: Equatable, Sendable {
    let flow: OnboardingFlow
    let stepIndex: Int
    let phase: OnboardingPhase
}
