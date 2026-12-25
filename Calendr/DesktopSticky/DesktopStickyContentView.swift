//
//  DesktopStickyContentView.swift
//  Calendr
//
//  Liquid-glass native AppKit view for Margin's Desktop Sticky card:
//  displays today's date, vector Focus Ring, live Pomodoro controls,
//  and interactive Today Timeline / Tasks rows.
//  Public macOS APIs only.
//

import AppKit
import QuartzCore

final class DesktopStickyContentView: NSView {

    var onTogglePomodoro: (() -> Void)?
    var onFinishOrSkipPomodoro: (() -> Void)?
    var onStartOrSkipBreak: (() -> Void)?
    var onOpenRetroactiveLog: (() -> Void)?
    var onToggleTask: ((UUID, Bool) -> Void)?
    var onToggleTimeBlock: ((UUID, Bool) -> Void)?
    var onToggleSize: (() -> Void)?
    var onToggleLayerMode: (() -> Void)?
    var onToggleLock: (() -> Void)?
    var onOpenWorkspace: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onHideSticky: (() -> Void)?

    private var currentSnapshot: DesktopStickySnapshot?
    private var currentSizeMode: DesktopStickySize = .medium
    private var currentLayerMode: DesktopStickyLayerMode = .desktop
    private var isPositionLocked = false
    private var glassOpacityPercent: Int = 84

    private let backdropView = NSVisualEffectView()
    private let tintOverlay = NSView()
    private let rootStack = NSStackView(.vertical)

    // Header
    private let dateLabel = NSTextField(labelWithString: "")
    private let lunarLabel = NSTextField(labelWithString: "")
    private let layerButton = DesktopStickyIconButton()
    private let sizeButton = DesktopStickyIconButton()
    private let lockButton = DesktopStickyIconButton()
    private let openButton = DesktopStickyIconButton()

    // Focus ring + Pomodoro
    private let focusRingView = DesktopFocusRingView()
    private let clockLabel = NSTextField(labelWithString: "25:00")
    private let statusPill = DesktopStickyPillView()
    private let focusTaskLabel = NSTextField(labelWithString: "")
    private let goalSubLabel = NSTextField(labelWithString: "")
    private let playPauseButton = DesktopStickyIconButton()
    private let stopButton = DesktopStickyIconButton()
    private let breakButton = DesktopStickyIconButton()
    private let logButton = DesktopStickyIconButton()

    // Compact next-up strip
    private let compactNextRow = NSView()
    private let compactNextDot = NSView()
    private let compactNextTitle = NSTextField(labelWithString: "")
    private let compactNextTime = NSTextField(labelWithString: "")

    // Medium timeline + tasks section
    private let dividerView = NSView()
    private let sectionHeaderRow = NSStackView(.horizontal)
    private let sectionTitleLabel = NSTextField(labelWithString: Strings.DesktopSticky.todayTimeline)
    private let progressCounterLabel = NSTextField(labelWithString: "")
    private let itemsStack = NSStackView(.vertical)
    private let emptyLabel = NSTextField(labelWithString: Strings.DesktopSticky.emptyTimeline)

    private var lastRenderedItemKeys: [String] = []

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupView()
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

    // MARK: - Dragging & Context Menu

