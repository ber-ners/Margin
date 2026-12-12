//
//  AnalyticsTooltipView.swift
//  Calendr
//
//  Compact anchored tooltip shared by the charts. Reveal is interruptible and
//  retargetable: moving between cells animates from the current transform.
//

import AppKit

final class AnalyticsTooltipView: NSView {

    private let runner = MotionRunner()
    private var lines: [NSAttributedString] = []
    private var anchor: NSPoint = .zero
    private var reveal: CGFloat = 0
    private var palette: AnalyticsPalette

    private let padding = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
    private let corner: CGFloat = 8

    init(palette: AnalyticsPalette) {
        self.palette = palette
        super.init(frame: .zero)
        wantsLayer = true
        layer?.zPosition = 100
        alphaValue = 0
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    func updatePalette(_ palette: AnalyticsPalette) {
        self.palette = palette
        needsDisplay = true
    }

    /// `lines` are already styled rows; `anchor` is in the parent view's
    /// coordinates. The tooltip is placed inside `bounds` of the parent.
    func show(_ lines: [NSAttributedString], anchor: NSPoint, in parentBounds: CGRect) {
        self.lines = lines
        self.anchor = anchor

        let width = min(260, max(150, lines.reduce(0) { max($0, $1.size().width) } + padding.left + padding.right))
        let height = CGFloat(lines.count) * 18 + padding.top + padding.bottom
        var origin = NSPoint(x: anchor.x + 12, y: anchor.y - height - 10)
        if origin.x + width > parentBounds.maxX - 4 { origin.x = anchor.x - width - 12 }
        if origin.x < parentBounds.minX + 4 { origin.x = parentBounds.minX + 4 }
        if origin.y < parentBounds.minY + 4 { origin.y = anchor.y + 14 }
        if origin.y + height > parentBounds.maxY - 4 { origin.y = parentBounds.maxY - height - 4 }
        setFrameOrigin(origin)
        setFrameSize(NSSize(width: width, height: height))
        invalidateIntrinsicContentSize()
        isHidden = false

        let from = reveal
        let revealTiming = MarginMotion.Timing(duration: 0.15, easing: MarginMotion.easeOutCubic)
        runner.run("tooltip.reveal", timing: revealTiming, update: { [weak self] t in
            guard let self else { return }
            self.reveal = MarginMotion.lerp(from, 1, t)
            self.alphaValue = self.reveal
            let scale = 0.96 + 0.04 * self.reveal
            self.layer?.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
            self.needsDisplay = true
        })
    }

    func hide() {
        let from = reveal
        let revealTiming = MarginMotion.Timing(duration: 0.15, easing: MarginMotion.easeOutCubic)
        runner.run("tooltip.reveal", timing: revealTiming, update: { [weak self] t in
            guard let self else { return }
            self.reveal = MarginMotion.lerp(from, 0, t)
            self.alphaValue = self.reveal
            if self.reveal <= 0.001 { self.isHidden = true }
        }, completion: { [weak self] in
            self?.isHidden = true
        })
    }

    override func viewDidHide() {
        super.viewDidHide()
        runner.finishAll()
    }

    override func draw(_ dirtyRect: NSRect) {
        let bg = MarginTheme.popoverBackground(isDark: palette.isDark)
        bg.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: corner, yRadius: corner).fill()

        let border = MarginTheme.hairlineColor(isDark: palette.isDark, elevated: true)
        border.setStroke()
        let stroke = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: corner, yRadius: corner)
        stroke.lineWidth = 1
        stroke.stroke()

        var y = padding.top
        for line in lines {
            line.draw(at: NSPoint(x: padding.left, y: y))
            y += 18
        }
    }
}
