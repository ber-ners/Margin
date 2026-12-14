//
//  SettingsUI.swift
//  Calendr
//
//  Created by Paker on 20/07/24.
//

import Cocoa
import RxSwift

protocol SettingsUI: NSViewController {
    typealias Slider = SettingsUISlider
}

extension SettingsUI {

    func makeSection(title: String, content: NSView) -> NSView {
        let label = Label(text: title, font: .systemFont(ofSize: 13, weight: .semibold))
        let group = makeFullWidthStack([label, content], spacing: 12)
        return makeCard(group)
    }

    func makeCard(_ content: NSView) -> NSView {
        let card = AppearanceObservingView()
        card.wantsLayer = true
        card.layer?.cornerRadius = 12
        card.layer?.borderWidth = 1
        card.onAppearanceChanged = { [weak card] in
            guard let card else { return }
            let dark = MarginTheme.isDark(card.effectiveAppearance)
            card.layer?.backgroundColor = MarginTheme.sidebarBackground(isDark: dark).cgColor
            card.layer?.borderColor = MarginTheme.hairlineColor(isDark: dark).cgColor
        }
        card.onAppearanceChanged?()
        card.addSubview(content)
        content.edges(equalTo: card, margins: .init(horizontal: 16, vertical: 14))
        return card
    }

    func installSections(_ sections: [NSView]) {
        let stack = makeFullWidthStack(sections, spacing: 12)
        view.addSubview(stack)
        stack.edges(equalTo: view)
    }

    func makeFullWidthStack(_ views: [NSView], spacing: CGFloat = 12) -> NSStackView {
        let stack = NSStackView(views: views)
            .with(orientation: .vertical)
            .with(alignment: .leading)
            .with(spacing: spacing)
        stretchArrangedSubviews(in: stack)
        return stack
    }

    func stretchArrangedSubviews(in stack: NSStackView, matching views: [NSView]? = nil) {
        let horizontalInset = stack.edgeInsets.left + stack.edgeInsets.right
        for item in views ?? stack.arrangedSubviews {
            item.width(equalTo: stack, constant: -horizontalInset)
        }
    }

    func makeSettingRow(_ views: [NSView], spacing: CGFloat = 8) -> NSStackView {
        if let first = views.first as? Checkbox {
            first.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        }
        return NSStackView(views: views)
            .with(alignment: .centerY)
            .with(spacing: spacing)
    }

    func makeToolTip(_ text: String) -> DisposableWrapper<NSView> {
        let tooltipViewController = NSViewController()
        let view = NSView()
        tooltipViewController.view = view
        let label = Label(text: text)
        label.preferredMaxLayoutWidth = 190
        label.lineBreakMode = NSLineBreakMode.byWordWrapping
        view.addSubview(label)
        label.edges(equalTo: view, margin: 12)

        let button = ImageButton(image: Icons.Settings.tooltip, cursor: nil)

        let popover = NSPopover()
        popover.contentViewController = tooltipViewController
        popover.behavior = .transient
        popover.animates = false

        let disposable = button.rx.isHovered
            .bind { isHovered in
                guard isHovered else { return popover.performClose(nil) }
                popover.show(relativeTo: .zero, of: button, preferredEdge: .maxX)
            }

        return .init(value: button, disposable: disposable)
    }

    func bind(control: NSButton, observable: Observable<Bool>, observer: AnyObserver<Bool>) -> Disposable {

        Disposables.create(
            observable
                .map { $0 ? .on : .off }
                .bind(to: control.rx.state),

            control.rx.state
                .skip(1)
                .map { $0 == .on }
                .bind(to: observer)
        )
    }

    func bind(control: NSSlider, observable: Observable<Double>, observer: AnyObserver<Double>) -> Disposable {

        Disposables.create(
            observable
                .bind(to: control.rx.value),

            control.rx.value
                .skip(1)
                .bind(to: observer)
        )
    }

    func bindPercent(
        control: NSSlider,
        valueLabel: NSTextField,
        observable: Observable<Int>,
        observer: AnyObserver<Int>
    ) -> Disposable {
        let clamped = observable
            .map { max(0, min(100, $0)) }
            .distinctUntilChanged()

        return Disposables.create(
            clamped.bind { [weak control, weak valueLabel] value in
                if let control, control.integerValue != value {
                    control.integerValue = value
                }
                valueLabel?.stringValue = "\(value)%"
            },
            control.rx.value
                .skip(1)
                .map { max(0, min(100, Int($0.rounded()))) }
                .distinctUntilChanged()
                .bind(to: observer)
        )
    }

    func makeOpacitySliderRow(
        title: String,
        slider: NSSlider,
        valueLabel: Label
    ) -> NSStackView {
        let titleLabel = Label(text: title)
        titleLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)

        valueLabel.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        valueLabel.textColor = .secondaryLabelColor
        valueLabel.alignment = .right
        valueLabel.width(equalTo: 38)

        slider.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return makeSettingRow([titleLabel, slider, valueLabel], spacing: 10)
    }

    func alignSliderTitles(_ rows: [NSStackView]) {
        let titles = rows.compactMap { $0.arrangedSubviews.first }
        guard let anchor = titles.first else { return }
        for title in titles.dropFirst() {
            title.widthAnchor.constraint(equalTo: anchor.widthAnchor).isActive = true
        }
    }

    func bind(control: NSSlider, observable: Observable<Int>, observer: AnyObserver<Int>) -> Disposable {

        Disposables.create(
            observable
                .bind(to: control.rx.integerValue),

            control.rx.value
                .skip(1)
                .map(Int.init)
                .bind(to: observer)
        )
    }
}

enum SettingsUISlider {

    static func makeContinuous(minValue: Double = 0, maxValue: Double = 100) -> NSSlider {
        let slider = NSSlider(value: minValue, minValue: minValue, maxValue: maxValue, target: nil, action: nil)
        slider.allowsTickMarkValuesOnly = false
        slider.isContinuous = true
        slider.controlSize = .small
        slider.refusesFirstResponder = true
        return slider
    }

    static func make(minValue: Double, step: Double, numberOfTickMarks: Int) -> NSSlider {
        make(
            minValue: minValue,
            maxValue: minValue + Double(numberOfTickMarks - 1) * step,
            numberOfTickMarks: numberOfTickMarks
        )
    }

    static func make(minValue: Double, maxValue: Double, numberOfTickMarks: Int) -> NSSlider {
        let slider = NSSlider(value: 0, minValue: minValue, maxValue: maxValue, target: nil, action: nil)
        slider.allowsTickMarkValuesOnly = true
        slider.numberOfTickMarks = numberOfTickMarks
        slider.controlSize = .small
        slider.refusesFirstResponder = true
        return slider
    }
}
