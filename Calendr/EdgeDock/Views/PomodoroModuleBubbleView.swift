//
//  PomodoroModuleBubbleView.swift
//  Calendr
//
//  Created for Margin Edge Dock v2.
//  Public macOS APIs only.
//

import AppKit

private let pomodoroMintColor = MarginTheme.pomodoroGreen

final class PomodoroModuleBubbleView: EdgeDockFlippedView {

    var onPauseResume: (() -> Void)?
    var onReset: (() -> Void)?
    var onStepDuration: ((Int) -> Void)?
    var onSelectTarget: ((String) -> Void)?
    var onMenuVisibilityChange: ((Bool) -> Void)?
    var onStartOrSkipBreak: (() -> Void)?
    var onToggleOverflow: (() -> Void)?
    var onSelectAmbientSound: ((FocusAmbientSound) -> Void)?
    var onOpenRetroactiveLog: (() -> Void)?

    private var hasConfigured = false
    private var remainingSeconds: Int = 25 * 60
    private var durationMinutes: Int = 25
    private var progress: Double = 0
    private var isFocusing = false
    private var hasSession = false
    private var hasPendingSave = false
    private var phase: PomodoroPhase = .focus
    private var isOverflowing = false
    private var overflowEnabled = false
    private var ambientSound: FocusAmbientSound = .off
    private var completedFocusRounds = 0
    private var longBreakInterval = 4
    private var phaseTitle = Strings.EdgeDock.Pomodoro.focusCycle
    private var taskTitle: String?
    private var targets: [EdgeDockPomodoroTarget] = []
    private var selectedTargetId: String?
    private var todayFocusText = "0s"
    private var weekFocusText = "0s"
    private var monthFocusText = "0s"

    private let rootStack = NSStackView(.vertical)
    private let taskLabel = NSTextField(labelWithString: "")
    private let targetPickerButton = PomodoroTargetPickerButton(cursor: .pointingHand)
    private let statusBadgeContainer = EdgeDockFlippedView()
    private let statusBadge = NSTextField(labelWithString: Strings.EdgeDock.Pomodoro.focusing)
    private let progressTrack = PomodoroProgressTrackView()
    private let topSeparator = EdgeDockBubbleUI.makeSeparator()
    private let minusButton = CursorButton(cursor: .pointingHand)
    private let flipClock = PomodoroFlipClockView()
    private let plusButton = CursorButton(cursor: .pointingHand)
    private let phaseLabel = NSTextField(labelWithString: Strings.EdgeDock.Pomodoro.focusCycle)
    private let pauseResumeButton = CursorButton(cursor: .pointingHand)
    private let resetButton = CursorButton(cursor: .pointingHand)
    private let breakToolButton = CursorButton(cursor: .pointingHand)
    private let overflowToolButton = CursorButton(cursor: .pointingHand)
    private let ambientToolButton = CursorButton(cursor: .pointingHand)
    private let logToolButton = CursorButton(cursor: .pointingHand)
    private let bottomSeparator = EdgeDockBubbleUI.makeSeparator()
    private let todayCaption = NSTextField(labelWithString: Strings.EdgeDock.Pomodoro.todayFocus)
    private let todayValue = NSTextField(labelWithString: "0s")
    private let weekCaption = NSTextField(labelWithString: Strings.EdgeDock.Pomodoro.weekFocus)
    private let weekValue = NSTextField(labelWithString: "0s")
    private let monthCaption = NSTextField(labelWithString: Strings.EdgeDock.Pomodoro.monthFocus)
    private let monthValue = NSTextField(labelWithString: "0s")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupView()
        applyState(animated: false)
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func refreshAppearance() {
        applyAppearance()
    }

    func preferredContentHeight(maxHeight: CGFloat) -> CGFloat {
        EdgeDockBubbleUI.preferredContentHeight(for: self, maxHeight: maxHeight)
    }

