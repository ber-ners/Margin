//
//  EventsModuleBubbleView.swift
//  Calendr
//
//  Created for Margin Edge Dock (Phase 3).
//  Public macOS APIs only.
//

import AppKit

/// Bubble view for `.events` displaying a highlighted in-progress / "Up Next" card
/// and a scrollable list of today's events.
final class EventsModuleBubbleView: EdgeDockFlippedView {

    var onOpenEvent: ((EventModel) -> Void)?
    var onRevealEvent: ((EventModel) -> Void)?
    var onEditItem: ((EventModel) -> Void)?
    var onOpenPrivacySettings: ((CalendarEntityType) -> Void)?

    private var hasCalendarAccess = true
    private var calendar: Calendar = .current
    private var formatterCalendar: Calendar?
    private var startLabelFormatter: DateFormatter?
    private var timeRangeFormatter: DateIntervalFormatter?
    private var lastState: EdgeDockEventsState?
    private var hasBuiltList = false
    private var highlightedEvent: EventModel?
    private var highlightedAccent: NSColor = .systemOrange
    private var listEvents: [EventModel] = []
    private var emptyLabel: NSTextField?
    private var eventRowTimeLabels: [NSTextField] = []
    private var eventRowTitleLabels: [NSTextField] = []
    private var eventRows: [EventRowView] = []

    private let rootStack = NSStackView(.vertical)
    private let titleLabel = NSTextField(labelWithString: Strings.Settings.events)
    private let countBadge = EdgeDockBubbleUI.makeHeaderBadge(text: "0")
    private let separator = EdgeDockBubbleUI.makeSeparator()

    /// Informational only: local data needs no system permission, so this card never
    /// replaces or disables the module — it just offers to include system events.
    private lazy var permissionCard = EdgeDockBubbleUI.makePermissionCard(
        symbolName: "calendar.badge.exclamationmark",
        message: Strings.EdgeDock.Events.accessMessage,
        buttonTitle: Strings.AccessRequired.openSettings,
        accentColor: .systemOrange,
        target: self,
        action: #selector(handleGrantAccess)
    )

    private let upNextCard = UpNextCardView()
    private let upNextBadge = NSTextField(labelWithString: Strings.Events.upNext)
    private let upNextCountdown = NSTextField(labelWithString: "")
    private let upNextTitle = NSTextField(wrappingLabelWithString: "")
    private let upNextTime = NSTextField(labelWithString: "")
    private let progressTrack = EdgeDockFlippedView()
    private let progressFill = EdgeDockProgressLineView()

