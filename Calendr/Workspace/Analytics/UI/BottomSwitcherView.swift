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
    var palette: AnalyticsPalette { didSet { needsDisplay = true } }

    private let segments = AnalyticsBottomMode.allCases
    private var selected: AnalyticsBottomMode
    private let indicator = NSView()
    private var hovered: AnalyticsBottomMode?

    init(selected: AnalyticsBottomMode, palette: AnalyticsPalette) {
        self.selected = selected
        self.palette = palette
        super.init(frame: .zero)
        wantsLayer = true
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
        let labels = ["热力图", "当日折线"]
        let w = bounds.width / CGFloat(segments.count)
        for (i, label) in labels.enumerated() {
            let mode = segments[i]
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

    var onModeChange: ((AnalyticsBottomMode) -> Void)?

    private let runner = MotionRunner()
    private let segmented: BottomSegmentedControl
    private let heatmapTitle = NSView()
    private var palette: AnalyticsPalette
    private var mode: AnalyticsBottomMode = .heatmap
    private var position: CGFloat = 0   // 0 = heatmap, 1 = daily line
    private var swipeAccum: CGFloat = 0
    private let slide: CGFloat = 36
    private let headerHeight: CGFloat = 46

    init(palette: AnalyticsPalette) {
        self.palette = palette
        heatmapView = HeatmapView(palette: palette)
        dailyLineView = DailyLineView(palette: palette)
        dailyLineHeaderView = DailyLineHeaderView(palette: palette)
        segmented = BottomSegmentedControl(selected: .heatmap, palette: palette)
        super.init(frame: .zero)
        wantsLayer = true

        addSubview(heatmapView)
        addSubview(dailyLineView)
        addSubview(heatmapTitle)
        addSubview(dailyLineHeaderView)
        addSubview(segmented)

        segmented.onSelect = { [weak self] in self?.onModeChange?($0) }
        dailyLineHeaderView.isHidden = true
        heatmapTitle.wantsLayer = true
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
        heatmapTitle.isHidden = mode == .dailyLine
        dailyLineHeaderView.isHidden = mode == .heatmap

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

        heatmapView.frame = area.offsetBy(dx: -slide * p, dy: 0)
        heatmapView.alphaValue = heatAlpha
        heatmapView.isHidden = heatAlpha <= 0.01

        dailyLineView.frame = area.offsetBy(dx: slide * (1 - p), dy: 0)
        dailyLineView.alphaValue = lineAlpha
        dailyLineView.isHidden = lineAlpha <= 0.01
    }

    override func layout() {
        super.layout()
        let segW: CGFloat = 186
        segmented.frame = CGRect(x: bounds.width - segW - 2, y: 6, width: segW, height: 28)
        let leftW = max(0, bounds.width - segW - 16)
        heatmapTitle.frame = CGRect(x: 4, y: 0, width: leftW, height: headerHeight)
        dailyLineHeaderView.frame = CGRect(x: 4, y: 0, width: leftW, height: headerHeight)
        apply(position: position)
    }

    override func draw(_ dirtyRect: NSRect) {
        if mode == .heatmap {
            AnalyticsDrawing.drawText("专注热力 · 近 7 天",
                at: NSPoint(x: 6, y: headerHeight / 2),
                attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                             .foregroundColor: palette.secondaryText])
        }
        let sep = NSBezierPath()
        sep.move(to: NSPoint(x: 0, y: headerHeight))
        sep.line(to: NSPoint(x: bounds.width, y: headerHeight))
        sep.lineWidth = 1
        palette.gridLine.setStroke()
        sep.stroke()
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
