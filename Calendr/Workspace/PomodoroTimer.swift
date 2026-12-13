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
    let durationMinutes: Int
    let progress: Double
    let phaseTitle: String
    let statusText: String
    let taskTitle: String?
    let taskId: UUID?
    let listId: UUID?
    let sessionId: UUID?
    let segmentStartDate: Date?
    let plannedEndDate: Date?
}

final class PomodoroTimer {

    static let minDurationMinutes = 5
    static let maxDurationMinutes = 60
    static let stepMinutes = 5
    static let defaultDurationMinutes = 25
    private static let durationDefaultsKey = "margin.pomodoro.durationMinutes"

    let state: Observable<PomodoroSnapshot>
    var hasActiveSession: Bool { sessionId != nil }

    private let recorder: FocusRecording
    private let now: () -> Date
    private let subject: BehaviorSubject<PomodoroSnapshot>
    private var timer: Timer?
    private var deadline: Date?
    private var segmentStartDate: Date?
    private var remaining: TimeInterval
    private var sessionId: UUID?
    private var taskId: UUID?
    private var listId: UUID?
    private var taskTitle: String?
    private var focusDuration: TimeInterval

    init(
        recorder: FocusRecording,
        focusDuration: TimeInterval? = nil,
        now: @escaping () -> Date = Date.init
    ) {
        self.recorder = recorder
        self.now = now
        let resolvedDuration: TimeInterval
        if let focusDuration {
            resolvedDuration = max(60, focusDuration)
        } else {
            let saved = UserDefaults.standard.integer(forKey: Self.durationDefaultsKey)
            let minutes = saved > 0 ? Self.clampedDurationMinutes(saved) : Self.defaultDurationMinutes
            resolvedDuration = TimeInterval(minutes * 60)
        }
        self.focusDuration = resolvedDuration
        self.remaining = resolvedDuration
        self.subject = BehaviorSubject(value: Self.idleSnapshot(duration: resolvedDuration))
        state = subject.asObservable()
    }

    deinit {
        timer?.invalidate()
    }

    // MARK: - Controls

    func setDurationMinutes(_ minutes: Int) {
        guard sessionId == nil else { return }
        let clamped = Self.clampedDurationMinutes(minutes)
        focusDuration = TimeInterval(clamped * 60)
        remaining = focusDuration
        UserDefaults.standard.set(clamped, forKey: Self.durationDefaultsKey)
        publish()
    }

    func stepDuration(deltaMinutes: Int) {
        let current = Self.durationMinutes(for: focusDuration)
        setDurationMinutes(current + deltaMinutes)
    }

    func start(taskId: UUID? = nil, listId: UUID? = nil, taskTitle: String? = nil) {
        guard sessionId == nil else { return }
        let date = now()
        self.taskId = taskId
        self.listId = listId
        self.taskTitle = taskTitle
        self.segmentStartDate = date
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
        self.segmentStartDate = nil
        self.deadline = nil
        stopTicking()
        publish()
    }

    func resume() {
        // A paused timer keeps its sessionId; a completed/reset timer does not.
        guard let sessionId, timer == nil, remaining > 0 else { return }
        let date = now()
        recorder.resume(sessionId: sessionId, at: date)
        self.segmentStartDate = date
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
        taskId = nil
        listId = nil
        taskTitle = nil
        segmentStartDate = nil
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
        timer.tolerance = 0.05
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
            self.taskId = nil
            self.listId = nil
            self.taskTitle = nil
            self.segmentStartDate = nil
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
        let mins = Self.durationMinutes(for: focusDuration)
        subject.onNext(PomodoroSnapshot(
            isRunning: isRunning,
            hasSession: sessionId != nil,
            remainingSeconds: max(0, Int(ceil(left))),
            totalSeconds: Int(focusDuration),
            durationMinutes: mins,
            progress: min(1, max(0, 1 - left / focusDuration)),
            phaseTitle: Self.phaseTitle(minutes: mins),
            statusText: isRunning
                ? Strings.EdgeDock.Pomodoro.focusing
                : (sessionId == nil ? Strings.EdgeDock.Pomodoro.title : Strings.EdgeDock.Pomodoro.paused),
            taskTitle: taskTitle,
            taskId: taskId,
            listId: listId,
            sessionId: sessionId,
            segmentStartDate: isRunning ? segmentStartDate : nil,
            plannedEndDate: isRunning ? deadline : nil
        ))
    }

    private static func clampedDurationMinutes(_ minutes: Int) -> Int {
        let clamped = min(maxDurationMinutes, max(minDurationMinutes, minutes))
        let snapped = ((clamped + stepMinutes / 2) / stepMinutes) * stepMinutes
        return min(maxDurationMinutes, max(minDurationMinutes, snapped))
    }

    private static func durationMinutes(for duration: TimeInterval) -> Int {
        max(1, Int((duration / 60).rounded()))
    }

    private static func phaseTitle(minutes: Int) -> String {
        Locale.preferredLanguages.first?.hasPrefix("zh") == true
            ? "\(minutes) 分钟专注"
            : "\(minutes) min Focus"
    }

    private static func idleSnapshot(duration: TimeInterval) -> PomodoroSnapshot {
        let mins = durationMinutes(for: duration)
        return PomodoroSnapshot(
            isRunning: false,
            hasSession: false,
            remainingSeconds: Int(duration),
            totalSeconds: Int(duration),
            durationMinutes: mins,
            progress: 0,
            phaseTitle: phaseTitle(minutes: mins),
            statusText: Strings.EdgeDock.Pomodoro.title,
            taskTitle: nil,
            taskId: nil,
            listId: nil,
            sessionId: nil,
            segmentStartDate: nil,
            plannedEndDate: nil
        )
    }
}
