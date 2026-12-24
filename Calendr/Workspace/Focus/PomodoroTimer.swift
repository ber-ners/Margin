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
    let hasPendingSave: Bool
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

    private enum CloseAction { case pause, finish }
    private struct PendingClose {
        let at: Date
        var action: CloseAction
    }
    private var pendingClose: PendingClose?
    private var preparingRelaunch = false

    func contains(groupId: UUID?) -> Bool {
        guard let groupId else { return false }
        return sessionId == groupId
    }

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
        guard let date, let deadline else { return }
        // A late pause is a natural finish, not a resumable 00:00 session.
        closeSegment(at: date, action: date >= deadline ? .finish : .pause)
    }

    private func reconcileAfterWake() {
        // The segment was frozen at the sleep timestamp. Never record the
        // sleeping interval, even if persisting the pause initially failed.
        if pendingClose != nil { savePendingClose() }
    }

    private func flushOnTermination() {
        guard sessionId != nil else { return }
        closeSegment(at: now(), action: .finish)
    }

    /// The next process recovers zero-length rows during startup, before this
    /// process receives willTerminate. Close our row first, or abort the handoff.
    func prepareForRelaunch() throws -> () -> Void {
        let runningSession = deadline == nil ? nil : sessionId
        preparingRelaunch = true
        if pendingClose != nil { savePendingClose() } else { pause() }
        guard pendingClose == nil else {
            preparingRelaunch = false
            throw FocusRecordingError.unsavedSegment
        }
        return { [weak self] in
            guard let self else { return }
            self.preparingRelaunch = false
            if let runningSession, self.sessionId == runningSession { self.resume() }
        }
    }

    private func closeSegment(at date: Date, action: CloseAction) {
        guard sessionId != nil else { return }
        if pendingClose != nil {
            // An explicit end while the pause still needs saving may finish
            // the session, but must use the original (earlier) stop timestamp.
            if action == .finish { pendingClose?.action = .finish }
        } else if let deadline, let start = segmentStartDate {
            let end = max(start, min(date, deadline))
            remaining = max(0, deadline.timeIntervalSince(end))
            pendingClose = PendingClose(at: end, action: action)
            stopTicking()
            self.deadline = nil
        } else {
            // Paused successfully: every elapsed segment is already persisted.
            if action == .finish { finishSession() }
            return
        }
        savePendingClose()
    }

    private func savePendingClose() {
        guard let close = pendingClose, let sessionId else { return }
        do {
            switch close.action {
            case .pause: try recorder.pause(sessionId: sessionId, at: close.at)
            case .finish: try recorder.stop(sessionId: sessionId, at: close.at)
            }
        } catch {
            // Freeze the UI and keep this exact closing time until a retry
            // succeeds. A resume must never extend the unclosed old segment.
            publish()
            reportRecordingFailure(error)
            return
        }
        pendingClose = nil
        segmentStartDate = nil
        if close.action == .finish { finishSession() }
        else { publish() }
    }

    private func finishSession() {
        stopTicking()
        sessionId = nil
        taskId = nil
        listId = nil
        taskTitle = nil
        segmentStartDate = nil
        deadline = nil
        pendingClose = nil
        remaining = focusDuration
        publish()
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
        guard sessionId == nil, !preparingRelaunch else { return }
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
        guard !preparingRelaunch else { return }
        if pendingClose != nil {
            // The same control retries saving. Resume requires another press
            // after an unsuccessful pause has been safely written.
            savePendingClose()
            return
        }
        guard let sessionId, timer == nil, remaining > 0 else { return }
        let date = now()
        let target = FocusRecordingTarget(taskId: taskId, listId: listId, taskTitle: taskTitle)
        do { try recorder.resume(sessionId: sessionId, at: date, target: target) }
        catch {
            reportRecordingFailure(error)
            return
        }
        segmentStartDate = date
        deadline = date.addingTimeInterval(remaining)
        startTicking()
        publish()
    }

    func reset() {
        guard sessionId != nil else { return }
        closeSegment(at: now(), action: .finish)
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
        if current >= deadline {
            // Late ticks must never persist time beyond the planned deadline.
            closeSegment(at: deadline, action: .finish)
        } else {
            remaining = min(focusDuration, deadline.timeIntervalSince(current))
            publish()
        }
    }

    private func reportRecordingFailure(_ error: Error) {
        NSLog("Margin focus recording failed: %@", error.localizedDescription)
        recordingErrorsSubject.onNext(error)
    }

    private func publish() {
        let isRunning = timer != nil
        let left = isRunning
            ? max(0, min(focusDuration, deadline?.timeIntervalSince(now()) ?? remaining))
            : remaining
        let mins = Self.durationMinutes(for: focusDuration)
        subject.onNext(PomodoroSnapshot(
            isRunning: isRunning,
            hasSession: sessionId != nil,
            hasPendingSave: pendingClose != nil,
            remainingSeconds: max(0, Int(ceil(left))),
            totalSeconds: Int(focusDuration),
            durationMinutes: mins,
            progress: min(1, max(0, 1 - left / focusDuration)),
            phaseTitle: Self.phaseTitle(minutes: mins),
            statusText: pendingClose != nil
                ? Strings.EdgeDock.Pomodoro.unsaved
                : (isRunning ? Strings.EdgeDock.Pomodoro.focusing
                   : (sessionId == nil ? Strings.EdgeDock.Pomodoro.title : Strings.EdgeDock.Pomodoro.paused)),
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
            hasPendingSave: false,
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
