//
//  MarginTheme.swift
//  Calendr
//
//  Token Monitor-aligned 4-layer color palette for Margin's native Workspace UI.
//  Public macOS APIs only.
//

import AppKit

/// `NSView` root container that reliably notifies controllers when attached to a window
/// or when the system/app appearance changes (avoiding unreliable KVO on `effectiveAppearance`).
class AppearanceObservingView: NSView {

    var onAppearanceChanged: (() -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onAppearanceChanged?()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChanged?()
    }
}

/// Shared Token Monitor-aligned 4-layer color system:
/// 1. Cool slate gray base (`#303438`) with high-opacity backing + subtle cold-white hairline borders.
/// 2. Soft cold-white primary text (`#eef5fb`), cool gray-blue secondary text (`#a3adbb`),
///    and alpha-layered nested surfaces (`rgba(255, 255, 255, 0.05)`).
/// 3. Accent colors with same-hue translucent fills (`16%` / `20%`) and contrast validation.
/// 4. Warm orange / coral-red alert and current-time accents (`#f4a073` / `#f47788`).
enum MarginTheme {

    static func isDark(_ appearance: NSAppearance = NSApp.effectiveAppearance) -> Bool {
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    // MARK: - Layer 1: Base Surfaces & Hairlines

    static func sidebarBackground(isDark: Bool) -> NSColor {
        isDark
            ? NSColor(srgbRed: 43 / 255, green: 47 / 255, blue: 51 / 255, alpha: 0.94)
            : NSColor(srgbRed: 244 / 255, green: 246 / 255, blue: 248 / 255, alpha: 0.94)
    }

    static func canvasBackground(isDark: Bool) -> NSColor {
        isDark
            ? NSColor(srgbRed: 48 / 255, green: 52 / 255, blue: 56 / 255, alpha: 0.92)
            : NSColor(srgbRed: 252 / 255, green: 252 / 255, blue: 253 / 255, alpha: 0.96)
    }

    static func popoverBackground(isDark: Bool) -> NSColor {
        isDark
            ? NSColor(srgbRed: 48 / 255, green: 52 / 255, blue: 56 / 255, alpha: 0.96)
            : NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.96)
    }

    static func hairlineColor(isDark: Bool, elevated: Bool = false) -> NSColor {
        if isDark {
            return NSColor(srgbRed: 232 / 255, green: 238 / 255, blue: 244 / 255, alpha: elevated ? 0.16 : 0.10)
        } else {
            return NSColor(srgbRed: 24 / 255, green: 28 / 255, blue: 36 / 255, alpha: elevated ? 0.15 : 0.09)
        }
    }

    static func gridLineColor(isDark: Bool, major: Bool) -> NSColor {
        if isDark {
            return NSColor(srgbRed: 232 / 255, green: 238 / 255, blue: 244 / 255, alpha: major ? 0.09 : 0.04)
        } else {
            return NSColor(srgbRed: 24 / 255, green: 28 / 255, blue: 36 / 255, alpha: major ? 0.08 : 0.04)
        }
    }

    // MARK: - Layer 2: Text & Nested Surfaces

    static func primaryText(isDark: Bool) -> NSColor {
        isDark
            ? NSColor(srgbRed: 238 / 255, green: 245 / 255, blue: 251 / 255, alpha: 1) // #eef5fb
            : NSColor(srgbRed: 28 / 255, green: 30 / 255, blue: 34 / 255, alpha: 1)
    }

    static func secondaryText(isDark: Bool) -> NSColor {
        isDark
            ? NSColor(srgbRed: 163 / 255, green: 173 / 255, blue: 187 / 255, alpha: 1) // #a3adbb
            : NSColor(srgbRed: 96 / 255, green: 104 / 255, blue: 116 / 255, alpha: 1)
    }

    static func subtleText(isDark: Bool) -> NSColor {
        secondaryText(isDark: isDark).withAlphaComponent(isDark ? 0.72 : 0.78)
    }

