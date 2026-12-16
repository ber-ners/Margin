//
//  OnboardingTargetResolver.swift
//  Calendr
//
//  Owner D — host wiring for interactive onboarding.
//  Resolves an `OnboardingTarget` to the real AppKit view that should be cut out
//  by the onboarding overlay. All host objects are injected by the app; nothing
//  here reaches into singletons, so the resolver can be exercised headlessly with
//  fake/window-backed views in tests.
//
//  Public macOS APIs only.
//

import AppKit

/// Weak, injected references to the real controls/views the onboarding highlights.
///
/// The host fills these in from `AppDelegate` / `MainViewController` /
/// `WorkspaceWindowController` / `EdgeDockController` and refreshes them whenever
/// the underlying objects are recreated (the popover is rebuilt on every
/// status-item click, the quick-capture panel is created lazily on first use).
final class OnboardingTargetViews {

    weak var statusItemButton: NSButton?
    weak var popoverView: NSView?
    weak var workspaceWindow: NSWindow?
    weak var taskInputView: NSView?
    weak var timelineView: NSView?
    weak var edgeDockView: NSView?
    weak var quickCaptureView: NSView?
    weak var pomodoroView: NSView?
    weak var timeAnalyticsView: NSView?

    init() {}

    /// The view registered for `target`, without visibility checks.
    @MainActor
    func registeredView(for target: OnboardingTarget) -> NSView? {
        switch target {
        case .statusItem: return statusItemButton
        case .popover: return popoverView
        case .workspaceWindow: return workspaceWindow?.contentView
        case .taskInput: return taskInputView
        case .timeline: return timelineView
        case .edgeDock: return edgeDockView
        case .quickCapture: return quickCaptureView
        case .pomodoro: return pomodoroView
        case .timeAnalytics: return timeAnalyticsView
        }
    }
}

/// `OnboardingTargetLocating` backed by `OnboardingTargetViews`.
///
/// Returns `nil` while a target is not on screen: the coordinator pauses on `nil`
/// and keeps polling the locator until the target becomes available again.
final class OnboardingTargetResolver: OnboardingTargetLocating {

    let views: OnboardingTargetViews

    init(views: OnboardingTargetViews) {
        self.views = views
    }

    @MainActor
    func view(for target: OnboardingTarget) -> NSView? {
        guard let view = views.registeredView(for: target) else { return nil }
        // Matches the protocol's `isTargetAvailable` semantics: the target must be
        // in a visible window and be laid out with non-zero bounds.
        guard let window = view.window, window.isVisible, !window.isMiniaturized else { return nil }
        guard !view.isHiddenOrHasHiddenAncestor, !view.bounds.isEmpty else { return nil }
        return view
    }
}