    private let listDocumentView = EdgeDockFlippedView()
    private let eventsStack = NSStackView(.vertical)
    private lazy var scrollContainer = EdgeDockBubbleUI.makeScrollContainer(documentView: listDocumentView, maxHeight: 220)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupView()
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
        with state: EdgeDockEventsState,
        hasCalendarAccess: Bool,
        calendar: Calendar = .current
    ) {
        if lastState == state && self.hasCalendarAccess == hasCalendarAccess && self.calendar == calendar {
            applyAppearance()
            return
        }
        let calendarChanged = self.calendar != calendar
        self.lastState = state
        self.hasCalendarAccess = hasCalendarAccess
        self.calendar = calendar
        let previousUpNextHidden = upNextCard.isHidden

        countBadge.stringValue = state.remainingTodayCount > 0
            ? Strings.Events.remainingCount(state.remainingTodayCount)
            : Strings.Events.free
        countBadge.setAccessibilityLabel(Strings.Events.remainingEvents)
        countBadge.setAccessibilityValue(countBadge.stringValue)

        permissionCard.isHidden = hasCalendarAccess
        scrollContainer.scrollView.isHidden = !hasCalendarAccess

        if hasCalendarAccess {
            let displayed = state.currentEvent ?? state.nextEvent
            highlightedEvent = displayed
            highlightedAccent = displayed?.calendar.color ?? .systemOrange

            if let displayed {
                upNextCard.isHidden = false
                upNextBadge.stringValue = state.currentEvent != nil
                    ? Strings.EdgeDock.Events.inProgress
                    : Strings.Events.upNext
                upNextTitle.stringValue = displayed.title
                upNextTime.stringValue = formattedTimeRange(for: displayed)

                let countdown = state.currentEvent != nil
                    ? state.currentEventRemainingText
                    : state.nextEventCountdownText
                upNextCountdown.stringValue = countdown ?? ""
                upNextCountdown.isHidden = countdown == nil

                let isInProgress = state.currentEvent != nil
                progressTrack.isHidden = !isInProgress
                if isInProgress {
                    updateProgress(state.currentEventProgress ?? 0)
                }

                let countdownSuffix = countdown.map { ", \($0)" } ?? ""
                upNextCard.setAccessibilityElement(true)
                upNextCard.setAccessibilityRole(.button)
                if isInProgress {
                    upNextCard.setAccessibilityLabel("\(Strings.EdgeDock.Events.inProgress), \(displayed.title)")
                } else {
                    upNextCard.setAccessibilityLabel(Strings.Events.upNextLabel(displayed.title))
                }
                upNextCard.setAccessibilityValue("\(upNextTime.stringValue)\(countdownSuffix)")
                upNextCard.setAccessibilityHelp(Strings.Events.opensEventDetails)
                upNextCard.setAccessibilityIdentifier("edgeDock.events.upNext")
            } else {
                upNextCard.isHidden = true
                progressTrack.isHidden = true
            }
            let listNeedsRebuild = !hasBuiltList || calendarChanged || listEvents != state.todayEvents || previousUpNextHidden != upNextCard.isHidden
            if listNeedsRebuild {
                rebuildEventList(state.todayEvents)
            }
        } else {
            upNextCard.isHidden = true
            progressTrack.isHidden = true
        }

        applyAppearance()
        invalidateIntrinsicContentSize()
    }

    // MARK: - Setup

    private func setupView() {
        wantsLayer = true
        clipsToBounds = true
        setAccessibilityRole(.group)
        setAccessibilityLabel(Strings.Settings.events)
        setAccessibilityIdentifier("edgeDock.bubble.events")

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

        titleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        titleLabel.textColor = .labelColor
        let headerRow = NSStackView(views: [titleLabel, NSView(), countBadge])
            .with(alignment: .centerY)

        setupUpNextCard()

        _ = eventsStack
            .with(alignment: .leading)
            .with(distribution: .fill)
            .with(spacing: 6)

        listDocumentView.translatesAutoresizingMaskIntoConstraints = false
        listDocumentView.addSubview(eventsStack)
        eventsStack.edges(equalTo: listDocumentView)

        rootStack.addArrangedSubview(headerRow)
        rootStack.addArrangedSubview(separator)
        rootStack.addArrangedSubview(permissionCard)
        rootStack.addArrangedSubview(upNextCard)
        rootStack.addArrangedSubview(scrollContainer.scrollView)

        headerRow.width(equalTo: rootStack.widthAnchor, constant: -32)
        separator.width(equalTo: rootStack.widthAnchor, constant: -32)
        permissionCard.width(equalTo: rootStack.widthAnchor, constant: -32)
        upNextCard.width(equalTo: rootStack.widthAnchor, constant: -32)
        scrollContainer.scrollView.width(equalTo: rootStack.widthAnchor, constant: -32)
        listDocumentView.width(equalTo: scrollContainer.scrollView.widthAnchor)
    }

    private func setupUpNextCard() {
        upNextCard.wantsLayer = true
        upNextCard.layer?.cornerRadius = 10

        upNextBadge.font = .systemFont(ofSize: 9.5, weight: .bold)
        upNextBadge.textColor = .systemOrange

        upNextCountdown.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
        upNextCountdown.textColor = .systemOrange
        upNextCountdown.alignment = .right
        upNextCountdown.setContentHuggingPriority(.required, for: .horizontal)

        let topRow = NSStackView(views: [upNextBadge, NSView(), upNextCountdown])
            .with(alignment: .centerY)

        upNextTitle.font = .systemFont(ofSize: 12.5, weight: .semibold)
        upNextTitle.textColor = .labelColor
        upNextTitle.maximumNumberOfLines = 2

        upNextTime.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        upNextTime.textColor = .secondaryLabelColor

        progressTrack.wantsLayer = true
        progressTrack.layer?.cornerRadius = 1.5
        progressTrack.layer?.masksToBounds = true
        progressTrack.translatesAutoresizingMaskIntoConstraints = false
        progressTrack.heightAnchor.constraint(equalToConstant: 3).isActive = true

        progressFill.translatesAutoresizingMaskIntoConstraints = false
        progressTrack.addSubview(progressFill)
        progressFill.edges(equalTo: progressTrack)

        let cardStack = NSStackView(views: [topRow, progressTrack, upNextTitle, upNextTime])
            .with(orientation: .vertical)
            .with(alignment: .leading)
            .with(spacing: 3)
            .with(insets: NSEdgeInsets(top: 9, left: 10, bottom: 9, right: 10))

        upNextCard.addSubview(cardStack)
        cardStack.edges(equalTo: upNextCard)
        topRow.width(equalTo: cardStack.widthAnchor, constant: -20)
        progressTrack.width(equalTo: cardStack.widthAnchor, constant: -20)

        upNextCard.onPress = { [weak self] in
            self?.handleUpNextClick()
        }
    }

    private func updateProgress(_ progress: Double) {
        progressFill.update(progress: progress, color: highlightedAccent)
    }

    private func rebuildEventList(_ events: [EventModel]) {
        eventsStack.arrangedSubviews.forEach {
            eventsStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        listEvents = events
        hasBuiltList = true
        emptyLabel = nil
        eventRowTimeLabels.removeAll()
        eventRowTitleLabels.removeAll()
        eventRows.removeAll()

        if events.isEmpty {
            let emptyLabel = NSTextField(labelWithString: Strings.Events.noEventsRemainingToday)
            emptyLabel.font = .systemFont(ofSize: 12)
            emptyLabel.alignment = .center
            eventsStack.addArrangedSubview(emptyLabel)
            emptyLabel.width(equalTo: eventsStack.widthAnchor)
            self.emptyLabel = emptyLabel
            scrollContainer.heightConstraint.constant = 32
            upNextCard.nextKeyView = nil
            return
        }

        var keyViews: [NSView] = upNextCard.isHidden ? [] : [upNextCard]
        for (index, event) in events.enumerated() {
            let (row, rowKeyViews) = makeEventRow(event: event, index: index)
            eventsStack.addArrangedSubview(row)
            row.width(equalTo: eventsStack.widthAnchor)
            keyViews.append(contentsOf: rowKeyViews)
        }

        for index in 0..<keyViews.count {
            keyViews[index].nextKeyView = keyViews[(index + 1) % keyViews.count]
        }

        eventsStack.layoutSubtreeIfNeeded()
        let contentHeight = ceil(eventsStack.fittingSize.height)
        scrollContainer.heightConstraint.constant = min(max(contentHeight, 28), 220)
    }

    private func makeEventRow(event: EventModel, index: Int) -> (view: NSView, keyViews: [NSView]) {
        let dot = EdgeDockFlippedView()
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 4
        dot.layer?.backgroundColor = event.calendar.color.cgColor
        dot.size(equalTo: CGSize(width: 8, height: 8))

        let startText = formattedStartLabel(for: event)
        let timeLabel = NSTextField(labelWithString: startText)
        timeLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        timeLabel.textColor = .secondaryLabelColor
        timeLabel.setContentHuggingPriority(.required, for: .horizontal)

        let titleLabel = NSTextField(labelWithString: event.title)
        titleLabel.font = .systemFont(ofSize: 12)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let row = EventRowView(frame: .zero)
        [dot, timeLabel, titleLabel].forEach { row.addArrangedSubview($0) }
        row.accentColor = event.calendar.color
        row.onReveal = { [weak self] in self?.onRevealEvent?(event) }
        row.setAccessibilityRole(.button)
        row.setAccessibilityLabel("\(event.title), \(startText)")
        row.setAccessibilityHelp(Strings.edgeDockEventsRevealHelp)
        row.setAccessibilityIdentifier("edgeDock.events.item.\(index)")

        eventRowTimeLabels.append(timeLabel)
        eventRowTitleLabels.append(titleLabel)
        eventRows.append(row)
        return (row, [row])
    }

    private func ensureFormatters() {
        guard formatterCalendar != calendar else { return }
        formatterCalendar = calendar
        startLabelFormatter = DateFormatter(template: "Hm", calendar: calendar)
        let interval = DateIntervalFormatter()
        interval.calendar = calendar
        interval.dateStyle = .none
        interval.timeStyle = .short
        timeRangeFormatter = interval
    }

    private func formattedStartLabel(for event: EventModel) -> String {
        if event.isAllDay {
            return Strings.Event.allDay
        }
        ensureFormatters()
        return (startLabelFormatter ?? DateFormatter(template: "Hm", calendar: calendar)).string(from: event.start)
    }

    private func formattedTimeRange(for event: EventModel) -> String {
        if event.isAllDay {
            return Strings.Event.allDay
        }
        ensureFormatters()
        if let timeRangeFormatter {
            return timeRangeFormatter.string(from: event.start, to: event.end)
        }
        let formatter = DateIntervalFormatter()
        formatter.calendar = calendar
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: event.start, to: event.end)
    }

    private func applyAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = EdgeDockTheme.isDark(effectiveAppearance)
            let primary = EdgeDockTheme.primaryTextColor(isDark: isDark)
            let muted = EdgeDockTheme.mutedTextColor(isDark: isDark)
            titleLabel.textColor = primary
            countBadge.textColor = muted
            upNextTitle.textColor = primary
            upNextTime.textColor = muted
            emptyLabel?.textColor = muted
            for label in eventRowTimeLabels {
                label.textColor = muted
            }
            for label in eventRowTitleLabels {
                label.attributedStringValue = NSAttributedString(
                    string: label.stringValue,
                    attributes: [
                        .foregroundColor: primary,
                        .font: NSFont.systemFont(ofSize: 12)
                    ]
                )
            }
            for row in eventRows {
                row.applyAppearance(isDark: isDark)
            }
            EdgeDockBubbleUI.applySeparatorColor(separator, isDark: isDark)
            upNextBadge.textColor = highlightedAccent
            upNextCountdown.textColor = highlightedAccent
            upNextCard.applyAppearance(isDark: isDark, accentColor: highlightedAccent)
            progressTrack.layer?.backgroundColor = EdgeDockTheme.elevatedOverlayColor(
                isDark: isDark,
                alpha: isDark ? 0.14 : 0.10
            ).cgColor
            progressFill.refreshColor(highlightedAccent)
        }
    }

    // MARK: - Actions

    @objc private func handleGrantAccess() {
        onOpenPrivacySettings?(.event)
    }

    private func handleUpNextClick() {
        guard let highlightedEvent else { return }
        if let onRevealEvent {
            onRevealEvent(highlightedEvent)
        } else {
            onOpenEvent?(highlightedEvent)
        }
    }
}

