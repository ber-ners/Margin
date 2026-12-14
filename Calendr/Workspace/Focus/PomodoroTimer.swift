//
//  PomodoroTimer.swift
//  Calendr
//
//  Real focus timer. Every running stretch is a live FocusRecording segment;
//  pause/resume split it, so only real focus time reaches analytics.
//  Public macOS APIs only.
//

import AppKit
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

/// Minimal seam for timer scheduling so tests can fire ticks deterministically.
protocol PomodoroScheduling: AnyObject {
    func schedule(interval: TimeInterval, repeats: Bool, with fire: @escaping (Timer) -> Void) -> Timer
}

final class RunLoopPomodoroScheduler: PomodoroScheduling {
    func schedule(interval: TimeInterval, repeats: Bool, with fire: @escaping (Timer) -> Void) -> Timer {
        let timer = Timer(timeInterval: interval, repeats: repeats, block: fire)
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }
}

final class PomodoroTimer {

    static let minDurationMinutes = 5
    static let maxDurationMinutes = 60
    static let stepMinutes = 5
    static let defaultDurationMinutes = 25
    private static let durationDefaultsKey = "margin.pomodoro.durationMinutes"

    let state: Observable<PomodoroSnapshot>
    let recordingErrors: Observable<Error>
    var hasActiveSession: Bool { sessionId != nil }

