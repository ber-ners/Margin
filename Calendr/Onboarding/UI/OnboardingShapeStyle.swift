//
//  OnboardingShapeStyle.swift
//  Calendr
//
//  Pure geometry + style helpers for the onboarding overlay. No windows are created here,
//  so every function is deterministic and unit-testable.
//

import AppKit

enum OnboardingOverlayGeometry {

    /// Size of the coach-mark card used for placement decisions.
    static let cardSize = NSSize(width: 320, height: 148)

    /// Preferred gap between the highlighted cut-out and the coach-mark card.
    static let cardGap: CGFloat = 14

    /// Margin kept between the card and the screen's visible frame.
    static let screenMargin: CGFloat = 12

    /// Converts a highlight rect expressed in a window's base (bottom-left) coordinates
    /// into the coordinate space of `targetFrame`, a rect in screen coordinates
    /// (the overlay panel frame, normally a full screen frame).
    ///
    /// - Parameters:
    ///   - rectInWindow: rect in `window` base coords.
    ///   - windowFrame: the window's frame in screen coords.
    ///   - overlayFrame: the overlay's frame in screen coords (origin is usually (0, 0) and size the screen size).
    /// - Returns: the cut-out rect in overlay-local coordinates, or `nil` when empty.
    static func cutOutRect(
        rectInWindow: NSRect,
        windowFrame: NSRect,
        overlayFrame: NSRect
    ) -> NSRect? {
        guard let rectInWindow = sanitizedRect(rectInWindow) else { return nil }
        let screenRect = NSRect(
            x: windowFrame.minX + rectInWindow.minX,
            y: windowFrame.minY + rectInWindow.minY,
            width: rectInWindow.width,
            height: rectInWindow.height
        )
        return NSRect(
            x: screenRect.minX - overlayFrame.minX,
            y: screenRect.minY - overlayFrame.minY,
            width: screenRect.width,
            height: screenRect.height
        )
    }

    /// Intersects a cut-out rect with the overlay bounds; returns nil when there is no
    /// drawable overlap (off-screen / fully covered window).
    static func clampedCutOut(_ rect: NSRect, to bounds: NSRect) -> NSRect? {
        let clipped = rect.intersection(bounds)
        guard !clipped.isNull, clipped.width >= 1, clipped.height >= 1 else { return nil }
        return clipped
    }

    /// Preferred position for the coach-mark card: below the cut-out, aligned to its leading edge.
    /// Falls back to above, then right, then left when the preferred slot leaves the visible frame.
    /// The returned origin is always clamped into `visibleFrame` (screen coordinates).
    static func cardOrigin(cutOut: NSRect?, visibleFrame: NSRect, cardSize: NSSize = OnboardingOverlayGeometry.cardSize) -> NSPoint {
        let margin = screenMargin
        let gap = cardGap
        let maxX = visibleFrame.maxX - cardSize.width - margin
        let maxY = visibleFrame.maxY - cardSize.height - margin
        let minX = visibleFrame.minX + margin
        let minY = visibleFrame.minY + margin

        func clamp(_ p: NSPoint) -> NSPoint {
            let x = max(minX, min(p.x, max(minX, maxX)))
            let y = max(minY, min(p.y, max(minY, maxY)))
            return NSPoint(x: x, y: y)
        }

        guard let cutOut else {
            // No highlight: bottom-center of the screen's visible frame.
            return clamp(NSPoint(x: visibleFrame.midX - cardSize.width / 2,
                                 y: visibleFrame.minY + margin + 8))
        }

        let prefersLeading = cutOut.minX
        let prefersTrailing = cutOut.maxX - cardSize.width
        let xBelow = cutOut.midX - cardSize.width / 2

        // 1. Below the cut-out (card sits under the target: lower y in AppKit coordinates).
        let below = NSPoint(x: xBelow, y: cutOut.minY - gap - cardSize.height)
        if below.y >= minY { return clamp(NSPoint(x: prefersLeading, y: below.y)) }

        // 2. Above the cut-out.
        let above = NSPoint(x: prefersLeading, y: cutOut.maxY + gap)
        if above.y <= maxY { return clamp(above) }

        // 3. Right of the cut-out.
        let right = NSPoint(x: cutOut.maxX + gap, y: cutOut.midY - cardSize.height / 2)
        if right.x + cardSize.width <= visibleFrame.maxX - margin { return clamp(right) }

        // 4. Left of the cut-out.
        let left = NSPoint(x: cutOut.minX - gap - cardSize.width, y: cutOut.midY - cardSize.height / 2)
        if left.x >= minX { return clamp(left) }

        // Fallback with trimmed alignment hint — clamp handles the rest.
        _ = prefersTrailing
        return clamp(below)
    }

