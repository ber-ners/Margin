//
//  FlowFocusEngineTests.swift
//  CalendrTests
//

import Foundation
import RxSwift
import Testing
@testable import Calendr

@Suite(.serialized)
struct FlowFocusEngineTests {
    private let baseNow = Date.make(year: 2026, month: 12, day: 25, hour: 10, minute: 0, timeZone: .utc)

    private final class Clock {
        var now: Date
        init(_ now: Date) { self.now = now }
    }

    private final class ManualScheduler: PomodoroScheduling {
        func schedule(interval: TimeInterval, repeats: Bool, with fire: @escaping (Timer) -> Void) -> Timer {
            Timer(timeInterval: interval, repeats: repeats, block: fire)
        }
    }

    private final class MockAmbientAudio: FocusAmbientAudioPlaying {
        var activeSound: FocusAmbientSound = .off
        var isPlaying = false
        var updates: [(FocusAmbientSound, Double, Bool)] = []

        func update(sound: FocusAmbientSound, volume: Double, shouldPlay: Bool) {
            activeSound = sound
            isPlaying = shouldPlay && sound != .off
            updates.append((sound, volume, shouldPlay))
        }

        func stop() {
            isPlaying = false
            activeSound = .off
        }
    }

    private final class MockShortcutRunner: FocusShortcutRunning {
        var ran: [String] = []
        func runShortcut(named name: String) { ran.append(name) }
    }

    private func makeStack(
        duration: TimeInterval = 600,
        engineSettings: PomodoroEngineSettings = .default
    ) throws -> (Clock, LocalWorkspaceStore, FocusStore, PomodoroTimer) {
        let clock = Clock(baseNow)
        let store = try LocalWorkspaceStore(database: LocalDatabase(path: ":memory:"), now: { clock.now })
        let focus = FocusStore(store: store, scheduler: ConcurrentMainScheduler.instance)
        let notifications = NotificationCenter()
        let timer = PomodoroTimer(
            recorder: focus,
            focusDuration: duration,
            engineSettings: engineSettings,
            now: { clock.now },
            defaults: UserDefaults(suiteName: "FlowFocusEngineTests.\(UUID())")!,
            notificationCenter: notifications,
            workspaceNotificationCenter: notifications,
            timerScheduler: ManualScheduler()
        )
        return (clock, store, focus, timer)
    }

    @Test @MainActor func overflowMode_continuesRecordingPastDeadlineAndPreservesPauseGaps() throws {
        let settings = PomodoroEngineSettings(autoStartBreak: false, overflowEnabled: true)
        let (clock, _, focus, timer) = try makeStack(duration: 600, engineSettings: settings)

        timer.start(taskTitle: "Deep Architecture")
        // Advance 2 minutes past the 10-minute deadline (total 12m = 720s)
        clock.now = baseNow.addingTimeInterval(720)
        timer.tick()

        let overflowSnap = try #require(timer.state.lastValue())
        #expect(overflowSnap.isRunning)
        #expect(overflowSnap.isOverflowing)
        #expect(overflowSnap.overflowSeconds == 120)
        #expect(overflowSnap.formattedClockText == "+02:00")
        #expect(overflowSnap.progress == 1.0)

        // Pause at +02:00, wait 5 minutes (not recorded), resume for 3 more minutes, then finish
        timer.pause()
        #expect(try focus.allSessions().map(\.duration) == [720])

        clock.now = baseNow.addingTimeInterval(720 + 300)
        timer.resume()
        clock.now = baseNow.addingTimeInterval(720 + 300 + 180)
        timer.tick()
        let resumedSnap = try #require(timer.state.lastValue())
        #expect(resumedSnap.isOverflowing)
        #expect(resumedSnap.overflowSeconds == 300) // 120 + 180 overflow, excluding the 5m pause!

        timer.reset()
        let sessions = try focus.allSessions()
        #expect(sessions.map(\.duration) == [720, 180])
        #expect(Set(sessions.map(\.groupId)).count == 1)
        #expect(timer.state.lastValue()?.completedFocusRounds == 1)
    }

