//
//  BubblePanel.swift
//  Calendr
//
//  Created for Margin Edge Dock (Phase 1).
//  Public macOS APIs only.
//

import AppKit

/// Floating detail/input bubble panel anchored beside `RailPanel`.
///
/// Supports opt-in non-activating keyboard focus (`allowsKeyFocus = true`)
/// so text fields inside the bubble can accept input without calling `NSApp.activate`.
final class BubblePanel: EdgeDockPanel {

    /// Invoked when the user presses Escape (`cancelOperation`) while the bubble is key.
    var onEscapePressed: (() -> Void)?

    override var acceptsFirstResponder: Bool {
        allowsKeyFocus
    }

    init(contentRect: CGRect = .zero, allowsKeyFocus: Bool = true) {
        super.init(
            contentRect: contentRect,
            material: .hudWindow,
            hasShadow: false,
            allowsKeyFocus: allowsKeyFocus
        )
    }

    override func cancelOperation(_ sender: Any?) {
        onEscapePressed?()
    }

    /// Makes the bubble key and focuses `responder` without activating `NSApp`.
    func activateForTextInput(responder: NSResponder?) {
        allowsKeyFocus = true
        makeFirstResponder(responder)
        makeKeyAndOrderFront(nil)
    }

    /// Clears first-responder focus inside the bubble without activating or ordering other windows.
    func resignKeyFocus() {
        makeFirstResponder(nil)
        allowsKeyFocus = false
    }
}
