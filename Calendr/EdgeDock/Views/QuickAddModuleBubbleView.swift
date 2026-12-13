//
//  QuickAddModuleBubbleView.swift
//  Calendr
//
//  Created for Margin Edge Dock (Phase 3).
//  Public macOS APIs only.
//

import AppKit

// Prototype Quick Add surface retained for DEBUG previews only.
#if DEBUG

/// Compact non-activating Quick Add surface supporting Reminder / Event switching,
/// Today / Tomorrow quick date selection, inline submission, and opening the full editor.
final class QuickAddModuleBubbleView: EdgeDockFlippedView, NSTextFieldDelegate {

    var onFocusRequest: ((NSResponder) -> Void)?
    var onEscape: (() -> Void)?
    var onQuickCreateReminder: ((String, Date) -> Void)?
    var onQuickCreateEvent: ((String, Date) -> Void)?
    var onOpenFullEditor: ((CalendarEntityType, Date, String) -> Void)?
    var onOpenQuickCapture: (() -> Void)?

    private var referenceDate: Date = Date()
    private var calendar: Calendar = .current

    private let rootStack = NSStackView(.vertical)
    private let titleLabel = NSTextField(labelWithString: Strings.EdgeDock.QuickAdd.title)
    private let kindSwitch = NSSegmentedControl(labels: [Strings.EdgeDock.QuickAdd.reminder, Strings.EdgeDock.QuickAdd.event], trackingMode: .selectOne, target: nil, action: nil)
    private let separator = EdgeDockBubbleUI.makeSeparator()
    private let inputField = EdgeDockBubbleTextField()
    private let dateChipSwitch = NSSegmentedControl(labels: [Strings.Formatter.Date.today, Strings.EdgeDock.Tasks.tomorrow], trackingMode: .selectOne, target: nil, action: nil)
    private let addButton = EdgeDockBubbleUI.makePillButton(title: Strings.EdgeDock.QuickAdd.short, fontSize: 11.5, weight: .semibold)
    private let fullEditorButton = EdgeDockBubbleUI.makePillButton(title: Strings.EdgeDock.QuickAdd.openFullEditor, fontSize: 11, weight: .regular)
    private let quickCaptureButton = EdgeDockBubbleUI.makePillButton(title: Strings.Inbox.quickCapture, fontSize: 11, weight: .regular)

    var textInputResponder: NSResponder? { inputField }

    private var isReminderSelected: Bool {
        kindSwitch.selectedSegment == 0
    }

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

    func configure(referenceDate: Date = Date(), calendar: Calendar = .current) {
        self.referenceDate = referenceDate
        self.calendar = calendar
        applyAppearance()
        invalidateIntrinsicContentSize()
    }

    // MARK: - NSTextFieldDelegate

