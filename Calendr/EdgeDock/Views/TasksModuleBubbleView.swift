//
//  TasksModuleBubbleView.swift
//  Calendr
//
//  Created for Margin Edge Dock (Phase 3).
//  Public macOS APIs only.
//

import AppKit

/// Bubble view for `.tasks` displaying today's progress, grouped reminders
/// (Overdue, Today, Undated), completion toggles, quick reschedule, and inline quick-add.
final class TasksModuleBubbleView: EdgeDockFlippedView, NSTextFieldDelegate {

    var onFocusRequest: ((NSResponder) -> Void)?
    var onEscape: (() -> Void)?
    var onToggleReminder: ((String, Bool) -> Void)?
    var onRescheduleReminder: ((String, Date, Bool) -> Void)?
    var onQuickCreateReminder: ((String) -> Void)?
    var onEditItem: ((EventModel) -> Void)?
    var onOpenPrivacySettings: ((CalendarEntityType) -> Void)?

    private var hasReminderAccess = true
    private var state: EdgeDockTasksState?
    private var referenceDate: Date = Date()
    private var calendar: Calendar = .current
    private var rowItems: [EventModel] = []
    private var emptyLabel: NSTextField?
    private var mutedSectionHeaders: [NSTextField] = []
    private var rowTitleEntries: [(label: NSTextField, title: String, isCompleted: Bool)] = []
    private var rowActionButtons: [NSButton] = []

    private let rootStack = NSStackView(.vertical)
    private let titleLabel = NSTextField(labelWithString: Strings.EdgeDock.Tasks.title)
    private let progressBadge = EdgeDockBubbleUI.makeHeaderBadge(text: "0/0")
    private let progressTrack = EdgeDockFlippedView()
    private let progressFill = EdgeDockFlippedView()
    private var progressFillWidthConstraint: NSLayoutConstraint?
    private let separator = EdgeDockBubbleUI.makeSeparator()

    /// Informational only: local tasks work without Reminders access, so this card
    /// never blocks quick capture or the rest of the module.
    private lazy var permissionCard = EdgeDockBubbleUI.makePermissionCard(
        symbolName: "checklist",
        message: Strings.EdgeDock.Tasks.accessMessage,
        buttonTitle: Strings.AccessRequired.openSettings,
        accentColor: .systemBlue,
        target: self,
        action: #selector(handleGrantAccess)
    )

    private let listDocumentView = EdgeDockFlippedView()
    private let sectionsStack = NSStackView(.vertical)
    private lazy var scrollContainer = EdgeDockBubbleUI.makeScrollContainer(documentView: listDocumentView, maxHeight: 220)
    private let quickAddField = EdgeDockBubbleTextField()

