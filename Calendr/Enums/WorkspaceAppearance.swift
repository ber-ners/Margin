//
//  WorkspaceAppearance.swift
//  Calendr
//

import AppKit

/// Appearance of the main Workspace window.
enum WorkspaceAppearance: Int, CaseIterable {
    case liquidGlass = 2
    case glass = 0
    case opaque = 1

    var isTranslucent: Bool { self != .opaque }
}