    func configure(
        remainingSeconds: Int = 25 * 60,
        durationMinutes: Int = 25,
        remainingText: String = "25:00",
        progress: Double = 0,
        isFocusing: Bool = false,
        hasSession: Bool = false,
        hasPendingSave: Bool = false,
        phaseTitle: String = Strings.EdgeDock.Pomodoro.focusCycle,
        taskTitle: String? = nil,
        targets: [EdgeDockPomodoroTarget] = [],
        selectedTargetId: String? = nil,
        todayFocusText: String = "0s",
        weekFocusText: String = "0s",
        monthFocusText: String = "0s",
        phase: PomodoroPhase = .focus,
        isOverflowing: Bool = false,
        completedFocusRounds: Int = 0,
        longBreakInterval: Int = 4,
        overflowEnabled: Bool = false,
        ambientSound: FocusAmbientSound = .off
    ) {
        let shouldAnimate = MarginMotion.canAnimate(in: self)
        let appearanceStateChanged = !hasConfigured || self.isFocusing != isFocusing
            || self.hasSession != hasSession || self.hasPendingSave != hasPendingSave
            || self.phase != phase || self.isOverflowing != isOverflowing
            || self.overflowEnabled != overflowEnabled || self.ambientSound != ambientSound
        let oldHasTask = !(self.taskTitle?.isEmpty ?? true)
        let newHasTask = !(taskTitle?.isEmpty ?? true)
        let oldShowsPicker = !self.hasSession && !self.phase.isBreak && self.targets.count >= 2
        let newShowsPicker = !hasSession && !phase.isBreak && targets.count >= 2
        let layoutChanged = !hasConfigured || oldHasTask != newHasTask || oldShowsPicker != newShowsPicker

        self.remainingSeconds = max(0, remainingSeconds)
        self.durationMinutes = durationMinutes
        self.progress = progress
        self.isFocusing = isFocusing
        self.hasSession = hasSession
        self.hasPendingSave = hasPendingSave
        self.phase = phase
        self.isOverflowing = isOverflowing
        self.completedFocusRounds = completedFocusRounds
        self.longBreakInterval = max(2, longBreakInterval)
        self.overflowEnabled = overflowEnabled
        self.ambientSound = ambientSound
        self.phaseTitle = phaseTitle
        self.taskTitle = taskTitle
        self.targets = targets
        self.selectedTargetId = selectedTargetId
        self.todayFocusText = todayFocusText
        self.weekFocusText = weekFocusText
        self.monthFocusText = monthFocusText

        applyState(animated: shouldAnimate)
        if appearanceStateChanged {
            applyAppearance()
        }
        if layoutChanged {
            invalidateIntrinsicContentSize()
        }
        hasConfigured = true
    }

    // MARK: - Setup