    @Test @MainActor func shortAndLongBreaks_areStrictlyIsolatedFromFocusStore() throws {
        let settings = PomodoroEngineSettings(
            shortBreakMinutes: 5,
            longBreakMinutes: 15,
            longBreakInterval: 2,
            autoStartBreak: true,
            overflowEnabled: false
        )
        let (clock, _, focus, timer) = try makeStack(duration: 300, engineSettings: settings)

        // Round 1 -> completes naturally -> auto-starts Short Break (5m)
        timer.start(taskTitle: "Round 1")
        clock.now = baseNow.addingTimeInterval(300)
        timer.tick()

        let break1 = try #require(timer.state.lastValue())
        #expect(break1.phase == .shortBreak)
        #expect(break1.isRunning)
        #expect(!break1.hasSession)
        #expect(break1.remainingSeconds == 300)
        #expect(break1.completedFocusRounds == 1)
        #expect(try focus.allSessions().map(\.duration) == [300])

        // Let the entire 5m short break complete
        clock.now = baseNow.addingTimeInterval(600)
        timer.tick()
        let afterBreak1 = try #require(timer.state.lastValue())
        #expect(afterBreak1.phase == .focus)
        #expect(!afterBreak1.isRunning)
        #expect(try focus.allSessions().count == 1) // Break never touched FocusStore!

        // Round 2 -> completes naturally -> hits interval 2 -> auto-starts Long Break (15m)
        timer.start(taskTitle: "Round 2")
        clock.now = baseNow.addingTimeInterval(900)
        timer.tick()

        let longBreak = try #require(timer.state.lastValue())
        #expect(longBreak.phase == .longBreak)
        #expect(longBreak.remainingSeconds == 900)
        #expect(longBreak.completedFocusRounds == 2)
        #expect(try focus.allSessions().map(\.duration) == [300, 300])

        // Skip long break resets cycle counter cleanly back to 0 without writing focus data
        timer.skipBreak()
        let afterLong = try #require(timer.state.lastValue())
        #expect(afterLong.phase == .focus)
        #expect(afterLong.completedFocusRounds == 0)
        #expect(try focus.allSessions().count == 2)
    }

