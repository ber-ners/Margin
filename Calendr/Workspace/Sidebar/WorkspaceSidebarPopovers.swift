//
//  WorkspaceSidebarPopovers.swift
//  Calendr
//

import AppKit
import QuartzCore
import RxSwift

final class TaskSessionEditor: NSView {
    private final class Rows: NSView {
        override var isFlipped: Bool { true }
    }

    private let calendar: Calendar
    private let rows = Rows()
    private var controls: [(date: NSDatePicker, minutes: NSTextField, remove: NSButton)] = []

    var sessions: [(start: Date, minutes: Int)] {
        controls.map {
            let start = calendar.dateInterval(of: .minute, for: $0.date.dateValue)?.start ?? $0.date.dateValue
            return (start, Int($0.minutes.stringValue.trimmingCharacters(in: .whitespaces)) ?? 0)
        }
    }

    init(calendar: Calendar, start: Date, minutes: Int) {
        self.calendar = calendar
        super.init(frame: NSRect(x: 0, y: 0, width: 370, height: 180))
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 36, width: 370, height: 144))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.documentView = rows
        addSubview(scroll)
        let add = NSButton(title: Strings.Workspace.anotherDay, target: self, action: #selector(addDay))
        add.sizeToFit()
        addSubview(add)
        append(start: start, minutes: minutes)
        addDay()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func addDay() {
        guard let last = sessions.last, let next = calendar.date(byAdding: .day, value: 1, to: last.start) else { return }
        append(start: next, minutes: last.minutes)
    }

    private func append(start: Date, minutes: Int) {
        let date = NSDatePicker()
        date.datePickerStyle = .textFieldAndStepper
        date.datePickerElements = [.yearMonthDay, .hourMinute]
        date.calendar = calendar
        date.timeZone = calendar.timeZone
        date.dateValue = start
        let field = NSTextField(string: String(minutes))
        field.setAccessibilityLabel(Strings.Workspace.dropDuration)
        let remove = NSButton(title: "−", target: self, action: #selector(removeDay(_:)))
        remove.toolTip = Strings.Workspace.removeSlot
        remove.setAccessibilityLabel(Strings.Workspace.removeSlot)
        controls.append((date, field, remove))
        rows.addSubview(date)
        rows.addSubview(field)
        rows.addSubview(remove)
        arrange()
        rows.scrollToVisible(date.frame)
    }

    @objc private func removeDay(_ sender: NSButton) {
        guard controls.count > 1, let index = controls.firstIndex(where: { $0.remove === sender }) else { return }
        let row = controls.remove(at: index)
        row.date.removeFromSuperview()
        row.minutes.removeFromSuperview()
        row.remove.removeFromSuperview()
        arrange()
    }

    private func arrange() {
        rows.frame.size = NSSize(width: 350, height: max(144, CGFloat(controls.count) * 36))
        for (index, row) in controls.enumerated() {
            let y = CGFloat(index) * 36 + 4
            row.date.frame = NSRect(x: 0, y: y, width: 242, height: 26)
            row.minutes.frame = NSRect(x: 248, y: y, width: 58, height: 24)
            row.remove.frame = NSRect(x: 310, y: y, width: 38, height: 26)
            row.remove.isEnabled = controls.count > 1
        }
    }
}

final class NewListPopoverViewController: NSViewController, NSTextFieldDelegate {

    private let onCreate: (String, String) -> Void
    private let nameBox = NSView()
    private let nameField = NSTextField()
    private let createButton = PopoverCircleIconButton(cursor: .pointingHand)
    private var selectedHex = MarginTheme.presetPaletteHexes[0].hex
    private var swatchButtons: [(button: NSButton, hex: String)] = []

    init(onCreate: @escaping (String, String) -> Void) {
        self.onCreate = onCreate
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let root = AppearanceObservingView(frame: NSRect(x: 0, y: 0, width: 236, height: 118))
        root.onAppearanceChanged = { [weak self] in
            self?.applyTheme()
        }
        view = root

        nameBox.wantsLayer = true
        nameBox.layer?.cornerRadius = 8
        nameBox.layer?.borderWidth = 1
        nameBox.height(equalTo: 34)

        nameField.isBordered = false
        nameField.drawsBackground = false
        nameField.focusRingType = .none
        nameField.font = .systemFont(ofSize: 13)
        nameField.placeholderString = Strings.Workspace.listNamePlaceholder
        nameField.delegate = self

        nameBox.addSubview(nameField)
        nameField.edges(equalTo: nameBox, margins: .init(horizontal: 10, vertical: 7))

        let swatchStack = NSStackView(.vertical).with(spacing: 8)
        var swatchRow = NSStackView(.horizontal).with(spacing: 8)
        swatchStack.addArrangedSubview(swatchRow)
        for (index, preset) in MarginTheme.presetPaletteHexes.enumerated() {
            let btn = CursorButton(cursor: .pointingHand)
            btn.title = ""
            btn.isBordered = false
            btn.wantsLayer = true
            btn.layer?.cornerRadius = 9
            btn.layer?.backgroundColor = (MarginTheme.color(fromHex: preset.hex) ?? .systemBlue).cgColor
            btn.layer?.borderWidth = preset.hex == selectedHex ? 2 : 0
            btn.layer?.borderColor = NSColor.white.cgColor
            btn.size(equalTo: 18)
            btn.target = self
            btn.action = #selector(selectSwatch(_:))
            swatchButtons.append((btn, preset.hex))
            btn.toolTip = preset.name
            btn.setAccessibilityLabel(preset.name)
            if index > 0 && index.isMultiple(of: 6) {
                swatchRow = NSStackView(.horizontal).with(spacing: 8)
                swatchStack.addArrangedSubview(swatchRow)
            }
            swatchRow.addArrangedSubview(btn)
        }

        createButton.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: Strings.Workspace.createList)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold))
        createButton.imagePosition = .imageOnly
        createButton.imageScaling = .scaleProportionallyDown
        createButton.isBordered = false
        createButton.wantsLayer = true
        createButton.layer?.cornerRadius = 14
        createButton.layer?.borderWidth = 1
        createButton.toolTip = Strings.Workspace.createList
        createButton.setAccessibilityLabel(Strings.Workspace.createList)
        createButton.keyEquivalent = "\r"
        createButton.target = self
        createButton.action = #selector(handleCreate)
        createButton.size(equalTo: 28)

        let bottomRow = NSStackView(views: [swatchStack, .spacer, createButton])
            .with(alignment: .centerY)

        let stack = NSStackView(views: [nameBox, bottomRow])
            .with(orientation: .vertical)
            .with(alignment: .width)
            .with(spacing: 12)
        view.addSubview(stack)
        stack.edges(equalTo: view, margins: .init(horizontal: 14, vertical: 14))
        applyTheme()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(nameField)
    }

    private func applyTheme() {
        let isDark = MarginTheme.isDark(view.effectiveAppearance)
        nameBox.layer?.backgroundColor = MarginTheme.inputBackground(isDark: isDark).cgColor
        nameBox.layer?.borderColor = MarginTheme.hairlineColor(isDark: isDark).cgColor
        nameField.textColor = MarginTheme.primaryText(isDark: isDark)
        nameField.placeholderAttributedString = NSAttributedString(
            string: Strings.Workspace.listNamePlaceholder,
            attributes: [
                .foregroundColor: MarginTheme.secondaryText(isDark: isDark),
                .font: NSFont.systemFont(ofSize: 13)
            ]
        )
        createButton.layer?.backgroundColor = MarginTheme.nestedOverlay(isDark: isDark, alpha: 0.08).cgColor
        createButton.layer?.borderColor = MarginTheme.hairlineColor(isDark: isDark).cgColor
        createButton.contentTintColor = MarginTheme.primaryText(isDark: isDark)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            handleCreate()
            return true
        }
        return false
    }

    @objc private func selectSwatch(_ sender: NSButton) {
        for entry in swatchButtons {
            if entry.button === sender {
                selectedHex = entry.hex
                entry.button.layer?.borderWidth = 2
            } else {
                entry.button.layer?.borderWidth = 0
            }
        }
    }

    @objc private func handleCreate() {
        let trimmed = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onCreate(trimmed, selectedHex)
    }
}

