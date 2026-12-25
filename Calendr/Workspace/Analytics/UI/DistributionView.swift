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
    private(set) var showingPlan = false
    private var firstRow = 0
    private var scrollDelta: CGFloat = 0
    private var visibleRowCount: Int { max(0, Int((bounds.height - barTop - barHeight - 8) / rowHeight)) }
    private var hoveredId: UUID?
    private var hoveredClear = false
    private var cachedClearFilterWidth: CGFloat?
    private var cachedSegmentsWidth: CGFloat = -1
    private var cachedSegmentsRatios: [CGFloat] = []
    private var cachedSegments: [BarSegment] = []

    private let barInset: CGFloat = 2
    private let barTop: CGFloat = 30
    private let barHeight: CGFloat = 8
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
        showingPlan: Bool,
        filterCategoryId: UUID?,
        palette: AnalyticsPalette,
        animated: Bool
    ) {
        self.palette = palette
        if categories.map(\.id) != distribution.map(\.id) || self.showingPlan != showingPlan {
            firstRow = 0
            hoveredId = nil
            displayedRatios = []
        }
        self.showingPlan = showingPlan
        self.categories = distribution
        self.filterCategoryId = filterCategoryId
        var targets = distribution.map { CGFloat($0.ratio) }
        targets = targets.map { $0.isFinite ? max(0, $0) : 0 }

        if displayedRatios.count != targets.count { displayedRatios = targets }
        if animated, displayedRatios != targets, MarginMotion.canAnimate(in: self) {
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
        if let id = filterCategoryId, !distribution.contains(where: { $0.id == id }) {
            hoveredClear = false
        }
        cachedSegmentsWidth = -1
        firstRow = min(firstRow, max(0, categories.count - visibleRowCount))
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        firstRow = min(firstRow, max(0, categories.count - visibleRowCount))
        hoveredId = nil
        hoveredClear = false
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

    private struct BarSegment {
        let id: UUID
        let rect: CGRect
    }

    /// Zero-ratio bars are skipped, so the drawn segment array is not in
    /// one-to-one correspondence with `categories`. Carry the category id on
    /// every segment instead of relying on the array index.
    private func barSegments() -> [BarSegment] {
        if cachedSegmentsWidth == bounds.width, cachedSegmentsRatios == displayedRatios, cachedSegments.count <= categories.count {
            return cachedSegments
        }
        let nonZeroCount = categories.indices.filter { $0 < displayedRatios.count && displayedRatios[$0] > 0 }.count
        let gap: CGFloat = nonZeroCount > 1 ? 2 : 0
        let totalGap = gap * CGFloat(max(0, nonZeroCount - 1))
        let width = max(0, bounds.width.isFinite ? bounds.width - barInset * 2 - totalGap : 0)
        var segments: [BarSegment] = []
        segments.reserveCapacity(nonZeroCount)
        var x = barInset
        for (i, cat) in categories.enumerated() {
            guard i < displayedRatios.count, displayedRatios[i] > 0 else { continue }
            let w = width * displayedRatios[i]
            segments.append(BarSegment(id: cat.id, rect: CGRect(x: x, y: barTop, width: w, height: barHeight)))
            x += w + gap
        }
        cachedSegmentsWidth = bounds.width
        cachedSegmentsRatios = displayedRatios
        cachedSegments = segments
        return segments
    }

    /// Stable id lookup for both the bar and the list rows. Rows are drawn
    /// directly from `categories` in order, so their position is stable too.
    private func categoryId(at point: NSPoint) -> UUID? {
        for segment in barSegments() where segment.rect.contains(point) { return segment.id }
        guard point.y >= barTop + barHeight + 12 else { return nil }
        let row = Int((point.y - (barTop + barHeight + 12)) / rowHeight)
        guard row < visibleRowCount, categories.indices.contains(firstRow + row) else { return nil }
        return categories[firstRow + row].id
    }

    private func clearFilterRect() -> CGRect? {
        guard filterCategoryId != nil else { return nil }
        let textWidth: CGFloat
        if let cached = cachedClearFilterWidth {
            textWidth = cached
        } else {
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11, weight: .medium)]
            let measured = (Strings.analyticsClearFilter as NSString).size(withAttributes: attrs).width
            cachedClearFilterWidth = measured
            textWidth = measured
        }
        let textHeight: CGFloat = 14
        return CGRect(x: bounds.width - 2 - textWidth - 6, y: 12 - textHeight / 2 - 3,
                      width: textWidth + 10, height: textHeight + 6)
    }

    private func rowRect(for index: Int) -> CGRect {
        CGRect(x: 0, y: barTop + barHeight + 12 + CGFloat(index) * rowHeight,
               width: bounds.width, height: rowHeight - 2)
    }

    override func resetCursorRects() {
        if let clearRect = clearFilterRect() {
            addCursorRect(clearRect, cursor: .pointingHand)
        }
        for segment in barSegments() {
            addCursorRect(segment.rect, cursor: .pointingHand)
        }
        for i in firstRow..<categories.count {
            let rect = rowRect(for: i - firstRow)
            guard rect.maxY <= bounds.height + 4 else { break }
            addCursorRect(rect, cursor: .pointingHand)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        guard categories.count > visibleRowCount, event.scrollingDeltaY != 0 else {
            super.scrollWheel(with: event)
            return
        }
        if event.phase == .began { scrollDelta = 0 }
        scrollDelta -= event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : rowHeight)
        let rows = Int(scrollDelta / rowHeight)
        guard rows != 0 else { return }
        scrollDelta -= CGFloat(rows) * rowHeight
        firstRow = max(0, min(categories.count - visibleRowCount, firstRow + rows))
        hoveredId = nil
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let clear = clearFilterRect()?.contains(p) == true
        let id = clear ? nil : categoryId(at: p)
        guard id != hoveredId || clear != hoveredClear else { return }
        hoveredId = id
        hoveredClear = clear
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hoveredId = nil
        hoveredClear = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if clearFilterRect()?.contains(p) == true {
            onSelectCategory?(nil)
            return
        }
        guard let id = categoryId(at: p) else { return }
        onSelectCategory?(filterCategoryId == id ? nil : id)
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        AnalyticsDrawing.drawText(showingPlan ? Strings.Workspace.Analytics.planDistribution : Strings.Workspace.Analytics.focusDistribution, at: NSPoint(x: 2, y: 12), attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: palette.secondaryText
        ])

        if filterCategoryId != nil {
            AnalyticsDrawing.drawText(Strings.analyticsClearFilter, at: NSPoint(x: bounds.width - 2, y: 12), attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .medium),
                .foregroundColor: hoveredClear ? palette.primaryText : palette.secondaryText
            ], align: .right)
        }

        if categories.count > visibleRowCount && filterCategoryId == nil {
            let page = "\(firstRow + 1)–\(firstRow + visibleRowCount) / \(categories.count)"
            AnalyticsDrawing.drawText(page, at: NSPoint(x: bounds.width - 2, y: 12), attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium),
                .foregroundColor: palette.subtleText
            ], align: .right)
        }

        // Track.
        let track = NSRect(x: barInset, y: barTop, width: max(0, bounds.width - barInset * 2), height: barHeight)
        palette.nestedOverlay.setFill()
        NSBezierPath(roundedRect: track, xRadius: barHeight / 2, yRadius: barHeight / 2).fill()

        for segment in barSegments() {
            guard let cat = categories.first(where: { $0.id == segment.id }) else { continue }
            let rect = segment.rect
            let selected = filterCategoryId == cat.id
            let dim: CGFloat = (selected || hoveredId == nil || hoveredId == cat.id) ? 1 : 0.4
            let color = palette.categoryColor(cat.category.colorHex).withAlphaComponent(selected ? 1 : 0.85 * dim)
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
            let emptyCenterY = (barTop + barHeight + bounds.height) / 2
            AnalyticsDrawing.drawText(showingPlan ? Strings.Workspace.Analytics.noPlan : Strings.Workspace.Analytics.noFocus, at: NSPoint(x: bounds.midX, y: emptyCenterY),
                attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: palette.subtleText], align: .center)
            return
        }

        var y: CGFloat = barTop + barHeight + 12
        for cat in categories.dropFirst(firstRow) {
            guard y + rowHeight <= bounds.height + 4 else { break }
            let selected = filterCategoryId == cat.id
            let dim: CGFloat = (selected || hoveredId == nil || hoveredId == cat.id) ? 1 : 0.45

            if selected || hoveredId == cat.id {
                let bg = selected ? palette.selectedBackground : palette.nestedOverlay
                bg.setFill()
                NSBezierPath(roundedRect: NSRect(x: 0, y: y, width: bounds.width, height: rowHeight - 2),
                             xRadius: 5, yRadius: 5).fill()
            }

            let dot = NSRect(x: 6, y: y + rowHeight / 2 - 3, width: 6, height: 6)
            palette.categoryColor(cat.category.colorHex).withAlphaComponent(dim).setFill()
            NSBezierPath(roundedRect: dot, xRadius: 3, yRadius: 3).fill()

            let nameAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12, weight: selected ? .semibold : .regular),
                .foregroundColor: palette.primaryText.withAlphaComponent(dim)
            ]

            let meta = AnalyticsFormat.compactDuration(cat.seconds)
            let metaAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
                .foregroundColor: palette.secondaryText.withAlphaComponent(dim)
            ]
            let metaWidth = (meta as NSString).size(withAttributes: metaAttrs).width
            let percentX = bounds.width - max(68, metaWidth + 18)
            let showPercent = bounds.width > 190
            if showPercent {
                AnalyticsDrawing.drawText(String(format: "%.0f%%", cat.ratio * 100),
                    at: NSPoint(x: percentX, y: y + rowHeight / 2),
                    attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
                                 .foregroundColor: palette.subtleText], align: .right)
            }
            let nameEnd = showPercent ? percentX - 44 : percentX
            let nameRect = CGRect(x: 18, y: y + (rowHeight - 16) / 2, width: max(0, nameEnd - 18), height: 16)
            (cat.category.name as NSString).draw(with: nameRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                                attributes: nameAttrs)
            AnalyticsDrawing.drawText(meta, at: NSPoint(x: bounds.width - 8, y: y + rowHeight / 2),
                                      attributes: metaAttrs, align: .right)
            y += rowHeight
        }
    }
}
