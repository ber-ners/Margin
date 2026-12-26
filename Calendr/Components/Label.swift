//
//  Label.swift
//  Calendr
//
//  Created by Paker on 25/12/20.
//

import Cocoa
import RxSwift

class Label: NSTextField {

    var forceVibrancy: Bool?

    override var allowsVibrancy: Bool {
        forceVibrancy ?? super.allowsVibrancy
    }

    var isEmpty: Bool {
        stringValue.isEmpty && attributedStringValue.length == 0
    }

    private var baseFont: NSFont = .systemFont(ofSize: NSFont.systemFontSize)
    private var currentScaling: Double = 1
    private var hasAppliedScaling = false
    private var scalingDisposable: Disposable?

    override var font: NSFont? {
        get { super.font }
        set {
            guard let newValue else { return }
            baseFont = newValue
            applyScaledFont()
        }
    }

    deinit {
        scalingDisposable?.dispose()
    }

    convenience init() {
        self.init(text: "")
    }

    convenience init(
        text: String = "",
        font: NSFont? = nil,
        color: NSColor? = nil,
        align: NSTextAlignment = .natural,
        scaling: Observable<Double> = Scaling.observable
    ) {
        self.init(labelWithString: text)
        self.font = font
        self.textColor = color
        self.alignment = align
        setUpLayout()
        setUpBindings(scaling)
    }

    convenience init(text: NSAttributedString) {
        self.init(labelWithAttributedString: text)
        setUpLayout()
    }

    private func setUpLayout() {
        setContentHuggingPriority(.fittingSizeCompression, for: .horizontal)
    }

    private func applyScaledFont() {
        let target = currentScaling == 1
            ? baseFont
            : baseFont.withSize(baseFont.pointSize * currentScaling)
        if super.font != target {
            super.font = target
        }
    }

    private func setUpBindings(_ scaling: Observable<Double>) {
        scalingDisposable?.dispose()
        scalingDisposable = scaling.subscribe(onNext: { [weak self] scale in
            guard let self else { return }
            guard !self.hasAppliedScaling || self.currentScaling != scale else { return }
            self.hasAppliedScaling = true
            self.currentScaling = scale
            self.applyScaledFont()
        })
    }
}
