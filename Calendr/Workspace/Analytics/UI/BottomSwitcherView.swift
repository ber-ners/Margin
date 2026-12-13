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
            indicator.layer?.backgroundColor = palette.activeSegment.cgColor
            needsDisplay = true
        }
    }

    private let segments = AnalyticsBottomMode.allCases
    private var selected: AnalyticsBottomMode
    private let indicator = NSView()
    private var hovered: AnalyticsBottomMode?

    init(selected: AnalyticsBottomMode, palette: AnalyticsPalette) {
        self.selected = selected
        self.palette = palette
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = true
        indicator.wantsLayer = true
        indicator.layer?.zPosition = -1
        addSubview(indicator)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutIndicator(animated: false)
    }

    private func layoutIndicator(animated: Bool) {
        let w = bounds.width / CGFloat(segments.count)
        let idx = segments.firstIndex(of: selected) ?? 0
        let rect = CGRect(x: w * CGFloat(idx) + 3, y: 3, width: max(0, w - 6), height: max(0, bounds.height - 6))
        if animated && window?.isVisible == true {
            MarginMotion.move(indicator.layer!, to: rect, animated: true)
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            indicator.frame = rect
            CATransaction.commit()
        }
        indicator.layer?.backgroundColor = palette.activeSegment.cgColor
        indicator.layer?.cornerRadius = max(0, (bounds.height - 6) / 2)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    func select(_ mode: AnalyticsBottomMode, animated: Bool) {
        guard selected != mode else { return }
        selected = mode
        hovered = nil
        layoutIndicator(animated: animated)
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
        guard let m = segment(at: convert(event.locationInWindow, from: nil)) else { return }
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

        let labels = ["热力图", "当日折线"]
        let w = bounds.width / CGFloat(segments.count)
        let pillRadius = max(0, (bounds.height - 6) / 2)
        for (i, label) in labels.enumerated() {
            let mode = segments[i]
            if mode == hovered && mode != selected {
                let hoverRect = CGRect(x: w * CGFloat(i) + 3, y: 3, width: max(0, w - 6), height: max(0, bounds.height - 6))
                palette.nestedOverlay.setFill()
                NSBezierPath(roundedRect: hoverRect, xRadius: pillRadius, yRadius: pillRadius).fill()
            }
            AnalyticsDrawing.drawText(label,
                at: NSPoint(x: w * CGFloat(i) + w / 2, y: bounds.midY),
                attributes: [
                    .font: NSFont.systemFont(ofSize: 12, weight: mode == selected ? .semibold : .medium),
                    .foregroundColor: mode == selected ? palette.primaryText : palette.secondaryText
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
    private let slide: CGFloat = 36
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

    func setMode(_ mode: AnalyticsBottomMode, animated: Bool, fromSwipe: Bool = false) {
        guard self.mode != mode else { return }
        self.mode = mode
        segmented.select(mode, animated: animated)

        let from = position
        let target: CGFloat = mode == .heatmap ? 0 : 1
        if animated && window?.isVisible == true {
            runner.run("bottom.switch", timing: MarginMotion.reveal, update: { [weak self] t in
                guard let self else { return }
                self.apply(position: MarginMotion.lerp(from, target, t))
            })
        } else {
            runner.cancel("bottom.switch")
            apply(position: target)
        }
    }

    private func apply(position p: CGFloat) {
        position = p
        let area = CGRect(x: 0, y: headerHeight, width: bounds.width, height: max(0, bounds.height - headerHeight))
        let heatAlpha = 1 - p
        let lineAlpha = p

        dailyLineHeaderView.alphaValue = lineAlpha
        dailyLineHeaderView.isHidden = lineAlpha <= 0.01

        heatmapView.frame = area.offsetBy(dx: -slide * p, dy: 0)
        heatmapView.alphaValue = heatAlpha
        heatmapView.isHidden = heatAlpha <= 0.01

        dailyLineView.frame = area.offsetBy(dx: slide * (1 - p), dy: 0)
        dailyLineView.alphaValue = lineAlpha
        dailyLineView.isHidden = lineAlpha <= 0.01

        setNeedsDisplay(CGRect(x: 0, y: 0, width: bounds.width, height: headerHeight))
    }

    override func layout() {
        super.layout()
        let segW: CGFloat = 172
        segmented.frame = CGRect(x: bounds.width - segW, y: (headerHeight - 28) / 2, width: segW, height: 28)
        let leftW = max(0, bounds.width - segW - 12)
        dailyLineHeaderView.frame = CGRect(x: 0, y: 0, width: leftW, height: headerHeight)
        apply(position: position)
    }

    override func draw(_ dirtyRect: NSRect) {
        let titleAlpha = 1 - position
        if titleAlpha > 0.01 {
            AnalyticsDrawing.drawText(metric == .plan ? Strings.Workspace.Analytics.planHeat : Strings.Workspace.Analytics.focusHeat,
                at: NSPoint(x: 2 - 12 * position, y: headerHeight / 2),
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
        let dx = event.scrollingDeltaX
        let dy = event.scrollingDeltaY
        guard abs(dx) > abs(dy), abs(dx) > 0.5 else {
            super.scrollWheel(with: event)
            return
        }
        if event.phase == .began { swipeAccum = 0 }
        swipeAccum += dx
        if swipeAccum > 36 {
            swipeAccum = 0
            onModeChange?(.dailyLine)
        } else if swipeAccum < -36 {
            swipeAccum = 0
            onModeChange?(.heatmap)
        }
        if event.phase == .ended || event.phase == .cancelled { swipeAccum = 0 }
    }
}
