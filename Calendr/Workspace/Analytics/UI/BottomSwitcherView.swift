//
//  BottomSwitcherView.swift
//  Calendr
//
//  Layer 3 — one full-width container. A segmented control and a horizontally
//  sliding + crossfading chart area swap between heatmap and daily line. The
//  upper layers are untouched by switching. Supports click and two-finger
//  horizontal trackpad swipes; no page dots or arrows.
//

import AppKit

// MARK: - Segmented control

private final class BottomSegmentedControl: NSView {

    var onSelect: ((AnalyticsBottomMode) -> Void)?
    var palette: AnalyticsPalette {
        didSet {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            indicatorLayer.backgroundColor = palette.activeSegment.cgColor
            CATransaction.commit()
            needsDisplay = true
        }
    }

    private let segments = AnalyticsBottomMode.allCases
    private let indicatorLayer = CALayer()
    private var selected: AnalyticsBottomMode
    var position: CGFloat = 0 {
        didSet {
            guard position != oldValue else { return }
            updateIndicatorFrame()
            let activeChanged = (position < 0.5) != (oldValue < 0.5)
            let settledEdge = position == 0 || position == 1 || oldValue == 0 || oldValue == 1
            if activeChanged || settledEdge {
                needsDisplay = true
            }
        }
    }
    private var hovered: AnalyticsBottomMode?

    init(selected: AnalyticsBottomMode, palette: AnalyticsPalette) {
        self.selected = selected
        self.palette = palette
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = true
        indicatorLayer.zPosition = -1
        indicatorLayer.backgroundColor = palette.activeSegment.cgColor
        layer?.insertSublayer(indicatorLayer, at: 0)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        updateIndicatorFrame()
    }

    private func updateIndicatorFrame() {
        let w = bounds.width / CGFloat(segments.count)
        let pillRadius = max(0, (bounds.height - 6) / 2)
        let rect = CGRect(x: position * w + 3, y: 3, width: max(0, w - 6), height: max(0, bounds.height - 6))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        indicatorLayer.frame = rect
        indicatorLayer.cornerRadius = pillRadius
        CATransaction.commit()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    func select(_ mode: AnalyticsBottomMode) {
        guard selected != mode else { return }
        selected = mode
        hovered = nil
        needsDisplay = true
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
        guard let m = segment(at: convert(event.locationInWindow, from: nil)), m != selected else { return }
        onSelect?(m)
    }

    private func segment(at point: NSPoint) -> AnalyticsBottomMode? {
        guard bounds.contains(point) else { return nil }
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

        let labels = [Strings.analyticsHeatmap, Strings.analyticsDailyLine]
        let w = bounds.width / CGFloat(segments.count)
        let pillRadius = max(0, (bounds.height - 6) / 2)
        for (i, label) in labels.enumerated() {
            let mode = segments[i]
            let active = mode == (position < 0.5 ? .heatmap : .dailyLine)
            if mode == hovered && mode != selected && (position == 0 || position == 1) {
                let hoverRect = CGRect(x: w * CGFloat(i) + 3, y: 3, width: max(0, w - 6), height: max(0, bounds.height - 6))
                palette.nestedOverlay.setFill()
                NSBezierPath(roundedRect: hoverRect, xRadius: pillRadius, yRadius: pillRadius).fill()
            }
            AnalyticsDrawing.drawText(label,
                at: NSPoint(x: w * CGFloat(i) + w / 2, y: bounds.midY),
                attributes: [
                    .font: NSFont.systemFont(ofSize: 12, weight: active ? .semibold : .medium),
                    .foregroundColor: active ? palette.primaryText : palette.secondaryText
                ], align: .center)
        }
    }
}

// MARK: - Container

final class BottomSwitcherView: NSView {

    let heatmapView: HeatmapView
    let dailyLineView: DailyLineView
    let dailyLineHeaderView: DailyLineHeaderView

    var metric: AnalyticsMetric = .plan
    var onModeChange: ((AnalyticsBottomMode) -> Void)?

    private let runner = MotionRunner()
    private let segmented: BottomSegmentedControl
    private var palette: AnalyticsPalette
    private var mode: AnalyticsBottomMode = .heatmap
    private var position: CGFloat = 0   // 0 = heatmap, 1 = daily line
    private var swipeAccum: CGFloat = 0
    private var swipeCommitted = false
    private let slide: CGFloat = 12
    private let headerHeight: CGFloat = 38

