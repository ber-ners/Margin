//
//  DesktopStickyContentView.swift
//  Calendr
//
//  Native AppKit view for Margin's Desktop Sticky widget supporting two visual styles:
//  - `.liquidGlass`: macOS 26 NSGlassEffectView(.clear) (with graceful macOS 15 clear
//    vibrancy + specular gradient rim fallback) and luminous monochrome white foreground,
//    matching Apple's clear desktop widgets.
//  - `.frosted`: classic Margin frosted dark/light card with semantic color accents.
//  Supports three layouts: Horizontal 4-Ring Strip (`.rings`), Compact (`.compact`),
//  and Medium (`.medium`).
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
    var onSelectSize: ((DesktopStickySize) -> Void)?
    var onCycleSize: (() -> Void)?
    var onToggleStyle: (() -> Void)?
    var onToggleLayerMode: (() -> Void)?
    var onToggleLock: (() -> Void)?
    var onOpenWorkspace: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onHideSticky: (() -> Void)?

    private var currentSnapshot: DesktopStickySnapshot?
    private var currentStyle: DesktopStickyStyle = .liquidGlass
    private var currentSizeMode: DesktopStickySize = .medium
    private var currentLayerMode: DesktopStickyLayerMode = .desktop
    private var isPositionLocked = false
    private var glassOpacityPercent: Int = 84
    private var isPointerHovered = false
    private var hoverTrackingArea: NSTrackingArea?

    // Surface layers
    private let frostedBackdropView = NSVisualEffectView()
    private let tintOverlay = NSView()
    private let specularRimView = DesktopStickyRimView()
    private let contentHost = DesktopStickyFlippedView()
    private var nativeGlassHost: NSView?
    private var activeLayoutConstraints: [NSLayoutConstraint] = []

    // Standard (Compact / Medium) layout
    private let cardStack = NSStackView(.vertical)
    private let dateLabel = NSTextField(labelWithString: "")
    private let lunarLabel = NSTextField(labelWithString: "")
    private let headerButtonsStack = NSStackView(.horizontal)
    private let styleButton = DesktopStickyIconButton()
    private let layerButton = DesktopStickyIconButton()
    private let sizeButton = DesktopStickyIconButton()
    private let lockButton = DesktopStickyIconButton()
    private let openButton = DesktopStickyIconButton()

    // Focus ring + Pomodoro (Compact / Medium)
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

    // Horizontal 4-ring strip layout (`.rings`, matching Apple's clear Batteries widget)
    private let ringsContainer = DesktopStickyFlippedView()
    private let ringsRow = NSStackView(.horizontal)
    private let pomodoroRingGauge = DesktopRingGaugeView()
    private let focusGoalRingGauge = DesktopRingGaugeView()
    private let tasksRingGauge = DesktopRingGaugeView()
    private let nextEventRingGauge = DesktopRingGaugeView()
    private let ringsHoverToolbar = NSStackView(.horizontal)
    private let ringsStyleButton = DesktopStickyIconButton()
    private let ringsSizeButton = DesktopStickyIconButton()
    private let ringsLockButton = DesktopStickyIconButton()
    private let ringsOpenButton = DesktopStickyIconButton()

    private var lastRenderedItemKeys: [String] = []
    private(set) var appliedSnapshotCountForTesting = 0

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

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = hoverTrackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isPointerHovered = true
        updateHoverChromeVisibility(animated: true)
    }

    override func mouseExited(with event: NSEvent) {
        isPointerHovered = false
        updateHoverChromeVisibility(animated: true)
    }

    override func layout() {
        super.layout()
        specularRimView.cornerRadius = currentStyle == .liquidGlass ? 26 : 18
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

        // Style toggle
        let styleItem = NSMenuItem(
            title: currentStyle == .liquidGlass
                ? Strings.DesktopSticky.switchToFrosted
                : Strings.DesktopSticky.switchToLiquidGlass,
            action: #selector(handleToggleStyle),
            keyEquivalent: ""
        )
        styleItem.target = self
        menu.addItem(styleItem)

        // Size submenu
        let sizeMenu = NSMenu()
        for size in DesktopStickySize.allCases {
            let item = NSMenuItem(
                title: size.localizedTitle,
                action: #selector(handlePickSize(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = size.rawValue
            item.state = size == currentSizeMode ? .on : .off
            sizeMenu.addItem(item)
        }
        let sizeRoot = NSMenuItem(title: Strings.DesktopSticky.settingsSize, action: nil, keyEquivalent: "")
        sizeRoot.submenu = sizeMenu
        menu.addItem(sizeRoot)

        let layerItem = NSMenuItem(
            title: currentLayerMode == .desktop
                ? Strings.DesktopSticky.switchToFloating
                : Strings.DesktopSticky.switchToDesktop,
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
        style: DesktopStickyStyle,
        size: DesktopStickySize,
        layerMode: DesktopStickyLayerMode,
        locked: Bool,
        opacityPercent: Int
    ) {
        currentStyle = style
        currentSizeMode = size
        currentLayerMode = layerMode
        isPositionLocked = locked
        glassOpacityPercent = max(30, min(100, opacityPercent))

        let isRings = size == .rings
        let isCompact = size == .compact
        mountActiveLayout(isRings: isRings)
        compactNextRow.isHidden = !isCompact
        dividerView.isHidden = isCompact
        sectionHeaderRow.isHidden = isCompact
        itemsStack.isHidden = isCompact

        updateHeaderIcons()
        applySurfaceMode()
        applyAppearance()
        updateHoverChromeVisibility(animated: false)
    }

    func apply(snapshot: DesktopStickySnapshot) {
        appliedSnapshotCountForTesting += 1
        currentSnapshot = snapshot

        let isLiquid = currentStyle == .liquidGlass
        let pomodoro = snapshot.pomodoro
        let accent = accentColor(for: pomodoro, isLiquidGlass: isLiquid)

        if currentSizeMode == .rings {
            // Update 4-Ring Horizontal Strip (`.rings`)
            let pomodoroSymbol: String = if pomodoro.isBreak {
                "cup.and.saucer.fill"
            } else if pomodoro.isRunning {
                "pause.fill"
            } else {
                "play.fill"
            }
            let pomodoroRingProgress: Double = if pomodoro.isOverflowing {
                1.0
            } else if pomodoro.hasActiveActivity {
                max(0.03, pomodoro.progress)
            } else {
                0
            }
            pomodoroRingGauge.configure(
                progress: pomodoroRingProgress,
                symbolName: pomodoroSymbol,
                caption: pomodoro.formattedClockText,
                accentColor: accent,
                isLiquidGlass: isLiquid
            )

            let goalPercent = Int((snapshot.focusRingProgress * 100).rounded())
            let focusCaption = snapshot.todayFocusSeconds >= 60 ? snapshot.todayFocusText : "\(goalPercent)%"
            focusGoalRingGauge.configure(
                progress: snapshot.focusRingProgress,
                symbolName: "flame.fill",
                caption: focusCaption,
                accentColor: isLiquid ? .white.withAlphaComponent(0.94) : MarginTheme.pomodoroGreen,
                isLiquidGlass: isLiquid
            )

            let tasksCaption = snapshot.totalTodayCount > 0
                ? "\(snapshot.completedTodayCount)/\(snapshot.totalTodayCount)"
                : "0%"
            tasksRingGauge.configure(
                progress: snapshot.taskCompletionProgress,
                symbolName: snapshot.totalTodayCount > 0 && snapshot.completedTodayCount == snapshot.totalTodayCount
                    ? "checkmark.circle.fill"
                    : "checkmark",
                caption: tasksCaption,
                accentColor: isLiquid ? .white.withAlphaComponent(0.94) : .systemBlue,
                isLiquidGlass: isLiquid
            )

            if let next = snapshot.activeOrNextItem {
                let nextColor = isLiquid
                    ? NSColor.white.withAlphaComponent(0.94)
                    : (MarginTheme.color(fromHex: next.colorHex) ?? .systemOrange)
                let nextProgress = next.isOngoing ? max(0.06, snapshot.activeItemProgress) : 0.0
                nextEventRingGauge.configure(
                    progress: nextProgress,
                    symbolName: next.isOngoing ? "bolt.fill" : "calendar",
                    caption: next.shortStartText,
                    accentColor: nextColor,
                    isLiquidGlass: isLiquid
                )
                let nextTip = "\(next.title) · \(next.timeText)"
                if nextEventRingGauge.toolTip != nextTip {
                    nextEventRingGauge.toolTip = nextTip
                }
            } else {
                nextEventRingGauge.configure(
                    progress: 0,
                    symbolName: "calendar",
                    caption: "—",
                    accentColor: isLiquid ? .white.withAlphaComponent(0.45) : .secondaryLabelColor,
                    isLiquidGlass: isLiquid
                )
                if nextEventRingGauge.toolTip != Strings.DesktopSticky.emptyTimeline {
                    nextEventRingGauge.toolTip = Strings.DesktopSticky.emptyTimeline
                }
            }
            return
        }

        if dateLabel.stringValue != snapshot.dateHeading {
            dateLabel.stringValue = snapshot.dateHeading
        }
        if let lunar = snapshot.lunarSubtitle, !lunar.isEmpty {
            if lunarLabel.stringValue != lunar {
                lunarLabel.stringValue = lunar
            }
            if lunarLabel.isHidden { lunarLabel.isHidden = false }
        } else if !lunarLabel.isHidden {
            lunarLabel.isHidden = true
        }

        // Update Compact / Medium card controls
        focusRingView.configure(
            progress: snapshot.focusRingProgress,
            centerText: snapshot.todayFocusText,
            accentColor: accent,
            isLiquidGlass: isLiquid
        )

        if clockLabel.stringValue != pomodoro.formattedClockText {
            clockLabel.stringValue = pomodoro.formattedClockText
        }
        statusPill.setText(
            pomodoro.statusText,
            accentColor: (pomodoro.isRunning || pomodoro.isBreak || pomodoro.isOverflowing) ? accent : nil,
            isLiquidGlass: isLiquid
        )

        let taskText = (pomodoro.taskTitle?.isEmpty == false) ? (pomodoro.taskTitle ?? pomodoro.phaseTitle) : pomodoro.phaseTitle
        if focusTaskLabel.stringValue != taskText {
            focusTaskLabel.stringValue = taskText
        }
        if goalSubLabel.stringValue != snapshot.goalText {
            goalSubLabel.stringValue = snapshot.goalText
        }

        let playSymbol = pomodoro.isRunning ? "pause.fill" : "play.fill"
        playPauseButton.toolTip = pomodoro.isRunning ? Strings.EdgeDock.Pomodoro.pause : Strings.EdgeDock.Pomodoro.start
        playPauseButton.setSymbol(playSymbol, pointSize: 11.5, weight: .bold)
        if isLiquid {
            playPauseButton.layer?.backgroundColor = NSColor.white.withAlphaComponent(pomodoro.isRunning ? 0.30 : 0.22).cgColor
            playPauseButton.layer?.borderColor = NSColor.white.withAlphaComponent(0.45).cgColor
            playPauseButton.contentTintColor = .white
        } else {
            playPauseButton.layer?.backgroundColor = accent.cgColor
            playPauseButton.layer?.borderColor = NSColor.clear.cgColor
            playPauseButton.contentTintColor = .black.withAlphaComponent(0.85)
        }

        let canStop = pomodoro.hasSession || pomodoro.isBreak
        stopButton.isEnabled = canStop
        stopButton.alphaValue = canStop ? 1 : 0.35
        stopButton.toolTip = pomodoro.isBreak ? Strings.FocusEngine.skipBreak : Strings.FocusEngine.finishSession
        stopButton.setSymbol(pomodoro.isBreak ? "forward.end.fill" : "stop.fill", pointSize: 10.5, weight: .semibold)

        let canBreak = pomodoro.isBreak || !pomodoro.hasSession
        breakButton.isEnabled = canBreak
        breakButton.alphaValue = canBreak ? 1 : 0.35
        breakButton.toolTip = pomodoro.isBreak ? Strings.FocusEngine.skipBreak : Strings.FocusEngine.startBreak
        breakButton.setSymbol(pomodoro.isBreak ? "forward.end" : "cup.and.saucer", pointSize: 10.5, weight: .medium)

        if currentSizeMode == .compact {
            if let next = snapshot.activeOrNextItem {
                compactNextDot.layer?.backgroundColor = isLiquid
                    ? NSColor.white.withAlphaComponent(0.9).cgColor
                    : (MarginTheme.color(fromHex: next.colorHex) ?? MarginTheme.pomodoroGreen).cgColor
                let nextTitle = next.isRoutine ? "↻ \(next.title)" : next.title
                if compactNextTitle.stringValue != nextTitle {
                    compactNextTitle.stringValue = nextTitle
                }
                if compactNextTime.stringValue != next.timeText {
                    compactNextTime.stringValue = next.timeText
                }
                if compactNextDot.isHidden { compactNextDot.isHidden = false }
            } else {
                if !compactNextDot.isHidden { compactNextDot.isHidden = true }
                if compactNextTitle.stringValue != Strings.DesktopSticky.emptyTimeline {
                    compactNextTitle.stringValue = Strings.DesktopSticky.emptyTimeline
                }
                if !compactNextTime.stringValue.isEmpty {
                    compactNextTime.stringValue = ""
                }
            }
            return
        }

        let counterText = snapshot.totalTodayCount > 0
            ? "\(snapshot.completedTodayCount)/\(snapshot.totalTodayCount)"
            : ""
        if progressCounterLabel.stringValue != counterText {
            progressCounterLabel.stringValue = counterText
        }

        rebuildItemsIfNeeded(snapshot)
    }

    // MARK: - Setup

    private func setupView() {
        wantsLayer = true
        layer?.cornerRadius = 26
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 0

        // Classic frosted backdrop (used in `.frosted` mode, and as macOS 15 fallback for `.liquidGlass`)
        frostedBackdropView.material = .hudWindow
        frostedBackdropView.blendingMode = .behindWindow
        frostedBackdropView.state = .active
        frostedBackdropView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(frostedBackdropView)
        frostedBackdropView.edges(equalTo: self)

        tintOverlay.wantsLayer = true
        tintOverlay.translatesAutoresizingMaskIntoConstraints = false
        addSubview(tintOverlay)
        tintOverlay.edges(equalTo: self)

        // macOS 26+ native Clear Liquid Glass surface (exact Apple desktop widget material)
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .clear
            glass.cornerRadius = 26
            glass.tintColor = nil
            glass.translatesAutoresizingMaskIntoConstraints = false
            addSubview(glass)
            glass.edges(equalTo: self)
            nativeGlassHost = glass
        }
        #endif

        contentHost.translatesAutoresizingMaskIntoConstraints = false
        mountContentHost(inNativeGlass: nativeGlassHost != nil)

        // Delicate 1pt luminous glass edge highlight rendered above the surface (matching Apple widgets)
        specularRimView.translatesAutoresizingMaskIntoConstraints = false
        contentHost.addSubview(specularRimView)
        specularRimView.edges(equalTo: contentHost)

        setupCardLayout()
        setupRingsLayout()
        mountActiveLayout(isRings: currentSizeMode == .rings)
        updateHeaderIcons()
    }

    private func mountContentHost(inNativeGlass: Bool) {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *), let glass = nativeGlassHost as? NSGlassEffectView {
            if inNativeGlass {
                glass.isHidden = false
                if glass.contentView !== contentHost || contentHost.superview == nil {
                    glass.contentView = nil
                    contentHost.removeFromSuperview()
                    contentHost.translatesAutoresizingMaskIntoConstraints = true
                    contentHost.autoresizingMask = [.width, .height]
                    contentHost.frame = glass.bounds
                    glass.contentView = contentHost
                }
                return
            } else {
                if glass.contentView === contentHost {
                    glass.contentView = nil
                }
                glass.isHidden = true
            }
        }
        #endif
        if contentHost.superview !== self {
            contentHost.removeFromSuperview()
            contentHost.translatesAutoresizingMaskIntoConstraints = false
            addSubview(contentHost)
            contentHost.edges(equalTo: self)
        }
    }

    private func applySurfaceMode() {
        let isLiquid = currentStyle == .liquidGlass
        let cornerRadius: CGFloat = isLiquid ? 26 : 18
        let useNativeGlass = isLiquid && nativeGlassHost != nil

        layer?.cornerRadius = cornerRadius
        // Let NSGlassEffectView own its curved mask without dark layer clipping.
        layer?.masksToBounds = !useNativeGlass
        specularRimView.cornerRadius = cornerRadius

        #if compiler(>=6.2)
        if #available(macOS 26.0, *), let glass = nativeGlassHost as? NSGlassEffectView {
            glass.cornerRadius = cornerRadius
        }
        #endif

        mountContentHost(inNativeGlass: useNativeGlass)

        frostedBackdropView.isHidden = useNativeGlass
        tintOverlay.isHidden = useNativeGlass

        if !useNativeGlass {
            if isLiquid {
                frostedBackdropView.material = .underWindowBackground
            } else {
                frostedBackdropView.material = .hudWindow
            }
        }
        needsLayout = true
    }

    /// Mounts only the active layout subtree (`ringsContainer` OR `cardStack`) inside
    /// `contentHost` so hidden card constraints never force `.rings` (`338 × 158`) taller.
    private func mountActiveLayout(isRings: Bool) {
        NSLayoutConstraint.deactivate(activeLayoutConstraints)
        activeLayoutConstraints.removeAll()

        if isRings {
            if cardStack.superview != nil {
                cardStack.removeFromSuperview()
            }
            if ringsContainer.superview !== contentHost {
                contentHost.addSubview(ringsContainer, positioned: .below, relativeTo: specularRimView)
            }
            ringsContainer.isHidden = false
            activeLayoutConstraints = [
                ringsContainer.leadingAnchor.constraint(equalTo: contentHost.leadingAnchor),
                ringsContainer.trailingAnchor.constraint(equalTo: contentHost.trailingAnchor),
                ringsContainer.topAnchor.constraint(equalTo: contentHost.topAnchor),
                ringsContainer.bottomAnchor.constraint(equalTo: contentHost.bottomAnchor)
            ]
        } else {
            if ringsContainer.superview != nil {
                ringsContainer.removeFromSuperview()
            }
            if cardStack.superview !== contentHost {
                contentHost.addSubview(cardStack, positioned: .below, relativeTo: specularRimView)
            }
            cardStack.isHidden = false
            activeLayoutConstraints = [
                cardStack.leadingAnchor.constraint(equalTo: contentHost.leadingAnchor),
                cardStack.trailingAnchor.constraint(equalTo: contentHost.trailingAnchor),
                cardStack.topAnchor.constraint(equalTo: contentHost.topAnchor),
                cardStack.bottomAnchor.constraint(lessThanOrEqualTo: contentHost.bottomAnchor)
            ]
        }
        NSLayoutConstraint.activate(activeLayoutConstraints)
    }

    private func setupCardLayout() {
        cardStack.alignment = .leading
        cardStack.distribution = .fill
        cardStack.detachesHiddenViews = true
        cardStack.spacing = 10
        cardStack.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)
        cardStack.translatesAutoresizingMaskIntoConstraints = false

        dateLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        dateLabel.lineBreakMode = .byTruncatingTail
        lunarLabel.font = .systemFont(ofSize: 10.5, weight: .regular)
        lunarLabel.lineBreakMode = .byTruncatingTail

        let titleColumn = NSStackView(views: [dateLabel, lunarLabel])
            .with(orientation: .vertical)
            .with(alignment: .leading)
            .with(spacing: 1)

        configureHeaderIcon(styleButton, targetAction: #selector(handleToggleStyle))
        configureHeaderIcon(layerButton, targetAction: #selector(handleToggleLayerMode))
        configureHeaderIcon(sizeButton, targetAction: #selector(handleCycleSize))
        configureHeaderIcon(lockButton, targetAction: #selector(handleToggleLock))
        configureHeaderIcon(openButton, targetAction: #selector(handleOpenWorkspace))
        openButton.setSymbol("arrow.up.right.square", pointSize: 11, weight: .medium)
        openButton.toolTip = Strings.DesktopSticky.openWorkspace

        headerButtonsStack.alignment = .centerY
        headerButtonsStack.spacing = 3
        for btn in [styleButton, layerButton, sizeButton, lockButton, openButton] {
            headerButtonsStack.addArrangedSubview(btn)
        }

        let headerRow = NSStackView(views: [titleColumn, .spacer, headerButtonsStack])
            .with(alignment: .centerY)
            .with(spacing: 6)
        cardStack.addArrangedSubview(headerRow)
        headerRow.width(equalTo: cardStack, constant: -32)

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
        cardStack.addArrangedSubview(focusRow)
        focusRow.width(equalTo: cardStack, constant: -32)

        // Compact next-up strip
        compactNextRow.wantsLayer = true
        compactNextRow.layer?.cornerRadius = 10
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
        compactInner.edges(equalTo: compactNextRow, margins: NSEdgeInsets(top: 7, left: 10, bottom: 7, right: 10))
        cardStack.addArrangedSubview(compactNextRow)
        compactNextRow.width(equalTo: cardStack, constant: -32)

        // Medium timeline & tasks section
        dividerView.wantsLayer = true
        dividerView.height(equalTo: 1)
        cardStack.addArrangedSubview(dividerView)
        dividerView.width(equalTo: cardStack, constant: -32)

        sectionTitleLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        progressCounterLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        sectionHeaderRow.alignment = .centerY
        sectionHeaderRow.addArrangedSubview(sectionTitleLabel)
        sectionHeaderRow.addArrangedSubview(.spacer)
        sectionHeaderRow.addArrangedSubview(progressCounterLabel)
        cardStack.addArrangedSubview(sectionHeaderRow)
        sectionHeaderRow.width(equalTo: cardStack, constant: -32)

        itemsStack.alignment = .leading
        itemsStack.spacing = 6
        emptyLabel.font = .systemFont(ofSize: 11.5)
        emptyLabel.alignment = .center
        cardStack.addArrangedSubview(itemsStack)
        itemsStack.width(equalTo: cardStack, constant: -32)
    }

    private func setupRingsLayout() {
        ringsContainer.translatesAutoresizingMaskIntoConstraints = false

        pomodoroRingGauge.onClick = { [weak self] in self?.onTogglePomodoro?() }
        pomodoroRingGauge.toolTip = Strings.EdgeDock.Pomodoro.title

        focusGoalRingGauge.onClick = { [weak self] in self?.onOpenRetroactiveLog?() }
        focusGoalRingGauge.toolTip = Strings.FocusEngine.retroactiveLogTitle

        tasksRingGauge.onClick = { [weak self] in self?.onOpenWorkspace?() }
        tasksRingGauge.toolTip = Strings.DesktopSticky.todayTimeline

        nextEventRingGauge.onClick = { [weak self] in self?.onOpenWorkspace?() }

        ringsRow.alignment = .centerY
        ringsRow.distribution = .fillEqually
        ringsRow.spacing = 12
        for gauge in [pomodoroRingGauge, focusGoalRingGauge, tasksRingGauge, nextEventRingGauge] {
            ringsRow.addArrangedSubview(gauge)
        }
        ringsRow.translatesAutoresizingMaskIntoConstraints = false
        ringsContainer.addSubview(ringsRow)
        NSLayoutConstraint.activate([
            ringsRow.leadingAnchor.constraint(equalTo: ringsContainer.leadingAnchor, constant: 16),
            ringsRow.trailingAnchor.constraint(equalTo: ringsContainer.trailingAnchor, constant: -16),
            ringsRow.centerYAnchor.constraint(equalTo: ringsContainer.centerYAnchor, constant: 2)
        ])

        // Subtle hover-only top-right toolbar in `.rings` mode so resting view stays ultra-clean
        configureHeaderIcon(ringsStyleButton, targetAction: #selector(handleToggleStyle))
        configureHeaderIcon(ringsSizeButton, targetAction: #selector(handleCycleSize))
        configureHeaderIcon(ringsLockButton, targetAction: #selector(handleToggleLock))
        configureHeaderIcon(ringsOpenButton, targetAction: #selector(handleOpenWorkspace))
        ringsOpenButton.setSymbol("arrow.up.right.square", pointSize: 10.5, weight: .medium)
        ringsOpenButton.toolTip = Strings.DesktopSticky.openWorkspace

        ringsHoverToolbar.alignment = .centerY
        ringsHoverToolbar.spacing = 2
        for btn in [ringsStyleButton, ringsSizeButton, ringsLockButton, ringsOpenButton] {
            ringsHoverToolbar.addArrangedSubview(btn)
        }
        ringsHoverToolbar.translatesAutoresizingMaskIntoConstraints = false
        ringsContainer.addSubview(ringsHoverToolbar)
        NSLayoutConstraint.activate([
            ringsHoverToolbar.topAnchor.constraint(equalTo: ringsContainer.topAnchor, constant: 8),
            ringsHoverToolbar.trailingAnchor.constraint(equalTo: ringsContainer.trailingAnchor, constant: -12)
        ])
    }

    private func updateHoverChromeVisibility(animated: Bool) {
        let ringsAlpha: CGFloat = isPointerHovered ? 0.95 : 0.0
        let cardHeaderAlpha: CGFloat = (currentStyle == .liquidGlass && !isPointerHovered) ? 0.42 : 0.95

        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                ringsHoverToolbar.animator().alphaValue = ringsAlpha
                headerButtonsStack.animator().alphaValue = cardHeaderAlpha
            }
        } else {
            ringsHoverToolbar.alphaValue = ringsAlpha
            headerButtonsStack.alphaValue = cardHeaderAlpha
        }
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
        button.layer?.borderWidth = 0.6
        button.size(equalTo: size)
        button.target = self
        button.action = action
    }

    private func updateHeaderIcons() {
        let styleSymbol = currentStyle == .liquidGlass ? "sparkles" : "square.fill"
        let styleTip = currentStyle == .liquidGlass
            ? Strings.DesktopSticky.switchToFrosted
            : Strings.DesktopSticky.switchToLiquidGlass
        styleButton.setSymbol(styleSymbol, pointSize: 10.5, weight: .medium)
        styleButton.toolTip = styleTip
        ringsStyleButton.setSymbol(styleSymbol, pointSize: 10.5, weight: .medium)
        ringsStyleButton.toolTip = styleTip

        layerButton.setSymbol(currentLayerMode == .floating ? "pin.fill" : "macwindow.on.rectangle", pointSize: 10.5, weight: .medium)
        layerButton.toolTip = currentLayerMode == .desktop
            ? Strings.DesktopSticky.switchToFloating
            : Strings.DesktopSticky.switchToDesktop

        let sizeSymbol: String = switch currentSizeMode {
        case .rings: "circle.grid.2x2"
        case .compact: "rectangle.expand.vertical"
        case .medium: "rectangle.compress.vertical"
        }
        sizeButton.setSymbol(sizeSymbol, pointSize: 10.5, weight: .medium)
        sizeButton.toolTip = Strings.DesktopSticky.settingsSize
        ringsSizeButton.setSymbol(sizeSymbol, pointSize: 10.5, weight: .medium)
        ringsSizeButton.toolTip = Strings.DesktopSticky.settingsSize

        let lockSymbol = isPositionLocked ? "lock.fill" : "lock.open"
        lockButton.setSymbol(lockSymbol, pointSize: 10.5, weight: .medium)
        lockButton.toolTip = Strings.DesktopSticky.lockPosition
        ringsLockButton.setSymbol(lockSymbol, pointSize: 10.5, weight: .medium)
        ringsLockButton.toolTip = Strings.DesktopSticky.lockPosition
    }

    private func rebuildItemsIfNeeded(_ snapshot: DesktopStickySnapshot) {
        let isDark = MarginTheme.isDark(effectiveAppearance)
        let isLiquid = currentStyle == .liquidGlass
        let maxTimeline = 4
        let shownTimeline = Array(snapshot.timelineRows.prefix(maxTimeline))
        let remainingSlots = max(0, 5 - shownTimeline.count)
        let shownTasks = Array(snapshot.taskRows.prefix(remainingSlots))

        let keys = shownTimeline.map { "\($0.id)|\($0.title)|\($0.timeText)|\($0.isCompleted)|\($0.isOngoing)|\($0.isPast)" }
            + shownTasks.map { "t:\($0.id.uuidString)|\($0.title)|\($0.isCompleted)" }
            + ["dark:\(isDark)", "liquid:\(isLiquid)"]
        guard keys != lastRenderedItemKeys else { return }
        lastRenderedItemKeys = keys

        itemsStack.arrangedSubviews.forEach {
            itemsStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        if shownTimeline.isEmpty && shownTasks.isEmpty {
            emptyLabel.textColor = isLiquid
                ? NSColor.white.withAlphaComponent(0.68)
                : MarginTheme.secondaryText(isDark: isDark)
            itemsStack.addArrangedSubview(emptyLabel)
            emptyLabel.width(equalTo: itemsStack)
            return
        }

        for row in shownTimeline {
            let itemView = makeTimelineRowView(row, isDark: isDark, isLiquid: isLiquid)
            itemsStack.addArrangedSubview(itemView)
            itemView.width(equalTo: itemsStack)
        }
        for task in shownTasks {
            let itemView = makeTaskRowView(task, isDark: isDark, isLiquid: isLiquid)
            itemsStack.addArrangedSubview(itemView)
            itemView.width(equalTo: itemsStack)
        }
    }

    private func makeTimelineRowView(_ row: DesktopStickyTimelineRow, isDark: Bool, isLiquid: Bool) -> NSView {
        let container = NSView()
        container.wantsLayer = true
        container.layer?.cornerRadius = 10
        let semanticAccent = MarginTheme.color(fromHex: row.colorHex) ?? MarginTheme.pomodoroGreen

        if isLiquid {
            container.layer?.backgroundColor = NSColor.white.withAlphaComponent(row.isOngoing ? 0.22 : 0.11).cgColor
            container.layer?.borderWidth = 0.5
            container.layer?.borderColor = NSColor.white.withAlphaComponent(row.isOngoing ? 0.34 : 0.16).cgColor
        } else {
            container.layer?.backgroundColor = row.isOngoing
                ? semanticAccent.withAlphaComponent(isDark ? 0.20 : 0.14).cgColor
                : MarginTheme.nestedOverlay(isDark: isDark, alpha: isDark ? 0.08 : 0.05).cgColor
        }

        let leadingControl: NSView
        if case .timeBlock(let blockId, _, let isCompleted) = row.kind {
            leadingControl = DesktopStickyCheckButton(
                checked: isCompleted,
                tint: isLiquid ? .white.withAlphaComponent(0.9) : semanticAccent,
                checkedTint: isLiquid ? .white : MarginTheme.pomodoroGreen,
                onToggle: { [weak self] in
                    self?.onToggleTimeBlock?(blockId, !isCompleted)
                }
            )
        } else {
            let dot = NSView()
            dot.wantsLayer = true
            dot.layer?.cornerRadius = 3.5
            dot.layer?.backgroundColor = (isLiquid ? NSColor.white.withAlphaComponent(0.9) : semanticAccent).cgColor
            dot.size(equalTo: CGSize(width: 7, height: 7))
            leadingControl = dot
        }

        let displayTitle = row.isRoutine ? "↻ \(row.title)" : row.title
        let titleLabel = NSTextField(labelWithString: displayTitle)
        titleLabel.font = .systemFont(ofSize: 11.5, weight: row.isOngoing ? .semibold : .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        if isLiquid {
            titleLabel.textColor = row.isCompleted
                ? NSColor.white.withAlphaComponent(0.48)
                : NSColor.white.withAlphaComponent(0.95)
            Self.applyLegibilityShadow(to: titleLabel, enabled: true)
        } else {
            titleLabel.textColor = row.isCompleted
                ? MarginTheme.secondaryText(isDark: isDark).withAlphaComponent(0.6)
                : MarginTheme.primaryText(isDark: isDark)
        }

        let timeLabel = NSTextField(labelWithString: row.timeText)
        timeLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: row.isOngoing ? .semibold : .regular)
        if isLiquid {
            timeLabel.textColor = NSColor.white.withAlphaComponent(row.isOngoing ? 0.92 : 0.70)
            Self.applyLegibilityShadow(to: timeLabel, enabled: true)
        } else {
            timeLabel.textColor = row.isOngoing ? semanticAccent : MarginTheme.secondaryText(isDark: isDark)
        }
        timeLabel.setContentHuggingPriority(.required, for: .horizontal)
        timeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let stack = NSStackView(views: [leadingControl, titleLabel, .spacer, timeLabel])
            .with(alignment: .centerY)
            .with(spacing: 7)
        container.addSubview(stack)
        stack.edges(equalTo: container, margins: NSEdgeInsets(top: 6, left: 9, bottom: 6, right: 9))
        return container
    }

    private func makeTaskRowView(_ task: DesktopStickyTaskRow, isDark: Bool, isLiquid: Bool) -> NSView {
        let container = NSView()
        container.wantsLayer = true
        container.layer?.cornerRadius = 10
        if isLiquid {
            container.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.10).cgColor
            container.layer?.borderWidth = 0.5
            container.layer?.borderColor = NSColor.white.withAlphaComponent(0.15).cgColor
        } else {
            container.layer?.backgroundColor = MarginTheme.nestedOverlay(isDark: isDark, alpha: isDark ? 0.06 : 0.04).cgColor
        }

        let semanticAccent = MarginTheme.color(fromHex: task.colorHex) ?? .secondaryLabelColor
        let checkBtn = DesktopStickyCheckButton(
            checked: task.isCompleted,
            tint: isLiquid ? .white.withAlphaComponent(0.88) : semanticAccent,
            checkedTint: isLiquid ? .white : MarginTheme.pomodoroGreen,
            onToggle: { [weak self] in
                self?.onToggleTask?(task.id, !task.isCompleted)
            }
        )

        let displayTitle = task.isRecurring ? "↻ \(task.title)" : task.title
        let titleLabel = NSTextField(labelWithString: displayTitle)
        titleLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        if isLiquid {
            titleLabel.textColor = task.isCompleted
                ? NSColor.white.withAlphaComponent(0.48)
                : NSColor.white.withAlphaComponent(0.94)
            Self.applyLegibilityShadow(to: titleLabel, enabled: true)
        } else {
            titleLabel.textColor = task.isCompleted
                ? MarginTheme.secondaryText(isDark: isDark).withAlphaComponent(0.6)
                : MarginTheme.primaryText(isDark: isDark)
        }

        let stack = NSStackView(views: [checkBtn, titleLabel, .spacer])
            .with(alignment: .centerY)
            .with(spacing: 7)
        container.addSubview(stack)
        stack.edges(equalTo: container, margins: NSEdgeInsets(top: 6, left: 9, bottom: 6, right: 9))
        return container
    }

    private func accentColor(for pomodoro: PomodoroSnapshot, isLiquidGlass: Bool) -> NSColor {
        if isLiquidGlass {
            return NSColor.white.withAlphaComponent(0.95)
        }
        if pomodoro.isBreak { return .systemTeal }
        if pomodoro.isOverflowing { return .systemOrange }
        return MarginTheme.pomodoroGreen
    }

    private static func applyLegibilityShadow(to view: NSView, enabled: Bool) {
        view.wantsLayer = true
        if enabled {
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.32)
            shadow.shadowBlurRadius = 3
            shadow.shadowOffset = NSSize(width: 0, height: -0.5)
            view.shadow = shadow
        } else {
            view.shadow = nil
        }
    }

    private func applyAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = MarginTheme.isDark(effectiveAppearance)
            let isLiquid = currentStyle == .liquidGlass
            let alpha = CGFloat(glassOpacityPercent) / 100.0

            if isLiquid {
                // Fallback surface tint (macOS 15 only; hidden when NSGlassEffectView is active)
                tintOverlay.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.06 * alpha).cgColor
                specularRimView.rimColors = [
                    NSColor.white.withAlphaComponent(0.46).cgColor,
                    NSColor.white.withAlphaComponent(0.15).cgColor,
                    NSColor.white.withAlphaComponent(0.32).cgColor
                ]
            } else {
                let surfaceBase = isDark
                    ? NSColor(white: 0.11, alpha: alpha * 0.72)
                    : NSColor(white: 0.98, alpha: alpha * 0.78)
                tintOverlay.layer?.backgroundColor = surfaceBase.cgColor
                specularRimView.rimColors = [
                    (isDark ? NSColor.white.withAlphaComponent(0.18) : NSColor.black.withAlphaComponent(0.10)).cgColor,
                    (isDark ? NSColor.white.withAlphaComponent(0.08) : NSColor.black.withAlphaComponent(0.08)).cgColor
                ]
            }

            let primary = isLiquid ? NSColor.white.withAlphaComponent(0.95) : MarginTheme.primaryText(isDark: isDark)
            let secondary = isLiquid ? NSColor.white.withAlphaComponent(0.72) : MarginTheme.secondaryText(isDark: isDark)
            dateLabel.textColor = primary
            lunarLabel.textColor = secondary
            clockLabel.textColor = primary
            focusTaskLabel.textColor = primary
            goalSubLabel.textColor = secondary
            sectionTitleLabel.textColor = secondary
            progressCounterLabel.textColor = secondary
            compactNextTitle.textColor = primary
            compactNextTime.textColor = secondary

            for lbl in [dateLabel, lunarLabel, clockLabel, focusTaskLabel, goalSubLabel,
                        sectionTitleLabel, progressCounterLabel, compactNextTitle, compactNextTime] {
                Self.applyLegibilityShadow(to: lbl, enabled: isLiquid)
            }

            let subtleBg: CGColor = isLiquid
                ? NSColor.white.withAlphaComponent(0.14).cgColor
                : MarginTheme.nestedOverlay(isDark: isDark, alpha: isDark ? 0.10 : 0.06).cgColor
            let subtleBorder: CGColor = isLiquid
                ? NSColor.white.withAlphaComponent(0.24).cgColor
                : (isDark ? NSColor.white.withAlphaComponent(0.12) : NSColor.black.withAlphaComponent(0.08)).cgColor

            for btn in [styleButton, layerButton, sizeButton, lockButton, openButton,
                        ringsStyleButton, ringsSizeButton, ringsLockButton, ringsOpenButton] {
                btn.contentTintColor = isLiquid ? NSColor.white.withAlphaComponent(0.85) : secondary
                btn.layer?.backgroundColor = .clear
            }
            if isPositionLocked {
                let tint = isLiquid ? NSColor.white : MarginTheme.pomodoroGreen
                lockButton.contentTintColor = tint
                ringsLockButton.contentTintColor = tint
            }
            if currentLayerMode == .floating {
                layerButton.contentTintColor = isLiquid ? NSColor.white : .systemOrange
            }

            for btn in [stopButton, breakButton, logButton] {
                btn.contentTintColor = primary
                btn.layer?.backgroundColor = subtleBg
                btn.layer?.borderColor = subtleBorder
            }

            compactNextRow.layer?.backgroundColor = subtleBg
            compactNextRow.layer?.borderWidth = isLiquid ? 0.5 : 0
            compactNextRow.layer?.borderColor = subtleBorder
            dividerView.layer?.backgroundColor = isLiquid
                ? NSColor.white.withAlphaComponent(0.18).cgColor
                : subtleBorder

            focusRingView.applyAppearance(isDark: isDark, isLiquidGlass: isLiquid)
            for gauge in [pomodoroRingGauge, focusGoalRingGauge, tasksRingGauge, nextEventRingGauge] {
                gauge.applyAppearance(isDark: isDark, isLiquidGlass: isLiquid)
            }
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
    @objc private func handleToggleStyle() { onToggleStyle?() }
    @objc private func handleCycleSize() { onCycleSize?() }
    @objc private func handlePickSize(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let size = DesktopStickySize(rawValue: raw) else { return }
        onSelectSize?(size)
    }
    @objc private func handleToggleLayerMode() { onToggleLayerMode?() }
    @objc private func handleToggleLock() { onToggleLock?() }
    @objc private func handleOpenWorkspace() { onOpenWorkspace?() }
    @objc private func handleOpenSettings() { onOpenSettings?() }
    @objc private func handleHide() { onHideSticky?() }
}

// MARK: - Subcomponents

private final class DesktopStickyFlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// Click-through 1pt luminous diagonal glass bevel rendered cleanly over the card perimeter.
private final class DesktopStickyRimView: NSView {
    private let gradientLayer = CAGradientLayer()
    private let maskLayer = CAShapeLayer()

    var cornerRadius: CGFloat = 26 {
        didSet {
            guard abs(oldValue - cornerRadius) > 0.01 else { return }
            needsLayout = true
        }
    }

    var rimColors: [CGColor] = [] {
        didSet {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            gradientLayer.colors = rimColors
            CATransaction.commit()
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        gradientLayer.startPoint = CGPoint(x: 0, y: 1)
        gradientLayer.endPoint = CGPoint(x: 1, y: 0)
        maskLayer.fillColor = nil
        maskLayer.strokeColor = NSColor.white.cgColor
        maskLayer.lineWidth = 1.0
        gradientLayer.mask = maskLayer
        layer?.addSublayer(gradientLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradientLayer.frame = bounds
        let inset = bounds.insetBy(dx: 0.5, dy: 0.5)
        let r = min(cornerRadius, inset.width / 2, inset.height / 2)
        maskLayer.frame = bounds
        maskLayer.path = CGPath(roundedRect: inset, cornerWidth: r, cornerHeight: r, transform: nil)
        CATransaction.commit()
    }
}

/// Self-sizing circular track + progress ring view so its `CAShapeLayer` paths
/// always rebuild inside its own `layout()` pass (never reading stale `.zero` bounds).
private final class DesktopRingCircleView: NSView {
    let trackLayer = CAShapeLayer()
    let progressLayer = CAShapeLayer()
    let iconView = NSImageView()
    let ringLineWidth: CGFloat

    init(diameter: CGFloat, lineWidth: CGFloat, iconSize: CGFloat) {
        self.ringLineWidth = lineWidth
        super.init(frame: NSRect(x: 0, y: 0, width: diameter, height: diameter))
        wantsLayer = true
        size(equalTo: CGSize(width: diameter, height: diameter))

        trackLayer.fillColor = nil
        trackLayer.lineWidth = lineWidth
        trackLayer.lineCap = .round

        progressLayer.fillColor = nil
        progressLayer.lineWidth = lineWidth
        progressLayer.lineCap = .round
        progressLayer.strokeEnd = 0

        layer?.addSublayer(trackLayer)
        layer?.addSublayer(progressLayer)

        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)
        iconView.center(in: self)
        iconView.size(equalTo: CGSize(width: iconSize, height: iconSize))

        updatePaths()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        updatePaths()
    }

    private func updatePaths() {
        let side = min(bounds.width, bounds.height)
        guard side > ringLineWidth else { return }
        let radius = (side - ringLineWidth - 1) / 2
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let path = CGMutablePath()
        path.addArc(center: center, radius: radius, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi, clockwise: true)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        trackLayer.frame = bounds
        trackLayer.path = path
        progressLayer.frame = bounds
        progressLayer.path = path
        CATransaction.commit()
    }
}

/// Large circular gauge matching Apple's macOS 26 Clear Batteries widget:
/// 66pt sleek rounded ring + centered SF Symbol + monospaced caption below.
private final class DesktopRingGaugeView: NSView {

    var onClick: (() -> Void)?

    private let ringView = DesktopRingCircleView(diameter: 66, lineWidth: 5.5, iconSize: 26)
    private let captionLabel = NSTextField(labelWithString: "")

    private var currentProgress: Double = 0
    private var currentAccent: NSColor = .white
    private var isLiquidGlass = true
    private var lastSymbolName: String?
    private var lastCaption: String?
    private var lastStrokeProgress: Double?
    private var lastStrokeColor: CGColor?
    private var lastTintLiquidGlass: Bool?
    private var lastTintAccent: NSColor?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        captionLabel.font = .monospacedDigitSystemFont(ofSize: 15, weight: .regular)
        captionLabel.alignment = .center
        captionLabel.lineBreakMode = .byTruncatingTail
        captionLabel.maximumNumberOfLines = 1

        let stack = NSStackView(views: [ringView, captionLabel])
            .with(orientation: .vertical)
            .with(alignment: .centerX)
            .with(spacing: 10)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        stack.edges(equalTo: self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func resetCursorRects() {
        if onClick != nil {
            addCursorRect(bounds, cursor: .pointingHand)
        }
    }

    override func mouseDown(with event: NSEvent) {
        if onClick != nil {
            onClick?()
        } else {
            super.mouseDown(with: event)
        }
    }

    func configure(
        progress: Double,
        symbolName: String,
        caption: String,
        accentColor: NSColor,
        isLiquidGlass: Bool
    ) {
        let clampedProgress = min(1, max(0, progress))
        self.currentProgress = clampedProgress
        self.currentAccent = accentColor
        self.isLiquidGlass = isLiquidGlass

        if lastSymbolName != symbolName {
            lastSymbolName = symbolName
            ringView.iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: caption)?
                .withSymbolConfiguration(.init(pointSize: 21, weight: .medium))
        }
        if lastTintLiquidGlass != isLiquidGlass || lastTintAccent != accentColor {
            lastTintLiquidGlass = isLiquidGlass
            lastTintAccent = accentColor
            ringView.iconView.contentTintColor = isLiquidGlass
                ? NSColor.white.withAlphaComponent(0.92)
                : accentColor
        }
        if lastCaption != caption {
            lastCaption = caption
            captionLabel.stringValue = caption
        }

        let targetColor = accentColor.cgColor
        let progressChanged: Bool
        if let previous = lastStrokeProgress {
            let endpointChanged = (previous == 0) != (clampedProgress == 0) || (previous >= 1) != (clampedProgress >= 1)
            progressChanged = endpointChanged || abs(previous - clampedProgress) >= 0.002
        } else {
            progressChanged = true
        }
        let colorChanged = lastStrokeColor != targetColor

        if progressChanged || colorChanged {
            lastStrokeProgress = clampedProgress
            lastStrokeColor = targetColor
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.25)
            ringView.progressLayer.strokeColor = targetColor
            ringView.progressLayer.strokeEnd = CGFloat(clampedProgress)
            CATransaction.commit()
        }
    }

    func applyAppearance(isDark: Bool, isLiquidGlass: Bool) {
        self.isLiquidGlass = isLiquidGlass
        lastStrokeColor = nil
        lastTintLiquidGlass = nil
        lastTintAccent = nil
        if isLiquidGlass {
            ringView.trackLayer.strokeColor = NSColor.white.withAlphaComponent(0.22).cgColor
            ringView.progressLayer.strokeColor = NSColor.white.withAlphaComponent(0.95).cgColor
            ringView.iconView.contentTintColor = NSColor.white.withAlphaComponent(0.92)
            captionLabel.textColor = NSColor.white.withAlphaComponent(0.88)

            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
            shadow.shadowBlurRadius = 3
            shadow.shadowOffset = NSSize(width: 0, height: -0.5)
            captionLabel.shadow = shadow
            ringView.iconView.shadow = shadow
        } else {
            ringView.trackLayer.strokeColor = (isDark ? NSColor.white.withAlphaComponent(0.12) : NSColor.black.withAlphaComponent(0.09)).cgColor
            ringView.progressLayer.strokeColor = currentAccent.cgColor
            ringView.iconView.contentTintColor = currentAccent
            captionLabel.textColor = MarginTheme.primaryText(isDark: isDark)
            captionLabel.shadow = nil
            ringView.iconView.shadow = nil
        }
    }
}

private final class DesktopFocusRingView: NSView {
    private let trackLayer = CAShapeLayer()
    private let progressLayer = CAShapeLayer()
    private let centerLabel = NSTextField(labelWithString: "0m")

    private var currentProgress: Double = 0
    private var currentAccent: NSColor = MarginTheme.pomodoroGreen
    private var lastCenterText: String?
    private var lastStrokeProgress: Double?
    private var lastStrokeColor: CGColor?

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

    func configure(progress: Double, centerText: String, accentColor: NSColor, isLiquidGlass: Bool) {
        let clampedProgress = min(1, max(0, progress))
        currentProgress = clampedProgress
        currentAccent = accentColor
        if lastCenterText != centerText {
            lastCenterText = centerText
            centerLabel.stringValue = centerText
        }
        let targetColor = (isLiquidGlass ? NSColor.white.withAlphaComponent(0.95) : accentColor).cgColor
        let progressChanged: Bool
        if let previous = lastStrokeProgress {
            let endpointChanged = (previous == 0) != (clampedProgress == 0) || (previous >= 1) != (clampedProgress >= 1)
            progressChanged = endpointChanged || abs(previous - clampedProgress) >= 0.002
        } else {
            progressChanged = true
        }
        if progressChanged || lastStrokeColor != targetColor {
            lastStrokeProgress = clampedProgress
            lastStrokeColor = targetColor
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.25)
            progressLayer.strokeColor = targetColor
            progressLayer.strokeEnd = CGFloat(clampedProgress)
            CATransaction.commit()
        }
    }

    func applyAppearance(isDark: Bool, isLiquidGlass: Bool) {
        lastStrokeColor = nil
        if isLiquidGlass {
            trackLayer.strokeColor = NSColor.white.withAlphaComponent(0.22).cgColor
            progressLayer.strokeColor = NSColor.white.withAlphaComponent(0.95).cgColor
            centerLabel.textColor = NSColor.white.withAlphaComponent(0.95)
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.30)
            shadow.shadowBlurRadius = 3
            shadow.shadowOffset = NSSize(width: 0, height: -0.5)
            centerLabel.shadow = shadow
        } else {
            trackLayer.strokeColor = (isDark ? NSColor.white.withAlphaComponent(0.12) : NSColor.black.withAlphaComponent(0.09)).cgColor
            progressLayer.strokeColor = currentAccent.cgColor
            centerLabel.textColor = MarginTheme.primaryText(isDark: isDark)
            centerLabel.shadow = nil
        }
    }
}

private final class DesktopStickyPillView: NSView {
    private let label = NSTextField(labelWithString: "")
    private var lastText: String?
    private var lastAccentColor: NSColor?
    private var lastIsLiquidGlass: Bool?
    private var lastIsDark: Bool?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 7
        label.font = .systemFont(ofSize: 9.5, weight: .semibold)
        label.alignment = .center
        label.setContentHuggingPriority(.required, for: .horizontal)
        addSubview(label)
        label.edges(equalTo: self, margins: NSEdgeInsets(top: 2, left: 7, bottom: 2, right: 7))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setText(_ text: String, accentColor: NSColor?, isLiquidGlass: Bool) {
        let isDark = MarginTheme.isDark(effectiveAppearance)
        if lastText == text,
           lastAccentColor == accentColor,
           lastIsLiquidGlass == isLiquidGlass,
           lastIsDark == isDark {
            return
        }
        lastText = text
        lastAccentColor = accentColor
        lastIsLiquidGlass = isLiquidGlass
        lastIsDark = isDark

        label.stringValue = text
        if isLiquidGlass {
            label.textColor = NSColor.white.withAlphaComponent(accentColor != nil ? 0.96 : 0.78)
            layer?.backgroundColor = NSColor.white.withAlphaComponent(accentColor != nil ? 0.22 : 0.13).cgColor
            layer?.borderWidth = 0.5
            layer?.borderColor = NSColor.white.withAlphaComponent(0.26).cgColor
            return
        }
        layer?.borderWidth = 0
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
    private var lastSymbolName: String?
    private var lastPointSize: CGFloat?
    private var lastWeight: NSFont.Weight?

    init() {
        super.init(cursor: .pointingHand)
        isBordered = false
        title = ""
        imagePosition = .imageOnly
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setSymbol(_ name: String, pointSize: CGFloat, weight: NSFont.Weight) {
        guard lastSymbolName != name || lastPointSize != pointSize || lastWeight != weight else { return }
        lastSymbolName = name
        lastPointSize = pointSize
        lastWeight = weight
        image = NSImage(systemSymbolName: name, accessibilityDescription: toolTip)?
            .withSymbolConfiguration(.init(pointSize: pointSize, weight: weight))
    }
}

private final class DesktopStickyCheckButton: CursorButton {
    private let onToggle: () -> Void

    init(checked: Bool, tint: NSColor, checkedTint: NSColor = MarginTheme.pomodoroGreen, onToggle: @escaping () -> Void) {
        self.onToggle = onToggle
        super.init(cursor: .pointingHand)
        isBordered = false
        title = ""
        imagePosition = .imageOnly
        size(equalTo: CGSize(width: 15, height: 15))
        let symbol = checked ? "checkmark.circle.fill" : "circle"
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: Strings.workspaceCompleteAccessibility)?
            .withSymbolConfiguration(.init(pointSize: 12.5, weight: .medium))
        contentTintColor = checked ? checkedTint : tint
        target = self
        action = #selector(handleClick)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func handleClick() { onToggle() }
}
