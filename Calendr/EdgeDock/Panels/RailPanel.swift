//
//  RailPanel.swift
//  Calendr
//
//  Created for Margin Edge Dock (Phase 1).
//  Public macOS APIs only.
//

import AppKit

/// Floating 64pt-wide module rail panel displaying `RailView`.
///
/// Never becomes key or main so hovering and clicking modules does not steal
/// focus from the active foreground application.
final class RailPanel: EdgeDockPanel {

    let railView: RailView

    init(contentRect: CGRect = .zero, railView: RailView = RailView()) {
        self.railView = railView
        super.init(
            contentRect: contentRect,
            material: .hudWindow,
            hasShadow: false,
            allowsKeyFocus: false
        )

        contentContainerView.addSubview(railView)
        railView.edges(equalTo: contentContainerView)
    }
}