    private func setupView() {
        wantsLayer = true
        clipsToBounds = true
        setAccessibilityRole(.group)
        setAccessibilityLabel(Strings.EdgeDock.Pomodoro.title)
        setAccessibilityIdentifier("edgeDock.bubble.pomodoro")

        _ = rootStack
            .with(alignment: .leading)
            .with(distribution: .fill)
            .with(spacing: 8)
            .with(insets: NSEdgeInsets(top: 12, left: 16, bottom: 14, right: 16))

        addSubview(rootStack)
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        let bottomConstraint = rootStack.bottomAnchor.constraint(equalTo: bottomAnchor)
        bottomConstraint.priority = .defaultHigh
        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: topAnchor),
            rootStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            rootStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            bottomConstraint
        ])

        // Header row (optional linked task or multi-plan picker on left, state badge on right)
        taskLabel.font = .systemFont(ofSize: 11, weight: .medium)
        taskLabel.lineBreakMode = .byTruncatingTail
        taskLabel.maximumNumberOfLines = 1
        taskLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        targetPickerButton.target = self
        targetPickerButton.action = #selector(handleOpenTargetPicker)
        targetPickerButton.toolTip = Strings.edgeDockPomodoroSelectTarget
        targetPickerButton.setAccessibilityRole(.popUpButton)
        targetPickerButton.setAccessibilityLabel(Strings.edgeDockPomodoroSelectTarget)
        targetPickerButton.setAccessibilityIdentifier("edgeDock.pomodoro.targetPicker")
        targetPickerButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        targetPickerButton.isHidden = true

        statusBadgeContainer.wantsLayer = true
        statusBadgeContainer.layer?.cornerRadius = 6
        statusBadgeContainer.setContentCompressionResistancePriority(.required, for: .horizontal)
        statusBadge.font = .monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
        statusBadge.alignment = .center
        statusBadge.setContentHuggingPriority(.required, for: .horizontal)
        statusBadgeContainer.addSubview(statusBadge)
        statusBadge.top(equalTo: statusBadgeContainer.topAnchor, constant: 3)
        statusBadge.bottom(equalTo: statusBadgeContainer.bottomAnchor, constant: -3)
        statusBadge.leading(equalTo: statusBadgeContainer.leadingAnchor, constant: 8)
        statusBadge.trailing(equalTo: statusBadgeContainer.trailingAnchor, constant: -8)

        let headerSpacer = NSView()
        headerSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        headerSpacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        let headerRow = NSStackView(views: [taskLabel, targetPickerButton, headerSpacer, statusBadgeContainer])
            .with(alignment: .centerY)
            .with(spacing: 8)

        // Progress track
        progressTrack.heightAnchor.constraint(equalToConstant: 4).isActive = true

        // Flip clock + 5-min step buttons
        configureStepButton(minusButton, symbolName: "minus", accessibility: Strings.edgeDockPomodoroDecrease, action: #selector(handleMinusDuration))
        configureStepButton(plusButton, symbolName: "plus", accessibility: Strings.edgeDockPomodoroIncrease, action: #selector(handlePlusDuration))
        minusButton.setAccessibilityIdentifier("edgeDock.pomodoro.minusDuration")
        plusButton.setAccessibilityIdentifier("edgeDock.pomodoro.plusDuration")

        flipClock.setAccessibilityIdentifier("edgeDock.pomodoro.countdown")
        flipClock.setContentHuggingPriority(.required, for: .horizontal)
        flipClock.setContentCompressionResistancePriority(.required, for: .horizontal)
        flipClock.onStepMinutes = { [weak self] delta in
            self?.onStepDuration?(delta)
        }

        let clockGroup = NSStackView(views: [minusButton, flipClock, plusButton])
            .with(alignment: .centerY)
            .with(spacing: 10)
        let clockRow = EdgeDockFlippedView()
        clockRow.addSubview(clockGroup)
        clockGroup.center(in: clockRow, orientation: .horizontal)
        clockGroup.top(equalTo: clockRow)
        clockGroup.bottom(equalTo: clockRow)

        phaseLabel.font = .systemFont(ofSize: 11, weight: .medium)
        phaseLabel.alignment = .center

        // Controls
        let leftSpacer = NSView()
        let rightSpacer = NSView()
        for button in [pauseResumeButton, resetButton] {
            button.isBordered = false
            button.imagePosition = .imageOnly
            button.title = ""
            button.setAccessibilityRole(.button)
            button.refusesFirstResponder = false
            button.focusRingType = .default
            button.wantsLayer = true
            button.layer?.cornerRadius = 15
            button.size(equalTo: CGSize(width: 54, height: 30))
        }
        pauseResumeButton.target = self
        pauseResumeButton.action = #selector(handlePauseResume)
        pauseResumeButton.setAccessibilityIdentifier("edgeDock.pomodoro.pauseResume")
        resetButton.target = self
        resetButton.action = #selector(handleReset)
        resetButton.setAccessibilityIdentifier("edgeDock.pomodoro.reset")
        let controlRow = NSStackView(views: [leftSpacer, pauseResumeButton, resetButton, rightSpacer])
            .with(alignment: .centerY)
            .with(spacing: 8)
        leftSpacer.width(equalTo: rightSpacer.widthAnchor)

        // Compact Flow Focus Engine tool strip (break / overflow / ambient sound / retroactive log)
        configureToolButton(breakToolButton, symbol: "cup.and.saucer", tooltip: Strings.FocusEngine.startBreak, action: #selector(handleBreakTool))
        configureToolButton(overflowToolButton, symbol: "infinity", tooltip: Strings.FocusEngine.overflowMode, action: #selector(handleOverflowTool))
        configureToolButton(ambientToolButton, symbol: "speaker.slash", tooltip: Strings.FocusEngine.ambientSound, action: #selector(handleAmbientTool))
        configureToolButton(logToolButton, symbol: "clock.badge.plus", tooltip: Strings.FocusEngine.retroactiveLogTitle, action: #selector(handleLogTool))
        let toolLeftSpacer = NSView()
        let toolRightSpacer = NSView()
        let toolRow = NSStackView(views: [
            toolLeftSpacer, breakToolButton, overflowToolButton, ambientToolButton, logToolButton, toolRightSpacer
        ])
        .with(alignment: .centerY)
        .with(spacing: 8)
        toolLeftSpacer.width(equalTo: toolRightSpacer.widthAnchor)

        // A closed keyboard loop keeps all four controls reachable without activating the app.
        minusButton.nextKeyView = plusButton
        plusButton.nextKeyView = pauseResumeButton
        pauseResumeButton.nextKeyView = resetButton
        resetButton.nextKeyView = minusButton

        // Focus stats
        todayCaption.font = .systemFont(ofSize: 9.5, weight: .medium)
        weekCaption.font = .systemFont(ofSize: 9.5, weight: .medium)
        monthCaption.font = .systemFont(ofSize: 9.5, weight: .medium)
        [todayCaption, weekCaption, monthCaption].forEach { $0.alignment = .center }

        todayValue.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        weekValue.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        monthValue.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        [todayValue, weekValue, monthValue].forEach { $0.alignment = .center }

        let statsRow = NSStackView(views: [
            NSStackView(views: [todayCaption, todayValue])
                .with(orientation: .vertical)
                .with(alignment: .centerX)
                .with(spacing: 2),
            NSStackView(views: [weekCaption, weekValue])
                .with(orientation: .vertical)
                .with(alignment: .centerX)
                .with(spacing: 2),
            NSStackView(views: [monthCaption, monthValue])
                .with(orientation: .vertical)
                .with(alignment: .centerX)
                .with(spacing: 2)
        ])
        .with(distribution: .fillEqually)
        .with(alignment: .top)

        rootStack.addArrangedSubview(headerRow)
        rootStack.addArrangedSubview(progressTrack)
        rootStack.addArrangedSubview(topSeparator)
        rootStack.addArrangedSubview(clockRow)
        rootStack.addArrangedSubview(phaseLabel)
        rootStack.addArrangedSubview(controlRow)
        rootStack.addArrangedSubview(toolRow)
        rootStack.addArrangedSubview(bottomSeparator)
        rootStack.addArrangedSubview(statsRow)

        headerRow.width(equalTo: rootStack.widthAnchor, constant: -32)
        progressTrack.width(equalTo: rootStack.widthAnchor, constant: -32)
        topSeparator.width(equalTo: rootStack.widthAnchor, constant: -32)
        clockRow.width(equalTo: rootStack.widthAnchor, constant: -32)
        phaseLabel.width(equalTo: rootStack.widthAnchor, constant: -32)
        controlRow.width(equalTo: rootStack.widthAnchor, constant: -32)
        toolRow.width(equalTo: rootStack.widthAnchor, constant: -32)
        bottomSeparator.width(equalTo: rootStack.widthAnchor, constant: -32)
        statsRow.width(equalTo: rootStack.widthAnchor, constant: -32)
    }

    private func configureToolButton(_ button: CursorButton, symbol: String, tooltip: String, action: Selector) {
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.title = ""
        button.wantsLayer = true
        button.layer?.cornerRadius = 11
        button.layer?.borderWidth = 1
        button.target = self
        button.action = action
        button.toolTip = tooltip
        button.setAccessibilityRole(.button)
        button.setAccessibilityLabel(tooltip)
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
        button.size(equalTo: CGSize(width: 28, height: 22))
    }

    private func configureStepButton(
        _ button: CursorButton,
        symbolName: String,
        accessibility: String,
        action: Selector
    ) {
        button.isBordered = false
        button.bezelStyle = .regularSquare
        button.imagePosition = .imageOnly
        button.refusesFirstResponder = false
        button.focusRingType = .default
        button.wantsLayer = true
        button.layer?.cornerRadius = 13
        button.layer?.borderWidth = 1
        let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        button.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: accessibility)?
            .withSymbolConfiguration(cfg)
        button.target = self
        button.action = action
        button.toolTip = accessibility
        button.setAccessibilityRole(.button)
        button.setAccessibilityLabel(accessibility)
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentHuggingPriority(.required, for: .vertical)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .vertical)
        button.size(equalTo: 26)
    }

    // MARK: - Appearance

    private func applyState(animated: Bool) {
        let readyLabel = Strings.edgeDockPomodoroReady
        let badgeTitle: String
        if hasPendingSave {
            badgeTitle = Strings.EdgeDock.Pomodoro.unsaved
        } else if phase == .shortBreak {
            badgeTitle = isFocusing ? Strings.FocusEngine.shortBreak : Strings.EdgeDock.Pomodoro.paused
        } else if phase == .longBreak {
            badgeTitle = isFocusing ? Strings.FocusEngine.longBreak : Strings.EdgeDock.Pomodoro.paused
        } else if isOverflowing && isFocusing {
            badgeTitle = Strings.FocusEngine.overflowing
        } else if isFocusing {
            badgeTitle = Strings.EdgeDock.Pomodoro.focusing
        } else if hasSession {
            badgeTitle = Strings.EdgeDock.Pomodoro.paused
        } else {
            badgeTitle = readyLabel
        }
        if statusBadge.stringValue != badgeTitle {
            statusBadge.stringValue = badgeTitle
            statusBadge.setAccessibilityValue(badgeTitle)
        }

        let showsTargetPicker = !hasSession && !phase.isBreak && targets.count >= 2
        if showsTargetPicker {
            let selected = targets.first(where: { $0.id == selectedTargetId }) ?? targets.first
            let displayTitle = selected?.title ?? taskTitle ?? ""
            targetPickerButton.setTitle(displayTitle)
            targetPickerButton.setAccessibilityValue(displayTitle)
            if targetPickerButton.isHidden { targetPickerButton.isHidden = false }
            if !taskLabel.stringValue.isEmpty { taskLabel.stringValue = "" }
            if !taskLabel.isHidden { taskLabel.isHidden = true }
        } else {
            if !targetPickerButton.isHidden { targetPickerButton.isHidden = true }
            if let taskTitle, !taskTitle.isEmpty {
                if taskLabel.stringValue != taskTitle { taskLabel.stringValue = taskTitle }
                if taskLabel.isHidden { taskLabel.isHidden = false }
            } else {
                if !taskLabel.stringValue.isEmpty { taskLabel.stringValue = "" }
                if !taskLabel.isHidden { taskLabel.isHidden = true }
            }
        }

        let minutes = remainingSeconds / 60
        let seconds = remainingSeconds % 60
        let isAdjustable = !hasSession && !phase.isBreak
        if flipClock.isAdjustable != isAdjustable { flipClock.isAdjustable = isAdjustable }
        flipClock.display(minutes: minutes, seconds: seconds, animated: animated)

        let canMinus = isAdjustable && durationMinutes > PomodoroTimer.minDurationMinutes
        let canPlus = isAdjustable && durationMinutes < PomodoroTimer.maxDurationMinutes
        if minusButton.isEnabled != canMinus { minusButton.isEnabled = canMinus }
        let minusAlpha: CGFloat = canMinus ? 1 : 0.28
        if minusButton.alphaValue != minusAlpha { minusButton.alphaValue = minusAlpha }
        if plusButton.isEnabled != canPlus { plusButton.isEnabled = canPlus }
        let plusAlpha: CGFloat = canPlus ? 1 : 0.28
        if plusButton.alphaValue != plusAlpha { plusButton.alphaValue = plusAlpha }

        let canReset = hasSession || phase.isBreak || durationMinutes != PomodoroTimer.defaultDurationMinutes
        if resetButton.isEnabled != canReset { resetButton.isEnabled = canReset }
        let resetAlpha: CGFloat = canReset ? 1 : 0.45
        if resetButton.alphaValue != resetAlpha { resetButton.alphaValue = resetAlpha }

        let filledRounds = completedFocusRounds % longBreakInterval
        let dots = (0..<longBreakInterval).map { $0 < filledRounds ? "●" : "○" }.joined(separator: " ")
        let decoratedPhase = isOverflowing ? "+ \(phaseTitle)  \(dots)" : "\(phaseTitle)  \(dots)"
        if phaseLabel.stringValue != decoratedPhase { phaseLabel.stringValue = decoratedPhase }

        let breakAvailable = phase.isBreak || !hasSession
        breakToolButton.isEnabled = breakAvailable
        breakToolButton.alphaValue = breakAvailable ? 1 : 0.32
        breakToolButton.toolTip = phase.isBreak ? Strings.FocusEngine.skipBreak : Strings.FocusEngine.startBreak
        ambientToolButton.toolTip = "\(Strings.FocusEngine.ambientSound): \(ambientSound.localizedTitle)"
        overflowToolButton.toolTip = Strings.FocusEngine.overflowModeTooltip
        if todayValue.stringValue != todayFocusText { todayValue.stringValue = todayFocusText }
        if weekValue.stringValue != weekFocusText { weekValue.stringValue = weekFocusText }
        if monthValue.stringValue != monthFocusText { monthValue.stringValue = monthFocusText }
        progressTrack.setProgress(progress, animated: animated)
    }

    private func applyAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = EdgeDockTheme.isDark(effectiveAppearance)
            let primary = EdgeDockTheme.primaryTextColor(isDark: isDark)
            let muted = EdgeDockTheme.mutedTextColor(isDark: isDark)

            taskLabel.textColor = muted
            targetPickerButton.applyAppearance(
                textColor: primary,
                chevronColor: muted,
                backgroundColor: EdgeDockTheme.elevatedOverlayColor(isDark: isDark, alpha: isDark ? 0.10 : 0.08).cgColor,
                borderColor: EdgeDockTheme.strokeColor(isDark: isDark).cgColor
            )
            let accentColor: NSColor = if phase.isBreak {
                .systemTeal
            } else if isOverflowing {
                .systemOrange
            } else {
                pomodoroMintColor
            }
            let badgeActive = isFocusing || phase.isBreak || isOverflowing
            statusBadge.textColor = badgeActive ? accentColor : muted
            statusBadgeContainer.layer?.backgroundColor = badgeActive
                ? accentColor.withAlphaComponent(isDark ? 0.18 : 0.12).cgColor
                : EdgeDockTheme.elevatedOverlayColor(isDark: isDark, alpha: isDark ? 0.10 : 0.08).cgColor

            let stepBg = EdgeDockTheme.elevatedOverlayColor(isDark: isDark, alpha: isDark ? 0.08 : 0.06).cgColor
            let stepBorder = EdgeDockTheme.strokeColor(isDark: isDark).cgColor
            [minusButton, plusButton].forEach {
                $0.contentTintColor = primary
                $0.layer?.backgroundColor = stepBg
                $0.layer?.borderColor = stepBorder
            }

            func styleTool(_ btn: CursorButton, symbol: String, active: Bool, activeTint: NSColor) {
                btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: btn.toolTip)?
                    .withSymbolConfiguration(.init(pointSize: 11, weight: active ? .semibold : .medium))
                btn.contentTintColor = active ? activeTint : muted
                btn.layer?.backgroundColor = active
                    ? activeTint.withAlphaComponent(isDark ? 0.20 : 0.14).cgColor
                    : stepBg
                btn.layer?.borderColor = active
                    ? activeTint.withAlphaComponent(0.45).cgColor
                    : stepBorder
            }
            styleTool(breakToolButton, symbol: phase.isBreak ? "forward.end" : "cup.and.saucer", active: phase.isBreak, activeTint: .systemTeal)
            styleTool(overflowToolButton, symbol: "infinity", active: overflowEnabled || isOverflowing, activeTint: .systemOrange)
            styleTool(ambientToolButton, symbol: ambientSound.symbolName, active: ambientSound != .off, activeTint: pomodoroMintColor)
            styleTool(logToolButton, symbol: "clock.badge.plus", active: false, activeTint: primary)

            flipClock.refreshAppearance()
            phaseLabel.textColor = isOverflowing ? .systemOrange : muted
            [todayCaption, weekCaption, monthCaption].forEach { $0.textColor = muted }
            [todayValue, weekValue, monthValue].forEach { $0.textColor = primary }

            let toggleLabel = hasPendingSave
                ? Strings.EdgeDock.Pomodoro.retrySave
                : (isFocusing ? Strings.EdgeDock.Pomodoro.pause
                   : ((hasSession || phase.isBreak) ? Strings.EdgeDock.Pomodoro.resume : Strings.EdgeDock.Pomodoro.start))
            let toggleSymbol = hasPendingSave ? "arrow.clockwise" : (isFocusing ? "pause.fill" : "play.fill")
            setIcon(pauseResumeButton, symbol: toggleSymbol, label: toggleLabel)
            pauseResumeButton.toolTip = toggleLabel
            pauseResumeButton.layer?.backgroundColor = accentColor.cgColor
            pauseResumeButton.contentTintColor = .black.withAlphaComponent(0.8)

            let resetLabel = phase.isBreak
                ? Strings.FocusEngine.skipBreak
                : (isFocusing ? Strings.Event.Editor.end : Strings.EdgeDock.Pomodoro.reset)
            let resetSymbol = phase.isBreak ? "forward.end.fill" : (isFocusing ? "stop.fill" : "arrow.counterclockwise")
            setIcon(resetButton, symbol: resetSymbol, label: resetLabel)
            resetButton.toolTip = resetLabel
            resetButton.layer?.backgroundColor = stepBg
            resetButton.layer?.borderWidth = 1
            resetButton.layer?.borderColor = stepBorder
            resetButton.contentTintColor = primary

            EdgeDockBubbleUI.applySeparatorColor(topSeparator, isDark: isDark)
            EdgeDockBubbleUI.applySeparatorColor(bottomSeparator, isDark: isDark)
            progressTrack.applyAppearance(isDark: isDark, isFocusing: isFocusing)
        }
    }

    private func setIcon(_ button: NSButton, symbol: String, label: String) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .semibold))
        button.setAccessibilityLabel(label)
    }

    // MARK: - Actions

    @objc private func handleMinusDuration() {
        onStepDuration?(-PomodoroTimer.stepMinutes)
    }

    @objc private func handlePlusDuration() {
        onStepDuration?(PomodoroTimer.stepMinutes)
    }

    @objc private func handlePauseResume() {
        onPauseResume?()
    }

    @objc private func handleReset() {
        if hasSession || phase.isBreak {
            onReset?()
        } else {
            onStepDuration?(PomodoroTimer.defaultDurationMinutes - durationMinutes)
        }
    }

    @objc private func handleBreakTool() {
        onStartOrSkipBreak?()
    }

    @objc private func handleOverflowTool() {
        onToggleOverflow?()
    }

    @objc private func handleAmbientTool() {
        let menu = NSMenu()
        for sound in FocusAmbientSound.allCases {
            let item = NSMenuItem(
                title: sound.localizedTitle,
                action: #selector(handlePickAmbientSound(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = sound.rawValue
            item.state = sound == ambientSound ? .on : .off
            menu.addItem(item)
        }
        onMenuVisibilityChange?(true)
        defer { onMenuVisibilityChange?(false) }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: ambientToolButton.bounds.maxY + 4), in: ambientToolButton)
    }

    @objc private func handlePickAmbientSound(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let sound = FocusAmbientSound(rawValue: raw) else { return }
        onSelectAmbientSound?(sound)
    }

    @objc private func handleLogTool() {
        onOpenRetroactiveLog?()
    }

    @objc private func handleOpenTargetPicker() {
        guard !hasSession, targets.count >= 2 else { return }
        let menu = NSMenu()
        var selectedItem: NSMenuItem?
        var insertedSeparator = false

        for target in targets {
            if target.isFreeFocus && !insertedSeparator {
                menu.addItem(.separator())
                insertedSeparator = true
            }
            let item = NSMenuItem(
                title: target.title,
                action: #selector(handleSelectTarget(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = target.id
            if let subtitle = target.subtitle, !subtitle.isEmpty {
                let attributed = NSMutableAttributedString(
                    string: target.title,
                    attributes: [.font: NSFont.menuFont(ofSize: 13)]
                )
                attributed.append(NSAttributedString(
                    string: "  \(subtitle)",
                    attributes: [
                        .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
                        .foregroundColor: NSColor.secondaryLabelColor
                    ]
                ))
                item.attributedTitle = attributed
            }
            if target.id == selectedTargetId {
                item.state = .on
                selectedItem = item
            }
            menu.addItem(item)
        }

        onMenuVisibilityChange?(true)
        defer { onMenuVisibilityChange?(false) }
        menu.popUp(positioning: selectedItem, at: NSPoint(x: 0, y: targetPickerButton.bounds.maxY + 4), in: targetPickerButton)
    }

    @objc private func handleSelectTarget(_ sender: NSMenuItem) {
        guard let targetId = sender.representedObject as? String else { return }
        onSelectTarget?(targetId)
    }
}

