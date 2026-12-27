//
//  RetroactiveFocusSheetController.swift
//  Calendr
//
//  Lightweight native AppKit window for logging past focus sessions when the user
//  forgot to start the timer (Retroactive Logging). Persists directly into
//  FocusStore.recordManual(...) with source = .manual so Time Analytics and
//  Workspace timeline cards stay accurate.
//  Public macOS APIs only.
//

import AppKit
import Foundation

enum RetroactiveFocusValidator {
    static let minimumSeconds: TimeInterval = 60
    static let maximumSeconds: TimeInterval = 12 * 3600

    enum ValidationError: LocalizedError, Equatable {
        case endBeforeStart
        case endInFuture
        case tooShort
        case tooLong

        var errorDescription: String? {
            switch self {
            case .endBeforeStart: return Strings.FocusEngine.retroactiveErrorOrder
            case .endInFuture: return Strings.FocusEngine.retroactiveErrorFuture
            case .tooShort: return Strings.FocusEngine.retroactiveErrorTooShort
            case .tooLong: return Strings.FocusEngine.retroactiveErrorTooLong
            }
        }
    }

    static func validate(start: Date, end: Date, now: Date) -> Result<TimeInterval, ValidationError> {
        guard end > start else { return .failure(.endBeforeStart) }
        guard end <= now.addingTimeInterval(60) else { return .failure(.endInFuture) }
        let duration = end.timeIntervalSince(start)
        guard duration >= minimumSeconds else { return .failure(.tooShort) }
        guard duration <= maximumSeconds else { return .failure(.tooLong) }
        return .success(duration)
    }
}

final class RetroactiveFocusSheetController: NSWindowController {

    private let focusRecorder: FocusRecording
    private let tasksProvider: () -> [WorkspaceTaskItem]
    private let listsProvider: () -> [WorkspaceListItem]
    private let now: () -> Date

    private let titleField = NSTextField()
    private let listPopup = NSPopUpButton()
    private let taskPopup = NSPopUpButton()
    private let startPicker = NSDatePicker()
    private let endPicker = NSDatePicker()
    private let durationSummaryLabel = NSTextField(labelWithString: "")
    private let errorLabel = NSTextField(labelWithString: "")
    private let saveButton = NSButton(title: Strings.FocusEngine.retroactiveSave, target: nil, action: nil)

    private var availableLists: [WorkspaceListItem] = []
    private var availableTasks: [WorkspaceTaskItem] = []