    static func nestedOverlay(isDark: Bool, alpha: CGFloat = 0.05) -> NSColor {
        isDark
            ? NSColor.white.withAlphaComponent(alpha)
            : NSColor(srgbRed: 15 / 255, green: 18 / 255, blue: 24 / 255, alpha: alpha)
    }

    // MARK: - Layer 3: Accents & Same-Hue Translucent Fills

    static let presetPaletteHexes: [(name: String, hex: String)] = [
        ("Blue", "#4285f4"),
        ("Teal", "#49a3b0"),
        ("Purple", "#9b7ede"),
        ("Amber", "#d4a359"),
        ("Sage", "#52b788"),
        ("Coral", "#f47788")
    ]

    static func readableAccent(_ color: NSColor, isDark: Bool) -> NSColor {
        let base = isDark ? canvasBackground(isDark: true) : canvasBackground(isDark: false)
        let ratio = contrastRatio(color, base)
        return ratio < 1.8 ? primaryText(isDark: isDark) : color
    }

    static func blockFill(accent: NSColor, isDark: Bool, isHovered: Bool = false) -> NSColor {
        let baseAlpha: CGFloat = isDark ? 0.16 : 0.13
        let hoverAlpha: CGFloat = isDark ? 0.23 : 0.20
        return accent.withAlphaComponent(isHovered ? hoverAlpha : baseAlpha)
    }

    static func blockBorder(accent: NSColor, isDark: Bool, isSelected: Bool = false) -> NSColor {
        if isSelected {
            return accent.withAlphaComponent(isDark ? 0.78 : 0.72)
        }
        return accent.withAlphaComponent(isDark ? 0.28 : 0.26)
    }

    static func trackFill(accent: NSColor) -> NSColor {
        accent.withAlphaComponent(0.16)
    }

    static func ringTrack(accent: NSColor) -> NSColor {
        accent.withAlphaComponent(0.20)
    }

    static func glowColor(accent: NSColor) -> NSColor {
        accent.withAlphaComponent(0.55)
    }

    // MARK: - Layer 4: Alert & Current-Time Accents

    static let warningOrange = NSColor(srgbRed: 244 / 255, green: 160 / 255, blue: 115 / 255, alpha: 1) // #f4a073
    static let currentTimeRed = NSColor(srgbRed: 244 / 255, green: 119 / 255, blue: 136 / 255, alpha: 1) // #f47788
    static let todayBadgeFill = NSColor(srgbRed: 238 / 255, green: 245 / 255, blue: 251 / 255, alpha: 1)

    // MARK: - Hex & Contrast Helpers

    static func color(fromHex hex: String) -> NSColor? {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") {
            cleaned.removeFirst()
        }
        guard cleaned.count == 6, let value = UInt32(cleaned, radix: 16) else {
            return nil
        }
        let r = CGFloat((value >> 16) & 0xFF) / 255.0
        let g = CGFloat((value >> 8) & 0xFF) / 255.0
        let b = CGFloat(value & 0xFF) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
    }

    static func hexString(from color: NSColor) -> String {
        let srgb = color.usingColorSpace(.sRGB) ?? color
        let r = Int(round(srgb.redComponent * 255))
        let g = Int(round(srgb.greenComponent * 255))
        let b = Int(round(srgb.blueComponent * 255))
        return String(format: "#%02x%02x%02x", r, g, b)
    }

    static func contrastRatio(_ c1: NSColor, _ c2: NSColor) -> CGFloat {
        let l1 = relativeLuminance(c1)
        let l2 = relativeLuminance(c2)
        let bright = max(l1, l2)
        let dark = min(l1, l2)
        return (bright + 0.05) / (dark + 0.05)
    }

    private static func relativeLuminance(_ color: NSColor) -> CGFloat {
        let srgb = color.usingColorSpace(.sRGB) ?? color
        func linearize(_ v: CGFloat) -> CGFloat {
            v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        let r = linearize(srgb.redComponent)
        let g = linearize(srgb.greenComponent)
        let b = linearize(srgb.blueComponent)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }
}
