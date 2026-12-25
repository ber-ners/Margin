//
//  EdgeDockSettingsViewController.swift
//  Calendr
//
//  Created for Margin Edge Dock (Phase 3).
//  Public macOS APIs only.
//

import Cocoa
import RxSwift

final class EdgeDockSettingsViewController: NSViewController, SettingsUI {

    private let disposeBag = DisposeBag()
    private let viewModel: SettingsViewModel
    private let onOpenRetroactiveLog: (() -> Void)?

    // General
    private let enabledCheckbox = Checkbox(title: Strings.Settings.EdgeDock.enable)
    private let styleLabel = Label(text: Strings.Settings.EdgeDock.style)
    private let styleDropdown = Dropdown()
    private let modeLabel = Label(text: Strings.Settings.EdgeDock.behavior)
    private let modeDropdown = Dropdown()
    private let sideLabel = Label(text: Strings.Settings.EdgeDock.screenEdge)
    private let sideDropdown = Dropdown()
    private let sizeLabel = Label(text: Strings.Settings.EdgeDock.dockSize)
    private let sizeDropdown = Dropdown()
    private let blurSlider = Slider.makeContinuous()
    private let blurValueLabel = Label(text: "100%")
    private let opacitySlider = Slider.makeContinuous()
    private let opacityValueLabel = Label(text: "78%")

    // Content
    private let showLunarCheckbox = Checkbox(title: Strings.Settings.Calendar.showLunarCalendar)

    // Modules
    private let dateModuleCheckbox = Checkbox(title: Strings.EdgeDock.Date.title)
    private let tasksModuleCheckbox = Checkbox(title: Strings.EdgeDock.Tasks.title)
    private let eventsModuleCheckbox = Checkbox(title: Strings.Settings.events)
    private let pomodoroModuleCheckbox = Checkbox(title: Strings.EdgeDock.Pomodoro.title)

    // Flow Focus Engine
    private let focusMenuBarCapsuleCheckbox = Checkbox(title: Strings.FocusEngine.settingsMenuBarCapsule)
    private let focusOverflowCheckbox = Checkbox(title: Strings.FocusEngine.settingsOverflow)
    private let focusAutoBreakCheckbox = Checkbox(title: Strings.FocusEngine.settingsAutoBreak)
    private let shortBreakLabel = Label(text: Strings.FocusEngine.settingsShortBreak)
    private let shortBreakValueLabel = Label(text: "5m")
    private let shortBreakStepper = NSStepper()
    private let longBreakLabel = Label(text: Strings.FocusEngine.settingsLongBreak)
    private let longBreakValueLabel = Label(text: "15m")
    private let longBreakStepper = NSStepper()
    private let breakIntervalLabel = Label(text: Strings.FocusEngine.settingsLongBreakInterval)
    private let breakIntervalValueLabel = Label(text: "4")
    private let breakIntervalStepper = NSStepper()
    private let startShortcutField = NSTextField()
    private let endShortcutField = NSTextField()
    private let retroactiveLogButton = NSButton(title: Strings.FocusEngine.retroactiveLogTitle, target: nil, action: nil)

    // Desktop Sticky Widget
    private let stickyEnabledCheckbox = Checkbox(title: Strings.DesktopSticky.settingsEnable)
    private let stickyStyleLabel = Label(text: Strings.DesktopSticky.settingsStyle)
    private let stickyStyleDropdown = Dropdown()
    private let stickyLayerLabel = Label(text: Strings.DesktopSticky.settingsLayer)
    private let stickyLayerDropdown = Dropdown()
    private let stickySizeLabel = Label(text: Strings.DesktopSticky.settingsSize)
    private let stickySizeDropdown = Dropdown()
    private let stickyLockedCheckbox = Checkbox(title: Strings.DesktopSticky.lockPosition)
    private let stickyOpacitySlider = Slider.makeContinuous()
    private let stickyOpacityValueLabel = Label(text: "84%")
    private let stickyGoalLabel = Label(text: Strings.DesktopSticky.settingsDailyGoal)
    private let stickyGoalValueLabel = Label(text: "120m")
    private let stickyGoalStepper = NSStepper()

