//
//  HeatmapView.swift
//  Calendr
//
//  Layer 3 — scheduled or focused time, drawn on a transparent background with
//  subtle hour tracks. Rows cover the 7 days ending on the selected date.
//  Color intensity uses a fixed scale so weeks stay comparable.
//

import AppKit

final class HeatmapView: NSView {

    /// Called with the clicked day and hour so the controller can switch to
    /// the daily line, select that day and highlight the hour.
    var onSelect: ((Date, Int) -> Void)?

    private let runner = MotionRunner()
    private let tooltip: AnalyticsTooltipView
    private var palette: AnalyticsPalette

    private var metric: AnalyticsMetric = .plan
    var annotationOpacity: CGFloat = 1 {
        didSet { if annotationOpacity != oldValue { needsDisplay = true } }
    }
    private var days: [Date] = []
    private var lookup: [[AnalyticsHourCell?]] = Array(repeating: Array(repeating: nil, count: 24), count: 7)
    private var categories: [[AnalyticsCategory?]] = Array(repeating: Array(repeating: nil, count: 24), count: 7)
    private var targetIntensity: [[CGFloat]] = Array(repeating: Array(repeating: 0, count: 24), count: 7)
    private var shownIntensity: [[CGFloat]] = Array(repeating: Array(repeating: 0, count: 24), count: 7)
    private var hovered: (day: Int, hour: Int)?
    private var selectedDate: Date = Date()
    private var calendar: Calendar = .current

    /// One hour of focus at full color; capped, so scale is period-independent.
    private let fullScale: TimeInterval = 3600
    private let leftPad: CGFloat = 34
    private let bottomPad: CGFloat = 22
    private let topPad: CGFloat = 6

    init(palette: AnalyticsPalette) {
        self.palette = palette
        tooltip = AnalyticsTooltipView(palette: palette)
        super.init(frame: .zero)
        wantsLayer = true
        tooltip.isHidden = true
        addSubview(tooltip)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    func updatePalette(_ palette: AnalyticsPalette) {
        self.palette = palette
        tooltip.updatePalette(palette)
        needsDisplay = true
    }

    func configure(
        cells: [AnalyticsHourCell], metric: AnalyticsMetric,
        selectedDate: Date,
        filterCategoryId: UUID?,
        palette: AnalyticsPalette,
        calendar: Calendar,
        animated: Bool
    ) {
        self.palette = palette
        self.metric = metric
        self.selectedDate = selectedDate
        self.calendar = calendar
        tooltip.updatePalette(palette)

        let selDay = calendar.startOfDay(for: selectedDate)
        let ordered = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0 - 6, to: selDay) }
        days = ordered

        var byDay: [Date: [Int: AnalyticsHourCell]] = [:]
        for cell in cells {
            let d = calendar.startOfDay(for: cell.date)
            byDay[d, default: [:]][cell.hour] = cell
        }

        var newLookup = Array(repeating: Array(repeating: AnalyticsHourCell?.none, count: 24), count: 7)
        var newCats = Array(repeating: Array(repeating: AnalyticsCategory?.none, count: 24), count: 7)
        var newTargets = Array(repeating: Array(repeating: CGFloat(0), count: 24), count: 7)

        for (d, day) in ordered.enumerated() {
            for h in 0..<24 {
                guard let cell = byDay[day]?[h], cell.seconds > 0 else { continue }
                newLookup[d][h] = cell
                let chosen = filterCategoryId.flatMap { id in
                    cell.categories.first(where: { $0.category.id == id })
                } ?? cell.categories.max(by: { $0.seconds < $1.seconds })
                newCats[d][h] = chosen?.category
                let seconds = cell.seconds
                newTargets[d][h] = 0.22 + 0.78 * min(1, CGFloat(seconds / fullScale))
            }
        }

        let outgoingCategories = categories
        lookup = newLookup
        categories = newCats
        targetIntensity = newTargets

