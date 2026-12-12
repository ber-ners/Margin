//
//  EdgeDockCellViews.swift
//  Calendr
//
//  Created for Margin Edge Dock (Phase 1).
//  Public macOS APIs only.
//

import AppKit
import QuartzCore

/// Layout constants for `EdgeDockModuleCellView` matching Token Monitor Rail metrics.
enum EdgeDockCellMetrics {
    static let railWidth: CGFloat = 64
    static let standardHeight: CGFloat = 70
    static let compactHeight: CGFloat = 54
    static let horizontalInset: CGFloat = 4
    static let cornerRadius: CGFloat = 12
    static let standardRingSize: CGFloat = 42
    static let compactRingSize: CGFloat = 34
}

/// Individual module cell rendered inside `RailView` (`64pt` wide, `70pt` standard or `54pt` compact),
/// matching Token Monitor's `42x42` ring + single-line readout rhythm.
final class EdgeDockModuleCellView: EdgeDockFlippedView {

    var onSelect: (() -> Void)?
    var onHoverChanged: ((Bool) -> Void)?

    private var module: EdgeDockMockModule
    private var isHovered = false
    private var isSelected = false
    private var isCompact = false

    private let contentStack = NSStackView(.vertical)
    private let indicatorContainer = EdgeDockFlippedView()
    private let valueLabel = NSTextField(labelWithString: "")

    private var ringView: EdgeDockRingIndicatorView?
    private var dateBadgeView: EdgeDockDateTileView?
    private var trackingArea: NSTrackingArea?
    private var heightConstraint: NSLayoutConstraint?
    private var indicatorWidthConstraint: NSLayoutConstraint?
    private var indicatorHeightConstraint: NSLayoutConstraint?

