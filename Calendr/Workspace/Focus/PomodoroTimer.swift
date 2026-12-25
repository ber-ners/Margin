//
//  PomodoroTimer.swift
//  Calendr
//
//  Real focus timer ("Flow Focus Engine"). Every running focus stretch is a live
//  FocusRecording segment; pause/resume split it and break phases never touch
//  FocusRecording, so only real focus time reaches analytics.
//  Supports short/long breaks, Overflow flow mode, ambient audio selection, and
//  lifecycle hooks for Shortcuts Focus Mode automation.
//  Public macOS APIs only.
//

import AppKit
import Foundation
import RxSwift

enum PomodoroPhase: String, Equatable, Sendable {
    case focus
    case shortBreak
    case longBreak

    var isBreak: Bool { self != .focus }
}

enum FocusAmbientSound: String, CaseIterable, Equatable, Sendable {
    case off
    case rain
    case pinkNoise
    case brownNoise

    var localizedTitle: String {
        switch self {
        case .off: return Strings.FocusEngine.ambientOff
        case .rain: return Strings.FocusEngine.ambientRain
        case .pinkNoise: return Strings.FocusEngine.ambientPinkNoise
        case .brownNoise: return Strings.FocusEngine.ambientBrownNoise
        }
    }

    var symbolName: String {
        switch self {
        case .off: return "speaker.slash"
        case .rain: return "cloud.rain"
        case .pinkNoise: return "waveform"
        case .brownNoise: return "wind"
        }
    }
}

struct PomodoroEngineSettings: Equatable, Sendable {
    var shortBreakMinutes: Int
    var longBreakMinutes: Int
    var longBreakInterval: Int
    var autoStartBreak: Bool
    var overflowEnabled: Bool
    var ambientSound: FocusAmbientSound
    var ambientVolume: Double

    static let `default` = Self(
        shortBreakMinutes: 5,
        longBreakMinutes: 15,
        longBreakInterval: 4,
        autoStartBreak: false,
        overflowEnabled: false,
        ambientSound: .off,
        ambientVolume: 0.35
    )

