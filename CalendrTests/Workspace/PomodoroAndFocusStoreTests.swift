//
//  PomodoroAndFocusStoreTests.swift
//  CalendrTests
//
//  Deterministic coverage for real focus recording: lifecycle truncation,
//  deadline clamping, segment invariants, error propagation and recovery.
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

    @Test func launchRecoveryLeavesNonTimerHistoryAndSkipsEmptyRefreshes() throws {
        let store = try makeStore()
        for source in [FocusSessionSource.manual, .calendarImport, .pomodoro] {
            try store.createFocusSession(LocalFocusSession(
                groupId: UUID(), startDate: start, endDate: start, source: source,
                createdAt: start, updatedAt: start
            ))
        }
        var changes: [WorkspaceChange] = []
        let token = store.typedChanges.subscribe(onNext: { changes.append($0) })
        defer { token.dispose() }
        let focus = FocusStore(store: store)
        #expect(focus.recoveredInterruptedSessionCount == 1)
        #expect(try focus.recoverInterruptedSessions() == 0)
        #expect(changes == [.focusSessions])
        #expect(try Set(focus.allSessions().map(\.source)) == [.manual, .calendarImport])
    }

    @Test @MainActor func sleepWakeQuitAndLateTickNeverRecordUnfocusedTime() throws {
        let store = try makeStore()
        let focus = FocusStore(store: store)
        var clock = start
        let center = NotificationCenter()
        let scheduler = TestPomodoroScheduler()
        let suite = "PomodoroAndFocusStoreTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let timer = PomodoroTimer(
            recorder: focus,
            focusDuration: 900,
            now: { clock },
            defaults: defaults,
            notificationCenter: center,
            workspace: .shared,
            workspaceNotificationCenter: center,
            timerScheduler: scheduler
        )
        defer { timer.reset() }

        timer.start()
        #expect(try focus.allSessions().map(\.duration) == [0])

        clock = start.addingTimeInterval(360)
        center.post(name: NSWorkspace.willSleepNotification, object: NSWorkspace.shared)
        #expect(try focus.allSessions().map(\.duration) == [360])

        // A wake tick after two hours of sleep must not extend the segment.
        clock = start.addingTimeInterval(7200)
        timer.tickForTesting()
        center.post(name: NSWorkspace.didWakeNotification, object: NSWorkspace.shared)
        #expect(try focus.allSessions().map(\.duration) == [360])

        timer.resume()
        clock = start.addingTimeInterval(7550)
        timer.tickForTesting()
        center.post(name: NSApplication.willTerminateNotification, object: NSApplication.shared)
        #expect(try focus.allSessions().map(\.duration) == [360, 350])
    }

    @Test @MainActor func defaultTimerUsesWorkspaceCenterForSleepWake() throws {
        let store = try makeStore()
        let focus = FocusStore(store: store)
        let scheduler = TestPomodoroScheduler()
        let suite = "PomodoroAndFocusStoreTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let timer = PomodoroTimer(
            recorder: focus,
            now: { self.start },
            defaults: defaults,
            notificationCenter: NotificationCenter(),
            timerScheduler: scheduler
        )
        defer { timer.reset() }

        timer.start()
        NotificationCenter.default.post(name: NSWorkspace.willSleepNotification, object: NSWorkspace.shared)
        #expect(timer.state.lastValue()?.isRunning == true)

        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: NSWorkspace.shared)
        #expect(timer.state.lastValue()?.isRunning == false)

        timer.resume()
        #expect(timer.state.lastValue()?.isRunning == true)
        NotificationCenter.default.post(name: NSWorkspace.didWakeNotification, object: NSWorkspace.shared)
        #expect(timer.state.lastValue()?.isRunning == true)
    }

    @Test @MainActor func lateTickClampsToDeadlineAndQuitFlushesOpenSegment() async throws {
        let store = try makeStore()
        let focus = FocusStore(store: store)
        var clock = start
        let center = NotificationCenter()
        let scheduler = TestPomodoroScheduler()
        let suite = "PomodoroAndFocusStoreTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let timer = PomodoroTimer(
            recorder: focus,
            focusDuration: 360,
            now: { clock },
            defaults: defaults,
            notificationCenter: center,
            workspace: .shared,
            workspaceNotificationCenter: center,
            timerScheduler: scheduler
        )

        timer.start()
        clock = start.addingTimeInterval(600)
        timer.tickForTesting()
        #expect(try focus.allSessions().map(\.duration) == [360])
        #expect(timer.state.lastValue()?.isRunning == false)

        timer.start()
        let flushed = expectation(description: "quit flushes the segment")
        let token = focus.sessions.filter { $0.count == 2 }.take(1).subscribe(onNext: { _ in flushed.fulfill() })
        defer { token.dispose() }
        clock = start.addingTimeInterval(950)
        center.post(name: NSApplication.willTerminateNotification, object: NSApplication.shared)
        await fulfillment(of: [flushed])
        #expect(try focus.allSessions().map(\.duration) == [360, 350])
        #expect(try focus.allSessions().allSatisfy { $0.endDate >= $0.startDate })
    }

    @Test @MainActor func pauseAtStartThenResetDoesNotReopenOrPersistFocus() throws {
        let store = try makeStore()
        let focus = FocusStore(store: store)
        let groupId = try focus.start(taskId: nil, listId: nil, taskTitle: nil, at: start)
        try focus.pause(sessionId: groupId, at: start)
        #expect(try store.allFocusSessions().isEmpty)

        #expect(throws: LocalStoreError.missingRecord) {
            try focus.resume(sessionId: groupId, at: start)
        }
        let target = FocusRecordingTarget(taskId: nil, listId: nil, taskTitle: nil)
        try focus.resume(sessionId: groupId, at: start, target: target)
        #expect(try store.allFocusSessions().count == 1)
        try focus.stop(sessionId: groupId, at: start)
        #expect(try store.allFocusSessions().isEmpty)
        #expect(try focus.allSessions().isEmpty)
    }

    @Test @MainActor func recordingSegmentsShareGroupAndRangeQueryUsesIndex() throws {
        let store = try makeStore()
        let focus = FocusStore(store: store)
        let groupId = try focus.start(taskId: UUID(), listId: nil, taskTitle: "Study", at: start)
        try focus.pause(sessionId: groupId, at: start.addingTimeInterval(360))
        try focus.resume(sessionId: groupId, at: start.addingTimeInterval(420))
        try focus.stop(sessionId: groupId, at: start.addingTimeInterval(780))
        try focus.recordManual(taskId: nil, listId: nil, taskTitle: "Manual", from: start.addingTimeInterval(900), to: start.addingTimeInterval(960))

        let segments = try store.focusSessions(groupId: groupId)
        #expect(segments.map { $0.endDate.timeIntervalSince($0.startDate) } == [360, 360])
        #expect(segments.allSatisfy { $0.groupId == groupId })
        #expect(try focus.sessions(from: start, to: start.addingTimeInterval(800)).map(\.duration) == [360, 360])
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

        let expectation = expectation(description: "focus stream published")
        let token = focus.sessions
            .filter { $0.count == 1 }
            .take(1)
            .subscribe(onNext: { _ in expectation.fulfill() })
        defer { token.dispose() }
        try focus.create(.make(start: start, end: start.addingTimeInterval(60)))
        await fulfillment(of: [expectation])
        #expect(emissions.count >= 4)
        #expect(emissions.allSatisfy { $0.isEmpty || $0.count == 1 })
    }

    @Test @MainActor func failedStartDoesNotRunUnrecordedSessionAndEmitsError() throws {
        let recorder = FailingFocusRecorder()
        let suite = "PomodoroAndFocusStoreTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let timer = PomodoroTimer(
            recorder: recorder,
            focusDuration: 600,
            now: { self.start },
            defaults: defaults,
            notificationCenter: NotificationCenter(),
            timerScheduler: TestPomodoroScheduler()
        )
        defer { timer.reset() }

        var errors: [Error] = []
        let token = timer.recordingErrors.subscribe(onNext: { errors.append($0) })
        defer { token.dispose() }

        timer.start()
        #expect(errors.count == 1)
        #expect(timer.hasActiveSession == false)
        #expect(timer.state.lastValue()?.isRunning == false)
        #expect(recorder.resumeCount == 0)
        #expect(recorder.pauseCount == 0)
        #expect(recorder.stopCount == 0)

        timer.resume()
        #expect(errors.count == 1)
        #expect(timer.state.lastValue()?.isRunning == false)
    }

    @Test @MainActor func failedResumeKeepsTimerPausedAndEmitsError() throws {
        let store = try makeStore()
        let focus = FocusStore(store: store)
        let recorder = SelectiveFailingRecorder(wrapped: focus, failsOn: .resume)
        let suite = "PomodoroAndFocusStoreTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let timer = PomodoroTimer(
            recorder: recorder,
            focusDuration: 600,
            now: { self.start },
            defaults: defaults,
            notificationCenter: NotificationCenter(),
            timerScheduler: TestPomodoroScheduler()
        )

        var errors: [Error] = []
        let token = timer.recordingErrors.subscribe(onNext: { errors.append($0) })
        defer { token.dispose() }

        timer.start()
        #expect(timer.state.lastValue()?.isRunning == true)
        timer.pause()
        #expect(timer.state.lastValue()?.isRunning == false)
        timer.resume()
        #expect(errors.count == 1)
        #expect(timer.state.lastValue()?.isRunning == false)
        #expect(timer.state.lastValue()?.hasSession == true)
        timer.reset()
    }

    @Test @MainActor func interruptedSessionIsRemovedOnLaunchAndRecordingStillWorks() throws {
        let store = try makeStore()
        let interrupted = LocalFocusSession(
            groupId: UUID(), startDate: start, endDate: start, source: .pomodoro,
            createdAt: start, updatedAt: start
        )
        try store.database.execute(
            "INSERT INTO focus_sessions(id,payload) VALUES (?,?)",
            [.text(interrupted.id.uuidString), .text(try String(decoding: JSONEncoder().encode(interrupted), as: UTF8.self))]
        )
        #expect(try store.allFocusSessions().count == 1)

        let focus = FocusStore(store: store)
        #expect(focus.recoveredInterruptedSessionCount == 1)
        #expect(try focus.allSessions().isEmpty)
        #expect(try focus.allSessions().reduce(0) { $0 + $1.duration } == 0)

        let groupId = try focus.start(taskId: nil, listId: nil, taskTitle: nil, at: start)
        try focus.pause(sessionId: groupId, at: start.addingTimeInterval(360))
        #expect(try focus.allSessions().map(\.duration) == [360])

        let reopened = FocusStore(store: store)
        #expect(reopened.recoveredInterruptedSessionCount == 0)
        #expect(try reopened.allSessions().map(\.duration) == [360])
    }

    @Test @MainActor func recoveryCanBeDisabledForAnExistingStore() throws {
        let store = try makeStore()
        let focus = FocusStore(store: store, recoverInterruptedOnLaunch: false)
        #expect(focus.recoveredInterruptedSessionCount == 0)
    }
}

