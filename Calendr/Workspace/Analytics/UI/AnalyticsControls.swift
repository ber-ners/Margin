//
//  AnalyticsControls.swift
//  Calendr
//
//  Small AppKit controls used by the analytics workspace. All visuals are
//  drawn from AnalyticsPalette so appearance changes are one-way data flow.
//

import AppKit

// MARK: - Period selector with sliding indicator

final class AnalyticsPeriodSelector: NSView {

    var onSelect: ((AnalyticsPeriod) -> Void)?
    var palette: AnalyticsPalette {
        didSet { needsDisplay = true }
    }

    private let segments = AnalyticsPeriod.allCases
    private var selected: AnalyticsPeriod
    private let indicator = NSView()
    private var hovered: AnalyticsPeriod?

    init(selected: AnalyticsPeriod, palette: AnalyticsPalette) {
        self.selected = selected
        self.palette = palette
        super.init(frame: .zero)
        wantsLayer = true
        indicator.wantsLayer = true
        indicator.layer?.zPosition = -1
        addSubview(indicator)
        updateIndicator(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateIndicator(animated: false)
    }

    func select(_ period: AnalyticsPeriod, animated: Bool) {
        guard selected != period else { return }
        selected = period
        hovered = nil
        updateIndicator(animated: animated)
        needsDisplay = true
    }

    private func updateIndicator(animated: Bool) {
        let w = bounds.width / CGFloat(segments.count)
        let idx = segments.firstIndex(of: selected) ?? 0
        let rect = CGRect(x: w * CGFloat(idx) + 2, y: 2, width: w - 4, height: bounds.height - 4)
        if animated && window?.isVisible == true {
            MarginMotion.move(indicator.layer!, to: rect, animated: true)
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            indicator.frame = rect
            CATransaction.commit()
        }
        indicator.layer?.backgroundColor = palette.activeSegment.cgColor
        indicator.layer?.cornerRadius = 6
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow], owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        let h = segment(at: convert(event.locationInWindow, from: nil))
        guard h != hovered else { return }
        hovered = h
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hovered = nil
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        guard let p = segment(at: convert(event.locationInWindow, from: nil)) else { return }
        onSelect?(p)
    }

    private func segment(at point: NSPoint) -> AnalyticsPeriod? {
        guard bounds.contains(point) else { return nil }
        let w = bounds.width / CGFloat(segments.count)
        return segments[min(segments.count - 1, max(0, Int(point.x / w)))]
    }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width / CGFloat(segments.count)
        for (i, period) in segments.enumerated() {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12, weight: period == selected ? .semibold : .medium),
                .foregroundColor: period == selected ? palette.primaryText : palette.secondaryText
            ]
            AnalyticsDrawing.drawText(period.title,
                at: NSPoint(x: w * CGFloat(i) + w / 2, y: bounds.height / 2),
                attributes: attrs, align: .center)
        }
    }
}

// MARK: - Lightweight text button

final class AnalyticsTextButton: NSView {

    var title: String { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    var onTap: (() -> Void)?
    var isEnabled: Bool { didSet { needsDisplay = true } }
    var palette: AnalyticsPalette { didSet { needsDisplay = true } }

    private var hovered = false
    private var pressed = false

    init(title: String, palette: AnalyticsPalette, isEnabled: Bool = true) {
        self.title = title
        self.palette = palette
        self.isEnabled = isEnabled
        super.init(frame: .zero)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize {
        NSSize(width: (title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium)]).width + 16,
               height: 26)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        if isEnabled {
            addTrackingArea(NSTrackingArea(rect: bounds,
                options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow], owner: self))
        }
    }

    override func mouseMoved(with event: NSEvent) {
        hovered = bounds.contains(convert(event.locationInWindow, from: nil))
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        pressed = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        pressed = true
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard isEnabled else { return }
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        pressed = false
        needsDisplay = true
        if inside { onTap?() }
    }

    override func draw(_ dirtyRect: NSRect) {
        if hovered || pressed {
            let bg = pressed ? palette.activeSegment : palette.nestedOverlay
            bg.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        }
        let color: NSColor = isEnabled
            ? (hovered || pressed ? palette.primaryText : palette.secondaryText)
            : palette.subtleText
        AnalyticsDrawing.drawText(title,
            at: NSPoint(x: bounds.midX, y: bounds.midY),
            attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: color],
            align: .center)
    }
}

// MARK: - Animated headline number (hours big, minutes smaller)

final class StatNumberView: NSView {

    var palette: AnalyticsPalette { didSet { needsDisplay = true } }

    private let runner = MotionRunner()
    private var displayed: TimeInterval = 0
    private var target: TimeInterval = 0

    init(palette: AnalyticsPalette) {
        self.palette = palette
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    override var intrinsicContentSize: NSSize { NSSize(width: 260, height: 60) }

    /// Numeric transition: retargetable, so rapid data refreshes never queue.
    func setSeconds(_ seconds: TimeInterval, animated: Bool) {
        target = max(0, seconds)
        guard animated, window?.isVisible == true else {
            runner.cancel("stat.number")
            displayed = target
            needsDisplay = true
            return
        }
        let from = displayed
        runner.run("stat.number", timing: MarginMotion.reflow, update: { [weak self] t in
            guard let self else { return }
            self.displayed = MarginMotion.lerp(from, self.target, t)
            self.needsDisplay = true
        })
    }

    override func viewDidHide() {
        super.viewDidHide()
        runner.finishAll()
    }

    override func draw(_ dirtyRect: NSRect) {
        let total = Int(displayed.rounded(.down))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60

        let attr = NSMutableAttributedString()
        func append(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor) {
            attr.append(NSAttributedString(string: text, attributes: [
                .font: NSFont.systemFont(ofSize: size, weight: weight),
                .foregroundColor: color
            ]))
        }
        if hours > 0 {
            append("\(hours)", 46, .bold, palette.primaryText)
            append("h ", 19, .medium, palette.secondaryText)
            append(String(format: "%02d", minutes), 30, .semibold, palette.primaryText)
            append("m", 16, .medium, palette.secondaryText)
        } else if minutes > 0 {
            append("\(minutes)", 46, .bold, palette.primaryText)
            append("m ", 19, .medium, palette.secondaryText)
            append(String(format: "%02d", seconds), 26, .semibold, palette.secondaryText)
            append("s", 15, .medium, palette.secondaryText)
        } else {
            append("\(seconds)", 46, .bold, palette.primaryText)
            append("s", 19, .medium, palette.secondaryText)
        }

        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let line = CTLineCreateWithAttributedString(attr)
        let imageBounds = CTLineGetImageBounds(line, nil)
        let advance = CTLineGetTypographicBounds(line, nil, nil, nil)
        let x = (bounds.width - CGFloat(advance)) / 2 - imageBounds.minX
        ctx.saveGState()
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = CGPoint(x: x, y: bounds.midY + imageBounds.midY)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }
}
