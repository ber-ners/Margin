//
//  AgentChatTheme.swift
//  Calendr
//
//  Bridges Margin's AppKit MarginTheme (4-layer palette + Liquid Glass / Frosted /
//  Solid modes) into observable SwiftUI design tokens for the built-in AI panel.
//  Public macOS APIs only.
//

import AppKit
import Observation
import SwiftUI

@MainActor
@Observable
final class AgentChatThemeState {
    var isDark: Bool
    var appearance: WorkspaceAppearance
    var glassOpacity: Int

    init(
        isDark: Bool = MarginTheme.isDark(),
        appearance: WorkspaceAppearance = MarginTheme.workspaceAppearance,
        glassOpacity: Int = 35
    ) {
        self.isDark = isDark
        self.appearance = appearance
        self.glassOpacity = glassOpacity
    }

    var isSolidDark: Bool {
        isDark && appearance == .opaque
    }

    // MARK: - Text

    var primaryText: Color {
        Color(nsColor: MarginTheme.primaryText(isDark: isDark))
    }

    var secondaryText: Color {
        Color(nsColor: MarginTheme.secondaryText(isDark: isDark))
    }

    var subtleText: Color {
        Color(nsColor: MarginTheme.subtleText(isDark: isDark))
    }

    // MARK: - Hairlines & Specular Rims

    var hairline: Color {
        Color(nsColor: MarginTheme.hairlineColor(isDark: isDark, elevated: false))
    }

    var elevatedHairline: Color {
        Color(nsColor: MarginTheme.hairlineColor(isDark: isDark, elevated: true))
    }

    func rimGradient(hovered: Bool = false) -> LinearGradient {
        let rim = MarginTheme.cardRimColors(isDark: isDark, isHovered: hovered)
        return LinearGradient(
            colors: [
                Color(nsColor: rim.top),
                Color(nsColor: rim.mid),
                Color(nsColor: rim.bottom)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    // MARK: - Surfaces

    /// Subtle tint glaze over the window's unified Liquid Glass / frosted surface,
    /// giving the AI column clear legibility without breaking the window's glass continuity.
    var panelBacking: Color {
        if isSolidDark {
            return Color(nsColor: MarginTheme.sidebarBackground(isDark: true)).opacity(0.65)
        }
        switch appearance {
        case .opaque:
            return Color(nsColor: MarginTheme.sidebarBackground(isDark: isDark)).opacity(0.55)
        case .glass, .liquidGlass:
            return isDark
                ? Color.white.opacity(0.018)
                : Color.white.opacity(0.14)
        }
    }

    var surfaceCard: Color {
        if isSolidDark {
            return Color(nsColor: MarginTheme.segmentedBackground(isDark: true))
        }
        return Color(nsColor: MarginTheme.nestedOverlay(isDark: isDark, alpha: isDark ? 0.055 : 0.045))
    }

    var surfaceCardHover: Color {
        if isSolidDark {
            return Color(nsColor: MarginTheme.selectedBackground(isDark: true))
        }
        return Color(nsColor: MarginTheme.nestedOverlay(isDark: isDark, alpha: isDark ? 0.095 : 0.075))
    }

    var composerSurface: Color {
        if isSolidDark {
            return Color(nsColor: MarginTheme.inputBackground(isDark: true))
        }
        return isDark
            ? Color(nsColor: NSColor(srgbRed: 28 / 255, green: 31 / 255, blue: 36 / 255, alpha: 0.44))
            : Color.white.opacity(0.62)
    }

    var composerFocusedSurface: Color {
        if isSolidDark {
            return Color(nsColor: MarginTheme.inputBackground(isDark: true))
        }
        return isDark
            ? Color(nsColor: NSColor(srgbRed: 30 / 255, green: 34 / 255, blue: 40 / 255, alpha: 0.56))
            : Color.white.opacity(0.76)
    }

    var pillBackground: Color {
        if isSolidDark {
            return Color(nsColor: MarginTheme.segmentedBackground(isDark: true))
        }
        return Color(nsColor: MarginTheme.nestedOverlay(isDark: isDark, alpha: isDark ? 0.075 : 0.055))
    }

    var pillHoverBackground: Color {
        if isSolidDark {
            return Color(nsColor: MarginTheme.activeSegmentBackground(isDark: true))
        }
        return Color(nsColor: MarginTheme.nestedOverlay(isDark: isDark, alpha: isDark ? 0.13 : 0.095))
    }

    var pillActiveBackground: Color {
        Color(nsColor: MarginTheme.activeSegmentBackground(isDark: isDark))
    }

    var popoverSurface: Color {
        Color(nsColor: MarginTheme.popoverBackground(isDark: isDark))
    }

    // MARK: - Chat Bubbles & Semantic Accents

    var userBubbleFill: Color {
        Color.accentColor.opacity(isDark ? 0.22 : 0.14)
    }

    var userBubbleBorder: Color {
        Color.accentColor.opacity(isDark ? 0.36 : 0.24)
    }

    var assistantBubbleFill: Color {
        if isSolidDark {
            return Color(nsColor: MarginTheme.segmentedBackground(isDark: true))
        }
        return isDark
            ? Color.white.opacity(0.055)
            : Color.white.opacity(0.58)
    }

    var warningFill: Color {
        Color(nsColor: NSColor(srgbRed: 244 / 255, green: 160 / 255, blue: 115 / 255, alpha: isDark ? 0.14 : 0.16))
    }

    var warningBorder: Color {
        Color(nsColor: NSColor(srgbRed: 244 / 255, green: 160 / 255, blue: 115 / 255, alpha: isDark ? 0.34 : 0.38))
    }

    var warningAccent: Color {
        Color(nsColor: NSColor(srgbRed: 244 / 255, green: 160 / 255, blue: 115 / 255, alpha: 1))
    }

    var stopButtonFill: Color {
        Color(nsColor: NSColor(srgbRed: 244 / 255, green: 119 / 255, blue: 136 / 255, alpha: isDark ? 0.88 : 0.92))
    }

    var healthyGreen: Color {
        Color(nsColor: NSColor(srgbRed: 78 / 255, green: 214 / 255, blue: 138 / 255, alpha: 1))
    }
}
