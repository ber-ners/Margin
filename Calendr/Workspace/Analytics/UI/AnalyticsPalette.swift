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
    var todayColumn: NSColor { MarginTheme.todayColumnBackground(isDark: isDark) }
    var warningOrange: NSColor { MarginTheme.warningOrange }
    var currentTimeRed: NSColor { MarginTheme.currentTimeRed }
    /// Unified color for real focus, independent of the task's list color.
    var focusGreen: NSColor { MarginTheme.pomodoroGreen }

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

    /// Top-corners-only rounded rect in a flipped view (minY is top, maxY is baseline).
    static func topRoundedRect(_ rect: CGRect, radius: CGFloat) -> CGPath {
        let r = max(0, min(radius, rect.width / 2, rect.height))
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY),
                    tangent2End: CGPoint(x: rect.minX + r, y: rect.minY), radius: r)
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY),
                    tangent2End: CGPoint(x: rect.maxX, y: rect.minY + r), radius: r)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }

    /// Bottom-corners-only rounded rect in a flipped view (minY is top, maxY is baseline).
    static func bottomRoundedRect(_ rect: CGRect, radius: CGFloat) -> CGPath {
        let r = max(0, min(radius, rect.width / 2, rect.height))
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY),
                    tangent2End: CGPoint(x: rect.maxX - r, y: rect.maxY), radius: r)
        path.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY),
                    tangent2End: CGPoint(x: rect.minX, y: rect.maxY - r), radius: r)
        path.closeSubpath()
        return path
    }

    /// Multiplies a color's existing alpha instead of replacing it, preserving
    /// translucent MarginTheme tokens such as `nestedOverlay`.
    static func scalingAlpha(of color: NSColor, by factor: CGFloat) -> NSColor {
        let base = color.usingColorSpace(.sRGB) ?? color
        return base.withAlphaComponent(base.alphaComponent * max(0, min(1, factor)))
    }

    enum AxisUnit {
        case seconds, minutes, hours

        var divisor: CGFloat {
            switch self {
            case .seconds: return 1
            case .minutes: return 60
            case .hours: return 3600
            }
        }

        var suffix: String {
            switch self {
            case .seconds: return "s"
            case .minutes: return "m"
            case .hours: return "h"
            }
        }
    }

    struct AxisScale: Equatable {
        let maxSeconds: CGFloat
        let steps: Int
        let unit: AxisUnit
    }

    static func axisScale(forPeakSeconds peak: CGFloat, defaultEmptySeconds: CGFloat = 1800) -> AxisScale {
        let effective = peak > 0 ? peak : max(defaultEmptySeconds, 1)
        if effective < 60 {
            let candidates: [(CGFloat, Int)] = [(15, 3), (30, 3), (60, 3)]
            let match = candidates.first(where: { $0.0 >= effective }) ?? (60, 3)
            return AxisScale(maxSeconds: match.0, steps: match.1, unit: .seconds)
        }
        if effective <= 3600 {
            let minutes = effective / 60
            let candidates: [(CGFloat, Int)] = [(3, 3), (6, 3), (12, 3), (15, 3), (30, 3), (45, 3), (60, 3)]
            let match = candidates.first(where: { $0.0 >= minutes }) ?? (60, 3)
            return AxisScale(maxSeconds: match.0 * 60, steps: match.1, unit: .minutes)
        }
        let hours = effective / 3600
        let candidates: [(CGFloat, Int)] = [(2, 2), (3, 3), (4, 4), (6, 3), (8, 4), (12, 3), (16, 4), (24, 4)]
        if let match = candidates.first(where: { $0.0 >= hours }) {
            return AxisScale(maxSeconds: match.0 * 3600, steps: match.1, unit: .hours)
        }
        let exp = pow(10, floor(log10(hours)))
        let normalized = hours / exp
        let largeCandidates: [(CGFloat, Int)] = [(1.2, 3), (2, 4), (3, 3), (4, 4), (6, 3), (8, 4), (12, 3)]
        let match = largeCandidates.first(where: { $0.0 >= normalized }) ?? (12, 3)
        return AxisScale(maxSeconds: match.0 * exp * 3600, steps: match.1, unit: .hours)
    }

    static func axisLabel(forSeconds seconds: CGFloat, unit: AxisUnit) -> String {
        let scaled = seconds / unit.divisor
        let rounded = scaled.rounded()
        if abs(scaled - rounded) < 0.05 {
            return "\(Int(rounded))\(unit.suffix)"
        }
        return String(format: "%.1f%@", scaled, unit.suffix)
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
