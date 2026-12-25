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
    var onQuickCreateReminder: ((String) -> Void)?
    var onEditItem: ((EventModel) -> Void)?
    var onOpenPrivacySettings: ((CalendarEntityType) -> Void)?
    var onQuickCreateUnscheduledTask: ((String) -> Void)?
    var onUpdateTaskTitle: ((EventModel, String) -> Void)?
    var onDeleteTask: ((String) -> Void)?
    var onQuickAddEndFocus: (() -> Void)?

    /// Snapshot of an in-progress inline title edit, keyed by item id so a row
    /// reorder during a dashboard refresh cannot move the draft to another task.
    private struct ActiveTitleEdit {
        let itemID: String
        let draft: String
        let selectedRange: NSRange?
    }

    private(set) var isQuickAddActive = false
    private var hasReminderAccess = true
    private var state: EdgeDockTasksState?
    private var referenceDate: Date = Date()
    private var calendar: Calendar = .current
    private var timeBadgeFormatterCalendar: Calendar?
    private var timeBadgeFormatter: DateFormatter?
    private var rowItems: [EventModel] = []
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
    private let progressFill = EdgeDockProgressLineView()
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
    private let quickCaptureSlot = EdgeDockFlippedView()
    private let quickAddTrigger = QuickAddTriggerView()
    private let quickAddInputBox = QuickAddInputBoxView()
    private let quickAddIcon = NSImageView()
    private let quickAddField = EdgeDockBubbleTextField()
    private let quickAddActionButton = FirstMouseSymbolButton(cursor: .pointingHand)

    /// Quick capture is local-first, so the input stays focusable even when system
    /// Reminders access is unavailable.
    var textInputResponder: NSResponder? {
        isQuickAddActive ? quickAddField : nil
    }

    func beginQuickAdd(requestFocus: Bool = true) {
        isQuickAddActive = true
        quickAddTrigger.isHidden = true
        quickAddInputBox.isHidden = false
        updateQuickAddActionButton()
        applyAppearance()
        quickCaptureSlot.layoutSubtreeIfNeeded()
        if requestFocus {
            onFocusRequest?(quickAddField)
        }
    }

    func endQuickAdd(clearText: Bool = true) {
        if clearText {
            quickAddField.stringValue = ""
        }
        isQuickAddActive = false
        quickAddInputBox.isHidden = true
        quickAddTrigger.isHidden = false
        updateQuickAddActionButton()
        applyAppearance()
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
        progressBadge.setAccessibilityLabel(Strings.edgeDockTasksProgress)
        progressBadge.setAccessibilityValue(Strings.edgeDockTasksProgressValue(state.doneTodayCount, state.totalTodayCount))

        permissionCard.isHidden = hasReminderAccess
        progressTrack.isHidden = !hasReminderAccess
        scrollContainer.scrollView.isHidden = !hasReminderAccess
        // Local capture remains available in all access states.
        quickCaptureSlot.isHidden = false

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

    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSTextField, field === quickAddField else { return }
        updateQuickAddActionButton()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if control === quickAddField {
            guard !textView.hasMarkedText() else { return false }

            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                submitQuickAdd()
                return true
            }

            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                endQuickAdd(clearText: true)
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
        guard let field = obj.object as? NSTextField else { return }
        if field === quickAddField {
            if quickAddField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                endQuickAdd(clearText: true)
            }
            return
        }
        guard let index = titleFieldIndices[field] else { return }
        if endEditHandledField === field {
            endEditHandledField = nil
            applyAppearance()
            return
        }
        commitTitle(for: field, at: index)
        applyAppearance()
    }

    private func submitQuickAdd() {
        let trimmed = quickAddField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        quickAddField.stringValue = ""
        updateQuickAddActionButton()
        if let onQuickCreateUnscheduledTask {
            onQuickCreateUnscheduledTask(trimmed)
        } else {
            onQuickCreateReminder?(trimmed)
        }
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
        setAccessibilityLabel(Strings.edgeDockTasksLabel)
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
        progressTrack.layer?.masksToBounds = true
        progressTrack.translatesAutoresizingMaskIntoConstraints = false
        progressTrack.heightAnchor.constraint(equalToConstant: 4).isActive = true

        progressFill.translatesAutoresizingMaskIntoConstraints = false
        progressTrack.addSubview(progressFill)
        progressFill.edges(equalTo: progressTrack)

        _ = sectionsStack
            .with(alignment: .leading)
            .with(distribution: .fill)
            .with(spacing: 8)

        listDocumentView.translatesAutoresizingMaskIntoConstraints = false
        listDocumentView.addSubview(sectionsStack)
        sectionsStack.edges(equalTo: listDocumentView)

        quickCaptureSlot.translatesAutoresizingMaskIntoConstraints = false
        quickCaptureSlot.heightAnchor.constraint(equalToConstant: 28).isActive = true

        quickAddTrigger.onPress = { [weak self] in
            self?.beginQuickAdd()
        }

        quickAddInputBox.wantsLayer = true
        quickAddInputBox.layer?.cornerRadius = 8
        quickAddInputBox.layer?.borderWidth = 1
        quickAddInputBox.layer?.masksToBounds = true
        quickAddInputBox.isHidden = true
        quickAddInputBox.onBoxClick = { [weak self] in
            guard let self else { return }
            self.onFocusRequest?(self.quickAddField)
        }

        quickAddIcon.image = NSImage(
            systemSymbolName: "plus",
            accessibilityDescription: Strings.EdgeDock.Tasks.quickAddTrigger
        )?.withSymbolConfiguration(.init(pointSize: 11.5, weight: .semibold))
        quickAddIcon.setContentHuggingPriority(.required, for: .horizontal)

        quickAddField.delegate = self
        quickAddField.isBordered = false
        quickAddField.isBezeled = false
        quickAddField.drawsBackground = false
        quickAddField.backgroundColor = .clear
        quickAddField.focusRingType = .none
        quickAddField.usesSingleLineMode = true
        quickAddField.lineBreakMode = .byTruncatingTail
        quickAddField.font = .systemFont(ofSize: 12)
        quickAddField.placeholderString = Strings.EdgeDock.Tasks.quickAddPlaceholder
        quickAddField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        quickAddField.setAccessibilityLabel(Strings.EdgeDock.Tasks.quickAddTrigger)
        quickAddField.setAccessibilityHelp(Strings.EdgeDock.Tasks.quickAddPlaceholder)
        quickAddField.setAccessibilityIdentifier("edgeDock.tasks.quickAddField")
        quickAddField.onMouseDownFocusRequest = { [weak self] responder in
            self?.onFocusRequest?(responder)
        }

        quickAddActionButton.isBordered = false
        quickAddActionButton.bezelStyle = .regularSquare
        quickAddActionButton.imagePosition = .imageOnly
        quickAddActionButton.refusesFirstResponder = false
        quickAddActionButton.focusRingType = .default
        quickAddActionButton.target = self
        quickAddActionButton.action = #selector(handleQuickAddAction)
        quickAddActionButton.size(equalTo: 16)

        let inputRow = NSStackView(views: [quickAddIcon, quickAddField, quickAddActionButton])
            .with(alignment: .centerY)
            .with(spacing: 6)
            .with(insets: NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 6))
        quickAddInputBox.addSubview(inputRow)
        inputRow.edges(equalTo: quickAddInputBox)

        quickCaptureSlot.addSubview(quickAddTrigger)
        quickCaptureSlot.addSubview(quickAddInputBox)
        quickAddTrigger.edges(equalTo: quickCaptureSlot)
        quickAddInputBox.edges(equalTo: quickCaptureSlot)

        rootStack.addArrangedSubview(headerRow)
        rootStack.addArrangedSubview(progressTrack)
        rootStack.addArrangedSubview(quickCaptureSlot)
        rootStack.addArrangedSubview(separator)
        rootStack.addArrangedSubview(permissionCard)
        rootStack.addArrangedSubview(scrollContainer.scrollView)

        headerRow.width(equalTo: rootStack.widthAnchor, constant: -32)
        progressTrack.width(equalTo: rootStack.widthAnchor, constant: -32)
        quickCaptureSlot.width(equalTo: rootStack.widthAnchor, constant: -32)
        separator.width(equalTo: rootStack.widthAnchor, constant: -32)
        permissionCard.width(equalTo: rootStack.widthAnchor, constant: -32)
        scrollContainer.scrollView.width(equalTo: rootStack.widthAnchor, constant: -32)
        listDocumentView.width(equalTo: scrollContainer.scrollView.widthAnchor)

        updateQuickAddActionButton()
        applyAppearance()
    }

    private func updateProgressBar(_ progress: Double) {
        progressFill.update(progress: progress, color: .systemBlue)
    }

    // MARK: - Sections

    private func rebuildSections(for state: EdgeDockTasksState) {
        let activeEdit = captureActiveTitleEdit()
        sectionsStack.arrangedSubviews.forEach {
            sectionsStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        rowItems.removeAll()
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
        if let activeEdit { restore(activeEdit) }
    }

    /// Captures the field editor draft before row views are discarded.
    private func captureActiveTitleEdit() -> ActiveTitleEdit? {
        for entry in rowTitleFields where entry.field.currentEditor() != nil {
            guard let index = titleFieldIndices[entry.field],
                  let item = rowItems[safe: index] else { continue }
            return ActiveTitleEdit(
                itemID: item.id,
                draft: entry.field.stringValue,
                selectedRange: entry.field.currentEditor()?.selectedRange
            )
        }
        return nil
    }

    /// Re-applies a preserved draft to the matching rebuilt row and restores focus/caret.
    private func restore(_ edit: ActiveTitleEdit) {
        for entry in rowTitleFields {
            guard let index = titleFieldIndices[entry.field],
                  rowItems[safe: index]?.id == edit.itemID else { continue }
            let field = entry.field
            field.stringValue = edit.draft
            field.textColor = EdgeDockTheme.primaryTextColor(isDark: EdgeDockTheme.isDark(effectiveAppearance))
            field.window?.makeFirstResponder(field)
            if let range = edit.selectedRange, let editor = field.currentEditor() {
                editor.selectedRange = range
            }
            return
        }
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

        let isCompleted = item.type == .reminder(completed: true)
        let isOverdue = isScheduled && !isCompleted && item.start < calendar.startOfDay(for: referenceDate)

        let checkbox = EdgeDockBubbleUI.makeSymbolButton(
            symbolName: isCompleted ? "checkmark.circle.fill" : "circle",
            accessibilityDescription: isCompleted ? Strings.edgeDockTasksMarkIncomplete : Strings.workspaceCompleteAccessibility,
            pointSize: 13.5,
            weight: .medium,
            tintColor: isOverdue ? MarginTheme.currentTimeRed : (isCompleted ? item.calendar.color : .secondaryLabelColor)
        )
        checkbox.tag = index
        checkbox.target = self
        checkbox.action = #selector(handleToggle(_:))
        checkbox.setContentHuggingPriority(.required, for: .horizontal)
        checkbox.setAccessibilityLabel(isCompleted ? Strings.edgeDockTasksMarkTitleIncomplete(item.title) : Strings.edgeDockTasksMarkTitleComplete(item.title))
        checkbox.setAccessibilityValue(isCompleted ? Strings.edgeDockTasksCompleted : Strings.edgeDockTasksIncomplete)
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
        titleField.setAccessibilityHelp(Strings.edgeDockTasksEditTitle)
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
        views.append(titleField)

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
        deleteItem.representedObject = item.id
        contextMenu.addItem(deleteItem)
        row.menu = contextMenu
        titleField.menu = contextMenu

        return row
    }

    private func timeBadgeText(for item: EventModel) -> String? {
        guard !item.isAllDay else { return nil }
        if timeBadgeFormatterCalendar != calendar {
            timeBadgeFormatterCalendar = calendar
            timeBadgeFormatter = DateFormatter(format: "HH:mm", calendar: calendar)
        }
        let formatter = timeBadgeFormatter ?? DateFormatter(format: "HH:mm", calendar: calendar)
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
            for entry in rowTitleFields {
                // The 1 Hz Pomodoro tick re-applies appearance constantly. Rewriting an
                // attributed string under an active field editor resets the caret and can
                // discard a half-typed draft, so leave both editing signals untouched.
                let isEditing = entry.field.currentEditor() != nil
                    || entry.field.window?.firstResponder === entry.field
                guard !isEditing else { continue }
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
                checkbox.contentTintColor = MarginTheme.currentTimeRed
            }
            EdgeDockBubbleUI.applySeparatorColor(separator, isDark: isDark)
            progressTrack.layer?.backgroundColor = EdgeDockTheme.elevatedOverlayColor(
                isDark: isDark,
                alpha: isDark ? 0.14 : 0.10
            ).cgColor
            progressFill.refreshColor(.systemBlue)
            quickAddTrigger.applyAppearance(isDark: isDark)
            quickAddInputBox.layer?.backgroundColor = EdgeDockTheme.elevatedOverlayColor(
                isDark: isDark,
                alpha: isDark ? 0.12 : 0.08
            ).cgColor
            quickAddInputBox.layer?.borderColor = NSColor.controlAccentColor
                .withAlphaComponent(isDark ? 0.65 : 0.55)
                .cgColor
            quickAddIcon.contentTintColor = .controlAccentColor
            quickAddField.textColor = primary
            quickAddField.placeholderAttributedString = NSAttributedString(
                string: Strings.EdgeDock.Tasks.quickAddPlaceholder,
                attributes: [
                    .foregroundColor: muted,
                    .font: NSFont.systemFont(ofSize: 12)
                ]
            )
            updateQuickAddActionButton()
        }
    }

    private func updateQuickAddActionButton() {
        let isDark = EdgeDockTheme.isDark(effectiveAppearance)
        let hasContent = !quickAddField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if hasContent {
            let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            quickAddActionButton.image = NSImage(
                systemSymbolName: "arrow.up.circle.fill",
                accessibilityDescription: Strings.EdgeDock.QuickAdd.short
            )?.withSymbolConfiguration(config)
            quickAddActionButton.contentTintColor = .controlAccentColor
            quickAddActionButton.toolTip = Strings.EdgeDock.QuickAdd.short
            quickAddActionButton.setAccessibilityLabel(Strings.EdgeDock.QuickAdd.short)
            quickAddActionButton.setAccessibilityIdentifier("edgeDock.tasks.quickAddSubmit")
        } else {
            let config = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .medium)
            quickAddActionButton.image = NSImage(
                systemSymbolName: "xmark.circle.fill",
                accessibilityDescription: Strings.AccessRequired.cancel
            )?.withSymbolConfiguration(config)
            quickAddActionButton.contentTintColor = EdgeDockTheme.subtleTextColor(isDark: isDark)
            quickAddActionButton.toolTip = Strings.AccessRequired.cancel
            quickAddActionButton.setAccessibilityLabel(Strings.AccessRequired.cancel)
            quickAddActionButton.setAccessibilityIdentifier("edgeDock.tasks.quickAddCancel")
        }
    }

    // MARK: - Actions

    @objc private func handleQuickAddAction() {
        let trimmed = quickAddField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            submitQuickAdd()
            onFocusRequest?(quickAddField)
        } else {
            endQuickAdd(clearText: true)
            onQuickAddEndFocus?()
        }
    }

    @objc private func handleGrantAccess() {
        onOpenPrivacySettings?(.reminder)
    }

    @objc private func handleToggle(_ sender: NSButton) {
        guard let item = rowItems[safe: sender.tag] else { return }
        let isCompleted = item.type == .reminder(completed: true)
        onToggleReminder?(item.id, !isCompleted)
    }

    @objc private func handleDeleteMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        onDeleteTask?(id)
    }
}