private final class PomodoroTargetPickerButton: CursorButton {

    private let titleLabel = NSTextField(labelWithString: "")
    private let chevronView = NSImageView()

    override init(cursor: NSCursor?) {
        super.init(cursor: cursor)
        isBordered = false
        title = ""
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.borderWidth = 1

        titleLabel.font = .systemFont(ofSize: 11, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let cfg = NSImage.SymbolConfiguration(pointSize: 8.5, weight: .semibold)
        chevronView.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(cfg)
        chevronView.setContentHuggingPriority(.required, for: .horizontal)
        chevronView.setContentCompressionResistancePriority(.required, for: .horizontal)

        let stack = NSStackView(views: [titleLabel, chevronView])
            .with(alignment: .centerY)
            .with(spacing: 4)
        addSubview(stack)
        stack.top(equalTo: topAnchor, constant: 3)
        stack.bottom(equalTo: bottomAnchor, constant: -3)
        stack.leading(equalTo: leadingAnchor, constant: 8)
        stack.trailing(equalTo: trailingAnchor, constant: -7)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let local = superview?.convert(point, to: self) else { return nil }
        return bounds.contains(local) ? self : nil
    }

    func setTitle(_ value: String) {
        titleLabel.stringValue = value
    }

    func applyAppearance(
        textColor: NSColor,
        chevronColor: NSColor,
        backgroundColor: CGColor,
        borderColor: CGColor
    ) {
        titleLabel.textColor = textColor
        chevronView.contentTintColor = chevronColor
        layer?.backgroundColor = backgroundColor
        layer?.borderColor = borderColor
    }
}

/// 4pt rounded track with a GPU-animated teal/mint fill layer.
private final class PomodoroProgressTrackView: EdgeDockFlippedView {

