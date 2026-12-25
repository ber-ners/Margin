//
//  DesktopStickyModels.swift
//  Calendr
//
//  State models and placement geometry for Margin's native Desktop Sticky card.
//  Uses 100% public AppKit APIs and zero signing/App Group dependencies.
//

import AppKit
import Foundation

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
    case compact
    case medium

    var localizedTitle: String {
        switch self {
        case .compact: return Strings.DesktopSticky.sizeCompact
        case .medium: return Strings.DesktopSticky.sizeMedium
        }
    }

    var frameSize: CGSize {
        switch self {
        case .compact: return CGSize(width: 280, height: 204)
        case .medium: return CGSize(width: 312, height: 392)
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

    var activeOrNextItem: DesktopStickyTimelineRow? {
        timelineRows.first(where: { $0.isOngoing && !$0.isCompleted })
            ?? timelineRows.first(where: { !$0.isPast && !$0.isCompleted })
            ?? timelineRows.first(where: { !$0.isCompleted })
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
