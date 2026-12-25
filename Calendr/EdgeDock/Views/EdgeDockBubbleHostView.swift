//
//  EdgeDockBubbleHostView.swift
//  Calendr
//
//  Created for Margin Edge Dock (Phase 3).
//  Public macOS APIs only.
//

import AppKit

/// Unified container view for `BubblePanel` that switches between the module views
/// and forwards user intents without maintaining duplicate state caches.
final class EdgeDockBubbleHostView: EdgeDockFlippedView {

    var onFocusRequest: ((NSResponder) -> Void)?
    var onEscape: (() -> Void)?
    var onQuickAddEndFocus: (() -> Void)?
    var onSelectDate: ((Date) -> Void)?
    var onOpenCalendarApp: (() -> Void)?
    var onToggleReminder: ((String, Bool) -> Void)?
    var onQuickCreateReminder: ((String, Date) -> Void)?
    var onQuickCreateEvent: ((String, Date) -> Void)?
    var onEditItem: ((EventModel) -> Void)?
    var onOpenEvent: ((EventModel) -> Void)?
    var onRevealEvent: ((EventModel) -> Void)?
    /// Forwarded only when the user taps an optional permission card. It never gates
    /// module switching or local-first quick capture.
    var onOpenPrivacySettings: ((CalendarEntityType) -> Void)?
    var onQuickCreateUnscheduledTask: ((String) -> Void)?
    var onUpdateTaskTitle: ((EventModel, String) -> Void)?
    var onDeleteTask: ((String) -> Void)?
    var onOpenFullEditor: ((CalendarEntityType, Date, String) -> Void)?
    var onInboxSearchQueryChange: ((String) -> Void)?
    var onAddCapture: ((String) -> Bool)?
    var onUpdateCapture: ((UUID, String) -> Void)?
    var onAttemptUpdateCapture: ((UUID, String) -> Bool)?
    var onConvertCaptureToReminder: ((UUID) -> Void)?
    var onConvertCaptureToEvent: ((UUID) -> Void)?
    var onArchiveCapture: ((UUID) -> Void)?
    var onRestoreCapture: ((UUID) -> Void)?
    var onDeleteCapture: ((UUID) -> Void)?
    var onOpenQuickCapture: (() -> Void)?
    var onInboxLayoutChange: (() -> Void)?
    var onPomodoroPauseResume: (() -> Void)?
    var onPomodoroReset: (() -> Void)?
    var onPomodoroStepDuration: ((Int) -> Void)?
    var onPomodoroSelectTarget: ((String) -> Void)?
    var onPomodoroMenuVisibilityChange: ((Bool) -> Void)?
    var onPomodoroStartOrSkipBreak: (() -> Void)?
    var onPomodoroToggleOverflow: (() -> Void)?
    var onPomodoroSelectAmbientSound: ((FocusAmbientSound) -> Void)?
    var onPomodoroOpenRetroactiveLog: (() -> Void)?

    private(set) var currentKind: EdgeDockModuleKind = .date

    /// The live Pomodoro module view, used by interactive onboarding to highlight it.
    var onboardingPomodoroView: NSView? {
        currentKind == .pomodoro ? pomodoroView : nil
    }
    private var latestSnapshot: EdgeDockDashboardSnapshot?

    private let dateView = DateModuleBubbleView()
    private let tasksView = TasksModuleBubbleView()
    private let eventsView = EventsModuleBubbleView()
    private let pomodoroView = PomodoroModuleBubbleView()
    private var childBottomConstraints: [EdgeDockModuleKind: NSLayoutConstraint] = [:]