private func replaceHoverTrackingArea(
    in view: NSView,
    existing: inout NSTrackingArea?,
    trackMouseMoved: Bool = false
) {
    if let existing {
        view.removeTrackingArea(existing)
    }
    var options: NSTrackingArea.Options = [.mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect]
    if trackMouseMoved {
        options.insert(.mouseMoved)
    }
    let area = NSTrackingArea(
        rect: view.bounds,
        options: options,
        owner: view,
        userInfo: nil
    )
    view.addTrackingArea(area)
    existing = area
}

private func isActivationKey(_ event: NSEvent) -> Bool {
    event.keyCode == 49 || event.keyCode == 36 || event.keyCode == 76
        || event.charactersIgnoringModifiers == " "
        || event.charactersIgnoringModifiers == "\r"
}

private final class EventRowView: NSStackView {

    var onReveal: (() -> Void)?
    var accentColor: NSColor = .systemBlue

    private var trackingArea: NSTrackingArea?
    private var isDark = false
    private var isHovering = false {
        didSet { applyHighlight() }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        orientation = .horizontal
        alignment = .centerY
        spacing = 6

        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func applyAppearance(isDark: Bool) {
        self.isDark = isDark
        applyHighlight()
    }

    private func applyHighlight() {
        layer?.backgroundColor = isHovering
            ? accentColor.withAlphaComponent(isDark ? 0.22 : 0.14).cgColor
            : NSColor.clear.cgColor
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        replaceHoverTrackingArea(in: self, existing: &trackingArea)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil, isHovering {
            isHovering = false
            NSCursor.arrow.set()
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.pointingHand.set()
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        isHovering = true
        NSCursor.pointingHand.set()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        isHovering = false
        NSCursor.arrow.set()
    }

    override func mouseDown(with event: NSEvent) {
        isHovering = false
        NSCursor.arrow.set()
        onReveal?()
    }

    override var acceptsFirstResponder: Bool { true }

    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
    }

    override func keyDown(with event: NSEvent) {
        if isActivationKey(event) {
            onReveal?()
            return
        }
        super.keyDown(with: event)
    }

    override func accessibilityPerformPress() -> Bool {
        onReveal?()
        return true
    }
}

private final class UpNextCardView: EdgeDockFlippedView {