    init(
        shortBreakMinutes: Int = 5,
        longBreakMinutes: Int = 15,
        longBreakInterval: Int = 4,
        autoStartBreak: Bool = false,
        overflowEnabled: Bool = false,
        ambientSound: FocusAmbientSound = .off,
        ambientVolume: Double = 0.35
    ) {
        self.shortBreakMinutes = min(30, max(1, shortBreakMinutes))
        self.longBreakMinutes = min(60, max(5, longBreakMinutes))
        self.longBreakInterval = min(8, max(2, longBreakInterval))
        self.autoStartBreak = autoStartBreak
        self.overflowEnabled = overflowEnabled
        self.ambientSound = ambientSound
        self.ambientVolume = min(1.0, max(0.05, ambientVolume))
    }
}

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
    let phase: PomodoroPhase
    let isOverflowing: Bool
    let overflowSeconds: Int
    let completedFocusRounds: Int
    let longBreakInterval: Int
    let overflowEnabled: Bool
    let autoStartBreak: Bool
    let ambientSound: FocusAmbientSound

    var isBreak: Bool { phase.isBreak }
    var hasActiveActivity: Bool { hasSession || isBreak }
    var displaySeconds: Int { isOverflowing ? overflowSeconds : remainingSeconds }

    var formattedClockText: String {
        let secs = max(0, displaySeconds)
        let clock = String(format: "%02d:%02d", secs / 60, secs % 60)
        return isOverflowing ? "+\(clock)" : clock
    }

    init(
        isRunning: Bool,
        hasSession: Bool,
        hasPendingSave: Bool,
        remainingSeconds: Int,
        totalSeconds: Int,
        durationMinutes: Int,
        progress: Double,
        phaseTitle: String,
        statusText: String,
        taskTitle: String?,
        taskId: UUID?,
        listId: UUID?,
        sessionId: UUID?,
        segmentStartDate: Date?,
        plannedEndDate: Date?,
        phase: PomodoroPhase = .focus,
        isOverflowing: Bool = false,
        overflowSeconds: Int = 0,
        completedFocusRounds: Int = 0,
        longBreakInterval: Int = 4,
        overflowEnabled: Bool = false,
        autoStartBreak: Bool = false,
        ambientSound: FocusAmbientSound = .off
    ) {
        self.isRunning = isRunning
        self.hasSession = hasSession
        self.hasPendingSave = hasPendingSave
        self.remainingSeconds = remainingSeconds
        self.totalSeconds = totalSeconds
        self.durationMinutes = durationMinutes
        self.progress = progress
        self.phaseTitle = phaseTitle
        self.statusText = statusText
        self.taskTitle = taskTitle
        self.taskId = taskId
        self.listId = listId
        self.sessionId = sessionId
        self.segmentStartDate = segmentStartDate
        self.plannedEndDate = plannedEndDate
        self.phase = phase
        self.isOverflowing = isOverflowing
        self.overflowSeconds = overflowSeconds
        self.completedFocusRounds = completedFocusRounds
        self.longBreakInterval = longBreakInterval
        self.overflowEnabled = overflowEnabled
        self.autoStartBreak = autoStartBreak
        self.ambientSound = ambientSound
    }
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
    private static let shortBreakDefaultsKey = Prefs.pomodoroShortBreakMinutes
    private static let longBreakDefaultsKey = Prefs.pomodoroLongBreakMinutes
    private static let longBreakIntervalDefaultsKey = Prefs.pomodoroLongBreakInterval
    private static let autoStartBreakDefaultsKey = Prefs.pomodoroAutoStartBreak
    private static let overflowEnabledDefaultsKey = Prefs.pomodoroOverflowEnabled
    private static let ambientSoundDefaultsKey = Prefs.pomodoroAmbientSound
    private static let ambientVolumeDefaultsKey = Prefs.pomodoroAmbientVolume

    let state: Observable<PomodoroSnapshot>
    let recordingErrors: Observable<Error>
    var hasActiveSession: Bool { sessionId != nil }
    var isBreakActive: Bool { phase.isBreak }
    var currentSettings: PomodoroEngineSettings { engineSettings }

    /// Invoked when a focus round reaches its planned goal (or finishes after overflow)
    /// or when a break countdown completes naturally.
    var onPhaseCompleted: ((PomodoroPhase) -> Void)?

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

    // Flow Focus Engine state (breaks + overflow)
    private var engineSettings: PomodoroEngineSettings
    private var phase: PomodoroPhase = .focus
    private var breakDuration: TimeInterval = 5 * 60
    private var isOverflowing = false
    private var overflowElapsedBeforePause: TimeInterval = 0
    private var completedFocusRounds = 0
    private var enteredOverflowNotified = false

    private enum CloseAction { case pause, finish }
    private struct PendingClose {
        let at: Date
        var action: CloseAction
        var allowAutoBreak: Bool
    }
    private var pendingClose: PendingClose?
    private var preparingRelaunch = false
    private var isTerminating = false

    func contains(groupId: UUID?) -> Bool {
        guard let groupId else { return false }
        return sessionId == groupId
    }

    init(
        recorder: FocusRecording,
        focusDuration: TimeInterval? = nil,
        engineSettings: PomodoroEngineSettings? = nil,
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
        let resolvedSettings = engineSettings ?? Self.loadEngineSettings(from: defaults)
        self.engineSettings = resolvedSettings
        self.focusDuration = resolvedDuration
        self.remaining = resolvedDuration
        self.subject = BehaviorSubject(value: Self.idleSnapshot(duration: resolvedDuration, settings: resolvedSettings))
        state = subject.asObservable()
        recordingErrors = recordingErrorsSubject.asObservable()
        observeLifecycle()
    }

    deinit {
        timer?.invalidate()
    }

    // MARK: - Engine Settings

    func updateEngineSettings(_ update: (inout PomodoroEngineSettings) -> Void) {
        var next = engineSettings
        update(&next)
        next = PomodoroEngineSettings(
            shortBreakMinutes: next.shortBreakMinutes,
            longBreakMinutes: next.longBreakMinutes,
            longBreakInterval: next.longBreakInterval,
            autoStartBreak: next.autoStartBreak,
            overflowEnabled: next.overflowEnabled,
            ambientSound: next.ambientSound,
            ambientVolume: next.ambientVolume
        )
        guard next != engineSettings else { return }
        engineSettings = next
        persistEngineSettings(next)
        publish()
    }

    func setOverflowEnabled(_ enabled: Bool) {
        updateEngineSettings { $0.overflowEnabled = enabled }
    }

    func setAutoStartBreak(_ enabled: Bool) {
        updateEngineSettings { $0.autoStartBreak = enabled }
    }

    func setAmbientSound(_ sound: FocusAmbientSound) {
        updateEngineSettings { $0.ambientSound = sound }
    }

    func setAmbientVolume(_ volume: Double) {
        updateEngineSettings { $0.ambientVolume = volume }
    }

    func setBreakConfig(shortMinutes: Int? = nil, longMinutes: Int? = nil, interval: Int? = nil) {
        updateEngineSettings { s in
            if let shortMinutes { s.shortBreakMinutes = shortMinutes }
            if let longMinutes { s.longBreakMinutes = longMinutes }
            if let interval { s.longBreakInterval = interval }
        }
    }

    private static func loadEngineSettings(from defaults: UserDefaults) -> PomodoroEngineSettings {
        let shortMins = defaults.object(forKey: shortBreakDefaultsKey) != nil
            ? defaults.integer(forKey: shortBreakDefaultsKey)
            : PomodoroEngineSettings.default.shortBreakMinutes
        let longMins = defaults.object(forKey: longBreakDefaultsKey) != nil
            ? defaults.integer(forKey: longBreakDefaultsKey)
            : PomodoroEngineSettings.default.longBreakMinutes
        let interval = defaults.object(forKey: longBreakIntervalDefaultsKey) != nil
            ? defaults.integer(forKey: longBreakIntervalDefaultsKey)
            : PomodoroEngineSettings.default.longBreakInterval
        let autoBreak = defaults.bool(forKey: autoStartBreakDefaultsKey)
        let overflow = defaults.bool(forKey: overflowEnabledDefaultsKey)
        let sound = defaults.string(forKey: ambientSoundDefaultsKey).flatMap(FocusAmbientSound.init(rawValue:)) ?? .off
        let volume = defaults.object(forKey: ambientVolumeDefaultsKey) != nil
            ? defaults.double(forKey: ambientVolumeDefaultsKey)
            : PomodoroEngineSettings.default.ambientVolume
        return PomodoroEngineSettings(
            shortBreakMinutes: shortMins,
            longBreakMinutes: longMins,
            longBreakInterval: interval,
            autoStartBreak: autoBreak,
            overflowEnabled: overflow,
            ambientSound: sound,
            ambientVolume: volume
        )
    }

    private func persistEngineSettings(_ settings: PomodoroEngineSettings) {
        defaults.set(settings.shortBreakMinutes, forKey: Self.shortBreakDefaultsKey)
        defaults.set(settings.longBreakMinutes, forKey: Self.longBreakDefaultsKey)
        defaults.set(settings.longBreakInterval, forKey: Self.longBreakIntervalDefaultsKey)
        defaults.set(settings.autoStartBreak, forKey: Self.autoStartBreakDefaultsKey)
        defaults.set(settings.overflowEnabled, forKey: Self.overflowEnabledDefaultsKey)
        defaults.set(settings.ambientSound.rawValue, forKey: Self.ambientSoundDefaultsKey)
        defaults.set(settings.ambientVolume, forKey: Self.ambientVolumeDefaultsKey)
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
        if phase.isBreak {
            if date >= deadline {
                finishBreak(completedNaturally: true)
            } else {
                remaining = max(0, deadline.timeIntervalSince(date))
                stopTicking()
                self.deadline = nil
                publish()
            }
            return
        }
        // In overflow mode, pausing after the planned deadline preserves the real
        // focus interval up to `date` as a resumable overflow pause rather than clipping.
        if engineSettings.overflowEnabled && date >= deadline {
            closeSegment(at: date, action: .pause, allowAutoBreak: false)
            return
        }
        // A late pause in standard mode is a natural finish, not a resumable 00:00 session.
        closeSegment(at: date, action: date >= deadline ? .finish : .pause, allowAutoBreak: date >= deadline)
    }

    private func reconcileAfterWake() {
        // The segment was frozen at the sleep timestamp. Never record the
        // sleeping interval, even if persisting the pause initially failed.
        if pendingClose != nil { savePendingClose() }
    }

    private func flushOnTermination() {
        isTerminating = true
        if phase.isBreak {
            finishBreak(completedNaturally: false)
            return
        }
        guard sessionId != nil else { return }
        closeSegment(at: now(), action: .finish, allowAutoBreak: false)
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

    private func closeSegment(at date: Date, action: CloseAction, allowAutoBreak: Bool) {
        guard sessionId != nil else { return }
        if var existing = pendingClose {
            // An explicit end while the pause still needs saving may finish
            // the session, but must use the original (earlier) stop timestamp.
            if action == .finish {
                existing.action = .finish
                existing.allowAutoBreak = existing.allowAutoBreak || allowAutoBreak
                pendingClose = existing
            }
        } else if let deadline, let start = segmentStartDate {
            let allowBeyondDeadline = engineSettings.overflowEnabled || isOverflowing
            let rawEnd = allowBeyondDeadline ? date : min(date, deadline)
            let end = max(start, rawEnd)
            if allowBeyondDeadline && end >= deadline {
                isOverflowing = true
                remaining = 0
                overflowElapsedBeforePause = max(0, end.timeIntervalSince(deadline))
            } else {
                remaining = max(0, deadline.timeIntervalSince(end))
            }
            pendingClose = PendingClose(at: end, action: action, allowAutoBreak: allowAutoBreak)
            stopTicking()
            self.deadline = nil
        } else {
            // Paused successfully: every elapsed segment is already persisted.
            if action == .finish { finishSession(allowAutoBreak: allowAutoBreak) }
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
        if close.action == .finish { finishSession(allowAutoBreak: close.allowAutoBreak) }
        else { publish() }
    }

    private func finishSession(allowAutoBreak: Bool) {
        let wasOverflowing = isOverflowing
        stopTicking()
        sessionId = nil
        taskId = nil
        listId = nil
        taskTitle = nil
        segmentStartDate = nil
        deadline = nil
        pendingClose = nil
        isOverflowing = false
        overflowElapsedBeforePause = 0
        enteredOverflowNotified = false
        remaining = focusDuration

        let completedNaturally = allowAutoBreak || wasOverflowing
        if completedNaturally {
            completedFocusRounds += 1
            if !isTerminating && !preparingRelaunch {
                onPhaseCompleted?(.focus)
                if engineSettings.autoStartBreak {
                    let isLong = completedFocusRounds % engineSettings.longBreakInterval == 0
                    beginBreak(isLong: isLong)
                    return
                }
            }
        }
        publish()
    }

    // MARK: - Break Phase Controls (strictly isolated from FocusRecording)

    /// Starts a short or long break without touching `FocusRecording`.
    /// When `isLong` is nil, chooses long break once `completedFocusRounds` hits `longBreakInterval`.
    func startBreak(isLong: Bool? = nil) {
        guard sessionId == nil, !preparingRelaunch else { return }
        let useLong = isLong ?? (completedFocusRounds > 0 && completedFocusRounds % engineSettings.longBreakInterval == 0)
        beginBreak(isLong: useLong)
    }

    func skipBreak() {
        guard phase.isBreak else { return }
        finishBreak(completedNaturally: false)
    }

    private func beginBreak(isLong: Bool) {
        stopTicking()
        phase = isLong ? .longBreak : .shortBreak
        let mins = isLong ? engineSettings.longBreakMinutes : engineSettings.shortBreakMinutes
        breakDuration = TimeInterval(mins * 60)
        remaining = breakDuration
        deadline = now().addingTimeInterval(breakDuration)
        startTicking()
        publish()
    }

    private func finishBreak(completedNaturally: Bool) {
        let finishedPhase = phase
        stopTicking()
        phase = .focus
        deadline = nil
        remaining = focusDuration
        if finishedPhase == .longBreak {
            completedFocusRounds = 0
        }
        if completedNaturally && !isTerminating && !preparingRelaunch {
            onPhaseCompleted?(finishedPhase)
        }
        publish()
    }

    // MARK: - Controls

    func setDurationMinutes(_ minutes: Int) {
        guard sessionId == nil, !phase.isBreak else { return }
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
        if phase.isBreak {
            finishBreak(completedNaturally: false)
        }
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
        phase = .focus
        isOverflowing = false
        overflowElapsedBeforePause = 0
        enteredOverflowNotified = false
        remaining = focusDuration
        deadline = date.addingTimeInterval(focusDuration)
        startTicking()
        publish()
    }

    func pause() {
        if phase.isBreak {
            guard deadline != nil else { return }
            pause(at: now())
            return
        }
        guard sessionId != nil, deadline != nil else { return }
        pause(at: now())
    }

    func resume() {
        guard !preparingRelaunch else { return }
        if phase.isBreak {
            guard timer == nil, remaining > 0 else { return }
            deadline = now().addingTimeInterval(remaining)
            startTicking()
            publish()
            return
        }
        if pendingClose != nil {
            // The same control retries saving. Resume requires another press
            // after an unsuccessful pause has been safely written.
            savePendingClose()
            return
        }
        guard let sessionId, timer == nil, (remaining > 0 || isOverflowing) else { return }
        let date = now()
        let target = FocusRecordingTarget(taskId: taskId, listId: listId, taskTitle: taskTitle)
        do { try recorder.resume(sessionId: sessionId, at: date, target: target) }
        catch {
            reportRecordingFailure(error)
            return
        }
        segmentStartDate = date
        if isOverflowing {
            deadline = date.addingTimeInterval(-overflowElapsedBeforePause)
        } else {
            deadline = date.addingTimeInterval(remaining)
        }
        startTicking()
        publish()
    }

    func reset() {
        if phase.isBreak {
            skipBreak()
            return
        }
        guard sessionId != nil else { return }
        closeSegment(at: now(), action: .finish, allowAutoBreak: isOverflowing)
    }

    func toggle() {
        if phase.isBreak {
            if timer != nil {
                pause()
            } else {
                resume()
            }
            return
        }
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
        if phase.isBreak {
            if current >= deadline {
                finishBreak(completedNaturally: true)
            } else {
                remaining = min(breakDuration, deadline.timeIntervalSince(current))
                publish()
            }
            return
        }

        if current >= deadline {
            if engineSettings.overflowEnabled {
                isOverflowing = true
                remaining = 0
                if !enteredOverflowNotified {
                    enteredOverflowNotified = true
                    onPhaseCompleted?(.focus)
                }
                publish()
            } else {
                // Late ticks must never persist time beyond the planned deadline.
                closeSegment(at: deadline, action: .finish, allowAutoBreak: true)
            }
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
        let activeTotal = phase.isBreak ? breakDuration : focusDuration
        let current = now()

        let left: TimeInterval
        let overflowSecs: Int
        if phase == .focus && isOverflowing {
            left = 0
            if isRunning, let deadline {
                overflowSecs = max(0, Int(floor(current.timeIntervalSince(deadline))))
            } else {
                overflowSecs = max(0, Int(floor(overflowElapsedBeforePause)))
            }
        } else {
            overflowSecs = 0
            left = isRunning
                ? max(0, min(activeTotal, deadline?.timeIntervalSince(current) ?? remaining))
                : remaining
        }

        let mins = Self.durationMinutes(for: activeTotal)
        let phaseTitleText: String
        let statusText: String
        switch phase {
        case .focus:
            phaseTitleText = isOverflowing
                ? Strings.FocusEngine.overflowPhase
                : Self.phaseTitle(minutes: mins)
            if pendingClose != nil {
                statusText = Strings.EdgeDock.Pomodoro.unsaved
            } else if isOverflowing && isRunning {
                statusText = Strings.FocusEngine.overflowing
            } else if isRunning {
                statusText = Strings.EdgeDock.Pomodoro.focusing
            } else if sessionId == nil {
                statusText = Strings.EdgeDock.Pomodoro.title
            } else {
                statusText = Strings.EdgeDock.Pomodoro.paused
            }
        case .shortBreak:
            phaseTitleText = Strings.FocusEngine.shortBreakPhase(mins)
            statusText = isRunning ? Strings.FocusEngine.shortBreak : Strings.EdgeDock.Pomodoro.paused
        case .longBreak:
            phaseTitleText = Strings.FocusEngine.longBreakPhase(mins)
            statusText = isRunning ? Strings.FocusEngine.longBreak : Strings.EdgeDock.Pomodoro.paused
        }

        let progressValue: Double = if isOverflowing {
            1.0
        } else if activeTotal > 0 {
            min(1, max(0, 1 - left / activeTotal))
        } else {
            0
        }

        subject.onNext(PomodoroSnapshot(
            isRunning: isRunning,
            hasSession: sessionId != nil,
            hasPendingSave: pendingClose != nil,
            remainingSeconds: max(0, Int(ceil(left))),
            totalSeconds: Int(activeTotal),
            durationMinutes: Self.durationMinutes(for: focusDuration),
            progress: progressValue,
            phaseTitle: phaseTitleText,
            statusText: statusText,
            taskTitle: phase.isBreak ? nil : taskTitle,
            taskId: phase.isBreak ? nil : taskId,
            listId: phase.isBreak ? nil : listId,
            sessionId: sessionId,
            segmentStartDate: (phase == .focus && isRunning) ? segmentStartDate : nil,
            plannedEndDate: (phase == .focus && isRunning && !isOverflowing) ? deadline : nil,
            phase: phase,
            isOverflowing: isOverflowing,
            overflowSeconds: overflowSecs,
            completedFocusRounds: completedFocusRounds,
            longBreakInterval: engineSettings.longBreakInterval,
            overflowEnabled: engineSettings.overflowEnabled,
            autoStartBreak: engineSettings.autoStartBreak,
            ambientSound: engineSettings.ambientSound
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

    private static func idleSnapshot(
        duration: TimeInterval,
        settings: PomodoroEngineSettings
    ) -> PomodoroSnapshot {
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
            plannedEndDate: nil,
            phase: .focus,
            isOverflowing: false,
            overflowSeconds: 0,
            completedFocusRounds: 0,
            longBreakInterval: settings.longBreakInterval,
            overflowEnabled: settings.overflowEnabled,
            autoStartBreak: settings.autoStartBreak,
            ambientSound: settings.ambientSound
        )
    }
}