    init(viewModel: SettingsViewModel, onOpenRetroactiveLog: (() -> Void)? = nil) {
        self.viewModel = viewModel
        self.onOpenRetroactiveLog = onOpenRetroactiveLog
        super.init(nibName: nil, bundle: nil)
        title = Strings.Settings.Tab.edgeDock
        setUpBindings()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        installSections([
            makeCard(generalContent),
            makeSection(title: Strings.Settings.EdgeDock.modules, content: modulesContent),
            makeSection(title: Strings.DesktopSticky.sectionTitle, content: desktopStickyContent),
            makeSection(title: Strings.FocusEngine.sectionTitle, content: focusEngineContent)
        ])
        configureAccessibility()
    }

    private func configureAccessibility() {
        enabledCheckbox.setAccessibilityIdentifier("settings.edgeDock.enabled")
        enabledCheckbox.setAccessibilityHelp(Strings.Settings.EdgeDock.enable)

        styleDropdown.setAccessibilityLabel(Strings.Settings.EdgeDock.style)
        styleDropdown.setAccessibilityIdentifier("settings.edgeDock.style")

        modeDropdown.setAccessibilityLabel(Strings.Settings.EdgeDock.behavior)
        modeDropdown.setAccessibilityIdentifier("settings.edgeDock.mode")

        sideDropdown.setAccessibilityLabel(Strings.Settings.EdgeDock.screenEdge)
        sideDropdown.setAccessibilityIdentifier("settings.edgeDock.side")

        sizeDropdown.setAccessibilityLabel(Strings.Settings.EdgeDock.dockSize)
        sizeDropdown.setAccessibilityIdentifier("settings.edgeDock.size")

        blurSlider.setAccessibilityLabel(Strings.Settings.Appearance.backgroundBlur)
        blurSlider.setAccessibilityIdentifier("settings.edgeDock.glassBlur")

        opacitySlider.setAccessibilityLabel(Strings.Settings.Appearance.backgroundOpacity)
        opacitySlider.setAccessibilityIdentifier("settings.edgeDock.glassOpacity")

        showLunarCheckbox.setAccessibilityIdentifier("settings.edgeDock.showLunar")

        dateModuleCheckbox.setAccessibilityLabel(Strings.EdgeDock.Date.title)
        dateModuleCheckbox.setAccessibilityIdentifier("settings.edgeDock.module.date")
        tasksModuleCheckbox.setAccessibilityLabel(Strings.EdgeDock.Tasks.title)
        tasksModuleCheckbox.setAccessibilityIdentifier("settings.edgeDock.module.tasks")
        eventsModuleCheckbox.setAccessibilityLabel(Strings.Settings.events)
        eventsModuleCheckbox.setAccessibilityIdentifier("settings.edgeDock.module.events")
        pomodoroModuleCheckbox.setAccessibilityLabel(Strings.EdgeDock.Pomodoro.title)
        pomodoroModuleCheckbox.setAccessibilityIdentifier("settings.edgeDock.module.pomodoro")

        enabledCheckbox.nextKeyView = styleDropdown
        styleDropdown.nextKeyView = modeDropdown
        modeDropdown.nextKeyView = sideDropdown
        sideDropdown.nextKeyView = sizeDropdown
        sizeDropdown.nextKeyView = blurSlider
        blurSlider.nextKeyView = opacitySlider
        opacitySlider.nextKeyView = showLunarCheckbox
        showLunarCheckbox.nextKeyView = dateModuleCheckbox
        dateModuleCheckbox.nextKeyView = tasksModuleCheckbox
        tasksModuleCheckbox.nextKeyView = eventsModuleCheckbox
        eventsModuleCheckbox.nextKeyView = pomodoroModuleCheckbox
    }