    /// Quick capture is local-first, so the input stays focusable even when system
    /// Reminders access is unavailable.
    var textInputResponder: NSResponder? {
        quickAddField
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

    func configure(
        with state: EdgeDockTasksState,
        hasReminderAccess: Bool,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) {
        if self.state == state && self.hasReminderAccess == hasReminderAccess && self.calendar == calendar {
            self.referenceDate = referenceDate
            applyAppearance()
            return
        }
        self.state = state
        self.hasReminderAccess = hasReminderAccess
        self.referenceDate = referenceDate
        self.calendar = calendar

        progressBadge.stringValue = "\(state.doneTodayCount)/\(state.totalTodayCount)"
        progressBadge.setAccessibilityLabel("Today's progress")
        progressBadge.setAccessibilityValue("\(state.doneTodayCount) of \(state.totalTodayCount) completed")

        permissionCard.isHidden = hasReminderAccess
        progressTrack.isHidden = !hasReminderAccess
        scrollContainer.scrollView.isHidden = !hasReminderAccess
        // Local capture remains available in all access states.
        quickAddField.isHidden = false

        if hasReminderAccess {
            rebuildSections(for: state)
            updateProgressBar(state.progress)
        }

        applyAppearance()
        invalidateIntrinsicContentSize()
    }

    // MARK: - NSTextFieldDelegate

    func controlTextDidBeginEditing(_ obj: Notification) {
        onFocusRequest?(quickAddField)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            let trimmed = quickAddField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return true }
            quickAddField.stringValue = ""
            onQuickCreateReminder?(trimmed)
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
        setAccessibilityLabel("Tasks")
        setAccessibilityIdentifier("edgeDock.bubble.tasks")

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
        let headerRow = NSStackView(views: [titleLabel, NSView(), progressBadge])
            .with(alignment: .centerY)

        progressTrack.wantsLayer = true
        progressTrack.layer?.cornerRadius = 2
        progressTrack.translatesAutoresizingMaskIntoConstraints = false
        progressTrack.heightAnchor.constraint(equalToConstant: 4).isActive = true

        progressFill.wantsLayer = true
        progressFill.layer?.cornerRadius = 2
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

        _ = sectionsStack
            .with(alignment: .leading)
            .with(distribution: .fill)
            .with(spacing: 8)

        listDocumentView.translatesAutoresizingMaskIntoConstraints = false
        listDocumentView.addSubview(sectionsStack)
        sectionsStack.edges(equalTo: listDocumentView)

        quickAddField.delegate = self
        quickAddField.bezelStyle = .roundedBezel
        quickAddField.font = .systemFont(ofSize: 12)
        quickAddField.focusRingType = .default
        quickAddField.drawsBackground = true
        quickAddField.placeholderString = Strings.EdgeDock.Tasks.addPlaceholder
        quickAddField.setAccessibilityLabel("Add reminder for today")
        quickAddField.setAccessibilityHelp("Type a reminder title and press Return to create")
        quickAddField.setAccessibilityIdentifier("edgeDock.tasks.quickAddField")
        quickAddField.onMouseDownFocusRequest = { [weak self] responder in
            self?.onFocusRequest?(responder)
        }

        rootStack.addArrangedSubview(headerRow)
        rootStack.addArrangedSubview(progressTrack)
        rootStack.addArrangedSubview(separator)
        rootStack.addArrangedSubview(permissionCard)
        rootStack.addArrangedSubview(scrollContainer.scrollView)
        rootStack.addArrangedSubview(quickAddField)

        headerRow.width(equalTo: rootStack.widthAnchor, constant: -32)
        progressTrack.width(equalTo: rootStack.widthAnchor, constant: -32)
        separator.width(equalTo: rootStack.widthAnchor, constant: -32)
        permissionCard.width(equalTo: rootStack.widthAnchor, constant: -32)
        scrollContainer.scrollView.width(equalTo: rootStack.widthAnchor, constant: -32)
        listDocumentView.width(equalTo: scrollContainer.scrollView.widthAnchor)
        quickAddField.width(equalTo: rootStack.widthAnchor, constant: -32)
    }

    private func updateProgressBar(_ progress: Double) {
        let clamped = max(0.001, min(1, progress))
        progressFillWidthConstraint?.isActive = false
        let updated = progressFill.widthAnchor.constraint(equalTo: progressTrack.widthAnchor, multiplier: CGFloat(clamped))
        updated.isActive = true
        progressFillWidthConstraint = updated
        progressFill.isHidden = progress <= 0
    }