    init(module: EdgeDockMockModule, isCompact: Bool = false) {
        self.module = module
        self.isCompact = isCompact
        super.init(frame: .zero)
        setupView()
        apply(module: module, isHovered: false, isSelected: false, isCompact: isCompact)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onHoverChanged?(false)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func mouseDown(with event: NSEvent) {
        onSelect?()
    }

    override func accessibilityPerformPress() -> Bool {
        onSelect?()
        return true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    func refreshAppearance() {
        updateHighlightAppearance(animated: false)
        ringView?.refreshAppearance()
        dateBadgeView?.refreshAppearance()
    }

    /// Updates cell content, density, and hover/selection state.
    func apply(
        module: EdgeDockMockModule,
        isHovered: Bool,
        isSelected: Bool,
        isCompact: Bool
    ) {
        let kindChanged = self.module.kind != module.kind
        let moduleChanged = self.module != module
        let densityChanged = self.isCompact != isCompact
        let stateChanged = self.isHovered != isHovered || self.isSelected != isSelected
        self.module = module
        self.isHovered = isHovered
        self.isSelected = isSelected
        self.isCompact = isCompact

        heightConstraint?.constant = isCompact
            ? EdgeDockCellMetrics.compactHeight
            : EdgeDockCellMetrics.standardHeight

        applyDensityLayout(isCompact: isCompact)
        valueLabel.stringValue = displayReadout(for: module)

        if kindChanged || densityChanged || indicatorContainer.subviews.isEmpty {
            rebuildIndicator(for: module)
        } else if moduleChanged {
            updateIndicator(for: module)
        }

        updateHighlightAppearance(animated: stateChanged)
        updateAccessibility(for: module, isSelected: isSelected)
    }

    private func displayReadout(for module: EdgeDockMockModule) -> String {
        switch module.kind {
        case .date:
            return module.subtitle.isEmpty ? module.title : module.subtitle
        case .tasks:
            return module.badgeText
        case .events:
            return module.subtitle.isEmpty ? module.badgeText : module.subtitle
        case .inbox:
            if let count = Int(module.badgeText), count > 0 {
                return module.badgeText
            }
            return module.subtitle.isEmpty ? module.badgeText : module.subtitle
        case .quickAdd:
            return module.title
        }
    }

    private func isMutedReadout(for module: EdgeDockMockModule) -> Bool {
        switch module.kind {
        case .date:
            return false
        case .tasks:
            return module.badgeText == "0/0"
        case .events:
            return (Int(module.badgeText) ?? 0) == 0
        case .inbox:
            return (Int(module.badgeText) ?? 0) == 0
        case .quickAdd:
            return false
        }
    }

    private func updateAccessibility(for module: EdgeDockMockModule, isSelected: Bool) {
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityIdentifier("edgeDock.cell.\(module.kind.rawValue)")
        setAccessibilitySelected(isSelected)
        setAccessibilityHelp("Opens \(module.title) panel")

        let label: String
        switch module.kind {
        case .date:
            label = [module.title, module.badgeText, module.subtitle]
                .filter { !$0.isEmpty }
                .joined(separator: ", ")
        case .tasks:
            let components = module.badgeText.split(separator: "/")
            if components.count == 2 {
                label = "\(module.title), \(components[0]) of \(components[1]) completed"
            } else {
                label = [module.title, module.badgeText, module.subtitle]
                    .filter { !$0.isEmpty }
                    .joined(separator: ", ")
            }
        case .events:
            if let count = Int(module.badgeText), count > 0 {
                let detail = module.subtitle.isEmpty ? "\(count) remaining" : "\(count) remaining, \(module.subtitle)"
                label = "\(module.title), \(detail)"
            } else {
                label = [module.title, module.subtitle]
                    .filter { !$0.isEmpty }
                    .joined(separator: ", ")
            }
        case .inbox:
            if let count = Int(module.badgeText) {
                label = "\(module.title), \(count) pending"
            } else {
                label = module.title
            }
        case .quickAdd:
            label = module.title
        }

        setAccessibilityLabel(label)
        setAccessibilityValue(isSelected ? "Selected" : nil)
    }

    private func setupView() {
        translatesAutoresizingMaskIntoConstraints = false
        heightConstraint = heightAnchor.constraint(equalToConstant: EdgeDockCellMetrics.standardHeight)
        heightConstraint?.isActive = true

        _ = contentStack
            .with(alignment: .centerX)
            .with(distribution: .fill)
            .with(spacing: 5)

        addSubview(contentStack)
        contentStack.center(in: self)
        contentStack.leading(greaterThanOrEqualTo: leadingAnchor, constant: 4)
        contentStack.trailing(lessThanOrEqualTo: trailingAnchor, constant: -4)

        indicatorContainer.wantsLayer = true
        indicatorContainer.translatesAutoresizingMaskIntoConstraints = false
        indicatorWidthConstraint = indicatorContainer.widthAnchor.constraint(equalToConstant: EdgeDockCellMetrics.standardRingSize)
        indicatorHeightConstraint = indicatorContainer.heightAnchor.constraint(equalToConstant: EdgeDockCellMetrics.standardRingSize)
        indicatorWidthConstraint?.isActive = true
        indicatorHeightConstraint?.isActive = true

        valueLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        valueLabel.textColor = .labelColor
        valueLabel.alignment = .center
        valueLabel.lineBreakMode = .byTruncatingTail
        valueLabel.maximumNumberOfLines = 1
        valueLabel.usesSingleLineMode = true
        valueLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        contentStack.addArrangedSubview(indicatorContainer)
        contentStack.addArrangedSubview(valueLabel)

        contentStack.setAccessibilityElement(false)
        indicatorContainer.setAccessibilityElement(false)
        valueLabel.setAccessibilityElement(false)
    }

    private func applyDensityLayout(isCompact: Bool) {
        let indicatorSize = isCompact ? EdgeDockCellMetrics.compactRingSize : EdgeDockCellMetrics.standardRingSize
        indicatorWidthConstraint?.constant = indicatorSize
        indicatorHeightConstraint?.constant = indicatorSize
        contentStack.spacing = isCompact ? 2 : 5
        valueLabel.font = .monospacedDigitSystemFont(ofSize: isCompact ? 10.5 : 11.5, weight: .semibold)
    }

    private func rebuildIndicator(for module: EdgeDockMockModule) {
        indicatorContainer.subviews.forEach { $0.removeFromSuperview() }
        ringView = nil
        dateBadgeView = nil

        switch module.kind {
        case .date:
            let tile = EdgeDockDateTileView(
                dayText: module.badgeText,
                accentColor: module.accentColor,
                isCompact: isCompact
            )
            dateBadgeView = tile
            indicatorContainer.addSubview(tile)
            tile.edges(equalTo: indicatorContainer)

        case .tasks:
            let ring = EdgeDockRingIndicatorView(
                progress: module.progress ?? 0,
                symbolName: "checklist",
                accessibilityDescription: module.title,
                accentColor: module.accentColor,
                fillTrackWhenZero: false,
                isCompact: isCompact
            )
            ringView = ring
            indicatorContainer.addSubview(ring)
            ring.edges(equalTo: indicatorContainer)

        case .events:
            let count = Int(module.badgeText) ?? 0
            let ring = EdgeDockRingIndicatorView(
                progress: module.progress ?? (count > 0 ? 1 : 0),
                symbolName: "calendar",
                accessibilityDescription: module.title,
                accentColor: module.accentColor,
                fillTrackWhenZero: false,
                isCompact: isCompact
            )
            ringView = ring
            indicatorContainer.addSubview(ring)
            ring.edges(equalTo: indicatorContainer)

        case .inbox:
            let count = Int(module.badgeText) ?? 0
            let ring = EdgeDockRingIndicatorView(
                progress: count > 0 ? 1 : 0,
                symbolName: "tray.fill",
                accessibilityDescription: module.title,
                accentColor: module.accentColor,
                fillTrackWhenZero: false,
                isCompact: isCompact
            )
            ringView = ring
            indicatorContainer.addSubview(ring)
            ring.edges(equalTo: indicatorContainer)

        case .quickAdd:
            let ring = EdgeDockRingIndicatorView(
                progress: 1,
                symbolName: "plus",
                accessibilityDescription: module.title,
                accentColor: module.accentColor,
                fillTrackWhenZero: true,
                tintSymbolWithAccent: true,
                isCompact: isCompact
            )
            ringView = ring
            indicatorContainer.addSubview(ring)
            ring.edges(equalTo: indicatorContainer)
        }
    }

    private func updateIndicator(for module: EdgeDockMockModule) {
        switch module.kind {
        case .date:
            dateBadgeView?.update(dayText: module.badgeText, accentColor: module.accentColor, isCompact: isCompact)
        case .tasks:
            ringView?.update(progress: module.progress ?? 0, accentColor: module.accentColor, isCompact: isCompact)
        case .events:
            let count = Int(module.badgeText) ?? 0
            ringView?.update(progress: module.progress ?? (count > 0 ? 1 : 0), accentColor: module.accentColor, isCompact: isCompact)
        case .inbox:
            let count = Int(module.badgeText) ?? 0
            ringView?.update(progress: count > 0 ? 1 : 0, accentColor: module.accentColor, isCompact: isCompact)
        case .quickAdd:
            ringView?.update(progress: 1, accentColor: module.accentColor, isCompact: isCompact)
        }
    }

    private func updateHighlightAppearance(animated: Bool) {
        let shouldAnimate = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = EdgeDockTheme.isDark(effectiveAppearance)
            if isSelected {
                valueLabel.textColor = EdgeDockTheme.primaryTextColor(isDark: isDark)
            } else if isHovered {
                valueLabel.textColor = EdgeDockTheme.primaryTextColor(isDark: isDark)
            } else if isMutedReadout(for: module) {
                valueLabel.textColor = EdgeDockTheme.mutedTextColor(isDark: isDark)
            } else {
                valueLabel.textColor = EdgeDockTheme.primaryTextColor(isDark: isDark)
            }

            let targetGlowColor = module.accentColor.cgColor
            let targetShadowOpacity: Float = isSelected ? 0.90 : (isHovered ? 0.55 : 0)
            let targetShadowRadius: CGFloat = isSelected ? 7 : 4

            if shouldAnimate, let indicatorLayer = indicatorContainer.layer {
                let glowAnimation = CABasicAnimation(keyPath: "shadowOpacity")
                glowAnimation.fromValue = indicatorLayer.presentation()?.shadowOpacity ?? indicatorLayer.shadowOpacity
                glowAnimation.toValue = targetShadowOpacity
                glowAnimation.duration = 0.16
                glowAnimation.timingFunction = CAMediaTimingFunction(name: .easeOut)

                CATransaction.begin()
                CATransaction.setDisableActions(true)
                indicatorLayer.shadowColor = targetGlowColor
                indicatorLayer.shadowOffset = .zero
                indicatorLayer.shadowRadius = targetShadowRadius
                indicatorLayer.shadowOpacity = targetShadowOpacity
                indicatorLayer.add(glowAnimation, forKey: "focusGlow")
                CATransaction.commit()
            } else {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                indicatorContainer.layer?.shadowColor = targetGlowColor
                indicatorContainer.layer?.shadowOffset = .zero
                indicatorContainer.layer?.shadowRadius = targetShadowRadius
                indicatorContainer.layer?.shadowOpacity = targetShadowOpacity
                CATransaction.commit()
            }
        }
    }
}

/// Crisp Apple-style calendar page icon inside the 42x42 / 34x34 Date cell slot.
private final class EdgeDockDateTileView: EdgeDockFlippedView {
    private let cardView = EdgeDockFlippedView()
    private let headerStrip = EdgeDockFlippedView()
    private let dayLabel = NSTextField(labelWithString: "")
    private var accentColor: NSColor
    private var isCompact: Bool
    private var headerHeightConstraint: NSLayoutConstraint?