private final class PopoverCircleIconButton: CursorButton {
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }
}

final class WorkspaceSnapSliderViewController: NSViewController {

    private let viewModel: WorkspaceViewModel
    private let slider = NSSlider(value: 15, minValue: 0, maxValue: 60, target: nil, action: nil)
    private let valueLabel = NSTextField(labelWithString: "")
    private let toggleButton = NSButton(title: "", target: nil, action: nil)
    private let disposeBag = DisposeBag()

    init(viewModel: WorkspaceViewModel) {
        self.viewModel = viewModel
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 132))
        root.wantsLayer = true
        view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let isDark = MarginTheme.isDark(view.effectiveAppearance)
        view.layer?.backgroundColor = MarginTheme.popoverBackground(isDark: isDark).cgColor

        let titleLabel = NSTextField(labelWithString: Strings.Workspace.snapTitle)
        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLabel.textColor = MarginTheme.secondaryText(isDark: isDark)

        valueLabel.font = .systemFont(ofSize: 12, weight: .medium)
        valueLabel.textColor = MarginTheme.primaryText(isDark: isDark)
        valueLabel.alignment = .right

        slider.allowsTickMarkValuesOnly = true
        slider.numberOfTickMarks = 13 // 0, 5, 10 ... 60 minutes
        slider.controlSize = .small
        slider.refusesFirstResponder = true
        slider.target = self
        slider.action = #selector(sliderChanged)

        let lowLabel = NSTextField(labelWithString: Strings.workspaceDurationLow)
        let highLabel = NSTextField(labelWithString: Strings.workspaceDurationHigh)
        for label in [lowLabel, highLabel] {
            label.font = .systemFont(ofSize: 10)
            label.textColor = MarginTheme.secondaryText(isDark: isDark)
        }

        let separator = NSView()
        separator.wantsLayer = true
        separator.layer?.backgroundColor = MarginTheme.hairlineColor(isDark: isDark).cgColor
        separator.height(equalTo: 1)

        toggleButton.isBordered = false
        toggleButton.font = .systemFont(ofSize: 12)
        toggleButton.contentTintColor = MarginTheme.secondaryText(isDark: isDark)
        toggleButton.target = self
        toggleButton.action = #selector(toggleCompleted)

        let header = NSStackView(views: [titleLabel, .spacer, valueLabel])
        let ticks = NSStackView(views: [lowLabel, .spacer, highLabel])
        let stack = NSStackView(views: [header, slider, ticks, separator, toggleButton])
            .with(orientation: .vertical)
            .with(alignment: .width)
            .with(spacing: 8)
        view.addSubview(stack)
        stack.edges(equalTo: view, margins: NSEdgeInsets(top: 14, left: 16, bottom: 12, right: 16))

        viewModel.snapInterval
            .observe(on: MainScheduler.instance)
            .bind { [weak self] interval in
                guard let self else { return }
                slider.integerValue = interval.minutes
                valueLabel.stringValue = Self.snapText(interval.minutes)
            }
            .disposed(by: disposeBag)

        viewModel.selectedBucket.map { $0 != .completed }
            .bind(to: toggleButton.rx.isEnabled)
            .disposed(by: disposeBag)

        viewModel.showCompletedTasks
            .observe(on: MainScheduler.instance)
            .bind { [weak self] show in
                self?.toggleButton.title = show ? Strings.Workspace.hideCompleted : Strings.Workspace.showCompleted
            }
            .disposed(by: disposeBag)
    }

    private static func snapText(_ minutes: Int) -> String {
        minutes == 0 ? Strings.Workspace.snapOff : Strings.Workspace.snapMinutes(minutes)
    }

    @objc private func sliderChanged() {
        viewModel.setSnapInterval(WorkspaceSnapInterval(minutes: slider.integerValue))
    }

    @objc private func toggleCompleted() {
        let current = (try? viewModel.showCompletedTasks.value()) ?? false
        viewModel.showCompletedTasks.onNext(!current)
    }
}
