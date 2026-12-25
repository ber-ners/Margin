//
//  DesktopStickyModels.swift
//  Calendr
//
//  State models and placement geometry for Margin's native Desktop Sticky card.
//  Uses 100% public AppKit APIs (including NSGlassEffectView on macOS 26+) and
//  zero signing/App Group dependencies.
//

import AppKit
import Foundation

enum DesktopStickyStyle: String, CaseIterable, Equatable, Sendable {
    /// Crystal-clear macOS 26 Liquid Glass with luminous monochrome foreground,
    /// matching Apple's clear desktop widgets.
    case liquidGlass
    /// Classic Margin frosted dark/light card with semantic color accents.
    case frosted

    var localizedTitle: String {
        switch self {
        case .liquidGlass: return Strings.DesktopSticky.styleLiquidGlass
        case .frosted: return Strings.DesktopSticky.styleFrosted
        }
    }
}

enum DesktopStickyLayerMode: String, CaseIterable, Equatable, Sendable {
    /// Sits right above desktop icons and beneath all regular app windows.
    case desktop
    /// Lightweight always-on-top floating card in a screen corner.
    case floating

    var localizedTitle: String {
        switch self {
        case .desktop: return Strings.DesktopSticky.layerDesktop
        case .floating: return Strings.DesktopSticky.layerFloating
        }
    }

    var windowLevel: NSWindow.Level {
        switch self {
        case .desktop:
            return NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        case .floating:
            return .floating
        }
    }

    var collectionBehavior: NSWindow.CollectionBehavior {
        switch self {
        case .desktop:
            return [.canJoinAllSpaces, .stationary, .ignoresCycle]
        case .floating:
            return [.canJoinAllSpaces, .ignoresCycle, .fullScreenAuxiliary]
        }
    }
}

enum DesktopStickySize: String, CaseIterable, Equatable, Sendable {
    /// Horizontal 4-ring capsule matching Apple's desktop Batteries widget.
    case rings
    /// Compact card with Focus Ring, Pomodoro controls, and Next Up strip.
    case compact
    /// Medium card with Focus Ring, Pomodoro controls, and Today's timeline & tasks.
    case medium

    var localizedTitle: String {
        switch self {
        case .rings: return Strings.DesktopSticky.sizeRings
        case .compact: return Strings.DesktopSticky.sizeCompact
        case .medium: return Strings.DesktopSticky.sizeMedium
        }
    }

    var nextSize: DesktopStickySize {
        switch self {
        case .rings: return .compact
        case .compact: return .medium
        case .medium: return .rings
        }
    }

    var frameSize: CGSize {
        switch self {
        case .rings: return CGSize(width: 338, height: 156)
        case .compact: return CGSize(width: 284, height: 204)
        case .medium: return CGSize(width: 312, height: 372)
        }
    }
}

struct DesktopStickyTimelineRow: Equatable, Identifiable {
    enum Kind: Equatable {
        case timeBlock(id: UUID, taskId: UUID, isCompleted: Bool)
        case event(id: UUID)
    }

    let id: String
    let kind: Kind
    let title: String
    let timeText: String
    let shortStartText: String
    let colorHex: String
    let isOngoing: Bool
    let isPast: Bool
    let isRoutine: Bool
    let startDate: Date
    let endDate: Date

    var isCompleted: Bool {
        if case .timeBlock(_, _, let done) = kind { return done }
        return false
    }

    var isCheckable: Bool {
        if case .timeBlock = kind { return true }
        return false
    }
}

struct DesktopStickyTaskRow: Equatable, Identifiable {
    let id: UUID
    let title: String
    let colorHex: String
    let isCompleted: Bool
    let isRecurring: Bool
}

struct DesktopStickySnapshot: Equatable {
    let dateHeading: String
    let lunarSubtitle: String?
    let todayFocusSeconds: TimeInterval
    let dailyGoalMinutes: Int
    let focusRingProgress: Double
    let todayFocusText: String
    let goalText: String
    let pomodoro: PomodoroSnapshot
    let timelineRows: [DesktopStickyTimelineRow]
    let taskRows: [DesktopStickyTaskRow]
    let completedTodayCount: Int
    let totalTodayCount: Int
    let activeItemProgress: Double

    var activeOrNextItem: DesktopStickyTimelineRow? {
        timelineRows.first(where: { $0.isOngoing && !$0.isCompleted })
            ?? timelineRows.first(where: { !$0.isPast && !$0.isCompleted })
            ?? timelineRows.first(where: { !$0.isCompleted })
    }

    var taskCompletionProgress: Double {
        guard totalTodayCount > 0 else { return 0 }
        return min(1, max(0, Double(completedTodayCount) / Double(totalTodayCount)))
    }
}

enum DesktopStickyPlacement {
    static let screenMargin: CGFloat = 24

    static func defaultOrigin(for size: CGSize, in visibleFrame: CGRect) -> CGPoint {
        let x = visibleFrame.maxX - size.width - screenMargin
        let y = visibleFrame.maxY - size.height - screenMargin
        return clampedOrigin(CGPoint(x: x, y: y), size: size, in: visibleFrame)
    }

    static func clampedOrigin(_ origin: CGPoint, size: CGSize, in visibleFrame: CGRect) -> CGPoint {
        let minX = visibleFrame.minX + 8
        let maxX = max(minX, visibleFrame.maxX - size.width - 8)
        let minY = visibleFrame.minY + 8
        let maxY = max(minY, visibleFrame.maxY - size.height - 8)
        return CGPoint(
            x: min(maxX, max(minX, origin.x)).rounded(),
            y: min(maxY, max(minY, origin.y)).rounded()
        )
    }
}