    init(dayText: String, accentColor: NSColor, isCompact: Bool) {
        self.accentColor = accentColor
        self.isCompact = isCompact
        super.init(frame: .zero)

        wantsLayer = true
        cardView.wantsLayer = true
        cardView.clipsToBounds = true
        addSubview(cardView)

        let inset: CGFloat = isCompact ? 2 : 3
        cardView.top(equalTo: topAnchor, constant: inset)
        cardView.bottom(equalTo: bottomAnchor, constant: -inset)
        cardView.leading(equalTo: leadingAnchor, constant: inset)
        cardView.trailing(equalTo: trailingAnchor, constant: -inset)

        headerStrip.wantsLayer = true
        cardView.addSubview(headerStrip)
        headerStrip.top(equalTo: cardView.topAnchor)
        headerStrip.leading(equalTo: cardView.leadingAnchor)
        headerStrip.trailing(equalTo: cardView.trailingAnchor)
        headerHeightConstraint = headerStrip.heightAnchor.constraint(equalToConstant: isCompact ? 8 : 10)
        headerHeightConstraint?.isActive = true

        dayLabel.alignment = .center
        cardView.addSubview(dayLabel)
        dayLabel.translatesAutoresizingMaskIntoConstraints = false
        dayLabel.centerXAnchor.constraint(equalTo: cardView.centerXAnchor).isActive = true
        dayLabel.topAnchor.constraint(equalTo: headerStrip.bottomAnchor, constant: isCompact ? 1 : 2).isActive = true

        update(dayText: dayText, accentColor: accentColor, isCompact: isCompact)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    func update(dayText: String, accentColor: NSColor, isCompact: Bool) {
        self.accentColor = accentColor
        self.isCompact = isCompact
        cardView.layer?.cornerRadius = isCompact ? 7 : 9
        headerHeightConstraint?.constant = isCompact ? 8 : 10
        dayLabel.font = .monospacedDigitSystemFont(ofSize: isCompact ? 13 : 16, weight: .bold)
        dayLabel.stringValue = dayText
        refreshAppearance()
    }

    func refreshAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = EdgeDockTheme.isDark(effectiveAppearance)
            cardView.layer?.backgroundColor = EdgeDockTheme.elevatedOverlayColor(
                isDark: isDark,
                alpha: isDark ? 0.12 : 0.72
            ).cgColor
            cardView.layer?.borderWidth = 1
            cardView.layer?.borderColor = EdgeDockTheme.strokeColor(isDark: isDark).cgColor
            headerStrip.layer?.backgroundColor = accentColor.cgColor
            dayLabel.textColor = EdgeDockTheme.primaryTextColor(isDark: isDark)
        }
    }
}

