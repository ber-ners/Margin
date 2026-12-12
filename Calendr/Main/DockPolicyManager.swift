//
//  DockPolicyManager.swift
//  Calendr
//
//  Created for Margin's dynamic Dock icon policy.
//  Public macOS APIs only. Not wired into AppDelegate / MainViewController yet —
//  integration will own that wiring.
//

import AppKit

/// User-facing choice for whether the app shows a Dock icon.
enum DockVisibilityMode: String, CaseIterable {
    /// Dock icon follows the standalone main window: regular when open, accessory when closed.
    case automatic
    /// Always keep a regular Dock icon.
    case alwaysShow
    /// Never show a Dock icon; the app lives in the menu bar / Edge Dock only.
    case menuBarOnly

    var title: String {
        switch self {
        case .automatic: Strings.Settings.General.DockVisibility.automatic
        case .alwaysShow: Strings.Settings.General.DockVisibility.alwaysShow
        case .menuBarOnly: Strings.Settings.General.DockVisibility.menuBarOnly
        }
    }
}

/// Thin seam around `NSApp` activation-policy APIs so the Dock policy can be unit tested.
protocol ApplicationActivationManaging: AnyObject {
    var activationPolicy: NSApplication.ActivationPolicy { get }
    func setActivationPolicy(_ policy: NSApplication.ActivationPolicy) -> Bool
    func activate(ignoringOtherApps flag: Bool)
}

/// Production implementation backed by `NSApp`.
final class SystemApplicationActivationManager: ApplicationActivationManaging {
    var activationPolicy: NSApplication.ActivationPolicy { NSApp.activationPolicy() }

    func setActivationPolicy(_ policy: NSApplication.ActivationPolicy) -> Bool {
        NSApp.setActivationPolicy(policy)
    }

    func activate(ignoringOtherApps flag: Bool) {
        NSApp.activate(ignoringOtherApps: flag)
    }
}

/// Maps the user's Dock visibility preference and main-window state onto the app's
/// `NSApplication.ActivationPolicy`. Transitions are applied only when the desired
/// policy differs from the current one; a failed `setActivationPolicy` is retried on
/// the next update.
///
/// - Note: Call from the main thread; `NSApplication` activation APIs are main-thread only.
final class DockPolicyManager {

    private let application: ApplicationActivationManaging

    private(set) var mode: DockVisibilityMode = .automatic
    private(set) var isMainWindowVisible = false

    init(application: ApplicationActivationManaging = SystemApplicationActivationManager()) {
        self.application = application
    }

    var desiredActivationPolicy: NSApplication.ActivationPolicy {
        switch mode {
        case .automatic:
            return isMainWindowVisible ? .regular : .accessory
        case .alwaysShow:
            return .regular
        case .menuBarOnly:
            return .accessory
        }
    }

    func setMode(_ mode: DockVisibilityMode) {
        update(mode: mode, isMainWindowVisible: isMainWindowVisible)
    }

    func setMainWindowVisible(_ isMainWindowVisible: Bool) {
        update(mode: mode, isMainWindowVisible: isMainWindowVisible)
    }

    func update(mode: DockVisibilityMode, isMainWindowVisible: Bool) {
        self.mode = mode
        self.isMainWindowVisible = isMainWindowVisible
        applyPolicyIfNeeded()
    }

    private func applyPolicyIfNeeded() {
        let desired = desiredActivationPolicy
        guard application.activationPolicy != desired else { return }
        guard application.setActivationPolicy(desired) else { return }
        if desired == .regular {
            application.activate(ignoringOtherApps: true)
        }
    }
}
