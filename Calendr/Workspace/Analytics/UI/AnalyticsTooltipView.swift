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
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = palette.isDark ? 0.35 : 0.16
        layer?.shadowRadius = 8
        layer?.shadowOffset = CGSize(width: 0, height: -2)
        alphaValue = 0
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    func updatePalette(_ palette: AnalyticsPalette) {
        self.palette = palette
        layer?.shadowOpacity = palette.isDark ? 0.35 : 0.16
        needsDisplay = true
    }

    /// `lines` are already styled rows; `anchor` is in the parent view's
    /// coordinates. The tooltip is placed inside `bounds` of the parent.
    func show(_ lines: [NSAttributedString], anchor: NSPoint, in parentBounds: CGRect) {
        let capacity = Int((parentBounds.height - padding.top - padding.bottom - 8) / 18)
        guard capacity > 0, parentBounds.width > 36 else { hide(); return }
        self.lines = Array(lines.prefix(capacity))
        self.anchor = anchor

        let width = min(parentBounds.width - 8, 260, max(150, self.lines.reduce(0) { max($0, $1.size().width) } + padding.left + padding.right))
        let height = CGFloat(self.lines.count) * 18 + padding.top + padding.bottom
        var origin = NSPoint(x: anchor.x + 12, y: anchor.y - height - 10)
        if origin.x + width > parentBounds.maxX - 4 { origin.x = anchor.x - width - 12 }
        if origin.x < parentBounds.minX + 4 { origin.x = parentBounds.minX + 4 }
        if origin.y < parentBounds.minY + 4 { origin.y = anchor.y + 14 }
        if origin.y + height > parentBounds.maxY - 4 { origin.y = parentBounds.maxY - height - 4 }
        let wasVisible = !isHidden && reveal > 0.05
        let fromOrigin = frame.origin
        let sizeChanged = frame.size != NSSize(width: width, height: height)
        setFrameSize(NSSize(width: width, height: height))
        if sizeChanged || layer?.shadowPath == nil {
            layer?.shadowPath = CGPath(roundedRect: CGRect(x: 0, y: 0, width: width, height: height),
                                       cornerWidth: corner, cornerHeight: corner, transform: nil)
        }
        invalidateIntrinsicContentSize()
        needsDisplay = true
        isHidden = false

        if wasVisible && MarginMotion.canAnimate(in: self) {
            runner.run("tooltip.move", timing: MarginMotion.hover, update: { [weak self] t in
                guard let self else { return }
                self.setFrameOrigin(MarginMotion.lerp(fromOrigin, origin, t))
            })
        } else {
            runner.cancel("tooltip.move")
            setFrameOrigin(origin)
        }

        let from = reveal
        runner.run("tooltip.reveal", timing: MarginMotion.hover.remaining(from: from, to: 1), update: { [weak self] t in
            guard let self else { return }
            self.reveal = MarginMotion.lerp(from, 1, t)
            self.alphaValue = self.reveal
            let scale = MarginMotion.lerp(0.96, 1, self.reveal)
            self.layer?.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        })
    }

    func dismiss() {
        runner.cancelAll()
        reveal = 0
        alphaValue = 0
        isHidden = true
        layer?.setAffineTransform(.identity)
    }

    func hide() {
        guard !isHidden else { return }
        runner.cancel("tooltip.move")
        let from = reveal
        runner.run("tooltip.reveal", timing: MarginMotion.hover.remaining(from: from, to: 0), update: { [weak self] t in
            guard let self else { return }
            self.reveal = MarginMotion.lerp(from, 0, t)
            self.alphaValue = self.reveal
            let scale = MarginMotion.lerp(0.96, 1, self.reveal)
            self.layer?.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
            if self.reveal <= 0.001 { self.isHidden = true }
        }, completion: { [weak self] in
            self?.isHidden = true
            self?.layer?.setAffineTransform(.identity)
        })
    }

    override func viewDidHide() {
        super.viewDidHide()
        runner.finishAll()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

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
            let rect = CGRect(x: padding.left, y: y, width: bounds.width - padding.left - padding.right, height: 17)
            line.draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            y += 18
        }
    }
}