    private func rebuildSections(for state: EdgeDockTasksState) {
        sectionsStack.arrangedSubviews.forEach {
            sectionsStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        rowItems.removeAll()
        emptyLabel = nil
        mutedSectionHeaders.removeAll()
        rowTitleEntries.removeAll()
        rowActionButtons.removeAll()

        if !state.overdueReminders.isEmpty {
            addSection(title: Strings.Reminder.Status.overdue, titleColor: .systemRed, isOverdue: true, items: state.overdueReminders)
        }
        if !state.todayReminders.isEmpty {
            addSection(title: Strings.Formatter.Date.today, titleColor: .secondaryLabelColor, isOverdue: false, items: state.todayReminders)
        }
        if let undated = state.undatedReminders, !undated.isEmpty {
            addSection(title: Strings.EdgeDock.Tasks.undated, titleColor: .secondaryLabelColor, isOverdue: false, items: undated)
        }

        if rowItems.isEmpty {
            let emptyLabel = NSTextField(labelWithString: Strings.EdgeDock.Tasks.noRemindersToday)
            emptyLabel.font = .systemFont(ofSize: 12)
            emptyLabel.alignment = .center
            sectionsStack.addArrangedSubview(emptyLabel)
            emptyLabel.width(equalTo: sectionsStack.widthAnchor)
            self.emptyLabel = emptyLabel
            scrollContainer.heightConstraint.constant = 32
        } else {
            sectionsStack.layoutSubtreeIfNeeded()
            let contentHeight = ceil(sectionsStack.fittingSize.height)
            scrollContainer.heightConstraint.constant = min(max(contentHeight, 28), 220)
        }
    }

    private func addSection(title: String, titleColor: NSColor, isOverdue: Bool, items: [EventModel]) {
        let header = NSTextField(labelWithString: title.uppercased())
        header.font = .systemFont(ofSize: 10, weight: .semibold)
        header.textColor = titleColor
        if !isOverdue {
            mutedSectionHeaders.append(header)
        }
        sectionsStack.addArrangedSubview(header)

        for item in items {
            let row = makeReminderRow(for: item)
            sectionsStack.addArrangedSubview(row)
            row.width(equalTo: sectionsStack.widthAnchor)
        }
    }

    private func makeReminderRow(for item: EventModel) -> NSView {
        let index = rowItems.count
        rowItems.append(item)

        let isCompleted = item.type == .reminder(completed: true)
        let checkbox = EdgeDockBubbleUI.makeSymbolButton(
            symbolName: isCompleted ? "checkmark.circle.fill" : "circle",
            accessibilityDescription: isCompleted ? "Mark Incomplete" : "Complete",
            pointSize: 13.5,
            weight: .medium,
            tintColor: isCompleted ? item.calendar.color : .secondaryLabelColor
        )
        checkbox.tag = index
        checkbox.target = self
        checkbox.action = #selector(handleToggle(_:))
        checkbox.setContentHuggingPriority(.required, for: .horizontal)
        checkbox.setAccessibilityLabel(isCompleted ? "Mark \(item.title) incomplete" : "Complete \(item.title)")
        checkbox.setAccessibilityValue(isCompleted ? "Completed" : "Incomplete")
        checkbox.setAccessibilityIdentifier("edgeDock.tasks.checkbox.\(index)")

        let title = NSTextField(wrappingLabelWithString: item.title)
        title.font = .systemFont(ofSize: 12)
        title.textColor = isCompleted ? .tertiaryLabelColor : .labelColor
        title.lineBreakMode = .byTruncatingTail
        title.maximumNumberOfLines = 2
        if isCompleted {
            title.attributedStringValue = NSAttributedString(
                string: item.title,
                attributes: [
                    .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                    .foregroundColor: NSColor.tertiaryLabelColor,
                    .font: NSFont.systemFont(ofSize: 12)
                ]
            )
        }

        let rescheduleButton = EdgeDockBubbleUI.makeSymbolButton(
            symbolName: "calendar.badge.clock",
            accessibilityDescription: "Reschedule",
            pointSize: 11.5
        )
        rescheduleButton.tag = index
        rescheduleButton.target = self
        rescheduleButton.action = #selector(handleRescheduleMenu(_:))
        rescheduleButton.setContentHuggingPriority(.required, for: .horizontal)
        rescheduleButton.setAccessibilityLabel("Reschedule \(item.title)")
        rescheduleButton.setAccessibilityHelp("Choose Today or Tomorrow")
        rescheduleButton.setAccessibilityIdentifier("edgeDock.tasks.reschedule.\(index)")

        let editButton = EdgeDockBubbleUI.makeSymbolButton(
            symbolName: "pencil",
            accessibilityDescription: "Edit",
            pointSize: 11.5
        )
        editButton.tag = index
        editButton.target = self
        editButton.action = #selector(handleEdit(_:))
        editButton.setContentHuggingPriority(.required, for: .horizontal)
        editButton.setAccessibilityLabel("Edit \(item.title)")
        editButton.setAccessibilityIdentifier("edgeDock.tasks.edit.\(index)")

        let row = NSStackView(views: [checkbox, title, rescheduleButton, editButton])
            .with(alignment: .centerY)
            .with(spacing: 6)

        rowTitleEntries.append((label: title, title: item.title, isCompleted: isCompleted))
        rowActionButtons.append(contentsOf: [rescheduleButton, editButton])
        if !isCompleted {
            rowActionButtons.append(checkbox)
        }
        return row
    }

    private func applyAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = EdgeDockTheme.isDark(effectiveAppearance)
            let primary = EdgeDockTheme.primaryTextColor(isDark: isDark)
            let muted = EdgeDockTheme.mutedTextColor(isDark: isDark)
            let subtle = EdgeDockTheme.subtleTextColor(isDark: isDark)
            titleLabel.textColor = primary
            progressBadge.textColor = muted
            emptyLabel?.textColor = muted
            for header in mutedSectionHeaders {
                header.textColor = muted
            }
            for entry in rowTitleEntries {
                if entry.isCompleted {
                    entry.label.attributedStringValue = NSAttributedString(
                        string: entry.title,
                        attributes: [
                            .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                            .foregroundColor: subtle,
                            .font: NSFont.systemFont(ofSize: 12)
                        ]
                    )
                } else {
                    entry.label.textColor = primary
                }
            }
            for button in rowActionButtons {
                button.contentTintColor = muted
            }
            EdgeDockBubbleUI.applySeparatorColor(separator, isDark: isDark)
            progressTrack.layer?.backgroundColor = EdgeDockTheme.elevatedOverlayColor(
                isDark: isDark,
                alpha: isDark ? 0.14 : 0.10
            ).cgColor
            progressFill.layer?.backgroundColor = NSColor.systemBlue.cgColor
            quickAddField.applyBubbleAppearance(isDark: isDark)
        }
    }

    // MARK: - Actions

    @objc private func handleGrantAccess() {
        onOpenPrivacySettings?(.reminder)
    }

    @objc private func handleToggle(_ sender: NSButton) {
        guard rowItems.indices.contains(sender.tag) else { return }
        let item = rowItems[sender.tag]
        let isCompleted = item.type == .reminder(completed: true)
        onToggleReminder?(item.id, !isCompleted)
    }

    @objc private func handleEdit(_ sender: NSButton) {
        guard rowItems.indices.contains(sender.tag) else { return }
        onEditItem?(rowItems[sender.tag])
    }

    @objc private func handleRescheduleMenu(_ sender: NSButton) {
        guard rowItems.indices.contains(sender.tag) else { return }
        let index = sender.tag
        let menu = NSMenu()

        let todayItem = NSMenuItem(title: Strings.Formatter.Date.today, action: #selector(handleRescheduleToday(_:)), keyEquivalent: "")
        todayItem.target = self
        todayItem.tag = index
        menu.addItem(todayItem)

        let tomorrowItem = NSMenuItem(title: Strings.EdgeDock.Tasks.tomorrow, action: #selector(handleRescheduleTomorrow(_:)), keyEquivalent: "")
        tomorrowItem.target = self
        tomorrowItem.tag = index
        menu.addItem(tomorrowItem)

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height), in: sender)
    }

    @objc private func handleRescheduleToday(_ sender: NSMenuItem) {
        guard rowItems.indices.contains(sender.tag) else { return }
        let target = calendar.startOfDay(for: referenceDate)
        onRescheduleReminder?(rowItems[sender.tag].id, target, true)
    }

    @objc private func handleRescheduleTomorrow(_ sender: NSMenuItem) {
        guard rowItems.indices.contains(sender.tag) else { return }
        let todayStart = calendar.startOfDay(for: referenceDate)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: todayStart) ?? todayStart
        onRescheduleReminder?(rowItems[sender.tag].id, tomorrow, true)
    }
}
