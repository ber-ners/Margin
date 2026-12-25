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
/// 1. Charcoal canvas (`#242628`) with high-opacity backing + subtle cold-white hairline borders.
/// 2. Soft cold-white primary text (`#eef5fb`), cool gray-blue secondary text (`#a3adbb`),
///    and alpha-layered nested surfaces (`rgba(255, 255, 255, 0.05)`).
/// 3. Accent colors with same-hue translucent fills (`16%` / `20%`) and contrast validation.
/// 4. Warm orange / coral-red alert and current-time accents (`#f4a073` / `#f47788`).
enum MarginTheme {

    static func isDark(_ appearance: NSAppearance = NSApp.effectiveAppearance) -> Bool {
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    /// Mirrors the Workspace window appearance preference so the color helpers
    /// below can resolve the exact Solid palette. Kept in sync by the workspace
    /// views whenever the preference changes.
    static var workspaceAppearance: WorkspaceAppearance = .glass

    private static func isSolidDark(_ isDark: Bool) -> Bool {
        isDark && workspaceAppearance == .opaque
    }

    // MARK: - Layer 1: Base Surfaces & Hairlines

    static func sidebarBackground(isDark: Bool) -> NSColor {
        if isSolidDark(isDark) {
            return NSColor(srgbRed: 48 / 255, green: 52 / 255, blue: 55 / 255, alpha: 1) // #303437
        }
        return isDark
            ? NSColor(srgbRed: 48 / 255, green: 52 / 255, blue: 55 / 255, alpha: 1)
            : NSColor(srgbRed: 244 / 255, green: 246 / 255, blue: 248 / 255, alpha: 0.94)
    }

    static func canvasBackground(isDark: Bool) -> NSColor {
        if isSolidDark(isDark) {
            return NSColor(srgbRed: 37 / 255, green: 39 / 255, blue: 41 / 255, alpha: 1) // #252729
        }
        return isDark
            ? NSColor(srgbRed: 36 / 255, green: 38 / 255, blue: 40 / 255, alpha: 1)
            : NSColor(srgbRed: 252 / 255, green: 252 / 255, blue: 253 / 255, alpha: 0.96)
    }

    static func clampedGlassAlpha(_ opacity: Int) -> CGFloat {
        CGFloat(max(0, min(100, opacity))) / 100.0
    }

    /// Scales the underlying `NSVisualEffectView` alpha linearly from `0` (clear)
    /// to `1` (full frosted glass) independently of the tint overlay opacity.
    static func glassBlurAlpha(_ blur: Int) -> CGFloat {
        clampedGlassAlpha(blur)
    }

    static func workspaceMaterial(isDark: Bool) -> NSVisualEffectView.Material {
        isDark ? .hudWindow : .contentBackground
    }

    /// Color cast laid over the window's frosted glass so the wallpaper
    /// remains visible while the slate/white branding and text stay legible.
    static func sidebarGlassTint(isDark: Bool, opacity: Int = 35) -> NSColor {
        let baseAlpha = clampedGlassAlpha(opacity)
        let alpha = opacity <= 0 ? 0 : min(1, baseAlpha + 0.04)
        return isDark
            ? NSColor(srgbRed: 48 / 255, green: 52 / 255, blue: 55 / 255, alpha: alpha)
            : NSColor(srgbRed: 244 / 255, green: 246 / 255, blue: 248 / 255, alpha: alpha)
    }

    static func canvasGlassTint(isDark: Bool, opacity: Int = 35) -> NSColor {
        let alpha = clampedGlassAlpha(opacity)
        return isDark
            ? NSColor(srgbRed: 36 / 255, green: 38 / 255, blue: 40 / 255, alpha: alpha)
            : NSColor(srgbRed: 252 / 255, green: 252 / 255, blue: 253 / 255, alpha: alpha)
    }

    /// Adaptive tint glaze passed to `NSGlassEffectView.tintColor` in Liquid Glass mode.
    /// Returns `nil` at `0%` for pure optical refraction and scales gently with the opacity
    /// slider so calendar grids and task text stay crisp over bright wallpapers.
    static func workspaceLiquidGlassTint(isDark: Bool, opacity: Int = 35) -> NSColor? {
        let t = clampedGlassAlpha(opacity)
        guard t > 0.005 else { return nil }
        let alpha = t * (isDark ? 0.42 : 0.46)
        return isDark
            ? NSColor(srgbRed: 26 / 255, green: 30 / 255, blue: 36 / 255, alpha: alpha)
            : NSColor(srgbRed: 248 / 255, green: 250 / 255, blue: 254 / 255, alpha: alpha)
    }

    static func popoverBackground(isDark: Bool) -> NSColor {
        isDark
            ? NSColor(srgbRed: 48 / 255, green: 52 / 255, blue: 56 / 255, alpha: 0.96)
            : NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.96)
    }

