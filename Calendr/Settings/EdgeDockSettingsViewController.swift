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

    // General
    private let enabledCheckbox = Checkbox(title: Strings.Settings.EdgeDock.enable)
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

    init(viewModel: SettingsViewModel) {
        self.viewModel = viewModel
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
            makeSection(title: Strings.Settings.EdgeDock.modules, content: modulesContent)
        ])
        configureAccessibility()
    }

    private func configureAccessibility() {
        enabledCheckbox.setAccessibilityIdentifier("settings.edgeDock.enabled")
        enabledCheckbox.setAccessibilityHelp(Strings.Settings.EdgeDock.enable)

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

        enabledCheckbox.nextKeyView = modeDropdown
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
        modeDropdown.isBordered = false
        modeDropdown.setContentHuggingPriority(.required, for: .horizontal)

        sideDropdown.isBordered = false
        sideDropdown.setContentHuggingPriority(.required, for: .horizontal)

        sizeDropdown.isBordered = false
        sizeDropdown.setContentHuggingPriority(.required, for: .horizontal)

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
        alignSliderTitles([blurRow, opacityRow])

        let stack = NSStackView(views: [
            enabledCheckbox,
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

        stretchArrangedSubviews(in: stack, matching: [modeRow, sideRow, sizeRow, blurRow, opacityRow])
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
            modeDropdown,
            sideDropdown,
            sizeDropdown,
            blurSlider,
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
                self?.blurValueLabel.textColor = enabled ? .secondaryLabelColor : .tertiaryLabelColor
                self?.opacityValueLabel.textColor = enabled ? .secondaryLabelColor : .tertiaryLabelColor
            }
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