private final class TestPomodoroScheduler: PomodoroScheduling {
    func schedule(interval: TimeInterval, repeats: Bool, with fire: @escaping (Timer) -> Void) -> Timer {
        Timer(timeInterval: interval, repeats: repeats, block: fire)
    }
}

private enum RecordingFailure: Error { case failed }

private final class FailingFocusRecorder: FocusRecording {
    private(set) var pauseCount = 0
    private(set) var resumeCount = 0
    private(set) var stopCount = 0

    func start(taskId: UUID?, listId: UUID?, taskTitle: String?, at date: Date) throws -> UUID {
        throw RecordingFailure.failed
    }
    func pause(sessionId: UUID, at date: Date) throws { pauseCount += 1 }
    func resume(sessionId: UUID, at date: Date, target: FocusRecordingTarget?) throws { resumeCount += 1 }
    func stop(sessionId: UUID, at date: Date) throws { stopCount += 1 }
    func recordManual(taskId: UUID?, listId: UUID?, taskTitle: String?, from start: Date, to end: Date) throws -> UUID {
        throw RecordingFailure.failed
    }
}

private final class SelectiveFailingRecorder: FocusRecording {
    enum Operation { case start, pause, resume, stop, manual }

    private let wrapped: FocusRecording
    private let failsOn: Operation