    private let fillLayer = CALayer()
    private var progress: Double = 0
    private var previousProgress: Double?
    private var isFocusing = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 2
        layer?.masksToBounds = true

        let null = NSNull()
        layer?.actions = ["backgroundColor": null]
        fillLayer.actions = [
            "bounds": null,
            "position": null,
            "backgroundColor": null,
            "opacity": null
        ]
        fillLayer.cornerRadius = 2
        fillLayer.anchorPoint = CGPoint(x: 0, y: 0.5)
        fillLayer.opacity = 0
        layer?.addSublayer(fillLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        let targetWidth = bounds.width * CGFloat(progress)
        let animatingWidth = fillLayer.animation(forKey: "progressWidth") != nil
        if fillLayer.bounds.height != bounds.height
            || fillLayer.position.y != bounds.midY
            || (!animatingWidth && fillLayer.bounds.width != targetWidth) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            fillLayer.position = CGPoint(x: 0, y: bounds.midY)
            if !animatingWidth {
                fillLayer.bounds = CGRect(x: 0, y: 0, width: targetWidth, height: bounds.height)
            } else {
                fillLayer.bounds = CGRect(x: 0, y: 0, width: fillLayer.bounds.width, height: bounds.height)
            }
            CATransaction.commit()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = EdgeDockTheme.isDark(effectiveAppearance)
            applyAppearance(isDark: isDark, isFocusing: isFocusing)
        }
    }

