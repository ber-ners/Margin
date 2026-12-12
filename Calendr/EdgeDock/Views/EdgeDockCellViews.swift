//
//  EdgeDockCellViews.swift
//  Calendr
//
//  Created for Margin Edge Dock (Phase 1).
//  Public macOS APIs only.
//

import AppKit

/// Layout metrics for a single Rail module cell.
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
/// matching Token Monitor's `42x42` ring + single-line readout rhythm. The Date cell instead hosts a
/// three-line month / day / weekday stack that fills the cell cleanly.
final class EdgeDockModuleCellView: EdgeDockFlippedView {

    var onSelect: (() -> Void)?
    var onHoverChanged: ((Bool) -> Void)?

    private var module: EdgeDockMockModule
    private var isHovered = false
    private var isSelected = false
    private var isCompact = false
    private var renderedKind: EdgeDockModuleKind?

    private let overlayView = EdgeDockFlippedView()
    private let contentStack = NSStackView(.vertical)
    private let indicatorContainer = EdgeDockFlippedView()
    private let valueLabel = NSTextField(labelWithString: "")

    private var ringView: EdgeDockRingIndicatorView?
    private var dateStackView: EdgeDockDateStackView?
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
        dateStackView?.refreshAppearance()
    }

    /// Updates cell content, density, and hover/selection state.
    func apply(
        module: EdgeDockMockModule,
        isHovered: Bool,
        isSelected: Bool,
        isCompact: Bool
    ) {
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

        if renderedKind != module.kind || densityChanged || renderedKind == nil {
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
            return ""
        case .tasks, .events, .pomodoro:
            return module.badgeText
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
        case .pomodoro:
            return false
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
            label = [module.badgeText, module.subtitle]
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
        case .pomodoro:
            label = [module.title, module.badgeText, module.subtitle]
                .filter { !$0.isEmpty }
                .joined(separator: ", ")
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

        overlayView.wantsLayer = true
        overlayView.translatesAutoresizingMaskIntoConstraints = false
        overlayView.layer?.cornerRadius = EdgeDockCellMetrics.cornerRadius
        overlayView.isHidden = true
        addSubview(overlayView)
        overlayView.top(equalTo: topAnchor, constant: 1)
        overlayView.bottom(equalTo: bottomAnchor, constant: -1)
        overlayView.leading(equalTo: leadingAnchor, constant: 2)
        overlayView.trailing(equalTo: trailingAnchor, constant: -2)

        _ = contentStack
            .with(alignment: .centerX)
            .with(distribution: .fill)
            .with(spacing: 5)

        addSubview(contentStack)
        contentStack.center(in: self)
        contentStack.leading(greaterThanOrEqualTo: leadingAnchor, constant: EdgeDockCellMetrics.horizontalInset)
        contentStack.trailing(lessThanOrEqualTo: trailingAnchor, constant: -EdgeDockCellMetrics.horizontalInset)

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
        valueLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        valueLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        contentStack.addArrangedSubview(indicatorContainer)
        contentStack.addArrangedSubview(valueLabel)

        overlayView.setAccessibilityElement(false)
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

    /// `EdgeDockMockModule` has no dedicated eyebrow field, so the projection encodes the short
    /// month as the first `sampleItems` entry on `.date`. Fall back to a short prefix for the
    /// legacy Phase 1 preview models.
    private static func shortMonthText(for module: EdgeDockMockModule) -> String {
        guard let first = module.sampleItems.first else { return "" }
        return (first.count <= 4 ? first : String(first.prefix(3))).uppercased()
    }

    private func clearIndicator() {
        ringView?.removeFromSuperview()
        ringView = nil
        dateStackView?.removeFromSuperview()
        dateStackView = nil
        indicatorContainer.subviews.forEach { $0.removeFromSuperview() }
    }

    private func rebuildIndicator(for module: EdgeDockMockModule) {
        clearIndicator()

        if module.kind == .date {
            let stack = EdgeDockDateStackView(
                shortMonthText: Self.shortMonthText(for: module),
                dayText: module.badgeText,
                weekdayText: module.subtitle,
                isCompact: isCompact
            )
            dateStackView = stack
            addSubview(stack)
            stack.edges(
                equalTo: self,
                margins: NSEdgeInsets(
                    top: 2,
                    left: EdgeDockCellMetrics.horizontalInset,
                    bottom: 2,
                    right: EdgeDockCellMetrics.horizontalInset
                )
            )
            contentStack.isHidden = true
            valueLabel.isHidden = true
        } else {
            contentStack.isHidden = false
            valueLabel.isHidden = false
            switch module.kind {
            case .date:
                break
            case .tasks:
                installRing(
                    symbolName: "list.bullet",
                    module: module,
                    progress: module.progress ?? 0,
                    fillTrackWhenZero: false,
                    tintSymbolWithAccent: false
                )
            case .events:
                installRing(
                    symbolName: "calendar",
                    module: module,
                    progress: module.progress ?? 0,
                    fillTrackWhenZero: false,
                    tintSymbolWithAccent: false
                )
            case .pomodoro:
                installRing(
                    symbolName: "timer",
                    module: module,
                    progress: module.progress ?? 0,
                    fillTrackWhenZero: false,
                    tintSymbolWithAccent: false
                )
            case .inbox:
                let count = Int(module.badgeText) ?? 0
                installRing(
                    symbolName: "tray",
                    module: module,
                    progress: count > 0 ? 1 : 0,
                    fillTrackWhenZero: false,
                    tintSymbolWithAccent: false
                )
            case .quickAdd:
                installRing(
                    symbolName: "plus",
                    module: module,
                    progress: 1,
                    fillTrackWhenZero: true,
                    tintSymbolWithAccent: true
                )
            }
        }

        renderedKind = module.kind
    }

    private func installRing(
        symbolName: String,
        module: EdgeDockMockModule,
        progress: Double,
        fillTrackWhenZero: Bool,
        tintSymbolWithAccent: Bool
    ) {
        let ring = EdgeDockRingIndicatorView(
            progress: progress,
            symbolName: symbolName,
            accessibilityDescription: module.title,
            accentColor: module.accentColor,
            fillTrackWhenZero: fillTrackWhenZero,
            tintSymbolWithAccent: tintSymbolWithAccent,
            isCompact: isCompact
        )
        ringView = ring
        indicatorContainer.addSubview(ring)
        ring.edges(equalTo: indicatorContainer)
    }

    private func updateIndicator(for module: EdgeDockMockModule) {
        switch module.kind {
        case .date:
            dateStackView?.update(
                shortMonthText: Self.shortMonthText(for: module),
                dayText: module.badgeText,
                weekdayText: module.subtitle,
                isCompact: isCompact
            )
        case .tasks, .events, .pomodoro:
            ringView?.update(progress: module.progress ?? 0, accentColor: module.accentColor, isCompact: isCompact)
        case .inbox:
            let count = Int(module.badgeText) ?? 0
            ringView?.update(progress: count > 0 ? 1 : 0, accentColor: module.accentColor, isCompact: isCompact)
        case .quickAdd:
            ringView?.update(progress: 1, accentColor: module.accentColor, isCompact: isCompact)
        }
    }

    private func updateHighlightAppearance(animated: Bool) {
        let shouldAnimate = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let isDateCell = module.kind == .date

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

            // Subtle internal highlight for the text-only Date cell; ring cells keep their glow.
            overlayView.isHidden = !isDateCell
            if isDateCell {
                let alpha: CGFloat = isSelected ? 0.16 : (isHovered ? 0.10 : 0)
                overlayView.layer?.backgroundColor = EdgeDockTheme.elevatedOverlayColor(
                    isDark: isDark,
                    alpha: alpha
                ).cgColor
            }

            let targetGlowColor = isDateCell ? NSColor.clear.cgColor : module.accentColor.cgColor
            let targetShadowOpacity: Float = isDateCell ? 0 : (isSelected ? 0.90 : (isHovered ? 0.55 : 0))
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

/// Three vertically centered lines (month / day / weekday) that fill the Date cell without a
/// calendar page box or red header strip.
final class EdgeDockDateStackView: EdgeDockFlippedView {

    private let stackView = NSStackView(.vertical)
    private let monthLabel = NSTextField(labelWithString: "")
    private let dayLabel = NSTextField(labelWithString: "")
    private let weekdayLabel = NSTextField(labelWithString: "")

    private var shortMonthText: String
    private var dayText: String
    private var weekdayText: String
    private var isCompact: Bool

    init(shortMonthText: String, dayText: String, weekdayText: String, isCompact: Bool) {
        self.shortMonthText = shortMonthText
        self.dayText = dayText
        self.weekdayText = weekdayText
        self.isCompact = isCompact
        super.init(frame: .zero)

        _ = stackView
            .with(alignment: .centerX)
            .with(distribution: .fill)

        addSubview(stackView)
        stackView.translatesAutoresizingMaskIntoConstraints = false
        stackView.centerXAnchor.constraint(equalTo: centerXAnchor).isActive = true
        stackView.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true
        stackView.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 2).isActive = true
        stackView.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -2).isActive = true

        for label in [monthLabel, dayLabel, weekdayLabel] {
            label.alignment = .center
            label.lineBreakMode = .byTruncatingTail
            label.maximumNumberOfLines = 1
            label.usesSingleLineMode = true
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.setContentCompressionResistancePriority(.required, for: .vertical)
            label.setAccessibilityElement(false)
            stackView.addArrangedSubview(label)
        }
        weekdayLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        update(shortMonthText: shortMonthText, dayText: dayText, weekdayText: weekdayText, isCompact: isCompact)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    func update(shortMonthText: String, dayText: String, weekdayText: String, isCompact: Bool) {
        self.shortMonthText = shortMonthText
        self.dayText = dayText
        self.weekdayText = weekdayText
        self.isCompact = isCompact

        stackView.spacing = isCompact ? 0 : 1
        monthLabel.font = .systemFont(ofSize: isCompact ? 8.5 : 10, weight: .semibold)
        dayLabel.font = .monospacedDigitSystemFont(ofSize: isCompact ? 19 : 24, weight: .bold)
        weekdayLabel.font = .systemFont(ofSize: isCompact ? 9 : 10.5, weight: .medium)
        dayLabel.stringValue = dayText
        weekdayLabel.stringValue = weekdayText

        refreshAppearance()
    }

    func refreshAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = EdgeDockTheme.isDark(effectiveAppearance)
            monthLabel.attributedStringValue = NSAttributedString(string: shortMonthText, attributes: [
                .font: monthLabel.font ?? NSFont.systemFont(ofSize: 10, weight: .semibold),
                .kern: 0.8,
                .foregroundColor: EdgeDockTheme.mutedTextColor(isDark: isDark)
            ])
            dayLabel.textColor = EdgeDockTheme.primaryTextColor(isDark: isDark)
            weekdayLabel.textColor = EdgeDockTheme.mutedTextColor(isDark: isDark)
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

/// Focus stat cell matching Token Monitor's `.edge-dock-cell-stat`: an optional top divider and
/// a vertically centered caption / value pair.
final class EdgeDockStatCellView: EdgeDockFlippedView {

    var showsTopDivider: Bool {
        didSet {
            if oldValue != showsTopDivider { applyDividerVisibility() }
        }
    }

    private var item: EdgeDockStatItem
    private var isCompact: Bool
    private let metrics = EdgeDockMetrics()

    private let dividerView = EdgeDockFlippedView()
    private let stackView = NSStackView(.vertical)
    private let captionLabel = NSTextField(labelWithString: "")
    private let valueLabel = NSTextField(labelWithString: "")
    private var heightConstraint: NSLayoutConstraint?

    init(item: EdgeDockStatItem, isCompact: Bool = false, showsTopDivider: Bool = false) {
        self.item = item
        self.isCompact = isCompact
        self.showsTopDivider = showsTopDivider
        super.init(frame: .zero)
        setupView()
        apply(item: item, isCompact: isCompact, showsTopDivider: showsTopDivider)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    func apply(item: EdgeDockStatItem, isCompact: Bool, showsTopDivider: Bool) {
        self.item = item
        self.isCompact = isCompact
        self.showsTopDivider = showsTopDivider

        heightConstraint?.constant = isCompact ? metrics.minStatHeight : metrics.statHeight
        stackView.spacing = isCompact ? 2 : 3
        captionLabel.font = .systemFont(ofSize: isCompact ? 8.5 : 9.5, weight: .semibold)
        valueLabel.font = .monospacedDigitSystemFont(ofSize: isCompact ? 11 : 12.5, weight: .bold)
        captionLabel.stringValue = item.label
        valueLabel.stringValue = item.valueText

        applyDividerVisibility()
        refreshAppearance()
        updateAccessibility()
    }

    func refreshAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = EdgeDockTheme.isDark(effectiveAppearance)
            captionLabel.textColor = EdgeDockTheme.mutedTextColor(isDark: isDark)
            valueLabel.textColor = EdgeDockTheme.primaryTextColor(isDark: isDark)
            dividerView.layer?.backgroundColor = EdgeDockTheme.separatorColor(isDark: isDark).cgColor
        }
    }

    private func setupView() {
        translatesAutoresizingMaskIntoConstraints = false
        heightConstraint = heightAnchor.constraint(equalToConstant: metrics.statHeight)
        heightConstraint?.isActive = true

        dividerView.wantsLayer = true
        dividerView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(dividerView)
        dividerView.top(equalTo: topAnchor)
        dividerView.centerXAnchor.constraint(equalTo: centerXAnchor).isActive = true
        dividerView.widthAnchor.constraint(equalToConstant: 24).isActive = true
        dividerView.heightAnchor.constraint(equalToConstant: 1).isActive = true

        _ = stackView
            .with(alignment: .centerX)
            .with(distribution: .fill)

        addSubview(stackView)
        stackView.translatesAutoresizingMaskIntoConstraints = false
        stackView.centerXAnchor.constraint(equalTo: centerXAnchor).isActive = true
        stackView.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true
        stackView.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 4).isActive = true
        stackView.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4).isActive = true

        for label in [captionLabel, valueLabel] {
            label.alignment = .center
            label.lineBreakMode = .byTruncatingTail
            label.maximumNumberOfLines = 1
            label.usesSingleLineMode = true
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.setContentCompressionResistancePriority(.required, for: .vertical)
            label.setAccessibilityElement(false)
            stackView.addArrangedSubview(label)
        }

        dividerView.setAccessibilityElement(false)
        stackView.setAccessibilityElement(false)
    }

    private func applyDividerVisibility() {
        dividerView.isHidden = !showsTopDivider
    }

    private func updateAccessibility() {
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel("\(item.label), \(item.valueText)")
        setAccessibilityIdentifier("edgeDock.stat.\(item.kind.rawValue)")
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

    /// Projects focus stats into the three Rail stat cells.
    static func statItems(from stats: EdgeDockFocusStatsState) -> [EdgeDockStatItem] {
        [
            EdgeDockStatItem(
                id: EdgeDockStatKind.todayFocus.rawValue,
                kind: .todayFocus,
                label: Strings.EdgeDock.Pomodoro.todayFocus,
                valueText: stats.todayText
            ),
            EdgeDockStatItem(
                id: EdgeDockStatKind.weekFocus.rawValue,
                kind: .weekFocus,
                label: Strings.EdgeDock.Pomodoro.weekFocus,
                valueText: stats.weekText
            ),
            EdgeDockStatItem(
                id: EdgeDockStatKind.monthFocus.rawValue,
                kind: .monthFocus,
                label: Strings.EdgeDock.Pomodoro.monthFocus,
                valueText: stats.monthText
            )
        ]
    }

    private static func module(
        for kind: EdgeDockModuleKind,
        snapshot: EdgeDockDashboardSnapshot,
        calendar: Calendar
    ) -> EdgeDockMockModule {
        switch kind {
        case .date:
            let day = calendar.component(.day, from: snapshot.date.today)
            let weekdayDisplay = snapshot.date.weekdayText.count <= 4
                ? snapshot.date.weekdayText
                : snapshot.date.shortWeekdayText
            return EdgeDockMockModule(
                id: kind.rawValue,
                kind: kind,
                title: Strings.EdgeDock.Date.title,
                badgeText: "\(day)",
                subtitle: weekdayDisplay,
                progress: nil,
                accentColor: MarginTheme.currentTimeRed,
                sampleItems: [snapshot.date.shortMonthText],
                supportsInput: false
            )

        case .tasks:
            let tasks = snapshot.tasks
            return EdgeDockMockModule(
                id: kind.rawValue,
                kind: kind,
                title: Strings.EdgeDock.Tasks.title,
                badgeText: "\(tasks.doneTodayCount)/\(tasks.totalTodayCount)",
                subtitle: "",
                progress: tasks.progress,
                accentColor: .systemBlue,
                sampleItems: [],
                supportsInput: true
            )

        case .events:
            let events = snapshot.events
            let badgeText: String
            let subtitle: String
            let progress: Double
            let accentColor: NSColor
            if events.currentEvent != nil {
                badgeText = "1"
                subtitle = events.currentEventRemainingText ?? ""
                progress = events.currentEventProgress ?? 0
                accentColor = .systemOrange
            } else if events.nextEvent != nil {
                badgeText = "\(events.remainingTodayCount)"
                subtitle = events.nextEventStartTimeText ?? ""
                progress = 0
                accentColor = .systemOrange
            } else if events.remainingTodayCount > 0 {
                badgeText = "\(events.remainingTodayCount)"
                subtitle = Strings.Event.allDay
                progress = 0
                accentColor = .systemOrange
            } else {
                badgeText = "0"
                subtitle = Strings.Events.free
                progress = 0
                accentColor = .systemGray
            }
            return EdgeDockMockModule(
                id: kind.rawValue,
                kind: kind,
                title: Strings.Settings.events,
                badgeText: badgeText,
                subtitle: subtitle,
                progress: progress,
                accentColor: accentColor,
                sampleItems: [],
                supportsInput: false
            )

        case .pomodoro:
            let mintColor = NSColor(
                srgbRed: 62 / 255,
                green: 184 / 255,
                blue: 160 / 255,
                alpha: 1
            )
            return EdgeDockMockModule(
                id: kind.rawValue,
                kind: kind,
                title: Strings.EdgeDock.Pomodoro.title,
                badgeText: snapshot.pomodoro.remainingText,
                subtitle: snapshot.pomodoro.statusText,
                progress: snapshot.pomodoro.progress,
                accentColor: mintColor,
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