    private lazy var generalContent: NSView = {
        styleDropdown.isBordered = false
        styleDropdown.setContentHuggingPriority(.required, for: .horizontal)

        modeDropdown.isBordered = false
        modeDropdown.setContentHuggingPriority(.required, for: .horizontal)

        sideDropdown.isBordered = false
        sideDropdown.setContentHuggingPriority(.required, for: .horizontal)

        sizeDropdown.isBordered = false
        sizeDropdown.setContentHuggingPriority(.required, for: .horizontal)

        let styleRow = makeSettingRow([styleLabel, .spacer, styleDropdown])
        let modeRow = makeSettingRow([modeLabel, .spacer, modeDropdown])
        let sideRow = makeSettingRow([sideLabel, .spacer, sideDropdown])
        let sizeRow = makeSettingRow([sizeLabel, .spacer, sizeDropdown])
        let blurRow = makeOpacitySliderRow(
            title: Strings.Settings.Appearance.backgroundBlur,
            slider: blurSlider,
            valueLabel: blurValueLabel
        )
        let opacityRow = makeOpacitySliderRow(
            title: Strings.Settings.Appearance.backgroundOpacity,
            slider: opacitySlider,
            valueLabel: opacityValueLabel
        )

        let stack = NSStackView(views: [
            enabledCheckbox,
            styleRow,
            modeRow,
            sideRow,
            sizeRow,
            blurRow,
            opacityRow,
            showLunarCheckbox,
        ])
        .with(orientation: .vertical)
        .with(alignment: .leading)
        .with(spacing: 12)

        stretchArrangedSubviews(in: stack, matching: [styleRow, modeRow, sideRow, sizeRow, blurRow, opacityRow])
        alignSliderTitles([blurRow, opacityRow])
        return stack
    }()

    private lazy var modulesContent: NSView = {
        NSStackView(views: [
            dateModuleCheckbox,
            tasksModuleCheckbox,
            eventsModuleCheckbox,
            pomodoroModuleCheckbox,
        ])
        .with(orientation: .vertical)
        .with(alignment: .leading)
        .with(spacing: 12)
    }()

    private lazy var desktopStickyContent: NSView = {
        stickyStyleDropdown.isBordered = false
        stickyStyleDropdown.setContentHuggingPriority(.required, for: .horizontal)
        stickyLayerDropdown.isBordered = false
        stickyLayerDropdown.setContentHuggingPriority(.required, for: .horizontal)
        stickySizeDropdown.isBordered = false
        stickySizeDropdown.setContentHuggingPriority(.required, for: .horizontal)

        stickyGoalStepper.minValue = 15
        stickyGoalStepper.maxValue = 720
        stickyGoalStepper.increment = 15
        stickyGoalStepper.valueWraps = false
        stickyGoalValueLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        stickyGoalValueLabel.textColor = .secondaryLabelColor

        let subtitle = Label(text: Strings.DesktopSticky.settingsSubtitle)
        subtitle.font = .systemFont(ofSize: 11.5)
        subtitle.textColor = .secondaryLabelColor
        subtitle.maximumNumberOfLines = 0
        subtitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let styleRow = makeSettingRow([stickyStyleLabel, .spacer, stickyStyleDropdown])
        let layerRow = makeSettingRow([stickyLayerLabel, .spacer, stickyLayerDropdown])
        let sizeRow = makeSettingRow([stickySizeLabel, .spacer, stickySizeDropdown])
        let opacityRow = makeOpacitySliderRow(
            title: Strings.Settings.Appearance.backgroundOpacity,
            slider: stickyOpacitySlider,
            valueLabel: stickyOpacityValueLabel
        )
        let goalRow = makeSettingRow([stickyGoalLabel, .spacer, stickyGoalValueLabel, stickyGoalStepper])

        let stack = NSStackView(views: [
            subtitle,
            stickyEnabledCheckbox,
            styleRow,
            layerRow,
            sizeRow,
            stickyLockedCheckbox,
            opacityRow,
            goalRow
        ])
        .with(orientation: .vertical)
        .with(alignment: .leading)
        .with(spacing: 11)

        stretchArrangedSubviews(in: stack, matching: [subtitle, styleRow, layerRow, sizeRow, opacityRow, goalRow])
        return stack
    }()