/// Token Monitor-aligned circular progress ring (`42x42` / `34x34`) with centered SF Symbol mark.
private final class EdgeDockRingIndicatorView: EdgeDockFlippedView {

    private let trackLayer = CAShapeLayer()
    private let progressLayer = CAShapeLayer()
    private let symbolView = NSImageView()

    private var progress: Double
    private var previousProgress: Double?
    private var accentColor: NSColor
    private var fillTrackWhenZero: Bool
    private var tintSymbolWithAccent: Bool
    private var isCompact: Bool
    private let symbolName: String
    private let accessibilityDescriptionText: String

    init(
        progress: Double,
        symbolName: String,
        accessibilityDescription: String,
        accentColor: NSColor,
        fillTrackWhenZero: Bool,
        tintSymbolWithAccent: Bool = false,
        isCompact: Bool
    ) {
        self.progress = progress
        self.symbolName = symbolName
        self.accessibilityDescriptionText = accessibilityDescription
        self.accentColor = accentColor
        self.fillTrackWhenZero = fillTrackWhenZero
        self.tintSymbolWithAccent = tintSymbolWithAccent
        self.isCompact = isCompact
        super.init(frame: .zero)

        wantsLayer = true

        trackLayer.fillColor = nil
        layer?.addSublayer(trackLayer)

        progressLayer.fillColor = nil
        progressLayer.lineCap = .round
        layer?.addSublayer(progressLayer)

        addSubview(symbolView)
        symbolView.center(in: self)

        updateBackingScale()
        updateSymbol()
        update(progress: progress, accentColor: accentColor, isCompact: isCompact)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateBackingScale()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateBackingScale()
    }

