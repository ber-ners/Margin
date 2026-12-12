//
//  TasksModuleBubbleView.swift
//  Calendr
//
//  Created for Margin Edge Dock (Phase 3).
//  Public macOS APIs only.
//

import AppKit

/// Bubble view for the unified "Tasks & Ideas" module: top quick capture, today's
/// scheduled items, and unscheduled notes with inline editing and row intents.
final class TasksModuleBubbleView: EdgeDockFlippedView, NSTextFieldDelegate {

    var onFocusRequest: ((NSResponder) -> Void)?
    var onEscape: (() -> Void)?
    var onToggleReminder: ((String, Bool) -> Void)?
    var onRescheduleReminder: ((String, Date, Bool) -> Void)?
    var onQuickCreateReminder: ((String) -> Void)?
    var onEditItem: ((EventModel) -> Void)?
    var onOpenPrivacySettings: ((CalendarEntityType) -> Void)?
    var onQuickCreateUnscheduledTask: ((String) -> Void)?
    var onUpdateTaskTitle: ((EventModel, String) -> Void)?
    var onDeleteTask: ((String) -> Void)?
    var onUnscheduleTask: ((String) -> Void)?

    private var hasReminderAccess = true
    private var state: EdgeDockTasksState?
    private var referenceDate: Date = Date()
    private var calendar: Calendar = .current
    private var rowItems: [EventModel] = []
    private var rowIsScheduled: [Bool] = []
    private var rowTitleFields: [(field: EdgeDockBubbleTextField, isCompleted: Bool)] = []
    private var rowTimeBadges: [NSTextField] = []
    private var rowOverdueCheckboxes: [NSButton] = []
    private var rowActionButtons: [NSButton] = []
    private var titleFieldIndices: [NSTextField: Int] = [:]
    private var originalTitles: [Int: String] = [:]
    private var endEditHandledField: NSTextField?
    private var emptyLabels: [NSTextField] = []
    private var sectionHeaders: [NSTextField] = []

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
        if self.state == state, self.hasReminderAccess == hasReminderAccess, self.calendar == calendar,
           calendar.isDate(referenceDate, inSameDayAs: self.referenceDate) {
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
        guard let field = obj.object as? NSTextField else { return }
        if field === quickAddField {
            onFocusRequest?(quickAddField)
        } else if titleFieldIndices[field] != nil {
            endEditHandledField = nil
            // Drop the completed strike-through while editing so typed text stays clean.
            if let entry = rowTitleFields.first(where: { $0.field === field }), entry.isCompleted {
                field.attributedStringValue = NSAttributedString(
                    string: field.stringValue,
                    attributes: [
                        .foregroundColor: EdgeDockTheme.primaryTextColor(isDark: EdgeDockTheme.isDark(effectiveAppearance)),
                        .font: NSFont.systemFont(ofSize: 12)
                    ]
                )
            }
            onFocusRequest?(field)
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if control === quickAddField {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                let trimmed = quickAddField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return true }
                quickAddField.stringValue = ""
                if let onQuickCreateUnscheduledTask {
                    onQuickCreateUnscheduledTask(trimmed)
                } else {
                    onQuickCreateReminder?(trimmed)
                }
                return true
            }

            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                onEscape?()
                return true
            }
            return false
        }

        guard let field = control as? NSTextField, let index = titleFieldIndices[field] else { return false }

        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            commitTitle(for: field, at: index)
            endEditHandledField = field
            field.window?.makeFirstResponder(nil)
            return true
        }

        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            field.stringValue = originalTitles[index] ?? rowItems[safe: index]?.title ?? ""
            endEditHandledField = field
            field.window?.makeFirstResponder(nil)
            return true
        }

        return false
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard let field = obj.object as? NSTextField, let index = titleFieldIndices[field] else { return }
        if endEditHandledField === field {
            endEditHandledField = nil
            applyAppearance()
            return
        }
        commitTitle(for: field, at: index)
        applyAppearance()
    }

    private func commitTitle(for field: NSTextField, at index: Int) {
        guard let item = rowItems[safe: index] else { return }
        let trimmed = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != item.title else {
            field.stringValue = item.title
            return
        }
        originalTitles[index] = trimmed
        onUpdateTaskTitle?(item, trimmed)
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
        quickAddField.isBezeled = false
        quickAddField.drawsBackground = true
        quickAddField.bezelStyle = .roundedBezel
        quickAddField.font = .systemFont(ofSize: 12)
        quickAddField.focusRingType = .default
        quickAddField.placeholderString = Strings.EdgeDock.Tasks.capturePlaceholder
        quickAddField.setAccessibilityLabel(Strings.EdgeDock.Tasks.capturePlaceholder)
        quickAddField.setAccessibilityHelp("Type a task or idea and press Return to capture it")
        quickAddField.setAccessibilityIdentifier("edgeDock.tasks.quickAddField")
        quickAddField.onMouseDownFocusRequest = { [weak self] responder in
            self?.onFocusRequest?(responder)
        }

        rootStack.addArrangedSubview(headerRow)
        rootStack.addArrangedSubview(progressTrack)
        rootStack.addArrangedSubview(quickAddField)
        rootStack.addArrangedSubview(separator)
        rootStack.addArrangedSubview(permissionCard)
        rootStack.addArrangedSubview(scrollContainer.scrollView)

        headerRow.width(equalTo: rootStack.widthAnchor, constant: -32)
        progressTrack.width(equalTo: rootStack.widthAnchor, constant: -32)
        quickAddField.width(equalTo: rootStack.widthAnchor, constant: -32)
        separator.width(equalTo: rootStack.widthAnchor, constant: -32)
        permissionCard.width(equalTo: rootStack.widthAnchor, constant: -32)
        scrollContainer.scrollView.width(equalTo: rootStack.widthAnchor, constant: -32)
        listDocumentView.width(equalTo: scrollContainer.scrollView.widthAnchor)
    }

    private func updateProgressBar(_ progress: Double) {
        let clamped = max(0.001, min(1, progress))
        progressFillWidthConstraint?.isActive = false
        let updated = progressFill.widthAnchor.constraint(equalTo: progressTrack.widthAnchor, multiplier: CGFloat(clamped))
        updated.isActive = true
        progressFillWidthConstraint = updated
        progressFill.isHidden = progress <= 0
    }

    // MARK: - Sections

    private func rebuildSections(for state: EdgeDockTasksState) {
        sectionsStack.arrangedSubviews.forEach {
            sectionsStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        rowItems.removeAll()
        rowIsScheduled.removeAll()
        emptyLabels.removeAll()
        sectionHeaders.removeAll()
        rowTitleFields.removeAll()
        rowTimeBadges.removeAll()
        rowOverdueCheckboxes.removeAll()
        rowActionButtons.removeAll()
        titleFieldIndices.removeAll()
        originalTitles.removeAll()
        endEditHandledField = nil

        var seen = Set<String>()
        let todayItems = (state.overdueReminders + state.todayReminders).filter { seen.insert($0.id).inserted }
        addSection(
            title: Strings.EdgeDock.Tasks.todaySection,
            items: todayItems,
            isScheduled: true,
            emptyText: Strings.EdgeDock.Tasks.emptyToday
        )
        addSection(
            title: Strings.EdgeDock.Tasks.unscheduledSection,
            items: state.undatedReminders ?? [],
            isScheduled: false,
            emptyText: Strings.EdgeDock.Tasks.emptyUnscheduled
        )

        sectionsStack.layoutSubtreeIfNeeded()
        let contentHeight = ceil(sectionsStack.fittingSize.height)
        scrollContainer.heightConstraint.constant = min(max(contentHeight, 28), 220)
    }

    private func addSection(title: String, items: [EventModel], isScheduled: Bool, emptyText: String) {
        let header = NSTextField(labelWithString: title.uppercased())
        header.font = .systemFont(ofSize: 10, weight: .semibold)
        header.textColor = .secondaryLabelColor
        sectionHeaders.append(header)
        sectionsStack.addArrangedSubview(header)

        guard !items.isEmpty else {
            let placeholder = NSTextField(labelWithString: emptyText)
            placeholder.font = .systemFont(ofSize: 12)
            placeholder.textColor = .tertiaryLabelColor
            sectionsStack.addArrangedSubview(placeholder)
            placeholder.width(equalTo: sectionsStack.widthAnchor)
            emptyLabels.append(placeholder)
            return
        }

        for item in items {
            let row = makeTaskRow(for: item, index: rowItems.count, isScheduled: isScheduled)
            sectionsStack.addArrangedSubview(row)
            row.width(equalTo: sectionsStack.widthAnchor)
        }
    }

    private func makeTaskRow(for item: EventModel, index: Int, isScheduled: Bool) -> NSView {
        rowItems.append(item)
        rowIsScheduled.append(isScheduled)

        let isCompleted = item.type == .reminder(completed: true)
        let isOverdue = isScheduled && !isCompleted && item.start < calendar.startOfDay(for: referenceDate)

        let checkbox = EdgeDockBubbleUI.makeSymbolButton(
            symbolName: isCompleted ? "checkmark.circle.fill" : "circle",
            accessibilityDescription: isCompleted ? "Mark Incomplete" : "Complete",
            pointSize: 13.5,
            weight: .medium,
            tintColor: isOverdue ? .systemRed : (isCompleted ? item.calendar.color : .secondaryLabelColor)
        )
        checkbox.tag = index
        checkbox.target = self
        checkbox.action = #selector(handleToggle(_:))
        checkbox.setContentHuggingPriority(.required, for: .horizontal)
        checkbox.setAccessibilityLabel(isCompleted ? "Mark \(item.title) incomplete" : "Complete \(item.title)")
        checkbox.setAccessibilityValue(isCompleted ? "Completed" : "Incomplete")
        checkbox.setAccessibilityIdentifier("edgeDock.tasks.checkbox.\(index)")
        if isOverdue {
            rowOverdueCheckboxes.append(checkbox)
        } else if !isCompleted {
            rowActionButtons.append(checkbox)
        }

        let titleField = EdgeDockBubbleTextField()
        titleField.stringValue = item.title
        titleField.isBezeled = false
        titleField.drawsBackground = false
        titleField.bezelStyle = .roundedBezel
        titleField.isEditable = true
        titleField.isSelectable = true
        titleField.focusRingType = .none
        titleField.font = .systemFont(ofSize: 12)
        titleField.textColor = isCompleted ? .tertiaryLabelColor : .labelColor
        titleField.lineBreakMode = .byTruncatingTail
        titleField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleField.delegate = self
        titleField.setAccessibilityLabel(item.title)
        titleField.setAccessibilityHelp("Edit task title")
        titleField.setAccessibilityIdentifier("edgeDock.tasks.title.\(index)")
        titleField.onMouseDownFocusRequest = { [weak self] responder in
            self?.onFocusRequest?(responder)
        }
        if isCompleted {
            titleField.attributedStringValue = NSAttributedString(
                string: item.title,
                attributes: [
                    .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                    .foregroundColor: NSColor.tertiaryLabelColor,
                    .font: NSFont.systemFont(ofSize: 12)
                ]
            )
        }
        titleFieldIndices[titleField] = index
        originalTitles[index] = item.title
        rowTitleFields.append((field: titleField, isCompleted: isCompleted))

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
        rowActionButtons.append(rescheduleButton)

        let deleteButton = EdgeDockBubbleUI.makeSymbolButton(
            symbolName: "trash",
            accessibilityDescription: Strings.EdgeDock.Tasks.delete,
            pointSize: 11.5
        )
        deleteButton.tag = index
        deleteButton.target = self
        deleteButton.action = #selector(handleDeleteButton(_:))
        deleteButton.setContentHuggingPriority(.required, for: .horizontal)
        deleteButton.setAccessibilityLabel("\(Strings.EdgeDock.Tasks.delete) \(item.title)")
        deleteButton.setAccessibilityIdentifier("edgeDock.tasks.delete.\(index)")
        rowActionButtons.append(deleteButton)

        var views: [NSView] = [checkbox]
        if let badgeText = timeBadgeText(for: item) {
            let badge = NSTextField(labelWithString: badgeText)
            badge.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
            badge.textColor = .secondaryLabelColor
            badge.setContentHuggingPriority(.required, for: .horizontal)
            badge.setAccessibilityLabel(badgeText)
            rowTimeBadges.append(badge)
            views.append(badge)
        }
        views.append(contentsOf: [titleField, rescheduleButton, deleteButton])

        let row = NSStackView(views: views)
            .with(alignment: .centerY)
            .with(spacing: 6)

        let contextMenu = NSMenu()
        let deleteItem = NSMenuItem(
            title: Strings.EdgeDock.Tasks.delete,
            action: #selector(handleDeleteMenu(_:)),
            keyEquivalent: ""
        )
        deleteItem.target = self
        deleteItem.tag = index
        contextMenu.addItem(deleteItem)
        row.menu = contextMenu
        titleField.menu = contextMenu

        return row
    }

    private func timeBadgeText(for item: EventModel) -> String? {
        guard !item.isAllDay else { return nil }
        let formatter = DateFormatter(format: "HH:mm", calendar: calendar)
        let start = formatter.string(from: item.start)
        guard item.end > item.start, calendar.isDate(item.start, inSameDayAs: item.end) else { return start }
        return "\(start)-\(formatter.string(from: item.end))"
    }

    private func applyAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = EdgeDockTheme.isDark(effectiveAppearance)
            let primary = EdgeDockTheme.primaryTextColor(isDark: isDark)
            let muted = EdgeDockTheme.mutedTextColor(isDark: isDark)
            let subtle = EdgeDockTheme.subtleTextColor(isDark: isDark)
            titleLabel.textColor = primary
            progressBadge.textColor = muted
            for label in emptyLabels {
                label.textColor = subtle
            }
            for header in sectionHeaders {
                header.textColor = muted
            }
            for badge in rowTimeBadges {
                badge.textColor = muted
            }
            for entry in rowTitleFields where entry.field.window?.firstResponder !== entry.field {
                if entry.isCompleted {
                    entry.field.attributedStringValue = NSAttributedString(
                        string: entry.field.stringValue,
                        attributes: [
                            .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                            .foregroundColor: subtle,
                            .font: NSFont.systemFont(ofSize: 12)
                        ]
                    )
                } else {
                    entry.field.textColor = primary
                }
            }
            for button in rowActionButtons {
                button.contentTintColor = muted
            }
            for checkbox in rowOverdueCheckboxes {
                checkbox.contentTintColor = .systemRed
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
        guard let item = rowItems[safe: sender.tag] else { return }
        let isCompleted = item.type == .reminder(completed: true)
        onToggleReminder?(item.id, !isCompleted)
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

        // Unscheduled rows have no date to clear; scheduled rows (including overdue ones) do.
        if rowIsScheduled[safe: index] == true {
            let unscheduleItem = NSMenuItem(title: Strings.EdgeDock.Tasks.unschedule, action: #selector(handleUnschedule(_:)), keyEquivalent: "")
            unscheduleItem.target = self
            unscheduleItem.tag = index
            menu.addItem(unscheduleItem)
        }

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height), in: sender)
    }

    @objc private func handleRescheduleToday(_ sender: NSMenuItem) {
        guard let item = rowItems[safe: sender.tag] else { return }
        let target = calendar.startOfDay(for: referenceDate)
        onRescheduleReminder?(item.id, target, true)
    }

    @objc private func handleRescheduleTomorrow(_ sender: NSMenuItem) {
        guard let item = rowItems[safe: sender.tag] else { return }
        let todayStart = calendar.startOfDay(for: referenceDate)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: todayStart) ?? todayStart
        onRescheduleReminder?(item.id, tomorrow, true)
    }

    @objc private func handleUnschedule(_ sender: NSMenuItem) {
        guard let item = rowItems[safe: sender.tag] else { return }
        onUnscheduleTask?(item.id)
    }

    @objc private func handleDeleteButton(_ sender: NSButton) {
        guard let item = rowItems[safe: sender.tag] else { return }
        onDeleteTask?(item.id)
    }

    @objc private func handleDeleteMenu(_ sender: NSMenuItem) {
        guard let item = rowItems[safe: sender.tag] else { return }
        onDeleteTask?(item.id)
    }
}