    private lazy var focusEngineContent: NSView = {
        for (stepper, minV, maxV, inc) in [
            (shortBreakStepper, 1.0, 30.0, 1.0),
            (longBreakStepper, 5.0, 60.0, 5.0),
            (breakIntervalStepper, 2.0, 8.0, 1.0)
        ] {
            stepper.minValue = minV
            stepper.maxValue = maxV
            stepper.increment = inc
            stepper.valueWraps = false
        }

        for lbl in [shortBreakValueLabel, longBreakValueLabel, breakIntervalValueLabel] {
            lbl.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            lbl.textColor = .secondaryLabelColor
        }

        startShortcutField.placeholderString = Strings.FocusEngine.settingsStartShortcutPlaceholder
        endShortcutField.placeholderString = Strings.FocusEngine.settingsEndShortcutPlaceholder
        for field in [startShortcutField, endShortcutField] {
            field.controlSize = .small
            field.width(equalTo: 180)
        }

        retroactiveLogButton.bezelStyle = .rounded
        retroactiveLogButton.controlSize = .small
        retroactiveLogButton.target = self
        retroactiveLogButton.action = #selector(handleOpenRetroactiveLog)

        let shortRow = makeSettingRow([shortBreakLabel, .spacer, shortBreakValueLabel, shortBreakStepper])
        let longRow = makeSettingRow([longBreakLabel, .spacer, longBreakValueLabel, longBreakStepper])
        let intervalRow = makeSettingRow([breakIntervalLabel, .spacer, breakIntervalValueLabel, breakIntervalStepper])
        let startShortcutRow = makeSettingRow([Label(text: Strings.FocusEngine.settingsStartShortcut), .spacer, startShortcutField])
        let endShortcutRow = makeSettingRow([Label(text: Strings.FocusEngine.settingsEndShortcut), .spacer, endShortcutField])

        var rows: [NSView] = [
            focusMenuBarCapsuleCheckbox,
            focusOverflowCheckbox,
            focusAutoBreakCheckbox,
            shortRow,
            longRow,
            intervalRow,
            startShortcutRow,
            endShortcutRow
        ]
        if onOpenRetroactiveLog != nil {
            rows.append(retroactiveLogButton)
        }

        let stack = NSStackView(views: rows)
            .with(orientation: .vertical)
            .with(alignment: .leading)
            .with(spacing: 11)

        stretchArrangedSubviews(in: stack, matching: [shortRow, longRow, intervalRow, startShortcutRow, endShortcutRow])
        return stack
    }()

    @objc private func handleOpenRetroactiveLog() {
        onOpenRetroactiveLog?()
    }

