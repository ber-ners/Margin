//
//  PomodoroTimer.swift
//  Calendr
//
//  Real focus timer. Every running stretch is a live FocusRecording segment;
//  pause/resume split it, so only real focus time reaches analytics.
//  Public macOS APIs only.
//

import Foundation
import RxSwift

struct PomodoroSnapshot: Equatable {
    let isRunning: Bool
    let hasSession: Bool
    let remainingSeconds: Int
    let totalSeconds: Int
    let progress: Double
    let phaseTitle: String
    let statusText: String
    let taskTitle: String?
    let sessionId: UUID?
}

final class PomodoroTimer {

    let state: Observable<PomodoroSnapshot>

    private let recorder: FocusRecording
    private let now: () -> Date
    private let subject: BehaviorSubject<PomodoroSnapshot>
    private var timer: Timer?
    private var deadline: Date?
    private var remaining: TimeInterval
    private var sessionId: UUID?
    private var taskTitle: String?
    private let focusDuration: TimeInterval

    init(
        recorder: FocusRecording,
        focusDuration: TimeInterval = 25 * 60,
        now: @escaping () -> Date = Date.init
    ) {
        self.recorder = recorder
        self.focusDuration = focusDuration
        self.now = now
        self.remaining = focusDuration
        self.subject = BehaviorSubject(value: Self.idleSnapshot(duration: focusDuration))
        state = subject.asObservable()
    }

    deinit {
        timer?.invalidate()
    }

    // MARK: - Controls

    func start(taskId: UUID? = nil, listId: UUID? = nil, taskTitle: String? = nil) {
        guard sessionId == nil else { return }
        let date = now()
        self.taskTitle = taskTitle
        sessionId = recorder.start(taskId: taskId, listId: listId, taskTitle: taskTitle, at: date)
        remaining = focusDuration
        deadline = date.addingTimeInterval(focusDuration)
        startTicking()
        publish()
    }

    func pause() {
        guard let sessionId, let deadline, timer != nil else { return }
        let date = now()
        remaining = max(0, deadline.timeIntervalSince(date))
        recorder.pause(sessionId: sessionId, at: date)
        stopTicking()
        publish()
    }

    func resume() {
        // A paused timer keeps its sessionId; a completed/reset timer does not.
        guard let sessionId, timer == nil, remaining > 0 else { return }
        let date = now()
        recorder.resume(sessionId: sessionId, at: date)
        self.deadline = date.addingTimeInterval(remaining)
        startTicking()
        publish()
    }

    func reset() {
        if let sessionId, timer != nil || remaining < focusDuration {
            recorder.stop(sessionId: sessionId, at: now())
        }
        stopTicking()
        sessionId = nil
        taskTitle = nil
        remaining = focusDuration
        deadline = nil
        publish()
    }

    func toggle() {
        if timer != nil {
            pause()
        } else if sessionId != nil {
            resume()
        } else {
            start()
        }
    }

    // MARK: - Ticking

    private func startTicking() {
        timer?.invalidate()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            self?.tick()
        }
        timer.tolerance = 0.25
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stopTicking() {
        timer?.invalidate()
        timer = nil
    }

    @objc private func tick() {
        guard let deadline else { return }
        let left = deadline.timeIntervalSince(now())
        if left <= 0 {
            if let sessionId { recorder.stop(sessionId: sessionId, at: now()) }
            stopTicking()
            self.sessionId = nil
            self.deadline = nil
            self.remaining = focusDuration
        } else {
            remaining = left
        }
        publish()
    }

    private func publish() {
        let isRunning = timer != nil
        let left = isRunning
            ? max(0, deadline?.timeIntervalSince(now()) ?? remaining)
            : remaining
        subject.onNext(PomodoroSnapshot(
            isRunning: isRunning,
            hasSession: sessionId != nil,
            remainingSeconds: max(0, Int(ceil(left))),
            totalSeconds: Int(focusDuration),
            progress: min(1, max(0, 1 - left / focusDuration)),
            phaseTitle: Strings.EdgeDock.Pomodoro.focusCycle,
            statusText: isRunning
                ? Strings.EdgeDock.Pomodoro.focusing
                : (sessionId == nil ? Strings.EdgeDock.Pomodoro.title : Strings.EdgeDock.Pomodoro.paused),
            taskTitle: taskTitle,
            sessionId: sessionId
        ))
    }

    private static func idleSnapshot(duration: TimeInterval) -> PomodoroSnapshot {
        PomodoroSnapshot(
            isRunning: false,
            hasSession: false,
            remainingSeconds: Int(duration),
            totalSeconds: Int(duration),
            progress: 0,
            phaseTitle: Strings.EdgeDock.Pomodoro.focusCycle,
            statusText: Strings.EdgeDock.Pomodoro.title,
            taskTitle: nil,
            sessionId: nil
        )
    }
}
