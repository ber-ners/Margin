//
//  AppearanceViewController.swift
//  Calendr
//
//  Created by Paker on 21/09/2024.
//

import Cocoa
import RxSwift

class AppearanceViewController: NSViewController, SettingsUI {

    private let disposeBag = DisposeBag()

    private let viewModel: SettingsViewModel
    private let additionalRevealWindows: () -> [NSWindow]
    private var currentAppearanceMode: AppearanceMode?
    private var currentWorkspaceAppearance: WorkspaceAppearance?

    // Transparency
    private let transparencySlider = Slider.make(minValue: 0, maxValue: 5, numberOfTickMarks: 6)
    private let workspaceBlurSlider = Slider.makeContinuous()
    private let workspaceBlurLabel = Label(text: "80%")
    private let workspaceOpacitySlider = Slider.makeContinuous()
    private let workspaceOpacityLabel = Label(text: "35%")
    private let edgeDockStyleLabel = Label(text: Strings.Settings.Appearance.edgeDockStyle)
    private let edgeDockStyleDropdown = Dropdown()
    private let edgeDockBlurSlider = Slider.makeContinuous()
    private let edgeDockBlurLabel = Label(text: "100%")
    private let edgeDockOpacitySlider = Slider.makeContinuous()
    private let edgeDockOpacityLabel = Label(text: "78%")

    // Accessibility
    private let textScalingSlider = Slider.make(minValue: 1, maxValue: 1.6, numberOfTickMarks: 13)

    // Menu bar
    private let menuBarTextScalingSlider = Slider.make(minValue: 1.2, maxValue: 1.6, numberOfTickMarks: 13)

    // Calendar
    private let calendarScalingSlider = Slider.make(minValue: 1, maxValue: 1.6, numberOfTickMarks: 13)
    private let calendarTextScalingSlider = Slider.make(minValue: 1, maxValue: 1.6, numberOfTickMarks: 13)

    init(
        viewModel: SettingsViewModel,
        additionalRevealWindows: @escaping () -> [NSWindow] = { [] }
    ) {

        self.viewModel = viewModel
        self.additionalRevealWindows = additionalRevealWindows

        super.init(nibName: nil, bundle: nil)

        setUpBindings()
    }

    override func viewDidLoad() {

        super.viewDidLoad()

        installSections([
            makeCard(themeButtons()),
            makeSection(title: Strings.Settings.Appearance.windowBackground, content: windowBackgroundContent),
            makeSection(title: Strings.Settings.Appearance.accessibility, content: accessibilityContent),
            makeSection(title: Strings.Settings.Appearance.transparency, content: transparencyContent),
            makeSection(title: Strings.Settings.Appearance.menuBar, content: menuBarContent),
            makeSection(title: Strings.Settings.Appearance.calendar, content: calendarContent)
        ])
    }

    private func themeButtons() -> NSView {
        let btnStack = NSStackView(.horizontal)
            .with(distribution: .fillEqually)
            .with(spacing: 8)
        for mode in AppearanceMode.allCases {
            let button = CursorButton(cursor: .pointingHand)
            button.image = mode.icon
            button.refusesFirstResponder = true
            button.title = mode.displayName
            button.imagePosition = .imageLeading
            button.bezelStyle = .rounded
            button.height(greaterThanOrEqualTo: 28)
            button.setAccessibilityLabel(mode.displayName)
            button.setButtonType(.pushOnPushOff)
            btnStack.addArrangedSubview(button)

            button.rx.tap
                .bind { [weak self, weak button] in
                    guard let self else { return }
                    guard self.currentAppearanceMode != mode else {
                        button?.state = .on
                        return
                    }
                    self.performRevealTransition(from: button) {
                        self.viewModel.appearanceModeObserver.onNext(mode)
                    }
                }
                .disposed(by: disposeBag)

            viewModel.appearanceMode
                .do(onNext: { [weak self] in self?.currentAppearanceMode = $0 })
                .map { $0 == mode ? .on : .off }
                .bind(to: button.rx.state)
                .disposed(by: disposeBag)
        }

        return btnStack
    }

    private lazy var windowBackgroundContent: NSView = {
        let buttons = workspaceAppearanceButtons()
        let workspaceBlurRow = makeOpacitySliderRow(
            title: Strings.Settings.Appearance.backgroundBlur,
            slider: workspaceBlurSlider,
            valueLabel: workspaceBlurLabel
        )
        let workspaceOpacityRow = makeOpacitySliderRow(
            title: Strings.Settings.Appearance.backgroundOpacity,
            slider: workspaceOpacitySlider,
            valueLabel: workspaceOpacityLabel
        )
        edgeDockStyleDropdown.isBordered = false
        edgeDockStyleDropdown.setContentHuggingPriority(.required, for: .horizontal)
        let edgeDockStyleRow = makeSettingRow([edgeDockStyleLabel, .spacer, edgeDockStyleDropdown])
        let edgeDockBlurRow = makeOpacitySliderRow(
            title: Strings.Settings.Appearance.edgeDockBlur,
            slider: edgeDockBlurSlider,
            valueLabel: edgeDockBlurLabel
        )
        let edgeDockOpacityRow = makeOpacitySliderRow(
            title: Strings.Settings.Appearance.edgeDockOpacity,
            slider: edgeDockOpacitySlider,
            valueLabel: edgeDockOpacityLabel
        )
        let stack = makeFullWidthStack(
            [buttons, workspaceBlurRow, workspaceOpacityRow, edgeDockStyleRow, edgeDockBlurRow, edgeDockOpacityRow],
            spacing: 12
        )
        alignSliderTitles([workspaceBlurRow, workspaceOpacityRow, edgeDockBlurRow, edgeDockOpacityRow])
        return stack
    }()