    /// Which side of the cut-out the card was placed on (drives the pointer direction).
    enum CardSide: Equatable {
        case above, below, left, right, none
    }

    static func cardSide(cutOut: NSRect?, cardOrigin origin: NSPoint, cardSize: NSSize = OnboardingOverlayGeometry.cardSize) -> CardSide {
        guard let cutOut else { return .none }
        let card = NSRect(origin: origin, size: cardSize)
        if card.maxY <= cutOut.minY { return .below }
        if card.minY >= cutOut.maxY { return .above }
        if card.minX >= cutOut.maxX { return .right }
        if card.maxX <= cutOut.minX { return .left }
        return .none
    }

    /// Picks the screen an overlay should live on: the screen whose frame contains the
    /// window's center, else the one with the largest intersection, else `screens.first`.
    static func screenIndex(forWindowFrame frame: NSRect, in screens: [NSScreen]) -> Int {
        guard !screens.isEmpty else { return 0 }
        let center = NSPoint(x: frame.midX, y: frame.midY)
        if let idx = screens.firstIndex(where: { NSMouseInRect(center, $0.frame, false) }) {
            return idx
        }
        var best = 0
        var bestArea: CGFloat = 0
        for (idx, screen) in screens.enumerated() {
            let inter = screen.frame.intersection(frame)
            let area = inter.isNull ? 0 : inter.width * inter.height
            if area > bestArea {
                bestArea = area
                best = idx
            }
        }
        return best
    }

    /// The cut-out rect in window base coords for a view, guarded against zero/infinite values.
    static func sanitizedRect(_ rect: NSRect) -> NSRect? {
        guard rect.width.isFinite, rect.height.isFinite,
              rect.origin.x.isFinite, rect.origin.y.isFinite,
              rect.width > 0, rect.height > 0 else { return nil }
        return rect
    }
}

enum OnboardingOverlayStyle {

    /// Dim color adapts to appearance: black at ~0.28 alpha in light mode, ~0.45 in dark mode.
    static func dimColor(isDark: Bool) -> NSColor {
        NSColor.black.withAlphaComponent(isDark ? 0.45 : 0.28)
    }

    /// Accent ring color from MarginTheme (same-hue translucent fill, boosted for the 1pt ring).
    static func ringColor(isDark: Bool) -> NSColor {
        MarginTheme.pomodoroGreen.withAlphaComponent(isDark ? 0.95 : 0.85)
    }

    /// Soft outer glow around the cut-out.
    static func glowColor(isDark: Bool) -> NSColor {
        MarginTheme.glowColor(accent: MarginTheme.pomodoroGreen).withAlphaComponent(isDark ? 0.45 : 0.32)
    }

    static let ringWidth: CGFloat = 1.5
    static let ringCornerRadius: CGFloat = 8
    static let glowBlurRadius: CGFloat = 10

    /// Fade duration in seconds; 0 when Reduce Motion is on.
    static let fadeDuration: TimeInterval = 0.16

    static func fadeDuration(reduceMotion: Bool) -> TimeInterval {
        reduceMotion ? 0 : fadeDuration
    }

    /// Whether the system currently asks for Reduce Motion.
    static var systemReduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
}

/// Tiny localization helper so the overlay does not depend on generated Strings.
enum OnboardingL10n {
    static func string(_ key: String) -> String {
        NSLocalizedString(key, bundle: .main, comment: "")
    }
}
