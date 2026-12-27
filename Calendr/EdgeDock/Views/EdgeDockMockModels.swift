//
//  EdgeDockMockModels.swift
//  Calendr
//
//  Created for Margin Edge Dock (Phase 1).
//  Public macOS APIs only.
//

import AppKit

/// Module kinds displayed in the Edge Dock Rail.
enum EdgeDockModuleKind: String, CaseIterable, Equatable, Sendable {
    case date
    case tasks
    case events
    case pomodoro
    case inbox
    case quickAdd

    static let activeDockCases: [Self] = [.date, .tasks, .events, .pomodoro]
}

enum EdgeDockStatKind: String, CaseIterable, Equatable, Sendable {
    case todayFocus
    case weekFocus
    case monthFocus

    /// Resolves a rail cell index that follows `moduleCount` module cells to its stat kind.
    /// Indices inside the module range return nil so callers never turn a module into a stat.
    static func at(railIndex: Int, moduleCount: Int) -> EdgeDockStatKind? {
        allCases[safe: railIndex - moduleCount]
    }
}

struct EdgeDockStatItem: Identifiable, Equatable {
    let id: String
    let kind: EdgeDockStatKind
    let label: String
    let valueText: String
}

struct EdgeDockPomodoroTarget: Equatable, Identifiable {
    let id: String
    let taskId: UUID?
    let listId: UUID?
    let title: String
    let subtitle: String?
    let isFreeFocus: Bool
}

struct EdgeDockPomodoroState: Equatable {
    let isRunning: Bool
    let hasSession: Bool
    let hasPendingSave: Bool
    let remainingSeconds: Int
    let totalSeconds: Int
    let durationMinutes: Int
    let remainingText: String
    let progress: Double
    let phaseTitle: String
    let statusText: String
    let taskTitle: String?
    let targets: [EdgeDockPomodoroTarget]
    let selectedTargetId: String?
    let phase: PomodoroPhase
    let isOverflowing: Bool
    let overflowSeconds: Int
    let completedFocusRounds: Int
    let longBreakInterval: Int
    let overflowEnabled: Bool

    init(
        isRunning: Bool,
        hasSession: Bool,
        hasPendingSave: Bool = false,
        remainingSeconds: Int,
        totalSeconds: Int,
        durationMinutes: Int = 25,
        remainingText: String,
        progress: Double,
        phaseTitle: String,
        statusText: String,
        taskTitle: String? = nil,
        targets: [EdgeDockPomodoroTarget] = [],
        selectedTargetId: String? = nil,
        phase: PomodoroPhase = .focus,
        isOverflowing: Bool = false,
        overflowSeconds: Int = 0,
        completedFocusRounds: Int = 0,
        longBreakInterval: Int = 4,
        overflowEnabled: Bool = false
    ) {
        self.isRunning = isRunning
        self.hasSession = hasSession
        self.hasPendingSave = hasPendingSave
        self.remainingSeconds = remainingSeconds
        self.totalSeconds = totalSeconds
        self.durationMinutes = durationMinutes
        self.remainingText = remainingText
        self.progress = progress
        self.phaseTitle = phaseTitle
        self.statusText = statusText
        self.taskTitle = taskTitle
        self.targets = targets
        self.selectedTargetId = selectedTargetId
        self.phase = phase
        self.isOverflowing = isOverflowing
        self.overflowSeconds = overflowSeconds
        self.completedFocusRounds = completedFocusRounds
        self.longBreakInterval = longBreakInterval
        self.overflowEnabled = overflowEnabled
    }

    /// Neutral live fallback when no Pomodoro timer is wired up. No fake session
    /// or fake elapsed time is shown to the user.
    static let idle = Self(
        isRunning: false,
        hasSession: false,
        remainingSeconds: 25 * 60,
        totalSeconds: 25 * 60,
        durationMinutes: 25,
        remainingText: "25:00",
        progress: 0,
        phaseTitle: "25 min Focus",
        statusText: "Ready",
        taskTitle: nil
    )
}

struct EdgeDockFocusStatsState: Equatable {
    let todayText: String
    let weekText: String
    let monthText: String

    /// Neutral live fallback when no FocusStore is wired up.
    static let empty = Self(todayText: "0m", weekText: "0m", monthText: "0m")
}

/// Rail module projection model for Edge Dock cells.
struct EdgeDockMockModule: Identifiable, Equatable {
    let id: String
    let kind: EdgeDockModuleKind
    let title: String
    let badgeText: String
    let subtitle: String
    let progress: Double?
    let accentColor: NSColor
    let sampleItems: [String]
}