    init(wrapped: FocusRecording, failsOn: Operation) {
        self.wrapped = wrapped
        self.failsOn = failsOn
    }

    func start(taskId: UUID?, listId: UUID?, taskTitle: String?, at date: Date) throws -> UUID {
        guard failsOn != .start else { throw RecordingFailure.failed }
        return try wrapped.start(taskId: taskId, listId: listId, taskTitle: taskTitle, at: date)
    }
    func pause(sessionId: UUID, at date: Date) throws {
        guard failsOn != .pause else { throw RecordingFailure.failed }
        try wrapped.pause(sessionId: sessionId, at: date)
    }
    func resume(sessionId: UUID, at date: Date, target: FocusRecordingTarget?) throws {
        guard failsOn != .resume else { throw RecordingFailure.failed }
        try wrapped.resume(sessionId: sessionId, at: date, target: target)
    }
    func stop(sessionId: UUID, at date: Date) throws {
        guard failsOn != .stop else { throw RecordingFailure.failed }
        try wrapped.stop(sessionId: sessionId, at: date)
    }
    func recordManual(taskId: UUID?, listId: UUID?, taskTitle: String?, from start: Date, to end: Date) throws -> UUID {
        guard failsOn != .manual else { throw RecordingFailure.failed }
        return try wrapped.recordManual(taskId: taskId, listId: listId, taskTitle: taskTitle, from: start, to: end)
    }
}

extension PomodoroTimer {
    func tickForTesting() { tick() }
}
