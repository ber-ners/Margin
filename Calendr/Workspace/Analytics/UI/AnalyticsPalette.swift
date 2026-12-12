//
//  AnalyticsPalette.swift
//  Calendr
//
//  Appearance-aware colors and small drawing helpers shared by the Time
//  Analytics workspace charts. Values come from MarginTheme; no new palette.
//

import AppKit

/// Resolved colors for the current appearance. Rebuilt whenever the system or
/// workspace appearance changes, then handed to every chart view.
struct AnalyticsPalette {
    let isDark: Bool

    var primaryText: NSColor { MarginTheme.primaryText(isDark: isDark) }
    var secondaryText: NSColor { MarginTheme.secondaryText(isDark: isDark) }
    var subtleText: NSColor { MarginTheme.subtleText(isDark: isDark) }
    var gridLine: NSColor { MarginTheme.gridLineColor(isDark: isDark, major: false) }
    var gridLineMajor: NSColor { MarginTheme.gridLineColor(isDark: isDark, major: true) }
    var nestedOverlay: NSColor { MarginTheme.nestedOverlay(isDark: isDark) }
    var hairline: NSColor { MarginTheme.hairlineColor(isDark: isDark) }
    var segmentedBackground: NSColor { MarginTheme.segmentedBackground(isDark: isDark) }
    var activeSegment: NSColor { MarginTheme.activeSegmentBackground(isDark: isDark) }
    var selectedBackground: NSColor { MarginTheme.selectedBackground(isDark: isDark) }
    var warningOrange: NSColor { MarginTheme.warningOrange }
    var currentTimeRed: NSColor { MarginTheme.currentTimeRed }

    /// Stable category color. `colorHex` is authoritative; fall back to the
    /// uncategorized swatch for malformed values.
    func categoryColor(_ hex: String?) -> NSColor {
        MarginTheme.color(fromHex: hex ?? "") ?? MarginTheme.color(fromHex: AnalyticsCategory.uncategorized.colorHex)!
    }

    func readable(_ color: NSColor) -> NSColor {
        MarginTheme.readableAccent(color, isDark: isDark)
    }
}

enum AnalyticsDrawing {

    /// Rounded rectangle using a single corner radius, clamped to half the
    /// smaller side so short bars never fold over themselves.
    static func roundedRect(_ rect: CGRect, radius: CGFloat) -> CGPath {
        let r = max(0, min(radius, min(rect.width, rect.height) / 2))
        return CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
    }

    /// Top-corners-only rounded rect — used for bar columns sitting on a baseline.
    static func topRoundedRect(_ rect: CGRect, radius: CGFloat) -> CGPath {
        let r = max(0, min(radius, rect.width / 2, rect.height))
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY),
                    tangent2End: CGPoint(x: rect.maxX - r, y: rect.maxY), radius: r)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY),
                    tangent2End: CGPoint(x: rect.minX, y: rect.maxY - r), radius: r)
        path.closeSubpath()
        return path
    }

    /// Draws a single line of text vertically centered in a flipped NSView.
    static func drawText(
        _ text: String,
        at point: NSPoint,
        attributes: [NSAttributedString.Key: Any],
        align: NSTextAlignment = .left
    ) {
        let str = text as NSString
        let size = str.size(withAttributes: attributes)
        let x: CGFloat
        switch align {
        case .center: x = point.x - size.width / 2
        case .right: x = point.x - size.width
        default: x = point.x
        }
        str.draw(at: NSPoint(x: x, y: point.y - size.height / 2), withAttributes: attributes)
    }
}
