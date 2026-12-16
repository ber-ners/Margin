//
//  OnboardingStore.swift
//  Calendr
//
//  Owner A — core onboarding domain.
//  Persistence boundary for onboarding progress. Never touches user data other
//  than the three dedicated keys; never requests permissions.
//

import Foundation

/// Persisted onboarding progress. The coordinator is the only writer in app
/// code; tests use `InMemoryOnboardingStore`.
protocol OnboardingStore: AnyObject {
    /// Whether the user genuinely finished the full interactive tour.
    var completed: Bool { get set }
    /// Marks the full tour as completed (writes the dedicated flag).
    func markCompleted()
    /// Id of the last flow the user started ("full", "status-item", ...).
    var lastFlowId: String? { get set }
    /// Whether the user skipped/postponed the tour (never confused with completion).
    var postponed: Bool { get set }
}

// MARK: - Keys

/// UserDefaults keys owned by onboarding. Keep in sync with the contract.
enum OnboardingDefaultsKey {
    static let completed = "margin.onboarding.completed"
    static let lastFlowId = "margin.onboarding.lastFlowId"
    static let postponed = "margin.onboarding.postponed"
}

// MARK: - UserDefaults store

/// Production store backed by injected `UserDefaults` (`.standard` by default,
/// a suite in tests). Only reads/writes the three onboarding keys.
final class UserDefaultsOnboardingStore: OnboardingStore {

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var completed: Bool {
        get { defaults.bool(forKey: OnboardingDefaultsKey.completed) }
        set { defaults.set(newValue, forKey: OnboardingDefaultsKey.completed) }
    }

    func markCompleted() {
        defaults.set(true, forKey: OnboardingDefaultsKey.completed)
    }

    var lastFlowId: String? {
        get { defaults.string(forKey: OnboardingDefaultsKey.lastFlowId) }
        set {
            if let newValue {
                defaults.set(newValue, forKey: OnboardingDefaultsKey.lastFlowId)
            } else {
                defaults.removeObject(forKey: OnboardingDefaultsKey.lastFlowId)
            }
        }
    }

    var postponed: Bool {
        get { defaults.bool(forKey: OnboardingDefaultsKey.postponed) }
        set { defaults.set(newValue, forKey: OnboardingDefaultsKey.postponed) }
    }
}

// MARK: - In-memory store

/// Deterministic store for tests and previews.
final class InMemoryOnboardingStore: OnboardingStore {

    var completed: Bool
    var lastFlowId: String?
    var postponed: Bool
    /// Number of times `markCompleted()` was called (useful for idempotence checks).
    private(set) var markCompletedCount = 0

    init(completed: Bool = false, lastFlowId: String? = nil, postponed: Bool = false) {
        self.completed = completed
        self.lastFlowId = lastFlowId
        self.postponed = postponed
    }

    func markCompleted() {
        completed = true
        markCompletedCount += 1
    }
}
