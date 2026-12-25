//
//  DigitFlipView.swift
//  Calendr
//
//  A flip-clock style character renderer for the date heading. Characters are
//  independent cells with stable identity; only cells whose glyph changed
//  rotate around the X axis. Unchanged digits and separators never move.
//

import AppKit
import QuartzCore

final class DigitFlipView: NSView {

    var font: NSFont = .systemFont(ofSize: 30, weight: .bold) {
        didSet {
            for cell in cells { cell.font = font }
            measure()
        }
    }

    var textColor: NSColor = .labelColor {
        didSet { for cell in cells { cell.color = textColor } }
    }

    private let runner = MotionRunner()
    private var cells: [GlyphView] = []
    private var cellWidths: [CGFloat] = []

    override var isFlipped: Bool { true }

    override func viewDidHide() {
        super.viewDidHide()
        runner.finishAll()
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: cellWidths.reduce(0, +), height: ceil(font.ascender - font.descender + 4))
    }

    override func layout() {
        super.layout()
        var x: CGFloat = 0
        for (cell, width) in zip(cells, cellWidths) {
            let rect = NSRect(x: x, y: 0, width: width, height: bounds.height)
            if cell.frame != rect { cell.frame = rect }
            x += width
        }
    }

    private func measure() {
        let widths = cells.map { ($0.target as NSString).size(withAttributes: [.font: font]).width }
        guard widths != cellWidths else { return }
        cellWidths = widths
        invalidateIntrinsicContentSize()
        needsLayout = true
    }

    // Keep the date prefix alive even when the weekday or week number changes length.
    func display(_ text: String, forward: Bool, animated: Bool) {
        let glyphs = text.map { String($0) }
        while cells.count > glyphs.count {
            cells.removeLast().removeFromSuperview()
            runner.cancel(String(cells.count))
        }
        for (index, glyph) in glyphs.enumerated() {
            if index == cells.count {
                let cell = GlyphView()
                cell.font = font
                cell.color = textColor
                cells.append(cell)
                addSubview(cell)
            }
            let cell = cells[index]
            let key = String(index)
            if !animated || window?.isVisible != true || isHiddenOrHasHiddenAncestor ||
                glyph.first?.isNumber != true || cell.glyph.first?.isNumber != true {
                runner.cancel(key)
                cell.target = glyph
                cell.render(glyph, angle: 0)
            } else if glyph != cell.target {
                cell.flip(to: glyph, forward: forward, runner: runner, key: key)
            }
        }
        measure()
    }
}

// MARK: - Glyph drawing

private final class GlyphView: NSView {

    var target = ""
    private var angle: CGFloat = 0

    func render(_ value: String, angle: CGFloat) {
        if glyph != value { glyph = value }
        self.angle = angle
        guard let layer else { return }
        // AppKit owns the backing layer's anchor. Rotate about the glyph center.
        let x = bounds.width * (0.5 - layer.anchorPoint.x)
        let y = bounds.height * (0.5 - layer.anchorPoint.y)
        var transform = CATransform3DIdentity
        if angle != 0 {
            var perspective = CATransform3DIdentity
            perspective.m34 = -1 / max(160, bounds.height * 12)
            transform = CATransform3DConcat(perspective, CATransform3DMakeTranslation(x, y, 0))
            transform = CATransform3DRotate(transform, angle, 1, 0, 0)
            transform = CATransform3DTranslate(transform, -x, -y, 0)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = transform
        CATransaction.commit()
    }

    func flip(to value: String, forward: Bool, runner: MotionRunner, key: String) {
        target = value
        let start = angle
        let visible = glyph
        let edge: CGFloat = forward ? .pi / 2 : -.pi / 2
        // Reversing before the handoff only needs to unfold the visible face.
        if visible == value {
            let fraction = min(1, abs(start) / (.pi / 2))
            let timing = MarginMotion.focus.remaining(from: 0, to: fraction)
            runner.run(key, timing: timing, update: { [weak self] t in
                self?.render(value, angle: start * (1 - t))
            })
            return
        }
        let split = CGFloat(MarginMotion.digitFlipFirstPhase / MarginMotion.digitFlip.duration)
        runner.run(key, timing: MarginMotion.digitFlip, update: { [weak self] t in
            if t < split {
                let q = MarginMotion.easeInQuad(t / split)
                self?.render(visible, angle: MarginMotion.lerp(start, edge, q))
            } else {
                let q = MarginMotion.easeOutQuad((t - split) / (1 - split))
                self?.render(value, angle: -edge * (1 - q))
            }
        })
    }

    var glyph: String = "" {
        didSet { needsDisplay = true }
    }

    var font: NSFont = .systemFont(ofSize: 30, weight: .bold) {
        didSet { needsDisplay = true }
    }

    var color: NSColor = .labelColor {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !glyph.isEmpty else { return }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color
        ]
        let size = (glyph as NSString).size(withAttributes: attributes)
        let origin = NSPoint(
            x: (bounds.width - size.width) / 2,
            y: (bounds.height - size.height) / 2
        )
        (glyph as NSString).draw(at: origin, withAttributes: attributes)
    }
}