    func setProgress(_ value: Double, animated: Bool) {
        let clamped = min(max(value, 0), 1)
        let shouldAnimate = animated
            && previousProgress != nil
            && previousProgress != clamped
            && !MarginMotion.reduceMotionEnabled
            && bounds.width > 0
        previousProgress = clamped
        progress = clamped

        let targetWidth = bounds.width * CGFloat(clamped)
        let fromWidth = fillLayer.presentation()?.bounds.width ?? fillLayer.bounds.width
        let fromOpacity = fillLayer.presentation()?.opacity ?? fillLayer.opacity

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fillLayer.position = CGPoint(x: 0, y: bounds.midY)
        fillLayer.bounds = CGRect(x: 0, y: 0, width: targetWidth, height: bounds.height)
        fillLayer.opacity = clamped > 0 ? 1 : 0
        CATransaction.commit()

        if shouldAnimate {
            let widthAnim = CABasicAnimation(keyPath: "bounds.size.width")
            widthAnim.fromValue = fromWidth
            widthAnim.toValue = targetWidth
            widthAnim.duration = EdgeDockProgressMotion.duration
            widthAnim.timingFunction = EdgeDockProgressMotion.timing
            fillLayer.removeAnimation(forKey: "progressWidth")
            fillLayer.add(widthAnim, forKey: "progressWidth")

            if clamped == 0, fromOpacity > 0 {
                let opacityAnim = CABasicAnimation(keyPath: "opacity")
                opacityAnim.fromValue = fromOpacity
                opacityAnim.toValue = Float(0)
                opacityAnim.duration = EdgeDockProgressMotion.duration
                opacityAnim.timingFunction = EdgeDockProgressMotion.timing
                fillLayer.removeAnimation(forKey: "progressOpacity")
                fillLayer.add(opacityAnim, forKey: "progressOpacity")
            } else {
                fillLayer.removeAnimation(forKey: "progressOpacity")
            }
        } else {
            fillLayer.removeAnimation(forKey: "progressWidth")
            fillLayer.removeAnimation(forKey: "progressOpacity")
        }
    }

    func applyAppearance(isDark: Bool, isFocusing: Bool) {
        self.isFocusing = isFocusing
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.backgroundColor = EdgeDockTheme.elevatedOverlayColor(
            isDark: isDark,
            alpha: isDark ? 0.12 : 0.10
        ).cgColor
        fillLayer.backgroundColor = pomodoroMintColor.withAlphaComponent(isFocusing ? 1 : 0.55).cgColor
        CATransaction.commit()
    }
}