    func controlTextDidBeginEditing(_ obj: Notification) {
        onFocusRequest?(inputField)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            submitCurrentInput()
            return true
        }

        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            onEscape?()
            return true
        }

        return false
    }

    // MARK: - Setup

    private func setupView() {
        wantsLayer = true
        clipsToBounds = true
        setAccessibilityRole(.group)
        setAccessibilityLabel("Quick Add")
        setAccessibilityIdentifier("edgeDock.bubble.quickAdd")

        _ = rootStack
            .with(alignment: .leading)
            .with(distribution: .fill)
            .with(spacing: 10)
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

        kindSwitch.selectedSegment = 0
        kindSwitch.controlSize = .small
        kindSwitch.refusesFirstResponder = false
        kindSwitch.focusRingType = .default
        kindSwitch.target = self
        kindSwitch.action = #selector(handleKindChanged)
        kindSwitch.setAccessibilityLabel("Item type")
        kindSwitch.setAccessibilityHelp("Switch between Reminder and Event")
        kindSwitch.setAccessibilityIdentifier("edgeDock.quickAdd.kindSwitch")

        let headerRow = NSStackView(views: [titleLabel, NSView(), kindSwitch])
            .with(alignment: .centerY)

        inputField.delegate = self
        inputField.bezelStyle = .roundedBezel
        inputField.font = .systemFont(ofSize: 12)
        inputField.focusRingType = .default
        inputField.drawsBackground = true
        inputField.onMouseDownFocusRequest = { [weak self] responder in
            self?.onFocusRequest?(responder)
        }

        dateChipSwitch.selectedSegment = 0
        dateChipSwitch.controlSize = .small
        dateChipSwitch.refusesFirstResponder = false
        dateChipSwitch.focusRingType = .default
        dateChipSwitch.setAccessibilityLabel("Due date")
        dateChipSwitch.setAccessibilityHelp("Choose Today or Tomorrow")
        dateChipSwitch.setAccessibilityIdentifier("edgeDock.quickAdd.dateSwitch")

        addButton.target = self
        addButton.action = #selector(handleAdd)
        addButton.setAccessibilityIdentifier("edgeDock.quickAdd.addButton")

        let controlsRow = NSStackView(views: [dateChipSwitch, NSView(), addButton])
            .with(alignment: .centerY)

        fullEditorButton.isBordered = false
        fullEditorButton.target = self
        fullEditorButton.action = #selector(handleOpenFullEditor)
        fullEditorButton.setAccessibilityLabel("Open Full Editor")
        fullEditorButton.setAccessibilityIdentifier("edgeDock.quickAdd.fullEditorButton")

        quickCaptureButton.target = self
        quickCaptureButton.action = #selector(handleOpenQuickCapture)
        quickCaptureButton.setAccessibilityLabel(Strings.Inbox.quickCapture)
        quickCaptureButton.setAccessibilityIdentifier("edgeDock.quickAdd.quickCaptureButton")

        inputField.setAccessibilityIdentifier("edgeDock.quickAdd.inputField")
        inputField.setAccessibilityHelp("Type a title and press Return to create")
        kindSwitch.nextKeyView = inputField
        inputField.nextKeyView = dateChipSwitch
        dateChipSwitch.nextKeyView = addButton
        addButton.nextKeyView = fullEditorButton
        fullEditorButton.nextKeyView = quickCaptureButton
        quickCaptureButton.nextKeyView = kindSwitch
        let footerRow = NSStackView(views: [fullEditorButton, quickCaptureButton])
            .with(alignment: .centerY)

        rootStack.addArrangedSubview(headerRow)
        rootStack.addArrangedSubview(separator)
        rootStack.addArrangedSubview(inputField)
        rootStack.addArrangedSubview(controlsRow)
        rootStack.addArrangedSubview(footerRow)

        headerRow.width(equalTo: rootStack.widthAnchor, constant: -32)
        separator.width(equalTo: rootStack.widthAnchor, constant: -32)
        inputField.width(equalTo: rootStack.widthAnchor, constant: -32)
        controlsRow.width(equalTo: rootStack.widthAnchor, constant: -32)

        updatePlaceholder()
        applyAppearance()
    }

    private func updatePlaceholder() {
        inputField.placeholderString = isReminderSelected ? Strings.EdgeDock.QuickAdd.reminderPlaceholder : Strings.EdgeDock.QuickAdd.eventPlaceholder
        inputField.setAccessibilityLabel(isReminderSelected ? Strings.EdgeDock.QuickAdd.reminderPlaceholder : Strings.EdgeDock.QuickAdd.eventPlaceholder)
        addButton.setAccessibilityLabel(isReminderSelected ? Strings.EdgeDock.QuickAdd.reminder : Strings.EdgeDock.QuickAdd.event)
        applyAppearance()
    }

    private func targetDate() -> Date {
        let dayStart = calendar.startOfDay(for: referenceDate)
        if dateChipSwitch.selectedSegment == 1 {
            return calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart
        }
        return referenceDate
    }

    private func submitCurrentInput() {
        let trimmed = inputField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        inputField.stringValue = ""
        let date = targetDate()
        if isReminderSelected {
            onQuickCreateReminder?(trimmed, date)
        } else {
            onQuickCreateEvent?(trimmed, date)
        }
    }

    private func applyAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = EdgeDockTheme.isDark(effectiveAppearance)
            let primary = EdgeDockTheme.primaryTextColor(isDark: isDark)
            let muted = EdgeDockTheme.mutedTextColor(isDark: isDark)
            titleLabel.textColor = primary
            fullEditorButton.contentTintColor = muted
            EdgeDockBubbleUI.applySeparatorColor(separator, isDark: isDark)
            inputField.applyBubbleAppearance(isDark: isDark)
        }
    }

    // MARK: - Actions

    @objc private func handleKindChanged() {
        updatePlaceholder()
    }

    @objc private func handleAdd() {
        submitCurrentInput()
    }

    @objc private func handleOpenFullEditor() {
        let title = inputField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        onOpenFullEditor?(isReminderSelected ? .reminder : .event, targetDate(), title)
    }

    @objc private func handleOpenQuickCapture() {
        onOpenQuickCapture?()
    }
}

#endif