    var onPress: (() -> Void)?

    private var trackingArea: NSTrackingArea?
    private var isDark = false
    private var accentColor: NSColor = .systemOrange
    private lazy var hoverTiltLight = HoverTiltLightController(view: self, cornerRadius: 10)
    private var isHovering = false {
        didSet { applyHighlight() }
    }

    override func layout() {
        super.layout()
        hoverTiltLight.updateLayout()
    }

    func applyAppearance(isDark: Bool, accentColor: NSColor) {
        self.isDark = isDark
        self.accentColor = accentColor
        hoverTiltLight.updateAppearance(isDark: isDark)
        applyHighlight()
    }

    private func applyHighlight() {
        layer?.backgroundColor = accentColor.withAlphaComponent(
            isHovering ? (isDark ? 0.26 : 0.18) : (isDark ? 0.18 : 0.12)
        ).cgColor
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        replaceHoverTrackingArea(in: self, existing: &trackingArea, trackMouseMoved: true)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            hoverTiltLight.reset(animated: false)
            if isHovering {
                isHovering = false
                NSCursor.arrow.set()
            }
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.pointingHand.set()
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        isHovering = true
        hoverTiltLight.updateHover(locationInWindow: event.locationInWindow)
        NSCursor.pointingHand.set()
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        if isHovering {
            hoverTiltLight.updateHover(locationInWindow: event.locationInWindow)
        }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        isHovering = false
        hoverTiltLight.reset(animated: true)
        NSCursor.arrow.set()
    }

    override func mouseDown(with event: NSEvent) {
        isHovering = false
        hoverTiltLight.reset(animated: false)
        NSCursor.arrow.set()
        onPress?()
    }

    override var acceptsFirstResponder: Bool { true }

    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10).fill()
    }

    override func keyDown(with event: NSEvent) {
        if isActivationKey(event) {
            onPress?()
            return
        }
        super.keyDown(with: event)
    }

    override func accessibilityPerformPress() -> Bool {
        onPress?()
        return true
    }
}
