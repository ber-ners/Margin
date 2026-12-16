//
//  OnboardingTarget.swift
//  Calendr
//
//  Owner A — core onboarding domain.
//  The real Margin controls the interactive onboarding can highlight.
//

import AppKit

/// A real control in the Margin UI that an onboarding step points at.
///
/// The raw value is a stable, locale-independent identifier. It is used for
/// persistence and diagnostics only; localized names come from strings keys.
enum OnboardingTarget: String, CaseIterable, Sendable {
    /// Menu bar icon.
    case statusItem = "status_item"
    /// Margin popover after clicking the status item.
    case popover
    /// Workspace main window.
    case workspaceWindow = "workspace_window"
    /// Task/composer input inside Workspace.
    case taskInput = "task_input"
    /// Timeline canvas where blocks are dropped.
    case timeline
    /// Edge dock rail/peek.
    case edgeDock = "edge_dock"
    /// Quick capture panel.
    case quickCapture = "quick_capture"
    /// Pomodoro / focus control.
    case pomodoro
    /// Time analytics panel.
    case timeAnalytics = "time_analytics"
}

/// Resolves an `OnboardingTarget` to the AppKit view the overlay should cut out.
///
/// Implemented by the host wiring using real views. Returning `nil` means the
/// target is not on screen right now; the coordinator pauses the run and retries.
@MainActor
protocol OnboardingTargetLocating {
    func view(for target: OnboardingTarget) -> NSView?
}

extension OnboardingTargetLocating {
    /// Default: a target is available when its view is in a visible window.
    /// `@MainActor` because it touches AppKit view state.
    @MainActor
    func isTargetAvailable(_ target: OnboardingTarget) -> Bool {
        guard let view = view(for: target) else { return false }
        guard let window = view.window, window.isVisible else { return false }
        return !view.isHidden && !view.bounds.isEmpty
    }
}

/// What the overlay should cut out: an AppKit window and a rectangle inside it.
///
/// `rectInWindow` uses AppKit bottom-left coordinates in the window's base
/// coordinate space (the result of `view.convert(view.bounds, to: nil)`).
struct OnboardingHighlight: Equatable {
    let window: NSWindow
    let rectInWindow: NSRect
}

extension OnboardingHighlight: @unchecked Sendable {}
