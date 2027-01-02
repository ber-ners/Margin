//
//  WorkspaceCalendarViewController+Popovers.swift
//  Calendr
//
//  On-demand item inspector and quick-range create popovers.
//

import AppKit

private enum WorkspaceAlertPreset {
    static var options: [(title: String, offset: TimeInterval?)] { [
        (Strings.Workspace.alertNone, nil),
        (Strings.Workspace.alertAtStart, 0),
        (Strings.Workspace.alertMinutesBefore(5), -300),
        (Strings.Workspace.alertMinutesBefore(15), -900),
        (Strings.Workspace.alertMinutesBefore(30), -1800),
        (Strings.Workspace.alertHourBefore, -3600)
    ] }

    static func populate(_ popup: NSPopUpButton, selectedOffset: TimeInterval?) {
        popup.removeAllItems()
        var choices = options
        if let offset = selectedOffset, !choices.contains(where: { $0.offset == offset }) {
            let formatter = DateComponentsFormatter()
            formatter.unitsStyle = .abbreviated
            let interval = formatter.string(from: abs(offset)) ?? String(abs(offset))
            let title = EventAlert.allCases.first { $0.relativeOffset == offset }?.title
                ?? (offset < 0 ? "−" : "+") + interval
            choices.append((title, offset))
        }
        for option in choices {
            let item = NSMenuItem(title: option.title, action: nil, keyEquivalent: "")
            item.representedObject = option.offset
            popup.menu?.addItem(item)
        }
        popup.selectItem(at: choices.firstIndex { $0.offset == selectedOffset } ?? 0)
    }

    static func selectedOffset(in popup: NSPopUpButton) -> TimeInterval? {
        popup.selectedItem?.representedObject as? TimeInterval
    }
}

// Keep the notes input context and the key window together. A transient
// popover can forward its responder to the timeline's window during composition.
final class CalendarInspectorPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    static func placement(size: NSSize, anchor: NSRect, visible: NSRect) -> NSRect {
        let left = anchor.minX - size.width - 8
        let x = left >= visible.minX ? left : anchor.maxX + 8
        let y = anchor.midY - size.height / 2
        return NSRect(x: max(visible.minX, min(x, visible.maxX - size.width)),
                      y: max(visible.minY, min(y, visible.maxY - size.height)),
                      width: size.width, height: size.height)
    }

    func configure(_ inspector: CalendarItemInspectorViewController, anchor: NSRect, visible: NSRect) {
        styleMask = [.titled, .fullSizeContentView]
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovable = false
        isReleasedWhenClosed = false
        isFloatingPanel = false
        contentViewController = inspector
        inspector.onSizeChange = { [weak self, weak inspector] in
            guard let self, let inspector else { return }
            let frame = Self.placement(size: inspector.preferredContentSize, anchor: anchor, visible: visible)
            self.setFrame(frame, display: true)
        }
        inspector.onSizeChange?()
    }

    func present(_ inspector: CalendarItemInspectorViewController, from owner: NSWindow, anchor: NSRect) {
        configure(inspector, anchor: anchor, visible: owner.screen?.visibleFrame ?? owner.frame)
        level = owner.level
        owner.addChildWindow(self, ordered: .above)
        makeKeyAndOrderFront(nil)
    }

    override func cancelOperation(_ sender: Any?) { close() }

    override func resignKey() {
        super.resignKey()
        if parent != nil, attachedSheet == nil, NSApp.modalWindow == nil { close() }
    }

    override func close() {
        parent?.removeChildWindow(self)
        super.close()
        contentViewController = nil
    }
}

final class CalendarItemInspectorViewController: NSViewController {

    var onSizeChange: (() -> Void)?
    private let item: WorkspaceCalendarItem
    private let lists: [WorkspaceListItem]
    private let calendar: Calendar
    private var listChoices: [UUID?] = []
    private let onSave: (String, UUID, Date, Date, String?, TimeInterval?, [NoteFile]?) throws -> Void
    private let onDelete: () -> Void
    private let onAskAI: ((Bool) -> Void)?