    private func setUpBindings() {
        bind(
            control: enabledCheckbox,
            observable: viewModel.edgeDockEnabled,
            observer: viewModel.toggleEdgeDockEnabled
        )
        .disposed(by: disposeBag)

        bind(
            control: showLunarCheckbox,
            observable: viewModel.edgeDockShowLunar,
            observer: viewModel.toggleEdgeDockShowLunar
        )
        .disposed(by: disposeBag)

        setUpDropdown(
            styleDropdown,
            options: EdgeDockStyle.allCases.map { ($0.rawValue, $0.localizedTitle) },
            observable: viewModel.edgeDockStyle.map(\.rawValue),
            observer: viewModel.edgeDockStyleObserver.mapObserver { EdgeDockStyle(rawValue: $0) ?? .liquidGlass }
        )

        setUpDropdown(
            modeDropdown,
            options: [
                (EdgeDockMode.autoHide.rawValue, Strings.Settings.EdgeDock.autoHide),
                (EdgeDockMode.always.rawValue, Strings.Settings.EdgeDock.alwaysVisible),
                (EdgeDockMode.alwaysExceptFullScreen.rawValue, Strings.Settings.EdgeDock.hideFullScreen),
            ],
            observable: viewModel.edgeDockMode,
            observer: viewModel.edgeDockModeObserver
        )

        setUpDropdown(
            sideDropdown,
            options: [
                (EdgeDockSide.right.rawValue, Strings.Settings.EdgeDock.right),
                (EdgeDockSide.left.rawValue, Strings.Settings.EdgeDock.left),
            ],
            observable: viewModel.edgeDockSide,
            observer: viewModel.edgeDockSideObserver
        )

        setUpDropdown(
            sizeDropdown,
            options: [
                (EdgeDockSize.small.rawValue, Strings.Settings.EdgeDock.small),
                (EdgeDockSize.medium.rawValue, Strings.Settings.EdgeDock.medium),
                (EdgeDockSize.large.rawValue, Strings.Settings.EdgeDock.large),
                (EdgeDockSize.custom.rawValue, Strings.Settings.EdgeDock.custom),
            ],
            observable: viewModel.edgeDockSize,
            observer: viewModel.edgeDockSizeObserver
        )

        setUpModuleCheckboxes()

        bindPercent(
            control: blurSlider,
            valueLabel: blurValueLabel,
            observable: viewModel.edgeDockGlassBlur,
            observer: viewModel.edgeDockGlassBlurObserver
        )
        .disposed(by: disposeBag)

        bindPercent(
            control: opacitySlider,
            valueLabel: opacityValueLabel,
            observable: viewModel.edgeDockGlassOpacity,
            observer: viewModel.edgeDockGlassOpacityObserver
        )
        .disposed(by: disposeBag)

        let dependentControls: [NSControl] = [
            styleDropdown,
            modeDropdown,
            sideDropdown,
            sizeDropdown,
            opacitySlider,
            showLunarCheckbox,
            dateModuleCheckbox,
            tasksModuleCheckbox,
            eventsModuleCheckbox,
            pomodoroModuleCheckbox,
        ]
        for control in dependentControls {
            viewModel.edgeDockEnabled
                .bind(to: control.rx.isEnabled)
                .disposed(by: disposeBag)
        }
        viewModel.edgeDockEnabled
            .bind { [weak self] enabled in
                self?.opacityValueLabel.textColor = enabled ? .secondaryLabelColor : .tertiaryLabelColor
            }
            .disposed(by: disposeBag)

        Observable.combineLatest(viewModel.edgeDockEnabled, viewModel.edgeDockStyle) { $0 && $1 == .frosted }
            .bind { [weak self] supportsBlur in
                self?.blurSlider.isEnabled = supportsBlur
                self?.blurValueLabel.textColor = supportsBlur ? .secondaryLabelColor : .tertiaryLabelColor
            }
            .disposed(by: disposeBag)

        setUpDesktopStickyBindings()
        setUpFocusEngineBindings()
    }

