//
//  Checkbox.swift
//  Calendr
//
//  Created by Paker on 18/01/21.
//

import Cocoa
import RxSwift

class Checkbox: CursorButton {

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

    init(title: String = "", cursor: NSCursor? = .pointingHand) {
        super.init(cursor: cursor)

        self.title = title
        setButtonType(.switch)
        setContentHuggingPriority(.fittingSizeCompression, for: .horizontal)
        setContentHuggingPriority(.required, for: .vertical)

        setUpBindings()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func applyScaledFont() {
        let target = currentScaling == 1
            ? baseFont
            : baseFont.withSize(baseFont.pointSize * currentScaling)
        if super.font != target {
            super.font = target
        }
    }

    private func setUpBindings() {
        scalingDisposable?.dispose()
        scalingDisposable = Scaling.observable.subscribe(onNext: { [weak self] scale in
            guard let self else { return }
            guard !self.hasAppliedScaling || self.currentScaling != scale else { return }
            self.hasAppliedScaling = true
            self.currentScaling = scale
            self.applyScaledFont()
        })
    }
}
