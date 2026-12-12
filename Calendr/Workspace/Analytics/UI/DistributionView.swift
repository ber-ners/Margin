//
//  DistributionView.swift
//  Calendr
//
//  Layer 2 (right) — time distribution as a horizontal stacked bar plus a
//  compact list. No pie/donut and no metric cards. Clicking a segment or row
//  toggles the category filter through the provider.
//

import AppKit

final class DistributionView: NSView {

    var onSelectCategory: ((UUID?) -> Void)?

    private let runner = MotionRunner()
    private var palette: AnalyticsPalette
    private var categories: [AnalyticsCategoryTotal] = []
    private var filterCategoryId: UUID?
    private var displayedRatios: [CGFloat] = []
    private var targetRatios: [CGFloat] = []
    private var hoveredId: UUID?

    private let barInset: CGFloat = 2
    private let barHeight: CGFloat = 16
    private let rowHeight: CGFloat = 28

    init(palette: AnalyticsPalette) {
        self.palette = palette
        super.init(frame: .zero)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    func updatePalette(_ palette: AnalyticsPalette) {
        self.palette = palette
        needsDisplay = true
    }

    func configure(
        distribution: [AnalyticsCategoryTotal],
        filterCategoryId: UUID?,
        palette: AnalyticsPalette,
        animated: Bool
    ) {
        self.palette = palette
        self.categories = distribution
        self.filterCategoryId = filterCategoryId
        let targets = distribution.map { CGFloat($0.ratio) }
        targetRatios = targets

        if displayedRatios.count != targets.count { displayedRatios = targets }
        if animated, window?.isVisible == true {
            let from = displayedRatios
            runner.run("dist.bar", timing: MarginMotion.reflow, update: { [weak self] t in
                guard let self else { return }
                self.displayedRatios = (0..<targets.count).map { i in
                    MarginMotion.lerp(i < from.count ? from[i] : targets[i], targets[i], t)
                }
                self.needsDisplay = true
            })
        } else {
            runner.cancel("dist.bar")
            displayedRatios = targets
        }
        needsDisplay = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        hoveredId = nil
    }

    override func viewDidHide() {
        super.viewDidHide()
        runner.finishAll()
    }

    // MARK: - Hit testing

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow], owner: self))
    }

    private func barRects() -> [CGRect] {
        let width = bounds.width - barInset * 2
        var rects: [CGRect] = []
        var x = barInset
        for (i, ratio) in displayedRatios.enumerated() where ratio > 0 {
            let w = width * ratio
            rects.append(CGRect(x: x, y: 8, width: w, height: barHeight))
            x += w
        }
        return rects
    }

    private func category(at point: NSPoint) -> AnalyticsCategoryTotal? {
        for (i, rect) in barRects().enumerated()
            where rect.contains(point) && categories.indices.contains(i) {
            return categories[i]
        }
        guard point.y > 8 + barHeight + 6 else { return nil }
        let row = Int((point.y - (8 + barHeight + 12)) / rowHeight)
        guard categories.indices.contains(row) else { return nil }
        return categories[row]
    }

    override func mouseMoved(with event: NSEvent) {
        let id = category(at: convert(event.locationInWindow, from: nil))?.id
        guard id != hoveredId else { return }
        hoveredId = id
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hoveredId = nil
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        guard let cat = category(at: convert(event.locationInWindow, from: nil)) else { return }
        onSelectCategory?(filterCategoryId == cat.id ? nil : cat.id)
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: palette.secondaryText
        ]
        AnalyticsDrawing.drawText("时间分布", at: NSPoint(x: 2, y: bounds.height - 8), attributes: titleAttrs)

        // Track.
        let track = NSRect(x: barInset, y: 8, width: bounds.width - barInset * 2, height: barHeight)
        palette.nestedOverlay.setFill()
        NSBezierPath(roundedRect: track, xRadius: barHeight / 2, yRadius: barHeight / 2).fill()

        for (i, rect) in barRects().enumerated() where categories.indices.contains(i) {
            let cat = categories[i]
            let selected = filterCategoryId == cat.id
            let dim: CGFloat = (filterCategoryId == nil || selected || hoveredId == nil || hoveredId == cat.id) ? 1 : 0.4
            let color = palette.categoryColor(cat.colorHex).withAlphaComponent(selected ? 1 : 0.85 * dim)
            color.setFill()
            let radius = min(barHeight / 2, rect.width / 2)
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            if selected {
                let border = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5),
                                          xRadius: radius, yRadius: radius)
                border.lineWidth = 1.5
                palette.primaryText.withAlphaComponent(0.7).setStroke()
                border.stroke()
            }
        }

        guard !categories.isEmpty else {
            AnalyticsDrawing.drawText("暂无分布数据", at: NSPoint(x: bounds.midX, y: 8 + barHeight + 24),
                attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: palette.subtleText], align: .center)
            return
        }

        var y: CGFloat = 8 + barHeight + 14
        for cat in categories {
            let selected = filterCategoryId == cat.id
            let dim: CGFloat = (filterCategoryId == nil || selected || hoveredId == nil || hoveredId == cat.id) ? 1 : 0.45

            if selected || hoveredId == cat.id {
                let bg = selected ? palette.selectedBackground : palette.nestedOverlay
                bg.setFill()
                NSBezierPath(roundedRect: NSRect(x: 0, y: y, width: bounds.width, height: rowHeight - 2),
                             xRadius: 5, yRadius: 5).fill()
            }

            let dot = NSRect(x: 8, y: y + rowHeight / 2 - 5, width: 10, height: 10)
            palette.categoryColor(cat.colorHex).withAlphaComponent(dim).setFill()
            NSBezierPath(roundedRect: dot, xRadius: 3, yRadius: 3).fill()

            let nameAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12, weight: selected ? .semibold : .regular),
                .foregroundColor: palette.primaryText.withAlphaComponent(dim)
            ]
            AnalyticsDrawing.drawText(cat.category.name, at: NSPoint(x: 24, y: y + rowHeight / 2), attributes: nameAttrs)

            let meta = "\(AnalyticsFormat.compactDuration(cat.seconds))   \(Int((cat.ratio * 100).rounded()))%"
            let metaAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11, weight: .regular),
                .foregroundColor: palette.secondaryText.withAlphaComponent(dim)
            ]
            AnalyticsDrawing.drawText(meta, at: NSPoint(x: bounds.width - 8, y: y + rowHeight / 2),
                                      attributes: metaAttrs, align: .right)
            y += rowHeight
        }
    }
}