    private func workspaceAppearanceButtons() -> NSView {
        let btnStack = NSStackView(.horizontal)
            .with(distribution: .fillEqually)
            .with(spacing: 8)
        for mode in WorkspaceAppearance.allCases {
            let button = CursorButton(cursor: .pointingHand)
            button.refusesFirstResponder = true
            button.title = mode.displayName
            button.bezelStyle = .rounded
            button.height(greaterThanOrEqualTo: 28)
            button.setAccessibilityLabel(mode.displayName)
            button.setButtonType(.pushOnPushOff)
            btnStack.addArrangedSubview(button)

            button.rx.tap
                .bind { [weak self, weak button] in
                    guard let self else { return }
                    guard self.currentWorkspaceAppearance != mode else {
                        button?.state = .on
                        return
                    }
                    self.performRevealTransition(from: button) {
                        self.viewModel.workspaceAppearanceObserver.onNext(mode)
                    }
                }
                .disposed(by: disposeBag)

            viewModel.workspaceAppearance
                .do(onNext: { [weak self] in self?.currentWorkspaceAppearance = $0 })
                .map { $0 == mode ? .on : .off }
                .bind(to: button.rx.state)
                .disposed(by: disposeBag)
        }
        return btnStack
    }

    private lazy var transparencyContent: NSView = {

        NSStackView(views: [
            makeIcon(Icons.Settings.transparencyLow),
            transparencySlider,
            makeIcon(Icons.Settings.transparencyHigh)
        ])
        .with(alignment: .centerY)
        .with(spacing: 10)
    }()

    private lazy var accessibilityContent: NSView = {

        NSStackView(views: [
            makeIcon(Icons.Settings.textSmall, .large),
            textScalingSlider,
            makeIcon(Icons.Settings.textLarge, .large)
        ])
        .with(alignment: .centerY)
        .with(spacing: 10)
    }()

    private lazy var menuBarContent: NSView = {

        NSStackView(views: [
            makeIcon(Icons.Settings.textSmall, .large),
            menuBarTextScalingSlider,
            makeIcon(Icons.Settings.textLarge, .large)
        ])
        .with(alignment: .centerY)
        .with(spacing: 10)
    }()

    private lazy var calendarContent: NSView = {

        let zoomRow = NSStackView(views: [
            makeIcon(Icons.Settings.zoomOut),
            calendarScalingSlider,
            makeIcon(Icons.Settings.zoomIn)
        ])
        .with(alignment: .centerY)
        .with(spacing: 10)

        let textRow = NSStackView(views: [
            makeIcon(Icons.Settings.textSmall, .large),
            calendarTextScalingSlider,
            makeIcon(Icons.Settings.textLarge, .large)
        ])
        .with(alignment: .centerY)
        .with(spacing: 10)

        return makeFullWidthStack([zoomRow, textRow], spacing: 10)
    }()

