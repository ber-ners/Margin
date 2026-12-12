//
//  PomodoroModuleBubbleView.swift
//  Calendr
//
//  Created for Margin Edge Dock v2.
//  Public macOS APIs only.
//

import AppKit

private let pomodoroMintColor = NSColor(
    srgbRed: 62 / 255,
    green: 184 / 255,
    blue: 160 / 255,
    alpha: 1
)

/// Standalone bubble preview for the Pomodoro module.
///
/// Wave 1 keeps this view independent of `EdgeDockViewModel`: content arrives through
/// `configure(...)` and the pause/resume/reset controls only toggle local mock state,
/// so the bubble can be previewed on its own before real timer state is wired in.
final class PomodoroModuleBubbleView: EdgeDockFlippedView {

    private var remainingText = "18:42"
    private var progress: Double = 0.75
    private var isFocusing = true
    private var phaseTitle = Strings.EdgeDock.Pomodoro.focusCycle
    private var todayFocusText = "2h 35m"
    private var weekFocusText = "18h 20m"
    private var monthFocusText = "76h 15m"

    private let rootStack = NSStackView(.vertical)
    private let titleLabel = NSTextField(labelWithString: Strings.EdgeDock.Pomodoro.title)
    private let statusBadgeContainer = EdgeDockFlippedView()
    private let statusBadge = NSTextField(labelWithString: Strings.EdgeDock.Pomodoro.focusing)
    private let progressTrack = PomodoroProgressTrackView()
    private let topSeparator = EdgeDockBubbleUI.makeSeparator()
    private let countdownLabel = NSTextField(labelWithString: "18:42")
    private let phaseLabel = NSTextField(labelWithString: Strings.EdgeDock.Pomodoro.focusCycle)
    private let pauseResumeButton = EdgeDockBubbleUI.makePillButton(
        title: Strings.EdgeDock.Pomodoro.pause,
        fontSize: 11,
        weight: .semibold
    )
    private let resetButton = EdgeDockBubbleUI.makePillButton(
        title: Strings.EdgeDock.Pomodoro.reset,
        fontSize: 11,
        weight: .medium
    )
    private let bottomSeparator = EdgeDockBubbleUI.makeSeparator()
    private let todayCaption = NSTextField(labelWithString: Strings.EdgeDock.Pomodoro.todayFocus)
    private let todayValue = NSTextField(labelWithString: "2h 35m")
    private let weekCaption = NSTextField(labelWithString: Strings.EdgeDock.Pomodoro.weekFocus)
    private let weekValue = NSTextField(labelWithString: "18h 20m")
    private let monthCaption = NSTextField(labelWithString: Strings.EdgeDock.Pomodoro.monthFocus)
    private let monthValue = NSTextField(labelWithString: "76h 15m")
    private let previewNoteLabel = NSTextField(wrappingLabelWithString: Strings.EdgeDock.Pomodoro.previewNote)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupView()
        applyState()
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
        remainingText: String = "18:42",
        progress: Double = 0.75,
        isFocusing: Bool = true,
        phaseTitle: String = Strings.EdgeDock.Pomodoro.focusCycle,
        todayFocusText: String = "2h 35m",
        weekFocusText: String = "18h 20m",
        monthFocusText: String = "76h 15m"
    ) {
        self.remainingText = remainingText
        self.progress = progress
        self.isFocusing = isFocusing
        self.phaseTitle = phaseTitle
        self.todayFocusText = todayFocusText
        self.weekFocusText = weekFocusText
        self.monthFocusText = monthFocusText

        applyState()
        applyAppearance()
        invalidateIntrinsicContentSize()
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
            .with(insets: NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16))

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

        // Header row
        titleLabel.font = .systemFont(ofSize: 14, weight: .semibold)

        statusBadgeContainer.wantsLayer = true
        statusBadgeContainer.layer?.cornerRadius = 6
        statusBadge.font = .monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
        statusBadge.alignment = .center
        statusBadge.setContentHuggingPriority(.required, for: .horizontal)
        statusBadgeContainer.addSubview(statusBadge)
        statusBadge.top(equalTo: statusBadgeContainer.topAnchor, constant: 3)
        statusBadge.bottom(equalTo: statusBadgeContainer.bottomAnchor, constant: -3)
        statusBadge.leading(equalTo: statusBadgeContainer.leadingAnchor, constant: 8)
        statusBadge.trailing(equalTo: statusBadgeContainer.trailingAnchor, constant: -8)

        let headerRow = NSStackView(views: [titleLabel, NSView(), statusBadgeContainer])
            .with(alignment: .centerY)

        // Progress track
        progressTrack.heightAnchor.constraint(equalToConstant: 4).isActive = true

        // Countdown
        countdownLabel.font = .monospacedDigitSystemFont(ofSize: 28, weight: .bold)
        countdownLabel.alignment = .center
        countdownLabel.setAccessibilityIdentifier("edgeDock.pomodoro.countdown")
        phaseLabel.font = .systemFont(ofSize: 11, weight: .medium)
        phaseLabel.alignment = .center

        // Mock controls
        let leftSpacer = NSView()
        let rightSpacer = NSView()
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

        previewNoteLabel.font = .systemFont(ofSize: 9.5)
        previewNoteLabel.alignment = .center
        previewNoteLabel.maximumNumberOfLines = 2
        previewNoteLabel.lineBreakMode = .byWordWrapping

        rootStack.addArrangedSubview(headerRow)
        rootStack.addArrangedSubview(progressTrack)
        rootStack.addArrangedSubview(topSeparator)
        rootStack.addArrangedSubview(countdownLabel)
        rootStack.addArrangedSubview(phaseLabel)
        rootStack.addArrangedSubview(controlRow)
        rootStack.addArrangedSubview(bottomSeparator)
        rootStack.addArrangedSubview(statsRow)
        rootStack.addArrangedSubview(previewNoteLabel)

        headerRow.width(equalTo: rootStack.widthAnchor, constant: -32)
        progressTrack.width(equalTo: rootStack.widthAnchor, constant: -32)
        topSeparator.width(equalTo: rootStack.widthAnchor, constant: -32)
        countdownLabel.width(equalTo: rootStack.widthAnchor, constant: -32)
        phaseLabel.width(equalTo: rootStack.widthAnchor, constant: -32)
        controlRow.width(equalTo: rootStack.widthAnchor, constant: -32)
        bottomSeparator.width(equalTo: rootStack.widthAnchor, constant: -32)
        statsRow.width(equalTo: rootStack.widthAnchor, constant: -32)
        previewNoteLabel.width(equalTo: rootStack.widthAnchor, constant: -32)
    }

    // MARK: - Appearance

    private func applyState() {
        statusBadge.stringValue = isFocusing
            ? Strings.EdgeDock.Pomodoro.focusing
            : Strings.EdgeDock.Pomodoro.paused
        statusBadge.setAccessibilityValue(statusBadge.stringValue)
        countdownLabel.stringValue = remainingText
        phaseLabel.stringValue = phaseTitle
        todayValue.stringValue = todayFocusText
        weekValue.stringValue = weekFocusText
        monthValue.stringValue = monthFocusText
        progressTrack.progress = progress
        progressTrack.isFocusing = isFocusing
    }

    private func applyAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = EdgeDockTheme.isDark(effectiveAppearance)
            let primary = EdgeDockTheme.primaryTextColor(isDark: isDark)
            let muted = EdgeDockTheme.mutedTextColor(isDark: isDark)
            let subtle = EdgeDockTheme.subtleTextColor(isDark: isDark)

            titleLabel.textColor = primary
            statusBadge.textColor = isFocusing ? pomodoroMintColor : muted
            statusBadgeContainer.layer?.backgroundColor = isFocusing
                ? pomodoroMintColor.withAlphaComponent(isDark ? 0.18 : 0.12).cgColor
                : EdgeDockTheme.elevatedOverlayColor(isDark: isDark, alpha: isDark ? 0.10 : 0.08).cgColor

            countdownLabel.textColor = primary
            phaseLabel.textColor = muted
            [todayCaption, weekCaption, monthCaption].forEach { $0.textColor = muted }
            [todayValue, weekValue, monthValue].forEach { $0.textColor = primary }
            previewNoteLabel.textColor = subtle

            let buttonFont = NSFont.systemFont(ofSize: 11, weight: .semibold)
            let pauseResumeTitle = isFocusing
                ? Strings.EdgeDock.Pomodoro.pause
                : Strings.EdgeDock.Pomodoro.resume
            pauseResumeButton.attributedTitle = NSAttributedString(
                string: pauseResumeTitle,
                attributes: [.foregroundColor: primary, .font: buttonFont]
            )
            pauseResumeButton.setAccessibilityLabel(pauseResumeTitle)
            resetButton.attributedTitle = NSAttributedString(
                string: Strings.EdgeDock.Pomodoro.reset,
                attributes: [.foregroundColor: muted, .font: buttonFont]
            )
            resetButton.setAccessibilityLabel(Strings.EdgeDock.Pomodoro.reset)

            EdgeDockBubbleUI.applySeparatorColor(topSeparator, isDark: isDark)
            EdgeDockBubbleUI.applySeparatorColor(bottomSeparator, isDark: isDark)
            progressTrack.needsDisplay = true
        }
    }

    // MARK: - Actions

    @objc private func handlePauseResume() {
        isFocusing.toggle()
        applyState()
        applyAppearance()
    }

    @objc private func handleReset() {
        // Restore the preview state so the mock bubble always resets to a clean baseline.
        remainingText = "18:42"
        progress = 0.75
        isFocusing = true
        phaseTitle = Strings.EdgeDock.Pomodoro.focusCycle
        todayFocusText = "2h 35m"
        weekFocusText = "18h 20m"
        monthFocusText = "76h 15m"
        applyState()
        applyAppearance()
    }
}

/// 4pt rounded track with a teal/mint fill, drawn from the current mock progress.
private final class PomodoroProgressTrackView: EdgeDockFlippedView {

    var progress: Double = 0.75 {
        didSet { needsDisplay = true }
    }

    var isFocusing: Bool = true {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = EdgeDockTheme.isDark(effectiveAppearance)
        EdgeDockTheme.elevatedOverlayColor(isDark: isDark, alpha: isDark ? 0.12 : 0.10).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 2, yRadius: 2).fill()

        let clamped = min(max(progress, 0), 1)
        guard clamped > 0 else { return }
        let fillRect = NSRect(
            x: bounds.minX,
            y: bounds.minY,
            width: bounds.width * clamped,
            height: bounds.height
        )
        pomodoroMintColor.withAlphaComponent(isFocusing ? 1 : 0.55).setFill()
        NSBezierPath(roundedRect: fillRect, xRadius: 2, yRadius: 2).fill()
    }
}
