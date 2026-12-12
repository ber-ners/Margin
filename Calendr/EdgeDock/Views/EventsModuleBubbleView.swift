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
    private var lastState: EdgeDockEventsState?
    private var highlightedEvent: EventModel?
    private var highlightedAccent: NSColor = .systemOrange
    private var listEvents: [EventModel] = []
    private var emptyLabel: NSTextField?
    private var eventRowTimeLabels: [NSTextField] = []
    private var eventRowTitleButtons: [(button: NSButton, title: String)] = []
    private var eventRowRevealButtons: [(button: NSButton, color: NSColor)] = []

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
    private let progressFill = EdgeDockFlippedView()
    private var progressFillWidthConstraint: NSLayoutConstraint?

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
        self.lastState = state
        self.hasCalendarAccess = hasCalendarAccess
        self.calendar = calendar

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
            rebuildEventList(state.todayEvents)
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
        progressTrack.translatesAutoresizingMaskIntoConstraints = false
        progressTrack.heightAnchor.constraint(equalToConstant: 3).isActive = true

        progressFill.wantsLayer = true
        progressFill.layer?.cornerRadius = 1.5
        progressFill.translatesAutoresizingMaskIntoConstraints = false
        progressTrack.addSubview(progressFill)
        let widthConstraint = progressFill.widthAnchor.constraint(equalTo: progressTrack.widthAnchor, multiplier: 0.001)
        progressFillWidthConstraint = widthConstraint
        NSLayoutConstraint.activate([
            progressFill.topAnchor.constraint(equalTo: progressTrack.topAnchor),
            progressFill.bottomAnchor.constraint(equalTo: progressTrack.bottomAnchor),
            progressFill.leadingAnchor.constraint(equalTo: progressTrack.leadingAnchor),
            widthConstraint
        ])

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
        let click = NSClickGestureRecognizer(target: self, action: #selector(handleUpNextClick))
        upNextCard.addGestureRecognizer(click)
    }

    private func updateProgress(_ progress: Double) {
        let clamped = max(0.001, min(1, progress))
        progressFillWidthConstraint?.isActive = false
        let updated = progressFill.widthAnchor.constraint(equalTo: progressTrack.widthAnchor, multiplier: CGFloat(clamped))
        updated.isActive = true
        progressFillWidthConstraint = updated
        progressFill.isHidden = progress <= 0
    }

    private func rebuildEventList(_ events: [EventModel]) {
        eventsStack.arrangedSubviews.forEach {
            eventsStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        listEvents = events
        emptyLabel = nil
        eventRowTimeLabels.removeAll()
        eventRowTitleButtons.removeAll()
        eventRowRevealButtons.removeAll()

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

        let timeLabel = NSTextField(labelWithString: formattedStartLabel(for: event))
        timeLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        timeLabel.textColor = .secondaryLabelColor
        timeLabel.setContentHuggingPriority(.required, for: .horizontal)

        let titleButton = CursorButton(cursor: .pointingHand)
        titleButton.title = event.title
        titleButton.isBordered = false
        titleButton.bezelStyle = .regularSquare
        titleButton.alignment = .left
        titleButton.lineBreakMode = .byTruncatingTail
        titleButton.font = .systemFont(ofSize: 12)
        titleButton.refusesFirstResponder = false
        titleButton.focusRingType = .default
        titleButton.tag = index
        titleButton.target = self
        titleButton.action = #selector(handleOpenEvent(_:))
        titleButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleButton.setAccessibilityLabel("\(event.title), \(formattedStartLabel(for: event))")
        titleButton.setAccessibilityHelp(Strings.Events.opensEventDetails)
        titleButton.setAccessibilityIdentifier("edgeDock.events.item.\(index)")

        let accent = event.calendar.color
        let revealButton = EdgeDockBubbleUI.makeSymbolButton(
            symbolName: "arrow.up.right",
            accessibilityDescription: "Show in Workspace",
            pointSize: 11.5,
            tintColor: accent
        )
        revealButton.tag = index
        revealButton.target = self
        revealButton.action = #selector(handleRevealEvent(_:))
        revealButton.setContentHuggingPriority(.required, for: .horizontal)
        revealButton.size(equalTo: 22)
        revealButton.wantsLayer = true
        revealButton.layer?.cornerRadius = 7
        revealButton.layer?.backgroundColor = accent.withAlphaComponent(0.16).cgColor
        revealButton.setAccessibilityLabel("Show \(event.title) in Workspace")
        revealButton.setAccessibilityHelp("Opens the main window and highlights this card")
        revealButton.setAccessibilityIdentifier("edgeDock.events.reveal.\(index)")

        let row = NSStackView(views: [dot, timeLabel, titleButton, NSView(), revealButton])
            .with(alignment: .centerY)
            .with(spacing: 6)
        eventRowTimeLabels.append(timeLabel)
        eventRowTitleButtons.append((button: titleButton, title: event.title))
        eventRowRevealButtons.append((button: revealButton, color: accent))
        return (row, [titleButton, revealButton])
    }

    private func formattedStartLabel(for event: EventModel) -> String {
        if event.isAllDay {
            return Strings.Event.allDay
        }
        let formatter = DateFormatter(template: "Hm", calendar: calendar)
        return formatter.string(from: event.start)
    }

    private func formattedTimeRange(for event: EventModel) -> String {
        if event.isAllDay {
            return Strings.Event.allDay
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
            for entry in eventRowTitleButtons {
                entry.button.attributedTitle = NSAttributedString(
                    string: entry.title,
                    attributes: [
                        .foregroundColor: primary,
                        .font: NSFont.systemFont(ofSize: 12)
                    ]
                )
            }
            for entry in eventRowRevealButtons {
                entry.button.contentTintColor = MarginTheme.readableAccent(entry.color, isDark: isDark)
                entry.button.layer?.backgroundColor = entry.color.withAlphaComponent(isDark ? 0.18 : 0.12).cgColor
            }
            EdgeDockBubbleUI.applySeparatorColor(separator, isDark: isDark)
            upNextBadge.textColor = highlightedAccent
            upNextCountdown.textColor = highlightedAccent
            upNextCard.layer?.backgroundColor = highlightedAccent.withAlphaComponent(isDark ? 0.18 : 0.12).cgColor
            progressTrack.layer?.backgroundColor = EdgeDockTheme.elevatedOverlayColor(
                isDark: isDark,
                alpha: isDark ? 0.14 : 0.10
            ).cgColor
            progressFill.layer?.backgroundColor = highlightedAccent.cgColor
        }
    }

    // MARK: - Actions

    @objc private func handleGrantAccess() {
        onOpenPrivacySettings?(.event)
    }

    @objc private func handleUpNextClick() {
        guard let highlightedEvent else { return }
        onOpenEvent?(highlightedEvent)
    }

    @objc private func handleOpenEvent(_ sender: NSButton) {
        guard listEvents.indices.contains(sender.tag) else { return }
        onOpenEvent?(listEvents[sender.tag])
    }

    @objc private func handleRevealEvent(_ sender: NSButton) {
        guard listEvents.indices.contains(sender.tag) else { return }
        onRevealEvent?(listEvents[sender.tag])
    }
}

private final class UpNextCardView: EdgeDockFlippedView {

    var onPress: (() -> Void)?

    override var acceptsFirstResponder: Bool { true }

    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10).fill()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 49 || event.keyCode == 36 || event.keyCode == 76
            || event.charactersIgnoringModifiers == " "
            || event.charactersIgnoringModifiers == "\r" {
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