    private func setUpDesktopStickyBindings() {
        bind(
            control: stickyEnabledCheckbox,
            observable: viewModel.desktopStickyEnabled,
            observer: viewModel.toggleDesktopStickyEnabled
        )
        .disposed(by: disposeBag)

        bind(
            control: stickyLockedCheckbox,
            observable: viewModel.desktopStickyLocked,
            observer: viewModel.toggleDesktopStickyLocked
        )
        .disposed(by: disposeBag)

        setUpDropdown(
            stickyStyleDropdown,
            options: DesktopStickyStyle.allCases.map { ($0.rawValue, $0.localizedTitle) },
            observable: viewModel.desktopStickyStyle.map(\.rawValue),
            observer: viewModel.desktopStickyStyleObserver.mapObserver { DesktopStickyStyle(rawValue: $0) ?? .liquidGlass }
        )

        setUpDropdown(
            stickyLayerDropdown,
            options: DesktopStickyLayerMode.allCases.map { ($0.rawValue, $0.localizedTitle) },
            observable: viewModel.desktopStickyLayerMode.map(\.rawValue),
            observer: viewModel.desktopStickyLayerModeObserver.mapObserver { DesktopStickyLayerMode(rawValue: $0) ?? .desktop }
        )

        setUpDropdown(
            stickySizeDropdown,
            options: DesktopStickySize.allCases.map { ($0.rawValue, $0.localizedTitle) },
            observable: viewModel.desktopStickySize.map(\.rawValue),
            observer: viewModel.desktopStickySizeObserver.mapObserver { DesktopStickySize(rawValue: $0) ?? .medium }
        )

        stickyOpacitySlider.minValue = 30
        stickyOpacitySlider.maxValue = 100
        bindPercent(
            control: stickyOpacitySlider,
            valueLabel: stickyOpacityValueLabel,
            observable: viewModel.desktopStickyOpacity,
            observer: viewModel.desktopStickyOpacityObserver
        )
        .disposed(by: disposeBag)

        viewModel.desktopStickyDailyGoalMinutes
            .observe(on: MainScheduler.instance)
            .bind { [weak self] mins in
                self?.stickyGoalStepper.integerValue = mins
                self?.stickyGoalValueLabel.stringValue = AnalyticsFormat.duration(TimeInterval(mins * 60))
            }
            .disposed(by: disposeBag)

        stickyGoalStepper.rx.controlProperty(getter: \.integerValue, setter: { $0.integerValue = $1 })
            .skip(1)
            .bind(to: viewModel.desktopStickyDailyGoalMinutesObserver)
            .disposed(by: disposeBag)

        for control in [stickyStyleDropdown, stickyLayerDropdown, stickySizeDropdown, stickyLockedCheckbox, stickyOpacitySlider, stickyGoalStepper] as [NSControl] {
            viewModel.desktopStickyEnabled
                .bind(to: control.rx.isEnabled)
                .disposed(by: disposeBag)
        }
    }

