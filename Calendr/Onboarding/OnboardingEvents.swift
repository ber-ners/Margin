//
//  OnboardingEvents.swift
//  Calendr
//
//  Owner A — core onboarding domain.
//  Business events that drive onboarding steps. Steps advance on real events
//  (task created, block saved, workspace opened, ...), never on overlay clicks.
//

import Foundation

/// A single onboarding event. The `kind` says what happened; `date` records when
/// (injected clock in production, fixed literals in tests).
struct OnboardingEvent: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        // Real business events.
        case statusItemClicked
        case popoverOpened
        case workspaceOpened
        case taskCreated(String)
        case timeBlockSaved
        case edgeDockRevealed
        case quickCaptureOpened
        case quickCaptureSaved
        case pomodoroStarted
        case pomodoroStopped
        case timeAnalyticsOpened

        // Shell / lifecycle events.
        case windowClosed(OnboardingTarget)
        case userSkipped
        case userBack
        case userAdvanced
        case userRestart
    }

    let kind: Kind
    let date: Date

    init(kind: Kind, date: Date = Date()) {
        self.kind = kind
        self.date = date
    }
}

extension OnboardingEvent.Kind {
    /// Whether this event is a user/shell command rather than a business event.
    /// `windowClosed` is handled specially by the state machine.
    var isCommand: Bool {
        switch self {
        case .userSkipped, .userBack, .userAdvanced, .userRestart:
            return true
        case .windowClosed:
            return true
        default:
            return false
        }
    }
}