    var textInputResponder: NSResponder? {
        switch currentKind {
        case .tasks:
            return tasksView.textInputResponder
        case .date, .events, .pomodoro, .inbox, .quickAdd:
            return nil
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupView()
        wireCallbacks()
        updateActiveSubview()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Play, pause and resume share the existing button. Only the recorder's
    /// successful creation of a new session may notify the guided path.
    func bindPomodoroControl(toggle: @escaping () -> Bool, didStartNew: @escaping () -> Void) {
        onPomodoroPauseResume = {
            if toggle() { didStartNew() }
        }
    }

    func preferredContentHeight(maxHeight: CGFloat) -> CGFloat {
        switch currentKind {
        case .date:
            return dateView.preferredContentHeight(maxHeight: maxHeight)
        case .tasks:
            return tasksView.preferredContentHeight(maxHeight: maxHeight)
        case .events:
            return eventsView.preferredContentHeight(maxHeight: maxHeight)
        case .pomodoro:
            return pomodoroView.preferredContentHeight(maxHeight: maxHeight)
        case .inbox, .quickAdd:
            return 0
        }
    }

    func configure(kind: EdgeDockModuleKind, snapshot: EdgeDockDashboardSnapshot?, calendar: Calendar = .current) {
        if currentKind == .tasks, kind != .tasks {
            tasksView.endQuickAdd(clearText: true)
        }
        currentKind = kind
        latestSnapshot = snapshot

        updateActiveSubview()

        let referenceDate = snapshot?.date.today ?? Date()

        switch kind {
        case .date:
            if let snapshot {
                dateView.configure(with: snapshot.date, calendar: calendar)
            }
        case .tasks:
            if let snapshot {
                tasksView.configure(
                    with: snapshot.tasks,
                    hasReminderAccess: snapshot.authorization.hasReminderAccess,
                    referenceDate: referenceDate,
                    calendar: calendar
                )
            }
        case .events:
            if let snapshot {
                eventsView.configure(
                    with: snapshot.events,
                    hasCalendarAccess: snapshot.authorization.hasCalendarAccess,
                    calendar: calendar
                )
            }
        case .pomodoro:
            let pomodoro = snapshot?.pomodoro ?? .idle
            let stats = snapshot?.focusStats ?? .empty
            pomodoroView.configure(
                remainingSeconds: pomodoro.remainingSeconds,
                durationMinutes: pomodoro.durationMinutes,
                remainingText: pomodoro.remainingText,
                progress: pomodoro.progress,
                isFocusing: pomodoro.isRunning,
                hasSession: pomodoro.hasSession,
                hasPendingSave: pomodoro.hasPendingSave,
                phaseTitle: pomodoro.phaseTitle,
                taskTitle: pomodoro.taskTitle,
                targets: pomodoro.targets,
                selectedTargetId: pomodoro.selectedTargetId,
                todayFocusText: stats.todayText,
                weekFocusText: stats.weekText,
                monthFocusText: stats.monthText,
                phase: pomodoro.phase,
                isOverflowing: pomodoro.isOverflowing,
                completedFocusRounds: pomodoro.completedFocusRounds,
                longBreakInterval: pomodoro.longBreakInterval,
                overflowEnabled: pomodoro.overflowEnabled,
                ambientSound: pomodoro.ambientSound
            )
        case .inbox, .quickAdd:
            // Temporarily retained while Wave 2 removes these kinds from the rail.
            break
        }

        invalidateIntrinsicContentSize()
    }

    /// Inbox was removed from the Bubble host in Wave 2; callers keep invoking this
    /// during dismissal, so it remains as a harmless no-op.
    func endInboxEditing() {}

    func beginTasksQuickAdd() {
        tasksView.beginQuickAdd()
    }

    func endTasksQuickAdd() {
        tasksView.endQuickAdd(clearText: true)
    }

    func refreshAppearance() {
        dateView.refreshAppearance()
        tasksView.refreshAppearance()
        eventsView.refreshAppearance()
        pomodoroView.refreshAppearance()
    }

    // MARK: - Setup

    private func setupView() {
        wantsLayer = true
        clipsToBounds = true

        let children: [(EdgeDockModuleKind, NSView)] = [
            (.date, dateView),
            (.tasks, tasksView),
            (.events, eventsView),
            (.pomodoro, pomodoroView)
        ]

        for (kind, child) in children {
            addSubview(child)
            child.translatesAutoresizingMaskIntoConstraints = false
            let bottomConstraint = child.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor)
            childBottomConstraints[kind] = bottomConstraint
            NSLayoutConstraint.activate([
                child.topAnchor.constraint(equalTo: topAnchor),
                child.leadingAnchor.constraint(equalTo: leadingAnchor),
                child.trailingAnchor.constraint(equalTo: trailingAnchor)
            ])
        }
    }

    private func wireCallbacks() {
        dateView.onSelectDate = { [weak self] date in
            self?.onSelectDate?(date)
        }
        dateView.onOpenCalendarApp = { [weak self] in
            self?.onOpenCalendarApp?()
        }

        tasksView.onFocusRequest = { [weak self] responder in
            self?.onFocusRequest?(responder)
        }
        tasksView.onEscape = { [weak self] in
            self?.onEscape?()
        }
        tasksView.onQuickAddEndFocus = { [weak self] in
            self?.onQuickAddEndFocus?()
        }
        tasksView.onToggleReminder = { [weak self] id, complete in
            self?.onToggleReminder?(id, complete)
        }
        tasksView.onQuickCreateReminder = { [weak self] title in
            guard let self else { return }
            let targetDate = self.latestSnapshot?.date.today ?? Date()
            self.onQuickCreateReminder?(title, targetDate)
        }
        tasksView.onQuickCreateUnscheduledTask = { [weak self] title in
            guard let self else { return }
            if let handler = self.onQuickCreateUnscheduledTask {
                handler(title)
            } else {
                let targetDate = self.latestSnapshot?.date.today ?? Date()
                self.onQuickCreateReminder?(title, targetDate)
            }
        }
        tasksView.onUpdateTaskTitle = { [weak self] item, title in
            self?.onUpdateTaskTitle?(item, title)
        }
        tasksView.onDeleteTask = { [weak self] id in
            self?.onDeleteTask?(id)
        }
        tasksView.onEditItem = { [weak self] event in
            self?.onEditItem?(event)
        }
        tasksView.onOpenPrivacySettings = { [weak self] entity in
            self?.onOpenPrivacySettings?(entity)
        }

        eventsView.onOpenEvent = { [weak self] event in
            self?.onOpenEvent?(event)
        }
        eventsView.onRevealEvent = { [weak self] event in
            self?.onRevealEvent?(event)
        }
        eventsView.onEditItem = { [weak self] event in
            self?.onEditItem?(event)
        }
        eventsView.onOpenPrivacySettings = { [weak self] entity in
            self?.onOpenPrivacySettings?(entity)
        }

        pomodoroView.onPauseResume = { [weak self] in
            self?.onPomodoroPauseResume?()
        }
        pomodoroView.onReset = { [weak self] in
            self?.onPomodoroReset?()
        }
        pomodoroView.onStepDuration = { [weak self] delta in
            self?.onPomodoroStepDuration?(delta)
        }
        pomodoroView.onSelectTarget = { [weak self] targetId in
            self?.onPomodoroSelectTarget?(targetId)
        }
        pomodoroView.onMenuVisibilityChange = { [weak self] isVisible in
            self?.onPomodoroMenuVisibilityChange?(isVisible)
        }
        pomodoroView.onStartOrSkipBreak = { [weak self] in
            self?.onPomodoroStartOrSkipBreak?()
        }
        pomodoroView.onToggleOverflow = { [weak self] in
            self?.onPomodoroToggleOverflow?()
        }
        pomodoroView.onSelectAmbientSound = { [weak self] sound in
            self?.onPomodoroSelectAmbientSound?(sound)
        }
        pomodoroView.onOpenRetroactiveLog = { [weak self] in
            self?.onPomodoroOpenRetroactiveLog?()
        }
    }

    private func updateActiveSubview() {
        let viewsByKind: [(EdgeDockModuleKind, NSView)] = [
            (.date, dateView),
            (.tasks, tasksView),
            (.events, eventsView),
            (.pomodoro, pomodoroView)
        ]
        var activeView: NSView?
        for (kind, view) in viewsByKind {
            let isCurrent = kind == currentKind
            if isCurrent && view.isHidden {
                activeView = view
            }
            view.isHidden = !isCurrent
        }
        for (kind, constraint) in childBottomConstraints {
            constraint.isActive = (kind == currentKind)
        }
        if let activeView, MarginMotion.canAnimate(in: self), let layer = activeView.layer {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = Float(0.35)
            fade.toValue = Float(1.0)
            fade.duration = MarginMotion.hover.duration
            fade.timingFunction = MarginMotion.hover.mediaTiming
            layer.add(fade, forKey: "moduleSwitchFade")
        }
    }
}
