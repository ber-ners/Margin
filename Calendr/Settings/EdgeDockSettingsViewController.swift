//
//  EdgeDockSettingsViewController.swift
//  Calendr
//
//  Created for Margin Edge Dock (Phase 3).
//  Public macOS APIs only.
//

import Cocoa
import KeyboardShortcuts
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

    // Content
    private let showLunarCheckbox = Checkbox(title: Strings.Settings.Calendar.showLunarCalendar)
    private let showUndatedRemindersCheckbox = Checkbox(title: Strings.Settings.EdgeDock.showUndatedReminders)

    // Modules
    private let dateModuleCheckbox = Checkbox(title: Strings.EdgeDock.Date.title)
    private let tasksModuleCheckbox = Checkbox(title: Strings.EdgeDock.Tasks.title)
    private let eventsModuleCheckbox = Checkbox(title: Strings.Settings.events)
    private let inboxModuleCheckbox = Checkbox(title: Strings.Inbox.title)
    private let quickAddModuleCheckbox = Checkbox(title: Strings.EdgeDock.QuickAdd.title)

    // Shortcuts
    private let toggleDockRecorder = KeyboardShortcuts.RecorderCocoa(for: .toggleEdgeDock)
    private let quickAddRecorder = KeyboardShortcuts.RecorderCocoa(for: .edgeDockQuickAdd)
    private let quickCaptureRecorder = KeyboardShortcuts.RecorderCocoa(for: .quickCapture)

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

        let stackView = NSStackView(
            views: Sections.create([
                makeSection(title: Strings.Settings.Tab.edgeDock, content: generalContent),
                makeSection(title: Strings.Settings.EdgeDock.modules, content: modulesContent),
                makeSection(title: Strings.Settings.Keyboard.GlobalShortcuts.title, content: shortcutsContent),
            ])
            .disposed(by: disposeBag)
        )
        .with(spacing: Constants.sectionSpacing)
        .with(orientation: .vertical)

        stackView.setHuggingPriority(.defaultHigh, for: .horizontal)
        stackView.setHuggingPriority(.required, for: .vertical)

        view.addSubview(stackView)
        stackView.edges(equalTo: view)
        configureAccessibility()
    }

    private func configureAccessibility() {
        enabledCheckbox.setAccessibilityIdentifier("settings.edgeDock.enabled")
        enabledCheckbox.setAccessibilityHelp("Enable or disable the screen-edge dock")

        modeDropdown.setAccessibilityLabel("Edge Dock Behavior")
        modeDropdown.setAccessibilityIdentifier("settings.edgeDock.mode")

        sideDropdown.setAccessibilityLabel("Screen Edge")
        sideDropdown.setAccessibilityIdentifier("settings.edgeDock.side")

        sizeDropdown.setAccessibilityLabel("Dock Size")
        sizeDropdown.setAccessibilityIdentifier("settings.edgeDock.size")

        showLunarCheckbox.setAccessibilityIdentifier("settings.edgeDock.showLunar")
        showUndatedRemindersCheckbox.setAccessibilityIdentifier("settings.edgeDock.showUndatedReminders")

        dateModuleCheckbox.setAccessibilityLabel("Date module")
        dateModuleCheckbox.setAccessibilityIdentifier("settings.edgeDock.module.date")
        tasksModuleCheckbox.setAccessibilityLabel("Tasks module")
        tasksModuleCheckbox.setAccessibilityIdentifier("settings.edgeDock.module.tasks")
        eventsModuleCheckbox.setAccessibilityLabel("Events module")
        eventsModuleCheckbox.setAccessibilityIdentifier("settings.edgeDock.module.events")
        inboxModuleCheckbox.setAccessibilityLabel("Inbox module")
        inboxModuleCheckbox.setAccessibilityIdentifier("settings.edgeDock.module.inbox")
        quickAddModuleCheckbox.setAccessibilityLabel("Quick Add module")
        quickAddModuleCheckbox.setAccessibilityIdentifier("settings.edgeDock.module.quickAdd")

        toggleDockRecorder.setAccessibilityLabel("Toggle Edge Dock shortcut")
        toggleDockRecorder.setAccessibilityIdentifier("settings.edgeDock.shortcut.toggle")
        quickAddRecorder.setAccessibilityLabel("Edge Dock Quick Add shortcut")
        quickAddRecorder.setAccessibilityIdentifier("settings.edgeDock.shortcut.quickAdd")
        quickCaptureRecorder.setAccessibilityLabel("Quick Capture shortcut")
        quickCaptureRecorder.setAccessibilityIdentifier("settings.edgeDock.shortcut.quickCapture")

        enabledCheckbox.nextKeyView = modeDropdown
        modeDropdown.nextKeyView = sideDropdown
        sideDropdown.nextKeyView = sizeDropdown
        sizeDropdown.nextKeyView = showLunarCheckbox
        showLunarCheckbox.nextKeyView = showUndatedRemindersCheckbox
        showUndatedRemindersCheckbox.nextKeyView = dateModuleCheckbox
        dateModuleCheckbox.nextKeyView = tasksModuleCheckbox
        tasksModuleCheckbox.nextKeyView = eventsModuleCheckbox
        eventsModuleCheckbox.nextKeyView = inboxModuleCheckbox
        inboxModuleCheckbox.nextKeyView = quickAddModuleCheckbox
        quickAddModuleCheckbox.nextKeyView = toggleDockRecorder
        toggleDockRecorder.nextKeyView = quickAddRecorder
        quickAddRecorder.nextKeyView = quickCaptureRecorder
    }

    private lazy var generalContent: NSView = {
        modeDropdown.isBordered = false
        modeDropdown.setContentHuggingPriority(.required, for: .horizontal)

        sideDropdown.isBordered = false
        sideDropdown.setContentHuggingPriority(.required, for: .horizontal)

        sizeDropdown.isBordered = false
        sizeDropdown.setContentHuggingPriority(.required, for: .horizontal)

        return NSStackView(views: [
            enabledCheckbox,
            NSStackView(views: [modeLabel, .spacer, modeDropdown]),
            NSStackView(views: [sideLabel, .spacer, sideDropdown]),
            NSStackView(views: [sizeLabel, .spacer, sizeDropdown]),
            showLunarCheckbox,
            showUndatedRemindersCheckbox,
        ])
        .with(orientation: .vertical)
    }()

    private lazy var modulesContent: NSView = {
        NSStackView(views: [
            dateModuleCheckbox,
            tasksModuleCheckbox,
            eventsModuleCheckbox,
            inboxModuleCheckbox,
            quickAddModuleCheckbox,
        ])
        .with(orientation: .vertical)
    }()

    private lazy var shortcutsContent: NSView = {
        NSStackView(views: [
            makeShortcutRow(title: Strings.Settings.EdgeDock.toggleShortcut, recorder: toggleDockRecorder),
            makeShortcutRow(title: Strings.Settings.EdgeDock.quickAddShortcut, recorder: quickAddRecorder),
            makeShortcutRow(title: Strings.Inbox.quickCapture, recorder: quickCaptureRecorder),
        ])
        .with(orientation: .vertical)
        .with(alignment: .width)
    }()

    private func makeShortcutRow(title: String, recorder: KeyboardShortcuts.RecorderCocoa) -> NSView {
        let label = Label(text: title, font: .systemFont(ofSize: 13))
        recorder.controlSize = .small
        recorder.font = .systemFont(ofSize: 12)
        recorder.setContentHuggingPriority(.required, for: .horizontal)
        return NSStackView(views: [label, .spacer, recorder])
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

        bind(
            control: showUndatedRemindersCheckbox,
            observable: viewModel.edgeDockShowUndatedReminders,
            observer: viewModel.toggleEdgeDockShowUndatedReminders
        )
        .disposed(by: disposeBag)

        setUpDropdown(
            modeDropdown,
            options: [
                (EdgeDockMode.autoHide.rawValue, "Auto-Hide"),
                (EdgeDockMode.always.rawValue, "Always Visible"),
                (EdgeDockMode.alwaysExceptFullScreen.rawValue, "Hide in Full Screen"),
            ],
            observable: viewModel.edgeDockMode,
            observer: viewModel.edgeDockModeObserver
        )

        setUpDropdown(
            sideDropdown,
            options: [
                (EdgeDockSide.right.rawValue, "Right"),
                (EdgeDockSide.left.rawValue, "Left"),
            ],
            observable: viewModel.edgeDockSide,
            observer: viewModel.edgeDockSideObserver
        )

        setUpDropdown(
            sizeDropdown,
            options: [
                (EdgeDockSize.small.rawValue, "Small"),
                (EdgeDockSize.medium.rawValue, "Medium"),
                (EdgeDockSize.large.rawValue, "Large"),
                (EdgeDockSize.custom.rawValue, "Custom"),
            ],
            observable: viewModel.edgeDockSize,
            observer: viewModel.edgeDockSizeObserver
        )

        setUpModuleCheckboxes()

        let dependentControls: [NSControl] = [
            modeDropdown,
            sideDropdown,
            sizeDropdown,
            showLunarCheckbox,
            showUndatedRemindersCheckbox,
            dateModuleCheckbox,
            tasksModuleCheckbox,
            eventsModuleCheckbox,
            inboxModuleCheckbox,
            quickAddModuleCheckbox,
        ]
        for control in dependentControls {
            viewModel.edgeDockEnabled
                .bind(to: control.rx.isEnabled)
                .disposed(by: disposeBag)
        }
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
            (.inbox, inboxModuleCheckbox),
            (.quickAdd, quickAddModuleCheckbox),
        ]
        let canonicalOrder = modulePairs.map(\.kind.rawValue)

        for (kind, checkbox) in modulePairs {
            viewModel.edgeDockEnabledModules
                .map { $0.contains(kind.rawValue) ? .on : .off }
                .bind(to: checkbox.rx.state)
                .disposed(by: disposeBag)

            checkbox.rx.state
                .skip(1)
                .withLatestFrom(viewModel.edgeDockEnabledModules) { state, current in
                    var active = Set(current)
                    if state == .on {
                        active.insert(kind.rawValue)
                    } else {
                        active.remove(kind.rawValue)
                    }
                    let ordered = canonicalOrder.filter { active.contains($0) }
                    let extras = current.filter { !canonicalOrder.contains($0) && active.contains($0) }
                    return ordered + extras
                }
                .bind(to: viewModel.edgeDockEnabledModulesObserver)
                .disposed(by: disposeBag)
        }
    }
}