    init(palette: AnalyticsPalette) {
        self.palette = palette
        heatmapView = HeatmapView(palette: palette)
        dailyLineView = DailyLineView(palette: palette)
        dailyLineHeaderView = DailyLineHeaderView(palette: palette)
        segmented = BottomSegmentedControl(selected: .heatmap, palette: palette)
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = true

        addSubview(heatmapView)
        addSubview(dailyLineView)
        addSubview(dailyLineHeaderView)
        addSubview(segmented)

        segmented.onSelect = { [weak self] in self?.onModeChange?($0) }
        dailyLineHeaderView.isHidden = true
        apply(position: 0)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    func updatePalette(_ palette: AnalyticsPalette) {
        self.palette = palette
        segmented.palette = palette
        heatmapView.updatePalette(palette)
        dailyLineView.palette = palette
        dailyLineHeaderView.updatePalette(palette)
        setNeedsDisplay(bounds)
    }

    func setMode(_ mode: AnalyticsBottomMode, animated: Bool) {
        let target: CGFloat = mode == .heatmap ? 0 : 1
        guard self.mode != mode || (!animated && position != target) else { return }
        self.mode = mode
        segmented.select(mode)
        heatmapView.clearHover()
        dailyLineView.clearHover()

        let from = position
        let timing = MarginMotion.selection.remaining(
            from: from, to: target, animated: animated && MarginMotion.canAnimate(in: self)
        )
        runner.run("bottom.switch", timing: timing, update: { [weak self] t in
            self?.apply(position: t == 1 ? target : MarginMotion.lerp(from, target, t))
        })
    }

    // Keep the controls clickable during reversal, but never route a click to
    // an outgoing chart or to the incoming header under a fading title.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        if hit === segmented { return hit }
        return position == (mode == .heatmap ? 0 : 1) ? hit : self
    }

    func apply(position p: CGFloat) {
        position = p
        segmented.position = p
        let heatAlpha = 1 - p
        let lineAlpha = p
        // Grids can blend, but their axes and empty messages occupy the same pixels.
        heatmapView.annotationOpacity = min(1, max(0, (0.5 - p) * 4))
        dailyLineView.annotationOpacity = min(1, max(0, (p - 0.5) * 4))
        // The two titles share the same baseline. Fade one out completely
        // before revealing the other, including when reversing mid-flight.
        dailyLineHeaderView.alphaValue = max(0, 2 * p - 1)
        dailyLineHeaderView.isHidden = p <= 0.5
        heatmapView.setFrameOrigin(NSPoint(x: -slide * p, y: headerHeight))
        heatmapView.alphaValue = heatAlpha
        heatmapView.isHidden = heatAlpha == 0
        dailyLineView.setFrameOrigin(NSPoint(x: slide * (1 - p), y: headerHeight))
        dailyLineView.alphaValue = lineAlpha
        dailyLineView.isHidden = lineAlpha == 0
        setNeedsDisplay(CGRect(x: 0, y: 0, width: bounds.width, height: headerHeight))
    }

    override func layout() {
        super.layout()
        let segW: CGFloat = 172
        segmented.frame = CGRect(x: bounds.width - segW, y: (headerHeight - 28) / 2, width: segW, height: 28)
        let leftW = max(0, bounds.width - segW - 12)
        dailyLineHeaderView.frame = CGRect(x: 0, y: 0, width: leftW, height: headerHeight)
        let chartSize = NSSize(width: bounds.width, height: max(0, bounds.height - headerHeight))
        heatmapView.setFrameSize(chartSize)
        dailyLineView.setFrameSize(chartSize)
        apply(position: position)
    }

    override func draw(_ dirtyRect: NSRect) {
        let titleAlpha = max(0, 1 - 2 * position)
        if titleAlpha > 0.01 {
            AnalyticsDrawing.drawText(metric == .plan ? Strings.Workspace.Analytics.planHeat : Strings.Workspace.Analytics.focusHeat,
                at: NSPoint(x: 2, y: headerHeight / 2),
                attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                             .foregroundColor: AnalyticsDrawing.scalingAlpha(of: palette.secondaryText, by: titleAlpha)])
        }
    }

    override func viewDidHide() {
        super.viewDidHide()
        runner.finishAll()
    }

    // MARK: - Two-finger horizontal swipe

    override func scrollWheel(with event: NSEvent) {
        if event.phase == .began || event.phase == .ended || event.phase == .cancelled {
            swipeAccum = 0
            swipeCommitted = false
        }
        guard event.phase != .ended, event.phase != .cancelled, event.momentumPhase.isEmpty, !swipeCommitted else { return }
        let dx = event.scrollingDeltaX
        let dy = event.scrollingDeltaY
        guard abs(dx) > abs(dy), abs(dx) > 0.5 else {
            super.scrollWheel(with: event)
            return
        }
        swipeAccum += dx
        guard abs(swipeAccum) > 36 else { return }
        let destination: AnalyticsBottomMode = swipeAccum > 0 ? .dailyLine : .heatmap
        swipeAccum = 0
        swipeCommitted = !event.phase.isEmpty
        if destination != mode { onModeChange?(destination) }
    }
}