    private func setUpBindings() {

        bind(
            control: transparencySlider,
            observable: viewModel.popoverTransparency,
            observer: viewModel.transparencyObserver
        )
        .disposed(by: disposeBag)

        bindPercent(
            control: workspaceBlurSlider,
            valueLabel: workspaceBlurLabel,
            observable: viewModel.workspaceGlassBlur,
            observer: viewModel.workspaceGlassBlurObserver
        )
        .disposed(by: disposeBag)

        bindPercent(
            control: workspaceOpacitySlider,
            valueLabel: workspaceOpacityLabel,
            observable: viewModel.workspaceGlassOpacity,
            observer: viewModel.workspaceGlassOpacityObserver
        )
        .disposed(by: disposeBag)

        viewModel.workspaceAppearance
            .bind { [weak self] mode in
                let supportsBlur = mode == .glass
                let supportsOpacity = mode.isTranslucent
                self?.workspaceBlurSlider.isEnabled = supportsBlur
                self?.workspaceBlurLabel.textColor = supportsBlur ? .secondaryLabelColor : .tertiaryLabelColor
                self?.workspaceOpacitySlider.isEnabled = supportsOpacity
                self?.workspaceOpacityLabel.textColor = supportsOpacity ? .secondaryLabelColor : .tertiaryLabelColor
            }
            .disposed(by: disposeBag)

        let edgeDockStyleOptions = EdgeDockStyle.allCases
        edgeDockStyleDropdown.addItems(withTitles: edgeDockStyleOptions.map { "\($0.localizedTitle) " })
        let edgeDockStyleControl = edgeDockStyleDropdown.rx.controlProperty(
            getter: \.indexOfSelectedItem,
            setter: { $0.selectItem(at: $1) }
        )
        edgeDockStyleControl
            .skip(1)
            .compactMap { edgeDockStyleOptions[safe: $0] }
            .bind(to: viewModel.edgeDockStyleObserver)
            .disposed(by: disposeBag)
        viewModel.edgeDockStyle
            .compactMap { style in edgeDockStyleOptions.firstIndex(of: style) }
            .bind(to: edgeDockStyleControl)
            .disposed(by: disposeBag)

        bindPercent(
            control: edgeDockBlurSlider,
            valueLabel: edgeDockBlurLabel,
            observable: viewModel.edgeDockGlassBlur,
            observer: viewModel.edgeDockGlassBlurObserver
        )
        .disposed(by: disposeBag)

        bindPercent(
            control: edgeDockOpacitySlider,
            valueLabel: edgeDockOpacityLabel,
            observable: viewModel.edgeDockGlassOpacity,
            observer: viewModel.edgeDockGlassOpacityObserver
        )
        .disposed(by: disposeBag)

        viewModel.edgeDockEnabled
            .bind { [weak self] enabled in
                self?.edgeDockStyleDropdown.isEnabled = enabled
                self?.edgeDockStyleLabel.textColor = enabled ? .labelColor : .tertiaryLabelColor
                self?.edgeDockOpacitySlider.isEnabled = enabled
                self?.edgeDockOpacityLabel.textColor = enabled ? .secondaryLabelColor : .tertiaryLabelColor
            }
            .disposed(by: disposeBag)

        Observable.combineLatest(viewModel.edgeDockEnabled, viewModel.edgeDockStyle) { $0 && $1 == .frosted }
            .bind { [weak self] supportsBlur in
                self?.edgeDockBlurSlider.isEnabled = supportsBlur
                self?.edgeDockBlurLabel.textColor = supportsBlur ? .secondaryLabelColor : .tertiaryLabelColor
            }
            .disposed(by: disposeBag)

        bind(
            control: menuBarTextScalingSlider,
            observable: viewModel.statusItemTextScaling,
            observer: viewModel.statusItemTextScalingObserver
        )
        .disposed(by: disposeBag)

        bind(
            control: calendarScalingSlider,
            observable: viewModel.calendarScaling,
            observer: viewModel.calendarScalingObserver
        )
        .disposed(by: disposeBag)

        bind(
            control: textScalingSlider,
            observable: viewModel.textScaling,
            observer: viewModel.textScalingObserver
        )
        .disposed(by: disposeBag)

        bind(
            control: calendarTextScalingSlider,
            observable: viewModel.calendarTextScaling,
            observer: viewModel.calendarTextScalingObserver
        )
        .disposed(by: disposeBag)
    }

    private func performRevealTransition(from triggerView: NSView?, applyChange: () -> Void) {
        var targets: [CircularRevealTransition.Target] = []
        if let triggerWindow = view.window {
            let origin: CGPoint?
            if let triggerView, let contentView = triggerWindow.contentView {
                origin = contentView.convert(
                    CGPoint(x: triggerView.bounds.midX, y: triggerView.bounds.midY),
                    from: triggerView
                )
            } else {
                origin = nil
            }
            targets.append(.init(window: triggerWindow, origin: origin))
        }
        for extraWindow in additionalRevealWindows() where extraWindow !== view.window && extraWindow.isVisible {
            targets.append(.init(window: extraWindow, origin: nil))
        }
        CircularRevealTransition.perform(targets: targets, timing: MarginMotion.reflow, applyChange: applyChange)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private func makeIcon(_ image: NSImage, _ scale: NSImage.SymbolScale = .medium) -> NSImageView {
    .init(image: image.with(scale: scale)).with(color: .labelColor).with(width: 20)
}

private extension Strings.Settings.Appearance {

    static let menuBar = Strings.Settings.menuBar
    static let calendar = Strings.Settings.calendar
}

private extension WorkspaceAppearance {

    var displayName: String {
        switch self {
        case .liquidGlass: Strings.Settings.Appearance.windowLiquidGlass
        case .glass: Strings.Settings.Appearance.windowGlass
        case .opaque: Strings.Settings.Appearance.windowOpaque
        }
    }
}

private extension AppearanceMode {

    var displayName: String {
        switch self {
        case .automatic: Strings.Settings.Appearance.systemMode
        case .light: Strings.Settings.Appearance.lightMode
        case .dark: Strings.Settings.Appearance.darkMode
        }
    }

    var icon: NSImage {
        switch self {
        case .automatic:
            return Icons.Appearance.automatic
        case .light:
            return Icons.Appearance.light
        case .dark:
            return Icons.Appearance.dark
        }
    }
}
