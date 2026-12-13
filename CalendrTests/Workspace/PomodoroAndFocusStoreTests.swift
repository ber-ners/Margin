//
//  PomodoroAndFocusStoreTests.swift
//  CalendrTests
//
//  Deterministic coverage for real focus recording: lifecycle truncation,
//  deadline clamping, segment invariants and the shared persistence stream.
//

import AppKit
import Foundation
import RxSwift
import Testing
@testable import Calendr

@Suite("Pomodoro and Focus Store")
struct PomodoroAndFocusStoreTests {

    private let start = Date.make(year: 2026, month: 12, day: 15, hour: 9)

    private func makeStore() throws -> LocalWorkspaceStore {
        try LocalWorkspaceStore(database: LocalDatabase(path: ":memory:"), now: { self.start })
    }

    @Test @MainActor func sleepWakeQuitAndLateTickNeverRecordUnfocusedTime() throws {
        let store = try makeStore()
        let focus = FocusStore(store: store)
        var clock = start
        let center = NotificationCenter()
        let scheduler = TestPomodoroScheduler()
        let timer = PomodoroTimer(
            recorder: focus,
            focusDuration: 600,
            now: { clock },
            defaults: UserDefaults(suiteName: "PomodoroAndFocusStoreTests.\(UUID())")!,
            notificationCenter: center,
            workspace: .shared,
            timerScheduler: scheduler
        )
        defer { timer.reset() }

        timer.start()
        #expect(try focus.allSessions().map(\.duration) == [0])

        clock = start.addingTimeInterval(120)
        center.post(name: NSWorkspace.willSleepNotification, object: NSWorkspace.shared)
        #expect(try focus.allSessions().map(\.duration) == [120])

        // A wake tick after two hours of sleep must not extend the segment.
        clock = start.addingTimeInterval(7200)
        timer.tickForTesting()
        center.post(name: NSWorkspace.didWakeNotification, object: NSWorkspace.shared)
        #expect(try focus.allSessions().map(\.duration) == [120])

        timer.resume()
        clock = start.addingTimeInterval(7300)
        timer.tickForTesting()
        center.post(name: NSApplication.willTerminateNotification, object: NSApplication.shared)
        #expect(try focus.allSessions().map(\.duration) == [120, 100])
    }

    @Test @MainActor func lateTickClampsToDeadlineAndQuitFlushesOpenSegment() async throws {
        let store = try makeStore()
        let focus = FocusStore(store: store)
        var clock = start
        let center = NotificationCenter()
        let scheduler = TestPomodoroScheduler()
        let timer = PomodoroTimer(
            recorder: focus,
            focusDuration: 60,
            now: { clock },
            defaults: UserDefaults(suiteName: "PomodoroAndFocusStoreTests.\(UUID())")!,
            notificationCenter: center,
            workspace: .shared,
            timerScheduler: scheduler
        )

        timer.start()
        clock = start.addingTimeInterval(300)
        timer.tickForTesting()
        #expect(try focus.allSessions().map(\.duration) == [60])
        #expect(timer.state.lastValue()?.isRunning == false)

        timer.start()
        let flushed = expectation(description: "quit flushes the segment")
        let token = focus.sessions.filter { $0.count == 2 }.take(1).subscribe(onNext: { _ in flushed.fulfill() })
        defer { token.dispose() }
        clock = start.addingTimeInterval(310)
        center.post(name: NSApplication.willTerminateNotification, object: NSApplication.shared)
        await fulfillment(of: [flushed])
        #expect(try focus.allSessions().map(\.duration) == [60, 10])
        #expect(try focus.allSessions().allSatisfy { $0.endDate >= $0.startDate })
    }

    @Test @MainActor func pauseAtStartThenResetDoesNotReopenOrPersistFocus() throws {
        let store = try makeStore()
        let focus = FocusStore(store: store)
        let groupId = focus.start(taskId: nil, listId: nil, taskTitle: nil, at: start)
        focus.pause(sessionId: groupId, at: start)
        #expect(try store.allFocusSessions().isEmpty)

        focus.resume(sessionId: groupId, at: start)
        focus.stop(sessionId: groupId, at: start)
        #expect(try store.allFocusSessions().isEmpty)
        #expect(try focus.allSessions().isEmpty)
    }

    @Test @MainActor func recordingSegmentsShareGroupAndRangeQueryUsesIndex() throws {
        let store = try makeStore()
        let focus = FocusStore(store: store)
        let groupId = focus.start(taskId: UUID(), listId: nil, taskTitle: "Study", at: start)
        focus.pause(sessionId: groupId, at: start.addingTimeInterval(60))
        focus.resume(sessionId: groupId, at: start.addingTimeInterval(120))
        focus.stop(sessionId: groupId, at: start.addingTimeInterval(180))
        focus.recordManual(taskId: nil, listId: nil, taskTitle: "Manual", from: start.addingTimeInterval(300), to: start.addingTimeInterval(360))

        let segments = try store.focusSessions(groupId: groupId)
        #expect(segments.map { $0.endDate.timeIntervalSince($0.startDate) } == [60, 60])
        #expect(segments.allSatisfy { $0.groupId == groupId })
        #expect(try focus.sessions(from: start, to: start.addingTimeInterval(200)).map(\.duration) == [60, 60])
        #expect(try focus.allSessions().map(\.source) == [.pomodoro, .pomodoro, .manual])

        let original = try #require(try focus.allSessions().first)
        var edited = original
        edited.taskTitle = "Edited"
        try focus.update(edited)
        #expect(try focus.allSessions().first?.taskTitle == "Edited")
        try focus.delete(id: edited.id)
        #expect(try focus.allSessions().count == 2)
    }

    @Test @MainActor func sessionsIsOneSharedStoredStream() async throws {
        let store = try makeStore()
        let focus = FocusStore(store: store)
        var emissions: [[FocusSession]] = []
        let first = focus.sessions.subscribe(onNext: { emissions.append($0) })
        let second = focus.sessions.subscribe(onNext: { emissions.append($0) })
        defer {
            first.dispose()
            second.dispose()
        }
        await Task.yield()
        #expect(emissions.count == 2)

        try focus.create(.make(start: start, end: start.addingTimeInterval(60)))
        let expectation = expectation(description: "focus stream published")
        let token = focus.sessions
            .filter { $0.count == 1 }
            .take(1)
            .subscribe(onNext: { _ in expectation.fulfill() })
        defer { token.dispose() }
        await fulfillment(of: [expectation])
        #expect(emissions.count >= 4)
        #expect(emissions.allSatisfy { $0.isEmpty || $0.count == 1 })
    }
}

private final class TestPomodoroScheduler: PomodoroScheduling {
    func schedule(interval: TimeInterval, repeats: Bool, with fire: @escaping (Timer) -> Void) -> Timer {
        Timer(timeInterval: interval, repeats: repeats, block: fire)
    }
}

extension PomodoroTimer {
    func tickForTesting() { tick() }
}