    init(
        focusRecorder: FocusRecording,
        tasksProvider: @escaping () -> [WorkspaceTaskItem],
        listsProvider: @escaping () -> [WorkspaceListItem],
        now: @escaping () -> Date = Date.init
    ) {
        self.focusRecorder = focusRecorder
        self.tasksProvider = tasksProvider
        self.listsProvider = listsProvider
        self.now = now

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 346),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.title = Strings.FocusEngine.retroactiveLogTitle
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.center()
        super.init(window: panel)
        buildContent(in: panel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func present() {
        reloadChoices()
        let end = now()
        endPicker.dateValue = end
        startPicker.dateValue = end.addingTimeInterval(-25 * 60)
        titleField.stringValue = ""
        errorLabel.stringValue = ""
        errorLabel.isHidden = true
        updateDurationSummary()
        window?.center()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func buildContent(in panel: NSPanel) {
        let root = NSVisualEffectView()
        root.material = .popover
        root.blendingMode = .behindWindow
        root.state = .active
        panel.contentView = root

        let heading = NSTextField(labelWithString: Strings.FocusEngine.retroactiveLogTitle)
        heading.font = .systemFont(ofSize: 15, weight: .semibold)
        let subtitle = NSTextField(wrappingLabelWithString: Strings.FocusEngine.retroactiveLogSubtitle)
        subtitle.font = .systemFont(ofSize: 11.5)
        subtitle.textColor = .secondaryLabelColor

        // Task & title
        let taskLabel = makeFieldLabel(Strings.FocusEngine.retroactiveTask)
        taskPopup.target = self
        taskPopup.action = #selector(handleTaskSelected)

        let titleLabel = makeFieldLabel(Strings.FocusEngine.retroactiveTitle)
        titleField.placeholderString = Strings.FocusEngine.retroactiveTitlePlaceholder

        let listLabel = makeFieldLabel(Strings.FocusEngine.retroactiveList)

        // Preset buttons (15m, 25m, 45m, 1h, 1.5h)
        let presetLabel = makeFieldLabel(Strings.FocusEngine.retroactiveQuickPreset)
        let presets: [(String, Int)] = [("15m", 15), ("25m", 25), ("45m", 45), ("1h", 60), ("1.5h", 90)]
        let presetButtons: [NSButton] = presets.map { title, mins in
            let btn = NSButton(title: title, target: self, action: #selector(handlePresetTap(_:)))
            btn.bezelStyle = .rounded
            btn.controlSize = .small
            btn.tag = mins
            return btn
        }
        let presetRow = NSStackView(views: presetButtons).with(spacing: 6)

        // Start & End pickers
        let startLabel = makeFieldLabel(Strings.FocusEngine.retroactiveStart)
        let endLabel = makeFieldLabel(Strings.FocusEngine.retroactiveEnd)
        for picker in [startPicker, endPicker] {
            picker.datePickerStyle = .textFieldAndStepper
            picker.datePickerElements = [.yearMonthDay, .hourMinute]
            picker.target = self
            picker.action = #selector(handleDateChanged)
        }

        durationSummaryLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        durationSummaryLabel.textColor = MarginTheme.pomodoroGreen

        errorLabel.font = .systemFont(ofSize: 11.5)
        errorLabel.textColor = .systemRed
        errorLabel.isHidden = true

        let cancelButton = NSButton(title: Strings.Workspace.cancel, target: self, action: #selector(handleCancel))
        cancelButton.bezelStyle = .rounded
        cancelButton.keyEquivalent = "\u{1b}"

        saveButton.target = self
        saveButton.action = #selector(handleSave)
        saveButton.bezelStyle = .rounded
        saveButton.keyEquivalent = "\r"

        let buttonRow = NSStackView(views: [durationSummaryLabel, .spacer, cancelButton, saveButton])
            .with(alignment: .centerY)
            .with(spacing: 8)

        let stack = NSStackView(views: [
            heading,
            subtitle,
            makeRow(taskLabel, taskPopup),
            makeRow(titleLabel, titleField),
            makeRow(listLabel, listPopup),
            makeRow(presetLabel, presetRow),
            makeRow(startLabel, startPicker),
            makeRow(endLabel, endPicker),
            errorLabel,
            buttonRow
        ])
        .with(orientation: .vertical)
        .with(alignment: .leading)
        .with(spacing: 10)
        .with(insets: NSEdgeInsets(top: 18, left: 20, bottom: 16, right: 20))

        root.addSubview(stack)
        stack.edges(equalTo: root)

        for view in [subtitle, errorLabel, buttonRow] {
            view.width(equalTo: stack, constant: -40)
        }
        for row in stack.arrangedSubviews where row is NSStackView && row !== buttonRow {
            row.width(equalTo: stack, constant: -40)
        }
    }

    private func makeFieldLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.textColor = .secondaryLabelColor
        label.width(equalTo: 72)
        return label
    }

    private func makeRow(_ label: NSView, _ control: NSView) -> NSStackView {
        NSStackView(views: [label, control])
            .with(alignment: .centerY)
            .with(spacing: 10)
    }

    private func reloadChoices() {
        availableLists = listsProvider()
        availableTasks = tasksProvider().filter { !$0.isCompleted }

        taskPopup.removeAllItems()
        let freeItem = NSMenuItem(title: Strings.edgeDockPomodoroFreeFocus, action: nil, keyEquivalent: "")
        taskPopup.menu?.addItem(freeItem)
        for task in availableTasks.prefix(30) {
            let item = NSMenuItem(title: task.title, action: nil, keyEquivalent: "")
            item.representedObject = task.id
            taskPopup.menu?.addItem(item)
        }
        taskPopup.selectItem(at: 0)

        listPopup.removeAllItems()
        let noListItem = NSMenuItem(title: Strings.FocusEngine.retroactiveNoList, action: nil, keyEquivalent: "")
        listPopup.menu?.addItem(noListItem)
        for list in availableLists {
            let item = NSMenuItem(title: list.title, action: nil, keyEquivalent: "")
            item.representedObject = list.id
            listPopup.menu?.addItem(item)
        }
        listPopup.selectItem(at: 0)
    }

    private func updateDurationSummary() {
        let start = startPicker.dateValue
        let end = endPicker.dateValue
        switch RetroactiveFocusValidator.validate(start: start, end: end, now: now()) {
        case .success(let seconds):
            durationSummaryLabel.stringValue = AnalyticsFormat.duration(seconds)
            errorLabel.isHidden = true
            saveButton.isEnabled = true
        case .failure(let error):
            durationSummaryLabel.stringValue = "—"
            errorLabel.stringValue = error.localizedDescription
            errorLabel.isHidden = false
            saveButton.isEnabled = false
        }
    }

    @objc private func handleTaskSelected() {
        guard let selectedTaskId = taskPopup.selectedItem?.representedObject as? UUID,
              let task = availableTasks.first(where: { $0.id == selectedTaskId }) else { return }
        if titleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            titleField.stringValue = task.title
        }
        if let listItem = listPopup.itemArray.first(where: { ($0.representedObject as? UUID) == task.listId }) {
            listPopup.select(listItem)
        }
    }

    @objc private func handlePresetTap(_ sender: NSButton) {
        let minutes = sender.tag
        let end = min(endPicker.dateValue, now())
        endPicker.dateValue = end
        startPicker.dateValue = end.addingTimeInterval(-TimeInterval(minutes * 60))
        updateDurationSummary()
    }

    @objc private func handleDateChanged() {
        updateDurationSummary()
    }

    @objc private func handleCancel() {
        close()
    }

    @objc private func handleSave() {
        let start = startPicker.dateValue
        let end = endPicker.dateValue
        switch RetroactiveFocusValidator.validate(start: start, end: end, now: now()) {
        case .failure(let error):
            errorLabel.stringValue = error.localizedDescription
            errorLabel.isHidden = false
            return
        case .success:
            break
        }

        let selectedTask: WorkspaceTaskItem? = {
            guard let id = taskPopup.selectedItem?.representedObject as? UUID else { return nil }
            return availableTasks.first(where: { $0.id == id })
        }()
        let selectedListId: UUID? = {
            guard let id = listPopup.selectedItem?.representedObject as? UUID else { return selectedTask?.listId }
            return id
        }()
        let typedTitle = titleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = typedTitle.isEmpty ? selectedTask?.title : typedTitle

        do {
            _ = try focusRecorder.recordManual(
                taskId: selectedTask?.id,
                listId: selectedListId,
                taskTitle: resolvedTitle,
                from: start,
                to: end
            )
            close()
        } catch {
            errorLabel.stringValue = error.localizedDescription
            errorLabel.isHidden = false
        }
    }
}