private final class FirstMouseSymbolButton: CursorButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class QuickAddInputBoxView: EdgeDockFlippedView {
    var onBoxClick: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        onBoxClick?()
    }
}

private final class QuickAddTriggerView: EdgeDockFlippedView {

    var onPress: (() -> Void)?

    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: Strings.EdgeDock.Tasks.quickAddTrigger)
    private var trackingArea: NSTrackingArea?
    private var isDark = false
    private var isHovering = false {
        didSet { updateHighlight() }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupView()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupView() {
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        layer?.masksToBounds = true

        iconView.image = NSImage(
            systemSymbolName: "plus",
            accessibilityDescription: Strings.EdgeDock.Tasks.quickAddTrigger
        )?.withSymbolConfiguration(.init(pointSize: 11.5, weight: .semibold))
        iconView.setContentHuggingPriority(.required, for: .horizontal)

        titleLabel.font = .systemFont(ofSize: 12, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let stack = NSStackView(views: [iconView, titleLabel])
            .with(alignment: .centerY)
            .with(spacing: 6)
            .with(insets: NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 8))
        addSubview(stack)
        stack.edges(equalTo: self)

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(Strings.EdgeDock.Tasks.quickAddTrigger)
        setAccessibilityHelp(Strings.EdgeDock.Tasks.quickAddPlaceholder)
        setAccessibilityIdentifier("edgeDock.tasks.quickAddButton")
    }

    func applyAppearance(isDark: Bool) {
        self.isDark = isDark
        updateHighlight()
    }

    private func updateHighlight() {
        layer?.backgroundColor = EdgeDockTheme.elevatedOverlayColor(
            isDark: isDark,
            alpha: isHovering ? (isDark ? 0.14 : 0.10) : (isDark ? 0.08 : 0.05)
        ).cgColor
        layer?.borderColor = EdgeDockTheme.elevatedOverlayColor(
            isDark: isDark,
            alpha: isHovering ? (isDark ? 0.22 : 0.16) : (isDark ? 0.13 : 0.09)
        ).cgColor
        let contentColor = isHovering
            ? EdgeDockTheme.primaryTextColor(isDark: isDark)
            : EdgeDockTheme.mutedTextColor(isDark: isDark)
        iconView.contentTintColor = contentColor
        titleLabel.textColor = contentColor
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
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
        onPress?()
    }

    override var acceptsFirstResponder: Bool { true }

    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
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