        if animated, MarginMotion.canAnimate(in: self) {
            let from = shownIntensity
            runner.run("heatmap.colors", timing: MarginMotion.selection, update: { [weak self] t in
                guard let self else { return }
                for d in 0..<7 {
                    for h in 0..<24 {
                        let start = from[d][h]
                        let end = newTargets[d][h]
                        self.shownIntensity[d][h] = MarginMotion.lerp(start, end, t)
                        if end == 0 {
                            self.categories[d][h] = t < 1 ? outgoingCategories[d][h] : nil
                        }
                    }
                }
                self.needsDisplay = true
            }, completion: { [weak self] in
                self?.categories = newCats
            })
        } else {
            runner.cancel("heatmap.colors")
            shownIntensity = newTargets
        }
        hovered = nil
        tooltip.hide()
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        guard newSize != frame.size else { return }
        super.setFrameSize(newSize)
        clearHover()
    }

    func clearHover() {
        hovered = nil
        tooltip.dismiss()
        needsDisplay = true
    }

    override func viewDidHide() {
        super.viewDidHide()
        clearHover()
        runner.finishAll()
    }

    // MARK: - Geometry

    private func plotRect() -> CGRect {
        CGRect(x: leftPad, y: topPad,
               width: max(0, bounds.width - leftPad - 10),
               height: max(0, bounds.height - topPad - bottomPad))
    }

    private func cellRect(day: Int, hour: Int, in plot: CGRect) -> CGRect {
        let colW = plot.width / 24
        let rowH = plot.height / 7
        let gap: CGFloat = min(2, colW * 0.14)
        return CGRect(x: plot.minX + colW * CGFloat(hour) + gap / 2,
                      y: plot.minY + rowH * CGFloat(day) + gap / 2,
                      width: max(0, colW - gap),
                      height: max(0, rowH - gap))
    }

    // MARK: - Interaction

    override func resetCursorRects() {
        let plot = plotRect()
        guard !plot.isEmpty else { return }
        for d in 0..<7 {
            for h in 0..<24 where lookup[d][h] != nil {
                addCursorRect(cellRect(day: d, hour: h, in: plot), cursor: .pointingHand)
            }
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow], owner: self))
    }

    private func hitCell(at p: NSPoint) -> (day: Int, hour: Int)? {
        let plot = plotRect()
        guard plot.contains(p) else { return nil }
        let colW = plot.width / 24
        let rowH = plot.height / 7
        let hour = Int((p.x - plot.minX) / colW)
        let day = Int((p.y - plot.minY) / rowH)
        guard (0..<24).contains(hour), (0..<7).contains(day) else { return nil }
        return lookup[day][hour] != nil ? (day, hour) : nil
    }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let hit = hitCell(at: p)
        guard hit?.day != hovered?.day || hit?.hour != hovered?.hour else { return }
        hovered = hit
        needsDisplay = true
        if let hit, let cell = lookup[hit.day][hit.hour] {
            var lines: [NSAttributedString] = [
                styled(dayLabel(day: hit.day, short: false),
                       font: .systemFont(ofSize: 12, weight: .semibold), color: palette.primaryText),
                styled("\(String(format: "%02d", cell.hour)):00 – \(String(format: "%02d", (cell.hour + 1) % 24)):00   \(AnalyticsFormat.duration(cell.seconds))",
                       font: .systemFont(ofSize: 11, weight: .regular), color: palette.secondaryText)
            ]
            for title in cell.taskTitles.prefix(3) {
                lines.append(styled(title, font: .systemFont(ofSize: 11, weight: .regular), color: palette.secondaryText))
            }
            for cat in cell.categories where cat.seconds > 0 {
                lines.append(styled("● \(cat.category.name)  \(AnalyticsFormat.duration(cat.seconds))",
                    font: .systemFont(ofSize: 11, weight: .regular),
                    color: palette.readable(palette.categoryColor(cat.category.colorHex))))
            }
            tooltip.show(lines, anchor: p, in: bounds)
        } else {
            tooltip.hide()
        }
    }

    override func mouseExited(with event: NSEvent) {
        hovered = nil
        tooltip.hide()
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        guard let hit = hitCell(at: convert(event.locationInWindow, from: nil)),
              days.indices.contains(hit.day) else { return }
        onSelect?(days[hit.day], hit.hour)
    }

    private func styled(_ text: String, font: NSFont, color: NSColor) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        let plot = plotRect()
        guard !plot.isEmpty else { return }

        // Weekday labels (left), with the selected day emphasized.
        let rowH = plot.height / 7
        for (d, day) in days.enumerated() {
            let selected = calendar.isDate(day, inSameDayAs: selectedDate)
            if selected {
                let rowRect = CGRect(x: plot.minX, y: plot.minY + rowH * CGFloat(d) + 1,
                                     width: plot.width, height: max(0, rowH - 2))
                palette.todayColumn.setFill()
                NSBezierPath(roundedRect: rowRect, xRadius: 4, yRadius: 4).fill()
            }
            AnalyticsDrawing.drawText(dayLabel(day: d, short: true),
                at: NSPoint(x: leftPad - 8, y: plot.minY + rowH * CGFloat(d) + rowH / 2),
                attributes: [
                    .font: NSFont.systemFont(ofSize: 10, weight: selected ? .semibold : .regular),
                    .foregroundColor: AnalyticsDrawing.scalingAlpha(of: selected ? palette.primaryText : palette.subtleText, by: annotationOpacity)
                ], align: .right)
        }

        // Hour ticks — only the requested positions, centered on their hour columns.
        for hour in [0, 3, 6, 9, 12, 15, 18, 21, 23] {
            let x = plot.minX + plot.width * (CGFloat(hour) + 0.5) / 24
            AnalyticsDrawing.drawText("\(hour)",
                at: NSPoint(x: x, y: bounds.height - bottomPad / 2),
                attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
                             .foregroundColor: AnalyticsDrawing.scalingAlpha(of: palette.subtleText, by: annotationOpacity)],
                align: .center)
        }

        // Batch all empty neutral hour tracks into one CGPath fill instead of 168 fills.
        if let ctx = NSGraphicsContext.current?.cgContext {
            let emptyTracks = CGMutablePath()
            for d in 0..<7 {
                for h in 0..<24 where lookup[d][h] == nil {
                    let rect = cellRect(day: d, hour: h, in: plot)
                    emptyTracks.addPath(AnalyticsDrawing.roundedRect(rect, radius: 3))
                }
            }
            ctx.saveGState()
            ctx.setFillColor(AnalyticsDrawing.scalingAlpha(of: palette.nestedOverlay, by: 0.78).cgColor)
            ctx.addPath(emptyTracks)
            ctx.fillPath()
            ctx.restoreGState()
        }

        var colorCache: [String: NSColor] = [:]
        var hasRecord = false
        var hasVisibleCell = false
        for d in 0..<7 {
            for h in 0..<24 {
                if lookup[d][h] != nil { hasRecord = true }
                let intensity = shownIntensity[d][h]
                guard intensity > 0.001, let cat = categories[d][h] else { continue }
                hasVisibleCell = true
                let rect = cellRect(day: d, hour: h, in: plot)
                let base: NSColor
                if let cached = colorCache[cat.colorHex] {
                    base = cached
                } else {
                    let resolved = palette.categoryColor(cat.colorHex)
                    colorCache[cat.colorHex] = resolved
                    base = resolved
                }
                let emphasized = hovered?.day == d && hovered?.hour == h
                let alpha = min(1, intensity + (emphasized ? 0.12 : 0))
                let radius = min(3, rect.height / 2)
                base.withAlphaComponent(alpha).setFill()
                NSBezierPath(cgPath: AnalyticsDrawing.roundedRect(rect, radius: radius)).fill()
                if emphasized {
                    palette.primaryText.withAlphaComponent(0.55).setStroke()
                    let stroke = NSBezierPath(cgPath: AnalyticsDrawing.roundedRect(rect.insetBy(dx: 0.5, dy: 0.5), radius: radius))
                    stroke.lineWidth = 1
                    stroke.stroke()
                }
            }
        }

        if !hasRecord && !hasVisibleCell {
            let badge = NSRect(x: plot.midX - 78, y: plot.midY - 14, width: 156, height: 28)
            AnalyticsDrawing.scalingAlpha(of: palette.segmentedBackground, by: annotationOpacity).setFill()
            NSBezierPath(roundedRect: badge, xRadius: 14, yRadius: 14).fill()
            AnalyticsDrawing.drawText(metric.emptyMessage,
                at: NSPoint(x: plot.midX, y: plot.midY),
                attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: AnalyticsDrawing.scalingAlpha(of: palette.secondaryText, by: annotationOpacity)],
                align: .center)
        }
    }

    private func dayLabel(day: Int, short: Bool) -> String {
        guard days.indices.contains(day) else { return "" }
        let wd = calendar.component(.weekday, from: days[day]) - 1
        let symbols = short ? calendar.shortWeekdaySymbols : calendar.weekdaySymbols
        let name = symbols[wd % symbols.count]
        if short { return name }
        let c = calendar.dateComponents([.month, .day], from: days[day])
        return "\(c.month ?? 0)月\(c.day ?? 0)日 \(name)"
    }
}