    private let recorder: FocusRecording
    private let now: () -> Date
    private let defaults: UserDefaults
    private let notificationCenter: NotificationCenter
    private let workspaceNotificationCenter: NotificationCenter
    private let workspace: NSWorkspace
    private let timerScheduler: PomodoroScheduling
    private let subject: BehaviorSubject<PomodoroSnapshot>
    private let recordingErrorsSubject = PublishSubject<Error>()
    private let disposeBag = DisposeBag()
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
        now: @escaping () -> Date = Date.init,
        defaults: UserDefaults = .standard,
        notificationCenter: NotificationCenter = .default,
        workspace: NSWorkspace = .shared,
        workspaceNotificationCenter: NotificationCenter? = nil,
        timerScheduler: PomodoroScheduling = RunLoopPomodoroScheduler()
    ) {
        self.recorder = recorder
        self.now = now
        self.defaults = defaults
        self.notificationCenter = notificationCenter
        self.workspace = workspace
        self.workspaceNotificationCenter = workspaceNotificationCenter ?? workspace.notificationCenter
        self.timerScheduler = timerScheduler
        let resolvedDuration: TimeInterval
        if let focusDuration {
            resolvedDuration = max(60, focusDuration)
        } else {
            let saved = defaults.integer(forKey: Self.durationDefaultsKey)
            let minutes = saved > 0 ? Self.clampedDurationMinutes(saved) : Self.defaultDurationMinutes
            resolvedDuration = TimeInterval(minutes * 60)
        }
        self.focusDuration = resolvedDuration
        self.remaining = resolvedDuration
        self.subject = BehaviorSubject(value: Self.idleSnapshot(duration: resolvedDuration))
        state = subject.asObservable()
        recordingErrors = recordingErrorsSubject.asObservable()
        observeLifecycle()
    }

    deinit {
        timer?.invalidate()
    }

    // MARK: - Lifecycle

    private func observeLifecycle() {
        workspaceNotificationCenter.rx.notification(NSWorkspace.willSleepNotification)
            .subscribe(onNext: { [weak self] _ in self?.pause(at: self?.now()) })
            .disposed(by: disposeBag)
        workspaceNotificationCenter.rx.notification(NSWorkspace.didWakeNotification)
            .subscribe(onNext: { [weak self] _ in self?.reconcileAfterWake() })
            .disposed(by: disposeBag)
        notificationCenter.rx.notification(NSApplication.willTerminateNotification)
            .subscribe(onNext: { [weak self] _ in self?.flushOnTermination() })
            .disposed(by: disposeBag)
    }

    private func pause(at date: Date?) {
        guard let date, let sessionId, let deadline else { return }
        let end = min(date, deadline)
        remaining = max(0, deadline.timeIntervalSince(end))
        do {
            if timer != nil { try recorder.pause(sessionId: sessionId, at: end) }
        } catch {
            reportRecordingFailure(error)
        }
        segmentStartDate = nil
        self.deadline = nil
        stopTicking()
        publish()
    }

    private func reconcileAfterWake() {
        // Sleep pauses the segment at the sleep timestamp; a late wake tick
        // must never turn the sleeping interval into focus time.
        guard deadline == nil, sessionId != nil, timer == nil, remaining > 0 else { return }
        segmentStartDate = nil
        publish()
    }

    private func flushOnTermination() {
        guard let sessionId else { return }
        let date = now()
        let end = deadline.map { min(date, $0) } ?? date
        if timer != nil || (segmentStartDate != nil && end > segmentStartDate!) {
            do { try recorder.stop(sessionId: sessionId, at: end) }
            catch { reportRecordingFailure(error) }
        }
        clearSession()
    }

    // MARK: - Controls

    func setDurationMinutes(_ minutes: Int) {
        guard sessionId == nil else { return }
        let clamped = Self.clampedDurationMinutes(minutes)
        focusDuration = TimeInterval(clamped * 60)
        remaining = focusDuration
        defaults.set(clamped, forKey: Self.durationDefaultsKey)
        publish()
    }

    func stepDuration(deltaMinutes: Int) {
        let current = Self.durationMinutes(for: focusDuration)
        setDurationMinutes(current + deltaMinutes)
    }

    func start(taskId: UUID? = nil, listId: UUID? = nil, taskTitle: String? = nil) {
        guard sessionId == nil else { return }
        let date = now()
        let startedSessionId: UUID
        do {
            startedSessionId = try recorder.start(taskId: taskId, listId: listId, taskTitle: taskTitle, at: date)
        } catch {
            reportRecordingFailure(error)
            return
        }
        self.taskId = taskId
        self.listId = listId
        self.taskTitle = taskTitle
        self.segmentStartDate = date
        sessionId = startedSessionId
        remaining = focusDuration
        deadline = date.addingTimeInterval(focusDuration)
        startTicking()
        publish()
    }

    func pause() {
        guard sessionId != nil, deadline != nil else { return }
        pause(at: now())
    }

    func resume() {
        // A paused timer keeps its sessionId; a completed/reset timer does not.
        guard let sessionId, timer == nil, remaining > 0 else { return }
        let date = now()
        do { try recorder.resume(sessionId: sessionId, at: date) }
        catch {
            reportRecordingFailure(error)
            return
        }
        self.segmentStartDate = date
        self.deadline = date.addingTimeInterval(remaining)
        startTicking()
        publish()
    }

    func reset() {
        if let sessionId, timer != nil || remaining < focusDuration {
            let date = now()
            do { try recorder.stop(sessionId: sessionId, at: deadline.map { min(date, $0) } ?? date) }
            catch { reportRecordingFailure(error) }
        }
        stopTicking()
        clearSession()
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
        stopTicking()
        timer = timerScheduler.schedule(interval: 1, repeats: true) { [weak self] _ in
            self?.tick()
        }
    }

    private func stopTicking() {
        timer?.invalidate()
        timer = nil
    }

    @objc func tick() {
        guard let deadline else { return }
        let current = now()
        let left = deadline.timeIntervalSince(current)
        if left <= 0 {
            // Late ticks must never persist time beyond the planned deadline.
            if let sessionId {
                do { try recorder.stop(sessionId: sessionId, at: deadline) }
                catch { reportRecordingFailure(error) }
            }
            stopTicking()
            clearSession()
            remaining = focusDuration
        } else {
            remaining = left
        }
        publish()
    }

    private func clearSession() {
        stopTicking()
        sessionId = nil
        taskId = nil
        listId = nil
        taskTitle = nil
        segmentStartDate = nil
        deadline = nil
    }

    private func reportRecordingFailure(_ error: Error) {
        NSLog("Margin focus recording failed: %@", error.localizedDescription)
        recordingErrorsSubject.onNext(error)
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
        Strings.focusPhaseMinutes(minutes)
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