    override func layout() {
        super.layout()
        let lineWidth: CGFloat = isCompact ? 3.0 : 3.5
        let insetBounds = bounds.insetBy(dx: lineWidth / 2 + 1, dy: lineWidth / 2 + 1)
        let center = CGPoint(x: insetBounds.midX, y: insetBounds.midY)
        let radius = max(1, min(insetBounds.width, insetBounds.height) / 2)

        let path = CGMutablePath()
        path.addArc(
            center: center,
            radius: radius,
            startAngle: -.pi / 2,
            endAngle: .pi * 1.5,
            clockwise: false
        )

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        trackLayer.frame = bounds
        trackLayer.path = path
        progressLayer.frame = bounds
        progressLayer.path = path
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    func update(progress: Double, accentColor: NSColor, isCompact: Bool) {
        let clamped = min(max(progress, 0), 1)
        let densityChanged = self.isCompact != isCompact
        self.progress = clamped
        self.accentColor = accentColor
        self.isCompact = isCompact

        if densityChanged {
            updateSymbol()
            needsLayout = true
        }

        let lineWidth: CGFloat = isCompact ? 3.0 : 3.5
        trackLayer.lineWidth = lineWidth
        progressLayer.lineWidth = lineWidth

        let newStrokeEnd = CGFloat(clamped)
        let shouldAnimate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            && previousProgress != nil
            && previousProgress != clamped
        previousProgress = clamped

        if shouldAnimate {
            let animation = CABasicAnimation(keyPath: "strokeEnd")
            animation.fromValue = progressLayer.presentation()?.strokeEnd ?? progressLayer.strokeEnd
            animation.toValue = newStrokeEnd
            animation.duration = 0.32
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            progressLayer.strokeEnd = newStrokeEnd
            progressLayer.opacity = clamped > 0 ? 1 : 0
            progressLayer.add(animation, forKey: "strokeEnd")
            CATransaction.commit()
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            progressLayer.strokeEnd = newStrokeEnd
            progressLayer.opacity = clamped > 0 ? 1 : 0
            CATransaction.commit()
        }

        refreshAppearance()
    }

    func refreshAppearance() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = EdgeDockTheme.isDark(effectiveAppearance)
            trackLayer.strokeColor = accentColor.withAlphaComponent(0.22).cgColor
            if fillTrackWhenZero {
                trackLayer.fillColor = accentColor.withAlphaComponent(isDark ? 0.14 : 0.10).cgColor
            } else {
                trackLayer.fillColor = nil
            }
            progressLayer.strokeColor = accentColor.cgColor
            symbolView.contentTintColor = tintSymbolWithAccent
                ? accentColor
                : EdgeDockTheme.primaryTextColor(isDark: isDark)
        }
        CATransaction.commit()
    }

    private func updateSymbol() {
        let pointSize: CGFloat = isCompact ? 12.5 : 15
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
        symbolView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: accessibilityDescriptionText)?
            .withSymbolConfiguration(config)
    }

    private func updateBackingScale() {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        trackLayer.contentsScale = scale
        progressLayer.contentsScale = scale
        CATransaction.commit()
    }
}