    private func setUpFocusEngineBindings() {
        bind(
            control: focusMenuBarCapsuleCheckbox,
            observable: viewModel.pomodoroShowMenuBarCapsule,
            observer: viewModel.togglePomodoroShowMenuBarCapsule
        )
        .disposed(by: disposeBag)

        bind(
            control: focusOverflowCheckbox,
            observable: viewModel.pomodoroOverflowEnabled,
            observer: viewModel.togglePomodoroOverflowEnabled
        )
        .disposed(by: disposeBag)

        bind(
            control: focusAutoBreakCheckbox,
            observable: viewModel.pomodoroAutoStartBreak,
            observer: viewModel.togglePomodoroAutoStartBreak
        )
        .disposed(by: disposeBag)

        viewModel.pomodoroShortBreakMinutes
            .observe(on: MainScheduler.instance)
            .bind { [weak self] mins in
                self?.shortBreakStepper.integerValue = mins
                self?.shortBreakValueLabel.stringValue = "\(mins)m"
            }
            .disposed(by: disposeBag)
        shortBreakStepper.rx.controlProperty(getter: \.integerValue, setter: { $0.integerValue = $1 })
            .skip(1)
            .bind(to: viewModel.pomodoroShortBreakMinutesObserver)
            .disposed(by: disposeBag)

        viewModel.pomodoroLongBreakMinutes
            .observe(on: MainScheduler.instance)
            .bind { [weak self] mins in
                self?.longBreakStepper.integerValue = mins
                self?.longBreakValueLabel.stringValue = "\(mins)m"
            }
            .disposed(by: disposeBag)
        longBreakStepper.rx.controlProperty(getter: \.integerValue, setter: { $0.integerValue = $1 })
            .skip(1)
            .bind(to: viewModel.pomodoroLongBreakMinutesObserver)
            .disposed(by: disposeBag)

        viewModel.pomodoroLongBreakInterval
            .observe(on: MainScheduler.instance)
            .bind { [weak self] count in
                self?.breakIntervalStepper.integerValue = count
                self?.breakIntervalValueLabel.stringValue = "\(count)"
            }
            .disposed(by: disposeBag)
        breakIntervalStepper.rx.controlProperty(getter: \.integerValue, setter: { $0.integerValue = $1 })
            .skip(1)
            .bind(to: viewModel.pomodoroLongBreakIntervalObserver)
            .disposed(by: disposeBag)

        viewModel.pomodoroStartShortcut
            .observe(on: MainScheduler.instance)
            .bind { [weak self] val in
                guard let self, self.startShortcutField.stringValue != val else { return }
                self.startShortcutField.stringValue = val
            }
            .disposed(by: disposeBag)
        startShortcutField.rx.text.skip(1).skipNil()
            .bind(to: viewModel.pomodoroStartShortcutObserver)
            .disposed(by: disposeBag)

        viewModel.pomodoroEndShortcut
            .observe(on: MainScheduler.instance)
            .bind { [weak self] val in
                guard let self, self.endShortcutField.stringValue != val else { return }
                self.endShortcutField.stringValue = val
            }
            .disposed(by: disposeBag)
        endShortcutField.rx.text.skip(1).skipNil()
            .bind(to: viewModel.pomodoroEndShortcutObserver)
            .disposed(by: disposeBag)
    }

    private func setUpDropdown(
        _ dropdown: Dropdown,
        options: [(value: String, title: String)],
        observable: Observable<String>,
        observer: AnyObserver<String>
    ) {
        dropdown.addItems(withTitles: options.map { "\($0.title) " })

        let control = dropdown.rx.controlProperty(
            getter: \.indexOfSelectedItem,
            setter: { $0.selectItem(at: $1) }
        )

        control
            .skip(1)
            .compactMap { options[safe: $0]?.value }
            .bind(to: observer)
            .disposed(by: disposeBag)

        observable
            .compactMap { value in options.firstIndex(where: { $0.value == value }) }
            .bind(to: control)
            .disposed(by: disposeBag)
    }

    private func setUpModuleCheckboxes() {
        let modulePairs: [(kind: EdgeDockModuleKind, checkbox: NSButton)] = [
            (.date, dateModuleCheckbox),
            (.tasks, tasksModuleCheckbox),
            (.events, eventsModuleCheckbox),
            (.pomodoro, pomodoroModuleCheckbox),
        ]

        for (kind, checkbox) in modulePairs {
            viewModel.edgeDockEnabledModules
                .map { $0.contains(kind.rawValue) ? .on : .off }
                .bind(to: checkbox.rx.state)
                .disposed(by: disposeBag)

            checkbox.rx.state
                .skip(1)
                .withLatestFrom(viewModel.edgeDockEnabledModules) { state, current in
                    Self.enabledModules(current, updating: kind, isEnabled: state == .on)
                }
                .bind(to: viewModel.edgeDockEnabledModulesObserver)
                .disposed(by: disposeBag)
        }
    }

    nonisolated static func enabledModules(_ current: [String], updating kind: EdgeDockModuleKind, isEnabled: Bool) -> [String] {
        let canonicalOrder = EdgeDockModuleKind.activeDockCases.map(\.rawValue)
        var active = Set(current)
        if isEnabled {
            active.insert(kind.rawValue)
        } else {
            active.remove(kind.rawValue)
        }
        let ordered = canonicalOrder.filter { active.contains($0) }
        let extras = current.filter { !canonicalOrder.contains($0) && active.contains($0) }
        return ordered + extras
    }
}