    private let titleField = NSTextField()
    private let listPopup = NSPopUpButton()
    private let alertPopup = NSPopUpButton()
    private let repeatPopup = NSPopUpButton()
    private let notesField: WorkspaceNotesEditor
    private let onUpdateRecurrence: ((LocalRecurrenceRule?) -> Void)?
    private let initialRecurrence: LocalRecurrenceRule?

    init(
        item: WorkspaceCalendarItem,
        files: [NoteFile],
        lists: [WorkspaceListItem],
        calendar: Calendar,
        onSave: @escaping (String, UUID, Date, Date, String?, TimeInterval?, [NoteFile]?) throws -> Void,
        onUpdateRecurrence: ((LocalRecurrenceRule?) -> Void)? = nil,
        onAskAI: ((Bool) -> Void)? = nil,
        onDelete: @escaping () -> Void
    ) {
        self.item = item
        notesField = WorkspaceNotesEditor(notes: item.notes, files: files)
        self.lists = lists
        self.calendar = calendar
        self.onSave = onSave
        self.onUpdateRecurrence = onUpdateRecurrence
        self.onAskAI = onAskAI
        if case .timeBlock(let block) = item {
            self.initialRecurrence = block.recurrenceRule
        } else {
            self.initialRecurrence = nil
        }
        self.onDelete = onDelete
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 168))

        let kindText: String
        if item.isTimeBlock {
            kindText = Strings.Workspace.kindTimeBlock
        } else if item.isFocusSession {
            kindText = Strings.focusCommandSubtitle
        } else {
            kindText = Strings.Workspace.kindEvent
        }
        let kindLabel = NSTextField(labelWithString: kindText)
        kindLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        kindLabel.textColor = .secondaryLabelColor

        let headerRow: NSView
        if item.isFocusSession {
            let range = WorkspaceViewModel.formattedTimeRange(start: item.startDate, end: item.endDate, calendar: calendar)
            let duration = WorkspaceViewModel.formattedRecordedFocusDuration(item.endDate.timeIntervalSince(item.startDate))
            let timeLabel = NSTextField(labelWithString: "\(range) · \(duration)")
            timeLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            timeLabel.textColor = .secondaryLabelColor
            headerRow = NSStackView(views: [kindLabel, .spacer, timeLabel]).with(alignment: .centerY)
        } else if onAskAI != nil {
            var headerViews: [NSView] = [kindLabel, .spacer]
            if !(item.notes?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
                let resumeButton = NSButton(
                    image: NSImage(systemSymbolName: "arrow.uturn.forward.circle", accessibilityDescription: Strings.AgentChat.workspaceResumeAI) ?? NSImage(),
                    target: self,
                    action: #selector(handleResumeAI)
                )
                resumeButton.bezelStyle = .accessoryBarAction
                resumeButton.isBordered = false
                resumeButton.contentTintColor = .secondaryLabelColor
                resumeButton.toolTip = Strings.AgentChat.workspaceResumeAI
                headerViews.append(resumeButton)
            }
            let askButton = NSButton(
                image: NSImage(systemSymbolName: "sparkles", accessibilityDescription: Strings.AgentChat.workspaceAskAI) ?? NSImage(),
                target: self,
                action: #selector(handleAskAI)
            )
            askButton.bezelStyle = .accessoryBarAction
            askButton.isBordered = false
            askButton.contentTintColor = .controlAccentColor
            askButton.toolTip = Strings.AgentChat.workspaceAskAI
            headerViews.append(askButton)
            headerRow = NSStackView(views: headerViews).with(alignment: .centerY).with(spacing: 4)
        } else {
            headerRow = kindLabel
        }

        titleField.stringValue = item.title
        titleField.target = self
        titleField.action = #selector(handleSave)
        titleField.font = .systemFont(ofSize: 13, weight: .medium)

        // Focus sessions can be uncategorized. Keep an explicit uncategorized
        // choice so saving never silently reassigns them to the first list.
        // Events use calendar collections; time blocks and focus sessions use task lists.
        let availableLists = lists
        var choices: [UUID?] = availableLists.map(\.id)
        if item.isFocusSession {
            choices.insert(nil, at: 0)
        }
        listChoices = choices
        for (index, choice) in choices.enumerated() {
            let title = choice.flatMap { id in availableLists.first { $0.id == id }?.title } ?? "—"
            listPopup.menu?.addItem(NSMenuItem(title: title, action: nil, keyEquivalent: ""))
            if choice == item.listId { listPopup.selectItem(at: index) }
        }

        WorkspaceAlertPreset.populate(alertPopup, selectedOffset: item.alertOffset)
        alertPopup.isHidden = item.isFocusSession

        let repeatOptions: [(String, LocalRecurrenceRule?)] = [
            (Strings.Recurrence.never, nil),
            (Strings.Recurrence.daily, .daily),
            (Strings.Recurrence.weekdays, .weekdays),
            (Strings.Recurrence.weekly, .weekly),
            (Strings.Recurrence.monthly, .monthly)
        ]
        repeatPopup.removeAllItems()
        for (title, rule) in repeatOptions {
            let menuItem = NSMenuItem(title: "\(Strings.Recurrence.repeatTitle): \(title)", action: nil, keyEquivalent: "")
            menuItem.representedObject = rule
            repeatPopup.menu?.addItem(menuItem)
        }
        let selectedRepeatIdx = repeatOptions.firstIndex { $0.1?.frequency == initialRecurrence?.frequency } ?? 0
        repeatPopup.selectItem(at: selectedRepeatIdx)
        repeatPopup.isHidden = !item.isTimeBlock || onUpdateRecurrence == nil

        notesField.isHidden = item.isFocusSession

        let deleteTitle: String
        if item.isTimeBlock {
            deleteTitle = Strings.Workspace.unschedule
        } else if item.isFocusSession {
            deleteTitle = Strings.focusDelete
        } else {
            deleteTitle = Strings.Workspace.deleteEvent
        }
        let deleteButton = NSButton(title: deleteTitle, target: self, action: #selector(handleDelete))
        deleteButton.bezelStyle = .rounded

        let saveButton = NSButton(title: Strings.Workspace.save, target: self, action: #selector(handleSave))
        saveButton.bezelStyle = .rounded
        // Leave plain Return to the input method and multiline notes editor.
        saveButton.keyEquivalent = "\r"
        saveButton.keyEquivalentModifierMask = .command

        let actions = NSStackView(views: [deleteButton, .spacer, saveButton]).with(alignment: .centerY)
        let popups = NSStackView(views: [listPopup, alertPopup])
            .with(orientation: .horizontal)
            .with(alignment: .centerY)
            .with(distribution: .fillEqually)
            .with(spacing: 8)
        let stack = NSStackView(views: [headerRow, titleField, popups, repeatPopup, notesField, actions])
            .with(orientation: .vertical)
            .with(alignment: .width)
            .with(spacing: 8)
        view.addSubview(stack)
        stack.edges(equalTo: view, margins: .init(horizontal: 14, vertical: 14))
        notesField.onResize = { [weak self, weak stack] in
            guard let self, let stack else { return }
            let size = NSSize(width: 306, height: stack.fittingSize.height + 28)
            self.view.setFrameSize(size)
            self.preferredContentSize = size
            self.onSizeChange?()
        }
        notesField.onResize?()
    }

    @objc private func handleSave() {
        let selectedId = listChoices[safe: listPopup.indexOfSelectedItem] ?? item.listId
        let listId = selectedId ?? AnalyticsCategory.uncategorized.id
        let notes = notesField.plainNotes
        let alertOffset = WorkspaceAlertPreset.selectedOffset(in: alertPopup)
        guard !titleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            view.window?.makeFirstResponder(titleField)
            NSSound.beep()
            return
        }
        do {
            try onSave(titleField.stringValue, listId, item.startDate, item.endDate, notes.isEmpty ? nil : notes, alertOffset,
                       notesField.changedFiles)
            if item.isTimeBlock, !repeatPopup.isHidden {
                let selectedRule = repeatPopup.selectedItem?.representedObject as? LocalRecurrenceRule
                if selectedRule?.frequency != initialRecurrence?.frequency {
                    onUpdateRecurrence?(selectedRule)
                }
            }
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    @objc private func handleAskAI() {
        onAskAI?(false)
    }

    @objc private func handleResumeAI() {
        onAskAI?(true)
    }

    @objc private func handleDelete() {
        onDelete()
    }
}

final class QuickRangeCreatePopoverViewController: NSViewController {

    private let start: Date
    private let end: Date
    private let lists: [WorkspaceListItem]
    private let calendar: Calendar
    private let eventCalendars: [WorkspaceListItem]
    private var choices: [WorkspaceListItem] { asTaskCheckbox.state == .on ? lists : eventCalendars }
    private let onCreate: (String, UUID?, Bool, TimeInterval?) -> Void

    private let titleField = NSTextField()
    private let listPopup = NSPopUpButton()
    private let alertPopup = NSPopUpButton()
    private let asTaskCheckbox = NSButton(checkboxWithTitle: Strings.Workspace.saveAsTask, target: nil, action: nil)

    init(
        start: Date,
        end: Date,
        lists: [WorkspaceListItem],
        eventCalendars: [WorkspaceListItem],
        calendar: Calendar,
        onCreate: @escaping (String, UUID?, Bool, TimeInterval?) -> Void
    ) {
        self.start = start
        self.end = end
        self.lists = lists
        self.calendar = calendar
        self.eventCalendars = eventCalendars
        self.onCreate = onCreate
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 184))

        let rangeLabel = NSTextField(labelWithString: WorkspaceViewModel.formattedTimeRange(start: start, end: end, calendar: calendar))
        rangeLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        rangeLabel.textColor = .secondaryLabelColor

        titleField.placeholderString = Strings.Workspace.eventTitlePlaceholder
        asTaskCheckbox.target = self
        asTaskCheckbox.action = #selector(updateChoices)
        updateChoices()
        WorkspaceAlertPreset.populate(alertPopup, selectedOffset: nil)

        let createButton = NSButton(title: Strings.Workspace.create, target: self, action: #selector(handleCreate))
        createButton.bezelStyle = .rounded
        createButton.keyEquivalent = "\r"

        let margin: CGFloat = 14
        let pickerFont = NSFont.systemFont(ofSize: 12)
        let pickers = [listPopup, alertPopup]
        let labels = (lists + eventCalendars).map(\.title) + alertPopup.itemTitles
        let longestLabel = labels
            .map { ($0 as NSString).size(withAttributes: [.font: pickerFont]).width }
            .max() ?? 0
        // Size the pair once from the menu contents, leaving room for native arrows.
        let pickerWidth = min(view.bounds.width - 2 * margin, max(112, ceil(longestLabel) + 34))
        for picker in pickers {
            picker.controlSize = .small
            picker.font = pickerFont
            picker.translatesAutoresizingMaskIntoConstraints = false
            picker.widthAnchor.constraint(equalToConstant: pickerWidth).isActive = true
            picker.heightAnchor.constraint(equalToConstant: 24).isActive = true
        }
        let pickerColumn = NSStackView(views: pickers)
            .with(orientation: .vertical)
            .with(alignment: .leading)
            .with(spacing: 6)

        let stack = NSStackView(views: [rangeLabel, titleField, pickerColumn, asTaskCheckbox, createButton])
            .with(orientation: .vertical)
            .with(alignment: .width)
            .with(spacing: 8)
        view.addSubview(stack)
        stack.edges(equalTo: view, margins: .init(horizontal: margin, vertical: margin))
        pickerColumn.leadingAnchor.constraint(equalTo: stack.leadingAnchor).isActive = true
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(titleField)
    }

    @objc private func updateChoices() {
        listPopup.removeAllItems()
        for choice in choices {
            listPopup.menu?.addItem(NSMenuItem(title: choice.title, action: nil, keyEquivalent: ""))
        }
        if !choices.isEmpty { listPopup.selectItem(at: choices.firstIndex(where: \.isDefault) ?? 0) }
    }

    @objc private func handleCreate() {
        let title = titleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let idx = listPopup.indexOfSelectedItem
        let listId = choices.indices.contains(idx) ? choices[idx].id : choices.first?.id
        onCreate(title, listId, asTaskCheckbox.state == .on, WorkspaceAlertPreset.selectedOffset(in: alertPopup))
    }
}