    static func hairlineColor(isDark: Bool, elevated: Bool = false) -> NSColor {
        if isDark {
            return NSColor(srgbRed: 232 / 255, green: 238 / 255, blue: 244 / 255, alpha: elevated ? 0.20 : 0.14)
        } else {
            return NSColor(srgbRed: 24 / 255, green: 28 / 255, blue: 36 / 255, alpha: elevated ? 0.18 : 0.12)
        }
    }

    /// Subtle top-to-bottom specular rim colors for 1px card highlights.
    /// Crisp cool-white top facet tapering smoothly in dark mode; restrained
    /// and clean in light mode to avoid blown-out white edges.
    static func cardRimColors(isDark: Bool, isHovered: Bool = false) -> (top: NSColor, mid: NSColor, bottom: NSColor) {
        if isDark {
            return (
                top: NSColor(srgbRed: 240 / 255, green: 246 / 255, blue: 252 / 255, alpha: isHovered ? 0.28 : 0.20),
                mid: NSColor(srgbRed: 232 / 255, green: 238 / 255, blue: 244 / 255, alpha: isHovered ? 0.08 : 0.05),
                bottom: NSColor(srgbRed: 232 / 255, green: 238 / 255, blue: 244 / 255, alpha: 0.0)
            )
        } else {
            return (
                top: NSColor.white.withAlphaComponent(isHovered ? 0.50 : 0.34),
                mid: NSColor.white.withAlphaComponent(isHovered ? 0.12 : 0.06),
                bottom: NSColor.white.withAlphaComponent(0.0)
            )
        }
    }