    override func mouseDown(with event: NSEvent) {
        (window as? DesktopStickyPanel)?.beginDrag(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        (window as? DesktopStickyPanel)?.continueDrag(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        (window as? DesktopStickyPanel)?.endDrag()
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()

        let sizeItem = NSMenuItem(
            title: currentSizeMode == .medium ? Strings.DesktopSticky.switchToCompact : Strings.DesktopSticky.switchToMedium,
            action: #selector(handleToggleSize),
            keyEquivalent: ""
        )
        sizeItem.target = self
        menu.addItem(sizeItem)

        let layerItem = NSMenuItem(
            title: currentLayerMode == .desktop ? Strings.DesktopSticky.switchToFloating : Strings.DesktopSticky.switchToDesktop,
            action: #selector(handleToggleLayerMode),
            keyEquivalent: ""
        )
        layerItem.target = self
        menu.addItem(layerItem)

        let lockItem = NSMenuItem(
            title: Strings.DesktopSticky.lockPosition,
            action: #selector(handleToggleLock),
            keyEquivalent: ""
        )
        lockItem.target = self
        lockItem.state = isPositionLocked ? .on : .off
        menu.addItem(lockItem)

        menu.addItem(.separator())

        let logItem = NSMenuItem(
            title: Strings.FocusEngine.retroactiveLogTitle,
            action: #selector(handleOpenLog),
            keyEquivalent: ""
        )
        logItem.target = self
        menu.addItem(logItem)

        let openItem = NSMenuItem(
            title: Strings.DesktopSticky.openWorkspace,
            action: #selector(handleOpenWorkspace),
            keyEquivalent: ""
        )
        openItem.target = self
        menu.addItem(openItem)

        let settingsItem = NSMenuItem(
            title: Strings.Settings.title,
            action: #selector(handleOpenSettings),
            keyEquivalent: ""
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let hideItem = NSMenuItem(
            title: Strings.DesktopSticky.hide,
            action: #selector(handleHide),
            keyEquivalent: ""
        )
        hideItem.target = self
        menu.addItem(hideItem)

        return menu
    }

    // MARK: - Public Updates

    func applySettings(
        size: DesktopStickySize,
        layerMode: DesktopStickyLayerMode,
        locked: Bool,
        opacityPercent: Int
    ) {
        currentSizeMode = size
        currentLayerMode = layerMode
        isPositionLocked = locked
        glassOpacityPercent = max(30, min(100, opacityPercent))

        let isCompact = size == .compact
        compactNextRow.isHidden = !isCompact
        dividerView.isHidden = isCompact
        sectionHeaderRow.isHidden = isCompact
        itemsStack.isHidden = isCompact

        updateHeaderIcons()
        applyAppearance()
    }

    func apply(snapshot: DesktopStickySnapshot) {
        currentSnapshot = snapshot

        dateLabel.stringValue = snapshot.dateHeading
        if let lunar = snapshot.lunarSubtitle, !lunar.isEmpty {
            lunarLabel.stringValue = lunar
            lunarLabel.isHidden = false
        } else {
            lunarLabel.isHidden = true
        }

        let pomodoro = snapshot.pomodoro
        let accent = accentColor(for: pomodoro)
        focusRingView.configure(
            progress: snapshot.focusRingProgress,
            centerText: snapshot.todayFocusText,
            accentColor: accent
        )

        clockLabel.stringValue = pomodoro.formattedClockText
        statusPill.setText(pomodoro.statusText, accentColor: (pomodoro.isRunning || pomodoro.isBreak || pomodoro.isOverflowing) ? accent : nil)

        if let task = pomodoro.taskTitle, !task.isEmpty {
            focusTaskLabel.stringValue = task
            focusTaskLabel.isHidden = false
        } else {
            focusTaskLabel.stringValue = pomodoro.phaseTitle
            focusTaskLabel.isHidden = false
        }
        goalSubLabel.stringValue = snapshot.goalText

        // Controls state
        let playSymbol = pomodoro.isRunning ? "pause.fill" : "play.fill"
        playPauseButton.setSymbol(playSymbol, pointSize: 11.5, weight: .bold)
        playPauseButton.toolTip = pomodoro.isRunning ? Strings.EdgeDock.Pomodoro.pause : Strings.EdgeDock.Pomodoro.start
        playPauseButton.layer?.backgroundColor = accent.cgColor
        playPauseButton.contentTintColor = .black.withAlphaComponent(0.85)

        let canStop = pomodoro.hasSession || pomodoro.isBreak
        stopButton.isEnabled = canStop
        stopButton.alphaValue = canStop ? 1 : 0.35
        stopButton.setSymbol(pomodoro.isBreak ? "forward.end.fill" : "stop.fill", pointSize: 10.5, weight: .semibold)
        stopButton.toolTip = pomodoro.isBreak ? Strings.FocusEngine.skipBreak : Strings.FocusEngine.finishSession

        let canBreak = pomodoro.isBreak || !pomodoro.hasSession
        breakButton.isEnabled = canBreak
        breakButton.alphaValue = canBreak ? 1 : 0.35
        breakButton.setSymbol(pomodoro.isBreak ? "forward.end" : "cup.and.saucer", pointSize: 10.5, weight: .medium)
        breakButton.toolTip = pomodoro.isBreak ? Strings.FocusEngine.skipBreak : Strings.FocusEngine.startBreak

        // Compact next-up banner
        if let next = snapshot.activeOrNextItem {
            compactNextDot.layer?.backgroundColor = (MarginTheme.color(fromHex: next.colorHex) ?? MarginTheme.pomodoroGreen).cgColor
            compactNextTitle.stringValue = next.isRoutine ? "↻ \(next.title)" : next.title
            compactNextTime.stringValue = next.timeText
            compactNextDot.isHidden = false
        } else {
            compactNextDot.isHidden = true
            compactNextTitle.stringValue = Strings.DesktopSticky.emptyTimeline
            compactNextTime.stringValue = ""
        }

        // Medium timeline + tasks list
        progressCounterLabel.stringValue = snapshot.totalTodayCount > 0
            ? "\(snapshot.completedTodayCount)/\(snapshot.totalTodayCount)"
            : ""

        rebuildItemsIfNeeded(snapshot)
    }

    // MARK: - Setup

    private func setupView() {
        wantsLayer = true
        layer?.cornerRadius = 18
        layer?.masksToBounds = true
        layer?.borderWidth = 1

        backdropView.material = .hudWindow
        backdropView.blendingMode = .behindWindow
        backdropView.state = .active
        backdropView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(backdropView)
        backdropView.edges(equalTo: self)

        tintOverlay.wantsLayer = true
        tintOverlay.translatesAutoresizingMaskIntoConstraints = false
        addSubview(tintOverlay)
        tintOverlay.edges(equalTo: self)

        rootStack.alignment = .leading
        rootStack.distribution = .fill
        rootStack.spacing = 10
        rootStack.edgeInsets = NSEdgeInsets(top: 13, left: 14, bottom: 13, right: 14)
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rootStack)
        rootStack.edges(equalTo: self)

        // Header
        dateLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        dateLabel.lineBreakMode = .byTruncatingTail
        lunarLabel.font = .systemFont(ofSize: 10.5, weight: .regular)
        lunarLabel.lineBreakMode = .byTruncatingTail

        let titleColumn = NSStackView(views: [dateLabel, lunarLabel])
            .with(orientation: .vertical)
            .with(alignment: .leading)
            .with(spacing: 1)

        configureHeaderIcon(layerButton, targetAction: #selector(handleToggleLayerMode))
        configureHeaderIcon(sizeButton, targetAction: #selector(handleToggleSize))
        configureHeaderIcon(lockButton, targetAction: #selector(handleToggleLock))
        configureHeaderIcon(openButton, targetAction: #selector(handleOpenWorkspace))
        openButton.setSymbol("arrow.up.right.square", pointSize: 11, weight: .medium)
        openButton.toolTip = Strings.DesktopSticky.openWorkspace

        let headerRow = NSStackView(views: [titleColumn, .spacer, layerButton, sizeButton, lockButton, openButton])
            .with(alignment: .centerY)
            .with(spacing: 4)
        rootStack.addArrangedSubview(headerRow)
        headerRow.width(equalTo: rootStack, constant: -28)

        // Focus ring + Pomodoro card
        focusRingView.size(equalTo: CGSize(width: 72, height: 72))

        clockLabel.font = .monospacedDigitSystemFont(ofSize: 22, weight: .semibold)
        focusTaskLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        focusTaskLabel.lineBreakMode = .byTruncatingTail
        focusTaskLabel.maximumNumberOfLines = 1
        goalSubLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)

        configureActionButton(playPauseButton, size: CGSize(width: 30, height: 24), cornerRadius: 12, action: #selector(handleTogglePomodoro))
        configureActionButton(stopButton, size: CGSize(width: 24, height: 24), cornerRadius: 12, action: #selector(handleStopPomodoro))
        configureActionButton(breakButton, size: CGSize(width: 24, height: 24), cornerRadius: 12, action: #selector(handleBreak))
        configureActionButton(logButton, size: CGSize(width: 24, height: 24), cornerRadius: 12, action: #selector(handleOpenLog))
        logButton.setSymbol("clock.arrow.circlepath", pointSize: 10.5, weight: .medium)
        logButton.toolTip = Strings.FocusEngine.retroactiveLogTitle

        let clockRow = NSStackView(views: [clockLabel, .spacer, statusPill])
            .with(alignment: .centerY)
            .with(spacing: 6)
        let controlsRow = NSStackView(views: [playPauseButton, stopButton, breakButton, logButton, .spacer])
            .with(alignment: .centerY)
            .with(spacing: 6)

        let focusRight = NSStackView(views: [clockRow, focusTaskLabel, goalSubLabel, controlsRow])
            .with(orientation: .vertical)
            .with(alignment: .leading)
            .with(spacing: 4)
        clockRow.width(equalTo: focusRight)
        focusTaskLabel.width(equalTo: focusRight)

        let focusRow = NSStackView(views: [focusRingView, focusRight])
            .with(alignment: .centerY)
            .with(spacing: 12)
        rootStack.addArrangedSubview(focusRow)
        focusRow.width(equalTo: rootStack, constant: -28)

        // Compact next-up strip
        compactNextRow.wantsLayer = true
        compactNextRow.layer?.cornerRadius = 9
        compactNextDot.wantsLayer = true
        compactNextDot.layer?.cornerRadius = 3.5
        compactNextDot.size(equalTo: CGSize(width: 7, height: 7))
        compactNextTitle.font = .systemFont(ofSize: 11.5, weight: .medium)
        compactNextTitle.lineBreakMode = .byTruncatingTail
        compactNextTime.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        compactNextTime.setContentHuggingPriority(.required, for: .horizontal)

        let compactInner = NSStackView(views: [compactNextDot, compactNextTitle, .spacer, compactNextTime])
            .with(alignment: .centerY)
            .with(spacing: 6)
        compactNextRow.addSubview(compactInner)
        compactInner.edges(equalTo: compactNextRow, margins: NSEdgeInsets(top: 6, left: 9, bottom: 6, right: 9))
        rootStack.addArrangedSubview(compactNextRow)
        compactNextRow.width(equalTo: rootStack, constant: -28)

        // Medium timeline & tasks section
        dividerView.wantsLayer = true
        dividerView.height(equalTo: 1)
        rootStack.addArrangedSubview(dividerView)
        dividerView.width(equalTo: rootStack, constant: -28)

        sectionTitleLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        progressCounterLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        sectionHeaderRow.alignment = .centerY
        sectionHeaderRow.addArrangedSubview(sectionTitleLabel)
        sectionHeaderRow.addArrangedSubview(.spacer)
        sectionHeaderRow.addArrangedSubview(progressCounterLabel)
        rootStack.addArrangedSubview(sectionHeaderRow)
        sectionHeaderRow.width(equalTo: rootStack, constant: -28)

        itemsStack.alignment = .leading
        itemsStack.spacing = 5
        emptyLabel.font = .systemFont(ofSize: 11.5)
        emptyLabel.alignment = .center
        rootStack.addArrangedSubview(itemsStack)
        itemsStack.width(equalTo: rootStack, constant: -28)

        updateHeaderIcons()
    }

    private func configureHeaderIcon(_ button: DesktopStickyIconButton, targetAction: Selector) {
        button.wantsLayer = true
        button.layer?.cornerRadius = 6
        button.size(equalTo: CGSize(width: 22, height: 22))
        button.target = self
        button.action = targetAction
    }

    private func configureActionButton(_ button: DesktopStickyIconButton, size: CGSize, cornerRadius: CGFloat, action: Selector) {
        button.wantsLayer = true
        button.layer?.cornerRadius = cornerRadius
        button.layer?.borderWidth = 0.5
        button.size(equalTo: size)
        button.target = self
        button.action = action
    }

    private func updateHeaderIcons() {
        layerButton.setSymbol(currentLayerMode == .floating ? "pin.fill" : "macwindow.on.rectangle", pointSize: 10.5, weight: .medium)
        layerButton.toolTip = currentLayerMode == .desktop ? Strings.DesktopSticky.switchToFloating : Strings.DesktopSticky.switchToDesktop

        sizeButton.setSymbol(currentSizeMode == .medium ? "rectangle.compress.vertical" : "rectangle.expand.vertical", pointSize: 10.5, weight: .medium)
        sizeButton.toolTip = currentSizeMode == .medium ? Strings.DesktopSticky.switchToCompact : Strings.DesktopSticky.switchToMedium

        lockButton.setSymbol(isPositionLocked ? "lock.fill" : "lock.open", pointSize: 10.5, weight: .medium)
        lockButton.toolTip = Strings.DesktopSticky.lockPosition
    }

    private func rebuildItemsIfNeeded(_ snapshot: DesktopStickySnapshot) {
        let isDark = MarginTheme.isDark(effectiveAppearance)
        let maxTimeline = 4
        let shownTimeline = Array(snapshot.timelineRows.prefix(maxTimeline))
        let remainingSlots = max(0, 5 - shownTimeline.count)
        let shownTasks = Array(snapshot.taskRows.prefix(remainingSlots))

        let keys = shownTimeline.map { "\($0.id)|\($0.title)|\($0.timeText)|\($0.isCompleted)|\($0.isOngoing)|\($0.isPast)" }
            + shownTasks.map { "t:\($0.id.uuidString)|\($0.title)|\($0.isCompleted)" }
            + ["dark:\(isDark)"]
        guard keys != lastRenderedItemKeys else { return }
        lastRenderedItemKeys = keys

        itemsStack.arrangedSubviews.forEach {
            itemsStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        if shownTimeline.isEmpty && shownTasks.isEmpty {
            emptyLabel.textColor = MarginTheme.secondaryText(isDark: isDark)
            itemsStack.addArrangedSubview(emptyLabel)
            emptyLabel.width(equalTo: itemsStack)
            return
        }

        for row in shownTimeline {
            let itemView = makeTimelineRowView(row, isDark: isDark)
            itemsStack.addArrangedSubview(itemView)
            itemView.width(equalTo: itemsStack)
        }
        for task in shownTasks {
            let itemView = makeTaskRowView(task, isDark: isDark)
            itemsStack.addArrangedSubview(itemView)
            itemView.width(equalTo: itemsStack)
        }
    }

    private func makeTimelineRowView(_ row: DesktopStickyTimelineRow, isDark: Bool) -> NSView {
        let container = NSView()
        container.wantsLayer = true
        container.layer?.cornerRadius = 8
        let accent = MarginTheme.color(fromHex: row.colorHex) ?? MarginTheme.pomodoroGreen
        container.layer?.backgroundColor = row.isOngoing
            ? accent.withAlphaComponent(isDark ? 0.20 : 0.14).cgColor
            : MarginTheme.nestedOverlay(isDark: isDark, alpha: isDark ? 0.08 : 0.05).cgColor

        let leadingControl: NSView
        if case .timeBlock(let blockId, _, let isCompleted) = row.kind {
            let btn = DesktopStickyCheckButton(
                checked: isCompleted,
                tint: accent,
                onToggle: { [weak self] in
                    self?.onToggleTimeBlock?(blockId, !isCompleted)
                }
            )
            leadingControl = btn
        } else {
            let dot = NSView()
            dot.wantsLayer = true
            dot.layer?.cornerRadius = 3.5
            dot.layer?.backgroundColor = accent.cgColor
            dot.size(equalTo: CGSize(width: 7, height: 7))
            leadingControl = dot
        }

        let displayTitle = row.isRoutine ? "↻ \(row.title)" : row.title
        let titleLabel = NSTextField(labelWithString: displayTitle)
        titleLabel.font = .systemFont(ofSize: 11.5, weight: row.isOngoing ? .semibold : .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.textColor = row.isCompleted
            ? MarginTheme.secondaryText(isDark: isDark).withAlphaComponent(0.6)
            : MarginTheme.primaryText(isDark: isDark)

        let timeLabel = NSTextField(labelWithString: row.timeText)
        timeLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: row.isOngoing ? .semibold : .regular)
        timeLabel.textColor = row.isOngoing ? accent : MarginTheme.secondaryText(isDark: isDark)
        timeLabel.setContentHuggingPriority(.required, for: .horizontal)
        timeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let stack = NSStackView(views: [leadingControl, titleLabel, .spacer, timeLabel])
            .with(alignment: .centerY)
            .with(spacing: 7)
        container.addSubview(stack)
        stack.edges(equalTo: container, margins: NSEdgeInsets(top: 5, left: 8, bottom: 5, right: 8))
        return container
    }

    private func makeTaskRowView(_ task: DesktopStickyTaskRow, isDark: Bool) -> NSView {
        let container = NSView()
        container.wantsLayer = true
        container.layer?.cornerRadius = 8
        container.layer?.backgroundColor = MarginTheme.nestedOverlay(isDark: isDark, alpha: isDark ? 0.06 : 0.04).cgColor

        let accent = MarginTheme.color(fromHex: task.colorHex) ?? .secondaryLabelColor
        let checkBtn = DesktopStickyCheckButton(
            checked: task.isCompleted,
            tint: accent,
            onToggle: { [weak self] in
                self?.onToggleTask?(task.id, !task.isCompleted)
            }
        )

        let displayTitle = task.isRecurring ? "↻ \(task.title)" : task.title
        let titleLabel = NSTextField(labelWithString: displayTitle)
        titleLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.textColor = task.isCompleted
            ? MarginTheme.secondaryText(isDark: isDark).withAlphaComponent(0.6)
            : MarginTheme.primaryText(isDark: isDark)

        let stack = NSStackView(views: [checkBtn, titleLabel, .spacer])
            .with(alignment: .centerY)
            .with(spacing: 7)
        container.addSubview(stack)
        stack.edges(equalTo: container, margins: NSEdgeInsets(top: 5, left: 8, bottom: 5, right: 8))
        return container
    }

    private func accentColor(for pomodoro: PomodoroSnapshot) -> NSColor {
        if pomodoro.isBreak { return .systemTeal }
        if pomodoro.isOverflowing { return .systemOrange }
        return MarginTheme.pomodoroGreen
    }

    private func applyAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = MarginTheme.isDark(effectiveAppearance)
            let alpha = CGFloat(glassOpacityPercent) / 100.0
            let surfaceBase = isDark ? NSColor(white: 0.11, alpha: alpha * 0.72) : NSColor(white: 0.98, alpha: alpha * 0.78)
            tintOverlay.layer?.backgroundColor = surfaceBase.cgColor
            layer?.borderColor = (isDark ? NSColor.white.withAlphaComponent(0.14) : NSColor.black.withAlphaComponent(0.10)).cgColor

            let primary = MarginTheme.primaryText(isDark: isDark)
            let secondary = MarginTheme.secondaryText(isDark: isDark)
            dateLabel.textColor = primary
            lunarLabel.textColor = secondary
            clockLabel.textColor = primary
            focusTaskLabel.textColor = primary
            goalSubLabel.textColor = secondary
            sectionTitleLabel.textColor = secondary
            progressCounterLabel.textColor = secondary
            compactNextTitle.textColor = primary
            compactNextTime.textColor = secondary

            let subtleBg = MarginTheme.nestedOverlay(isDark: isDark, alpha: isDark ? 0.10 : 0.06).cgColor
            let subtleBorder = (isDark ? NSColor.white.withAlphaComponent(0.12) : NSColor.black.withAlphaComponent(0.08)).cgColor

            for btn in [layerButton, sizeButton, lockButton, openButton] {
                btn.contentTintColor = secondary
                btn.layer?.backgroundColor = .clear
            }
            if isPositionLocked { lockButton.contentTintColor = MarginTheme.pomodoroGreen }
            if currentLayerMode == .floating { layerButton.contentTintColor = .systemOrange }

            for btn in [stopButton, breakButton, logButton] {
                btn.contentTintColor = primary
                btn.layer?.backgroundColor = subtleBg
                btn.layer?.borderColor = subtleBorder
            }

            compactNextRow.layer?.backgroundColor = subtleBg
            dividerView.layer?.backgroundColor = subtleBorder

            focusRingView.applyAppearance(isDark: isDark)
            if let snapshot = currentSnapshot {
                apply(snapshot: snapshot)
            }
        }
    }

    // MARK: - Actions

    @objc private func handleTogglePomodoro() { onTogglePomodoro?() }
    @objc private func handleStopPomodoro() { onFinishOrSkipPomodoro?() }
    @objc private func handleBreak() { onStartOrSkipBreak?() }
    @objc private func handleOpenLog() { onOpenRetroactiveLog?() }
    @objc private func handleToggleSize() { onToggleSize?() }
    @objc private func handleToggleLayerMode() { onToggleLayerMode?() }
    @objc private func handleToggleLock() { onToggleLock?() }
    @objc private func handleOpenWorkspace() { onOpenWorkspace?() }
    @objc private func handleOpenSettings() { onOpenSettings?() }
    @objc private func handleHide() { onHideSticky?() }
}

// MARK: - Subcomponents

private final class DesktopFocusRingView: NSView {
    private let trackLayer = CAShapeLayer()
    private let progressLayer = CAShapeLayer()
    private let centerLabel = NSTextField(labelWithString: "0m")

    private var currentProgress: Double = 0
    private var currentAccent: NSColor = MarginTheme.pomodoroGreen

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        trackLayer.fillColor = nil
        trackLayer.lineWidth = 6
        trackLayer.lineCap = .round

        progressLayer.fillColor = nil
        progressLayer.lineWidth = 6
        progressLayer.lineCap = .round
        progressLayer.strokeEnd = 0

        layer?.addSublayer(trackLayer)
        layer?.addSublayer(progressLayer)

        centerLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        centerLabel.alignment = .center
        centerLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(centerLabel)
        centerLabel.center(in: self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        let side = min(bounds.width, bounds.height)
        let radius = max(1, (side - 8) / 2)
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let path = CGMutablePath()
        path.addArc(center: center, radius: radius, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi, clockwise: true)
        trackLayer.frame = bounds
        trackLayer.path = path
        progressLayer.frame = bounds
        progressLayer.path = path
    }

    func configure(progress: Double, centerText: String, accentColor: NSColor) {
        currentProgress = min(1, max(0, progress))
        currentAccent = accentColor
        centerLabel.stringValue = centerText
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.25)
        progressLayer.strokeColor = accentColor.cgColor
        progressLayer.strokeEnd = CGFloat(currentProgress)
        CATransaction.commit()
    }

    func applyAppearance(isDark: Bool) {
        trackLayer.strokeColor = (isDark ? NSColor.white.withAlphaComponent(0.12) : NSColor.black.withAlphaComponent(0.09)).cgColor
        progressLayer.strokeColor = currentAccent.cgColor
        centerLabel.textColor = MarginTheme.primaryText(isDark: isDark)
    }
}

private final class DesktopStickyPillView: NSView {
    private let label = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 6
        label.font = .systemFont(ofSize: 9.5, weight: .semibold)
        label.alignment = .center
        label.setContentHuggingPriority(.required, for: .horizontal)
        addSubview(label)
        label.edges(equalTo: self, margins: NSEdgeInsets(top: 2, left: 6, bottom: 2, right: 6))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setText(_ text: String, accentColor: NSColor?) {
        label.stringValue = text
        let isDark = MarginTheme.isDark(effectiveAppearance)
        if let accentColor {
            label.textColor = accentColor
            layer?.backgroundColor = accentColor.withAlphaComponent(isDark ? 0.22 : 0.14).cgColor
        } else {
            label.textColor = MarginTheme.secondaryText(isDark: isDark)
            layer?.backgroundColor = MarginTheme.nestedOverlay(isDark: isDark, alpha: isDark ? 0.12 : 0.08).cgColor
        }
    }
}

private final class DesktopStickyIconButton: CursorButton {
    init() {
        super.init(cursor: .pointingHand)
        isBordered = false
        title = ""
        imagePosition = .imageOnly
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setSymbol(_ name: String, pointSize: CGFloat, weight: NSFont.Weight) {
        image = NSImage(systemSymbolName: name, accessibilityDescription: toolTip)?
            .withSymbolConfiguration(.init(pointSize: pointSize, weight: weight))
    }
}

private final class DesktopStickyCheckButton: CursorButton {
    private let onToggle: () -> Void

    init(checked: Bool, tint: NSColor, onToggle: @escaping () -> Void) {
        self.onToggle = onToggle
        super.init(cursor: .pointingHand)
        isBordered = false
        title = ""
        imagePosition = .imageOnly
        size(equalTo: CGSize(width: 15, height: 15))
        let symbol = checked ? "checkmark.circle.fill" : "circle"
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: Strings.workspaceCompleteAccessibility)?
            .withSymbolConfiguration(.init(pointSize: 12.5, weight: .medium))
        contentTintColor = checked ? MarginTheme.pomodoroGreen : tint
        target = self
        action = #selector(handleClick)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func handleClick() { onToggle() }
}
