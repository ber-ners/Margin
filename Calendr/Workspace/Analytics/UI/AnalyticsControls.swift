//
//  AnalyticsControls.swift
//  Calendr
//
//  Small AppKit controls used by the analytics workspace. All visuals are
//  drawn from AnalyticsPalette so appearance changes are one-way data flow.
//

import AppKit

// MARK: - Period selector with sliding indicator

protocol AnalyticsSegment: CaseIterable, Equatable {
    var title: String { get }
}

extension AnalyticsPeriod: AnalyticsSegment {}
extension AnalyticsMetric: AnalyticsSegment {}

final class AnalyticsSelector<Option: AnalyticsSegment>: NSView {

    var onSelect: ((Option) -> Void)?
    var palette: AnalyticsPalette {
        didSet {
            indicatorLayer.backgroundColor = palette.activeSegment.cgColor
            needsDisplay = true
        }
    }

    private let segments = Array(Option.allCases)

    private var selected: Option
    private let indicatorLayer = CALayer()
    private var hovered: Option?

    init(selected: Option, palette: AnalyticsPalette) {
        self.selected = selected
        self.palette = palette
        super.init(frame: .zero)
        wantsLayer = true
        indicatorLayer.zPosition = -1
        layer?.insertSublayer(indicatorLayer, at: 0)
        updateIndicator(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateIndicator(animated: false)
    }

    func select(_ option: Option, animated: Bool) {
        guard selected != option else { return }
        selected = option
        hovered = nil
        updateIndicator(animated: animated)
        needsDisplay = true
    }

    private func updateIndicator(animated: Bool) {
        let w = bounds.width / CGFloat(segments.count)
        let idx = segments.firstIndex(of: selected) ?? 0
        let rect = CGRect(x: w * CGFloat(idx) + 3, y: 3, width: max(0, w - 6), height: max(0, bounds.height - 6))
        if animated && MarginMotion.canAnimate(in: self) {
            MarginMotion.move(indicatorLayer, to: rect, animated: true)
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            indicatorLayer.removeAnimation(forKey: "position")
            indicatorLayer.frame = rect
            CATransaction.commit()
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        indicatorLayer.backgroundColor = palette.activeSegment.cgColor
        indicatorLayer.cornerRadius = max(0, (bounds.height - 6) / 2)
        CATransaction.commit()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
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

    private func segment(at point: NSPoint) -> Option? {
        guard bounds.contains(point), bounds.width.isFinite, bounds.width > 0 else { return nil }
        let w = bounds.width / CGFloat(segments.count)
        return segments[min(segments.count - 1, max(0, Int(point.x / w)))]
    }

    override func draw(_ dirtyRect: NSRect) {
        let capsuleRadius = bounds.height / 2
        palette.segmentedBackground.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: capsuleRadius, yRadius: capsuleRadius).fill()

        let border = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: capsuleRadius, yRadius: capsuleRadius)
        border.lineWidth = 1
        palette.hairline.setStroke()
        border.stroke()

        let w = bounds.width / CGFloat(segments.count)
        let pillRadius = max(0, (bounds.height - 6) / 2)
        for (i, period) in segments.enumerated() {
            if period == hovered && period != selected {
                let hoverRect = CGRect(x: w * CGFloat(i) + 3, y: 3, width: max(0, w - 6), height: max(0, bounds.height - 6))
                palette.nestedOverlay.setFill()
                NSBezierPath(roundedRect: hoverRect, xRadius: pillRadius, yRadius: pillRadius).fill()
            }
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
    var cornerRadius: CGFloat = 6 { didSet { needsDisplay = true } }
    var font: NSFont = .systemFont(ofSize: 12, weight: .medium) {
        didSet { invalidateIntrinsicContentSize(); needsDisplay = true }
    }
    var isEnabled: Bool {
        didSet {
            if !isEnabled {
                hovered = false
                pressed = false
                updateBackgroundFill(animated: false)
            }
            updateTrackingAreas()
            window?.invalidateCursorRects(for: self)
            needsDisplay = true
        }
    }
    var palette: AnalyticsPalette {
        didSet {
            updateBackgroundFill(animated: false)
            needsDisplay = true
        }
    }

    private var hovered = false
    private var pressed = false

    init(title: String, palette: AnalyticsPalette, isEnabled: Bool = true) {
        self.title = title
        self.palette = palette
        self.isEnabled = isEnabled
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        updateBackgroundFill(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize {
        NSSize(width: (title as NSString).size(withAttributes: [.font: font]).width + 16,
               height: 26)
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = min(cornerRadius, bounds.height / 2)
    }

    override func resetCursorRects() {
        if isEnabled {
            addCursorRect(bounds, cursor: .pointingHand)
        }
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
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        guard inside != hovered else { return }
        hovered = inside
        updateBackgroundFill(animated: true)
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        guard hovered || pressed else { return }
        hovered = false
        pressed = false
        updateBackgroundFill(animated: true)
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        pressed = true
        updateBackgroundFill(animated: false)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard isEnabled else { return }
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        pressed = false
        updateBackgroundFill(animated: true)
        needsDisplay = true
        if inside { onTap?() }
    }

    private func updateBackgroundFill(animated: Bool) {
        let fill: NSColor
        if pressed && isEnabled {
            fill = palette.activeSegment
        } else if hovered && isEnabled {
            fill = palette.nestedOverlay
        } else {
            fill = .clear
        }
        MarginMotion.fill(layer, with: fill, timing: MarginMotion.hover, animated: animated && MarginMotion.canAnimate(in: self))
    }

    override func viewDidHide() {
        super.viewDidHide()
        hovered = false
        pressed = false
        updateBackgroundFill(animated: false)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let color: NSColor = isEnabled
            ? (hovered || pressed ? palette.primaryText : palette.secondaryText)
            : palette.subtleText
        AnalyticsDrawing.drawText(title,
            at: NSPoint(x: bounds.midX, y: bounds.midY),
            attributes: [.font: font, .foregroundColor: color],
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

    override var intrinsicContentSize: NSSize { NSSize(width: 220, height: 38) }

    /// Numeric transition: retargetable, so rapid data refreshes never queue.
    func setSeconds(_ seconds: TimeInterval, animated: Bool) {
        target = max(0, seconds)
        guard animated, MarginMotion.canAnimate(in: self) else {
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
        let total = displayed.isFinite ? Int(displayed.rounded()) : 0
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60

        let attr = NSMutableAttributedString()
        func append(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor) {
            attr.append(NSAttributedString(string: text, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight),
                .foregroundColor: color
            ]))
        }
        if hours > 0 {
            append("\(hours)", 30, .bold, palette.primaryText)
            append("h ", 16, .semibold, palette.secondaryText)
            append(String(format: "%02d", minutes), 26, .bold, palette.primaryText)
            append("m", 16, .semibold, palette.secondaryText)
        } else if minutes > 0 {
            append("\(minutes)", 30, .bold, palette.primaryText)
            append("m ", 16, .semibold, palette.secondaryText)
            append(String(format: "%02d", seconds), 24, .semibold, palette.secondaryText)
            append("s", 16, .semibold, palette.secondaryText)
        } else {
            append("\(seconds)", 30, .bold, palette.primaryText)
            append("s", 16, .semibold, palette.secondaryText)
        }

        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let line = CTLineCreateWithAttributedString(attr)
        let imageBounds = CTLineGetImageBounds(line, nil)
        let x = -imageBounds.minX
        ctx.saveGState()
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = CGPoint(x: x, y: bounds.midY + imageBounds.midY)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }
}