    static func gridLineColor(isDark: Bool, major: Bool) -> NSColor {
        if isDark {
            return NSColor(srgbRed: 232 / 255, green: 238 / 255, blue: 244 / 255, alpha: major ? 0.12 : 0.05)
        } else {
            return NSColor(srgbRed: 24 / 255, green: 28 / 255, blue: 36 / 255, alpha: major ? 0.11 : 0.05)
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

    // MARK: - Solid palette (dark appearance)

    /// Current-day column background — solid #2A2C2E, glass keeps its faint overlay.
    static func todayColumnBackground(isDark: Bool) -> NSColor {
        if isSolidDark(isDark) {
            return NSColor(srgbRed: 42 / 255, green: 44 / 255, blue: 46 / 255, alpha: 1) // #2A2C2E
        }
        return nestedOverlay(isDark: isDark, alpha: 0.028)
    }

    /// Quick-capture input box — solid #383C3F, glass keeps its faint overlay.
    static func inputBackground(isDark: Bool) -> NSColor {
        if isSolidDark(isDark) {
            return NSColor(srgbRed: 56 / 255, green: 60 / 255, blue: 63 / 255, alpha: 1) // #383C3F
        }
        return nestedOverlay(isDark: isDark, alpha: 0.05)
    }

    /// Selected navigation row / active list — solid #444649, glass keeps its overlay.
    static func selectedBackground(isDark: Bool) -> NSColor {
        if isSolidDark(isDark) {
            return NSColor(srgbRed: 68 / 255, green: 70 / 255, blue: 73 / 255, alpha: 1) // #444649
        }
        return nestedOverlay(isDark: isDark, alpha: 0.09)
    }

    /// Segmented control / pill container — solid #2F3133, glass keeps its overlay.
    static func segmentedBackground(isDark: Bool) -> NSColor {
        if isSolidDark(isDark) {
            return NSColor(srgbRed: 47 / 255, green: 49 / 255, blue: 51 / 255, alpha: 1) // #2F3133
        }
        return nestedOverlay(isDark: isDark, alpha: 0.05)
    }

    /// Active segment / today button — solid #484A4B, glass keeps its overlay.
    static func activeSegmentBackground(isDark: Bool) -> NSColor {
        if isSolidDark(isDark) {
            return NSColor(srgbRed: 72 / 255, green: 74 / 255, blue: 75 / 255, alpha: 1) // #484A4B
        }
        return nestedOverlay(isDark: isDark, alpha: 0.12)
    }

    /// Outer window outline — solid #555B5F, glass uses the hairline.
    static func windowBorder(isDark: Bool) -> NSColor {
        if isSolidDark(isDark) {
            return NSColor(srgbRed: 85 / 255, green: 91 / 255, blue: 95 / 255, alpha: 1) // #555B5F
        }
        return hairlineColor(isDark: isDark)
    }

    // MARK: - Layer 3: Accents & Same-Hue Translucent Fills

    static let presetPaletteHexes: [(name: String, hex: String)] = [
        (Strings.paletteBlue, "#4285f4"),
        (Strings.paletteTeal, "#49a3b0"),
        (Strings.palettePurple, "#9b7ede"),
        (Strings.paletteAmber, "#d4a359"),
        (Strings.paletteSage, "#52b788"),
        (Strings.paletteCoral, "#f47788"),
        (Strings.paletteRed, "#e15252"),
        (Strings.paletteOrange, "#eb803d"),
        (Strings.paletteOlive, "#8fa843"),
        (Strings.paletteSky, "#439fcf"),
        (Strings.palettePink, "#d760ac"),
        (Strings.paletteSlate, "#8593a7")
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
    static let pomodoroGreen = NSColor(srgbRed: 62 / 255, green: 184 / 255, blue: 160 / 255, alpha: 1) // #3eb8a0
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

    /// Draws a single-line string in a flipped `NSView` with its visual glyph ink bounds
    /// (`CTLineGetImageBounds`) centered vertically at `centerY` and either centered
    /// horizontally at `centerX` or right-aligned (by typographic advance) to `rightX`.
    static func drawGlyphCentered(
        _ string: String,
        attributes: [NSAttributedString.Key: Any],
        centerX: CGFloat? = nil,
        rightX: CGFloat? = nil,
        centerY: CGFloat,
        in cgContext: CGContext? = NSGraphicsContext.current?.cgContext
    ) {
        let attrStr = NSAttributedString(string: string, attributes: attributes)
        let line = CTLineCreateWithAttributedString(attrStr)
        let imgBounds = CTLineGetImageBounds(line, nil)
        guard let cgContext, !imgBounds.isEmpty else {
            let nsStr = string as NSString
            let size = nsStr.size(withAttributes: attributes)
            let x = centerX.map { $0 - size.width / 2 } ?? rightX.map { $0 - size.width } ?? 0
            nsStr.draw(at: NSPoint(x: x, y: centerY - size.height / 2), withAttributes: attributes)
            return
        }
        let drawX: CGFloat
        if let centerX {
            drawX = centerX - imgBounds.midX
        } else if let rightX {
            let advance = CTLineGetTypographicBounds(line, nil, nil, nil)
            drawX = rightX - CGFloat(advance)
        } else {
            drawX = 0
        }
        cgContext.saveGState()
        cgContext.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        cgContext.textPosition = CGPoint(x: drawX, y: centerY + imgBounds.midY)
        CTLineDraw(line, cgContext)
        cgContext.restoreGState()
    }
}