    @Test func retroactiveValidator_enforcesSafetyBoundsAndRecordsManualSession() throws {
        let now = baseNow
        #expect(RetroactiveFocusValidator.validate(start: now, end: now, now: now) == .failure(.endBeforeStart))
        #expect(RetroactiveFocusValidator.validate(
            start: now.addingTimeInterval(-600),
            end: now.addingTimeInterval(3600),
            now: now
        ) == .failure(.endInFuture))
        #expect(RetroactiveFocusValidator.validate(
            start: now.addingTimeInterval(-30),
            end: now,
            now: now
        ) == .failure(.tooShort))
        #expect(RetroactiveFocusValidator.validate(
            start: now.addingTimeInterval(-13 * 3600),
            end: now,
            now: now
        ) == .failure(.tooLong))

        let validStart = now.addingTimeInterval(-1500)
        #expect(RetroactiveFocusValidator.validate(start: validStart, end: now, now: now) == .success(1500))

        let store = try LocalWorkspaceStore(database: LocalDatabase(path: ":memory:"), now: { now })
        let focus = FocusStore(store: store, scheduler: ConcurrentMainScheduler.instance)
        _ = try focus.recordManual(taskId: nil, listId: nil, taskTitle: "Retroactive Reading", from: validStart, to: now)
        let saved = try focus.allSessions()
        #expect(saved.count == 1)
        #expect(saved[0].source == .manual)
        #expect(saved[0].duration == 1500)
        #expect(saved[0].taskTitle == "Retroactive Reading")
    }

    @Test func focusStatusItemCapsule_visibilityAndFormatting() {
        let idle = PomodoroSnapshot(
            isRunning: false, hasSession: false, hasPendingSave: false,
            remainingSeconds: 1500, totalSeconds: 1500, durationMinutes: 25,
            progress: 0, phaseTitle: "25 min", statusText: "Ready",
            taskTitle: nil, taskId: nil, listId: nil, sessionId: nil,
            segmentStartDate: nil, plannedEndDate: nil
        )
        #expect(!FocusStatusItemController.shouldShowCapsule(enabled: true, snapshot: idle))

        let overflowing = PomodoroSnapshot(
            isRunning: true, hasSession: true, hasPendingSave: false,
            remainingSeconds: 0, totalSeconds: 1500, durationMinutes: 25,
            progress: 1, phaseTitle: "Flow Overflow", statusText: "Overflow",
            taskTitle: "Write System Architecture Design", taskId: nil, listId: nil, sessionId: UUID(),
            segmentStartDate: baseNow, plannedEndDate: nil,
            phase: .focus, isOverflowing: true, overflowSeconds: 185
        )
        #expect(FocusStatusItemController.shouldShowCapsule(enabled: true, snapshot: overflowing))
        #expect(!FocusStatusItemController.shouldShowCapsule(enabled: false, snapshot: overflowing))
        #expect(FocusStatusItemController.capsuleTitle(for: overflowing).hasPrefix("+03:05 · "))

        let onBreak = PomodoroSnapshot(
            isRunning: true, hasSession: false, hasPendingSave: false,
            remainingSeconds: 240, totalSeconds: 300, durationMinutes: 25,
            progress: 0.2, phaseTitle: "5 min Short Break", statusText: "Short Break",
            taskTitle: nil, taskId: nil, listId: nil, sessionId: nil,
            segmentStartDate: nil, plannedEndDate: nil,
            phase: .shortBreak
        )
        #expect(FocusStatusItemController.shouldShowCapsule(enabled: true, snapshot: onBreak))
        #expect(FocusStatusItemController.capsuleTitle(for: onBreak) == "04:00")
    }

    @Test @MainActor func focusAutomationBridge_syncsAmbientAudioAndShortcutsOnlyDuringFocus() throws {
        let settings = PomodoroEngineSettings(ambientSound: .rain, ambientVolume: 0.5)
        let (clock, _, _, timer) = try makeStack(duration: 300, engineSettings: settings)
        let storage = MockLocalStorageProvider()
        storage.pomodoroStartShortcut = "Enable Work Focus"
        storage.pomodoroEndShortcut = "Disable Work Focus"
        let mockAudio = MockAmbientAudio()
        let mockShortcuts = MockShortcutRunner()

        let bridge = FocusAutomationBridge(
            pomodoroTimer: timer,
            localStorage: storage,
            audioEngine: mockAudio,
            shortcutRunner: mockShortcuts,
            scheduler: ConcurrentMainScheduler.instance,
            playCompletionChime: { _ in }
        )

        #expect(!mockAudio.isPlaying)
        #expect(mockShortcuts.ran.isEmpty)

        timer.start(taskTitle: "Code")
        #expect(mockAudio.isPlaying)
        #expect(mockAudio.activeSound == .rain)
        #expect(mockShortcuts.ran == ["Enable Work Focus"])

        clock.now = baseNow.addingTimeInterval(120)
        timer.pause()
        #expect(!mockAudio.isPlaying)
        #expect(mockShortcuts.ran == ["Enable Work Focus", "Disable Work Focus"])

        // Break must NOT turn on ambient audio or trigger start shortcut
        timer.reset()
        timer.startBreak(isLong: false)
        #expect(!mockAudio.isPlaying)
        #expect(mockShortcuts.ran == ["Enable Work Focus", "Disable Work Focus"])

        bridge.stop()
    }
}