typealias EdgeDockModuleCellModel = EdgeDockMockModule

extension EdgeDockMockModule {

    /// Projects a live `EdgeDockDashboardSnapshot` into Rail cell models for `enabledModules`.
    static func modules(
        from snapshot: EdgeDockDashboardSnapshot,
        enabledModules: [EdgeDockModuleKind],
        calendar: Calendar = .current
    ) -> [EdgeDockMockModule] {
        enabledModules.map { kind in
            module(for: kind, snapshot: snapshot, calendar: calendar)
        }
    }

    private static func module(
        for kind: EdgeDockModuleKind,
        snapshot: EdgeDockDashboardSnapshot,
        calendar: Calendar
    ) -> EdgeDockMockModule {
        switch kind {
        case .date:
            let day = calendar.component(.day, from: snapshot.date.today)
            let subtitle: String
            if let lunar = snapshot.date.lunarDate {
                subtitle = lunar.text
            } else {
                subtitle = DateFormatter(template: "EEE", calendar: calendar).string(from: snapshot.date.today)
            }
            return EdgeDockMockModule(
                id: kind.rawValue,
                kind: kind,
                title: Strings.EdgeDock.Date.title,
                badgeText: "\(day)",
                subtitle: subtitle,
                progress: nil,
                accentColor: .systemRed,
                sampleItems: [],
                supportsInput: false
            )

        case .tasks:
            let tasks = snapshot.tasks
            let overdueCount = tasks.overdueReminders.count
            let remainingCount = max(0, tasks.totalTodayCount - tasks.doneTodayCount)
            let subtitle: String
            if overdueCount > 0 {
                subtitle = Strings.EdgeDock.Tasks.overdueCount(overdueCount)
            } else if remainingCount == 0 {
                subtitle = tasks.totalTodayCount == 0 ? Strings.EdgeDock.Tasks.clear : Strings.EdgeDock.Tasks.allDone
            } else {
                subtitle = Strings.EdgeDock.Tasks.leftCount(remainingCount)
            }
            return EdgeDockMockModule(
                id: kind.rawValue,
                kind: kind,
                title: Strings.EdgeDock.Tasks.title,
                badgeText: "\(tasks.doneTodayCount)/\(tasks.totalTodayCount)",
                subtitle: subtitle,
                progress: tasks.progress,
                accentColor: .systemBlue,
                sampleItems: [],
                supportsInput: true
            )

        case .events:
            let events = snapshot.events
            let totalToday = max(events.todayEvents.count, events.remainingTodayCount)
            let progress = totalToday > 0 ? Double(events.remainingTodayCount) / Double(totalToday) : 0
            return EdgeDockMockModule(
                id: kind.rawValue,
                kind: kind,
                title: Strings.Settings.events,
                badgeText: "\(events.remainingTodayCount)",
                subtitle: events.nextEventCountdownText ?? (events.remainingTodayCount > 0 ? Strings.Events.remainingCount(events.remainingTodayCount) : Strings.Events.free),
                progress: progress,
                accentColor: .systemOrange,
                sampleItems: [],
                supportsInput: false
            )

        case .inbox:
            let count = snapshot.inbox.pendingCount
            let subtitle = switch count {
            case 0: Strings.Inbox.empty
            case 1: Strings.Inbox.oneItem
            default: Strings.Inbox.itemCount(count)
            }
            return EdgeDockMockModule(
                id: kind.rawValue,
                kind: kind,
                title: Strings.Inbox.title,
                badgeText: "\(count)",
                subtitle: subtitle,
                progress: nil,
                accentColor: .systemPurple,
                sampleItems: [],
                supportsInput: true
            )

        case .quickAdd:
            return EdgeDockMockModule(
                id: kind.rawValue,
                kind: kind,
                title: Strings.EdgeDock.QuickAdd.title,
                badgeText: "+",
                subtitle: Strings.EdgeDock.QuickAdd.short,
                progress: nil,
                accentColor: .systemGreen,
                sampleItems: [],
                supportsInput: true
            )
        }
    }
}
