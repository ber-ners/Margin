//
//  TrendChartView.swift
//  Calendr
//
//  Layer 2 (left) — focused-time trend as a stacked bar chart. A muted "planned"
//  column sits behind a narrower, category-stacked actual column; actual bars
//  are never clipped to the plan. Hover shows a compact tooltip, click selects
//  the bucket through the provider.
//

import AppKit

final class TrendChartView: NSView {

    var onSelectDate: ((Date) -> Void)?

    private struct ChartData {
        let values: [CGFloat]
        let planned: [CGFloat]
        let labels: [String]
        let dates: [Date]
        let categories: [AnalyticsCategory]
        let matrix: [[CGFloat]]        // [bucket][category] — actual focus
        let plannedMatrix: [[CGFloat]] // [bucket][category] — planned time
        let plannedItems: [[AnalyticsPlannedItem]] // [bucket] — real scheduled task names
        let max: CGFloat
        let steps: Int
        let unit: AnalyticsDrawing.AxisUnit

        static let empty = ChartData(values: [], planned: [], labels: [], dates: [],
                                     categories: [], matrix: [], plannedMatrix: [], plannedItems: [],
                                     max: 1800, steps: 3, unit: .minutes)
    }

    private let runner = MotionRunner()
    private let tooltip: AnalyticsTooltipView
    private var palette: AnalyticsPalette
    private var fromData: ChartData = .empty
    private var toData: ChartData = .empty
    private var progress: CGFloat = 1

    private var fromWidth: CGFloat = 12
    private var toWidth: CGFloat = 12
    private var displayedWidth: CGFloat = 12

    private var period: AnalyticsPeriod = .day
    private var selectedDate: Date = Date()
    private var calendar: Calendar = .current
    private var hoveredIndex: Int?

    private let leftPad: CGFloat = 42
    private let rightPad: CGFloat = 12
    private let topPad: CGFloat = 30
    private let bottomPad: CGFloat = 26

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
        points: [AnalyticsTrendPoint],
        period: AnalyticsPeriod,
        selectedDate: Date,
        palette: AnalyticsPalette,
        calendar: Calendar,
        animated: Bool
    ) {
        self.period = period
        self.selectedDate = selectedDate
        self.calendar = calendar
        self.palette = palette
        tooltip.updatePalette(palette)

        var cats: [AnalyticsCategory] = []
        func collect(_ totals: [AnalyticsCategoryTotal]) {
            for total in totals where !cats.contains(where: { $0.id == total.category.id }) {
                cats.append(total.category)
            }
        }
        for p in points {
            collect(p.effectiveByCategory)
            collect(p.plannedByCategory)
        }
        let values = points.map { CGFloat($0.effectiveSeconds) }
        let planned = points.map { CGFloat($0.plannedSeconds) }
        func buildMatrix(_ pick: (AnalyticsTrendPoint) -> [AnalyticsCategoryTotal]) -> [[CGFloat]] {
            points.map { p in
                let totals = pick(p)
                return cats.map { cat in CGFloat(totals.first(where: { $0.category.id == cat.id })?.seconds ?? 0) }
            }
        }
        let matrix = buildMatrix { $0.effectiveByCategory }
        let plannedMatrix = buildMatrix { $0.plannedByCategory }
        let plannedItems = points.map { $0.plannedItems }
        let peak = (values + planned).max() ?? 0
        let scale = AnalyticsDrawing.axisScale(forPeakSeconds: peak, defaultEmptySeconds: 1800)

        let newData = ChartData(values: values, planned: planned,
                                labels: points.map { $0.label }, dates: points.map { $0.date },
                                categories: cats, matrix: matrix, plannedMatrix: plannedMatrix,
                                plannedItems: plannedItems,
                                max: scale.maxSeconds, steps: scale.steps, unit: scale.unit)
        let current: ChartData
        if toData.values.isEmpty {
            let zeros = Array(repeating: Array(repeating: CGFloat(0), count: cats.count), count: values.count)
            current = ChartData(values: Array(repeating: 0, count: values.count),
                                planned: Array(repeating: 0, count: planned.count),
                                labels: newData.labels, dates: newData.dates,
                                categories: cats, matrix: zeros, plannedMatrix: zeros,
                                plannedItems: Array(repeating: [], count: values.count),
                                max: scale.maxSeconds, steps: scale.steps, unit: scale.unit)
        } else {
            current = interpolated(fromData, toData, progress)
        }

        let slotWidth = max(0, bounds.width - leftPad - rightPad) / CGFloat(max(1, points.count))
        let newWidth = max(6, min(slotWidth * 0.48, 32))

        fromData = current
        toData = newData
        fromWidth = displayedWidth
        toWidth = newWidth

        if animated, window?.isVisible == true {
            progress = 0
            runner.run("trend.bars", timing: MarginMotion.drop, update: { [weak self] t in
                guard let self else { return }
                self.progress = t
                self.needsDisplay = true
            })
            runner.run("trend.width", timing: MarginMotion.reflow, update: { [weak self] t in
                guard let self else { return }
                self.displayedWidth = MarginMotion.lerp(self.fromWidth, self.toWidth, t)
                self.needsDisplay = true
            })
        } else {
            runner.cancel("trend.bars")
            runner.cancel("trend.width")
            progress = 1
            displayedWidth = newWidth
        }

        if let h = hoveredIndex, h >= points.count { hoveredIndex = nil }
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        let slot = max(0, bounds.width - leftPad - rightPad) / CGFloat(max(1, toData.values.count))
        displayedWidth = max(6, min(slot * 0.48, 32))
        fromWidth = displayedWidth
        toWidth = displayedWidth
        tooltip.isHidden = true
    }

    override func viewDidHide() {
        super.viewDidHide()
        runner.finishAll()
    }

    // MARK: - Interpolation

    private func interpolated(_ a: ChartData, _ b: ChartData, _ t: CGFloat) -> ChartData {
        func value(_ x: [CGFloat], _ y: [CGFloat], _ i: Int) -> CGFloat {
            MarginMotion.lerp(i < x.count ? x[i] : 0, i < y.count ? y[i] : 0, t)
        }
        let count = b.values.count
        let values = (0..<count).map { value(a.values, b.values, $0) }
        let planned = (0..<count).map { value(a.planned, b.planned, $0) }
        let max = MarginMotion.lerp(a.max, b.max, t)
        // Categories can appear/disappear between snapshots, so align by id
        // instead of index for both the actual and the planned matrices.
        func lerpMatrix(_ from: [[CGFloat]], _ fromCats: [AnalyticsCategory],
                        _ to: [[CGFloat]], _ toCats: [AnalyticsCategory],
                        _ i: Int, _ j: Int, _ cat: AnalyticsCategory) -> CGFloat {
            let av: CGFloat = {
                guard from.indices.contains(i),
                      let ai = fromCats.firstIndex(where: { $0.id == cat.id }),
                      from[i].indices.contains(ai) else { return 0 }
                return from[i][ai]
            }()
            return MarginMotion.lerp(av, to[i][j], t)
        }
        let matrix = (0..<count).map { i -> [CGFloat] in
            b.categories.enumerated().map { j, cat in
                lerpMatrix(a.matrix, a.categories, b.matrix, b.categories, i, j, cat)
            }
        }
        let plannedMatrix = (0..<count).map { i -> [CGFloat] in
            b.categories.enumerated().map { j, cat in
                lerpMatrix(a.plannedMatrix, a.categories, b.plannedMatrix, b.categories, i, j, cat)
            }
        }
        return ChartData(values: values, planned: planned,
                         labels: count == b.labels.count ? b.labels : [],
                         dates: count == b.dates.count ? b.dates : [],
                         categories: b.categories, matrix: matrix, plannedMatrix: plannedMatrix,
                         plannedItems: count == b.plannedItems.count ? b.plannedItems : [],
                         max: max, steps: b.steps, unit: b.unit)
    }

    private func currentData() -> ChartData { interpolated(fromData, toData, progress) }

    // MARK: - Geometry

    private func plotRect() -> CGRect {
        CGRect(x: leftPad, y: topPad,
               width: max(0, bounds.width - leftPad - rightPad),
               height: max(0, bounds.height - topPad - bottomPad))
    }

    private func slotFrames(_ count: Int, in plot: CGRect) -> [CGRect] {
        guard count > 0 else { return [] }
        let slot = plot.width / CGFloat(count)
        return (0..<count).map { CGRect(x: plot.minX + slot * CGFloat($0), y: plot.minY, width: slot, height: plot.height) }
    }

    private func isSelected(_ date: Date) -> Bool {
        switch period {
        case .day:
            return calendar.isDate(date, inSameDayAs: selectedDate)
        case .week:
            var mondayFirst = calendar
            mondayFirst.firstWeekday = 2
            return mondayFirst.component(.yearForWeekOfYear, from: date) == mondayFirst.component(.yearForWeekOfYear, from: selectedDate)
                && mondayFirst.component(.weekOfYear, from: date) == mondayFirst.component(.weekOfYear, from: selectedDate)
        case .month:
            return calendar.component(.year, from: date) == calendar.component(.year, from: selectedDate)
                && calendar.component(.month, from: date) == calendar.component(.month, from: selectedDate)
        }
    }

    // MARK: - Hover / click

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow], owner: self))
    }

    override func resetCursorRects() {
        for frame in slotFrames(toData.values.count, in: plotRect()) {
            addCursorRect(frame, cursor: .pointingHand)
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let data = currentData()
        let slots = slotFrames(data.values.count, in: plotRect())
        var hit: Int?
        for (i, frame) in slots.enumerated() where frame.contains(p) { hit = i }
        guard hit != hoveredIndex else { return }
        hoveredIndex = hit
        needsDisplay = true
        if let hit, data.dates.indices.contains(hit) {
            let actual = data.values[hit]
            let plan = data.planned[hit]
            let titleText: String
            switch period {
            case .day:
                let hour = calendar.component(.hour, from: data.dates[hit])
                titleText = "\(AnalyticsFormat.clock(hour))–\(AnalyticsFormat.clock((hour + 1) % 24))"
            case .week:
                titleText = weekAxisLabel(for: data.dates[hit], fallback: data.labels[hit])
            case .month:
                titleText = data.labels[hit]
            }
            var lines: [NSAttributedString] = [
                styled(titleText, font: .systemFont(ofSize: 12, weight: .semibold), color: palette.primaryText)
            ]
            // Name the real scheduled task(s) instead of a generic "计划" label,
            // each with its own overlap duration and list color.
            let items = data.plannedItems.indices.contains(hit) ? data.plannedItems[hit] : []
            if items.isEmpty {
                lines.append(styled("计划 \(AnalyticsFormat.duration(TimeInterval(plan)))",
                                    font: .systemFont(ofSize: 11, weight: .regular),
                                    color: palette.secondaryText))
            } else {
                for item in items {
                    lines.append(styled("● \(item.title)  \(AnalyticsFormat.duration(item.seconds))",
                                        font: .systemFont(ofSize: 11, weight: .regular),
                                        color: palette.categoryColor(item.colorHex)))
                }
            }
            if actual > 0 {
                lines.append(styled("实际 \(AnalyticsFormat.duration(TimeInterval(actual)))",
                                    font: .systemFont(ofSize: 11, weight: .regular), color: palette.focusGreen))
            }
            for (j, cat) in data.categories.enumerated() where data.matrix[hit][j] > 0 {
                lines.append(styled("● \(cat.name)  \(AnalyticsFormat.duration(TimeInterval(data.matrix[hit][j])))",
                    font: .systemFont(ofSize: 11, weight: .regular), color: palette.categoryColor(cat.colorHex)))
            }
            tooltip.show(lines, anchor: p, in: bounds)
        } else {
            tooltip.hide()
        }
    }

    override func mouseExited(with event: NSEvent) {
        hoveredIndex = nil
        tooltip.hide()
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let data = currentData()
        for (i, frame) in slotFrames(data.values.count, in: plotRect()).enumerated()
            where frame.contains(p) && data.dates.indices.contains(i) {
            onSelectDate?(data.dates[i])
            return
        }
    }

    private func styled(_ text: String, font: NSFont, color: NSColor) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        let data = currentData()
        let plot = plotRect()
        guard !plot.isEmpty else { return }

        // Section title & right-aligned legend.
        AnalyticsDrawing.drawText("专注趋势",
            at: NSPoint(x: 0, y: 12),
            attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                         .foregroundColor: palette.secondaryText])
        drawLegend(rightEdge: plot.maxX, centerY: 12, categories: data.categories)

        // Y grid + labels.
        let steps = max(1, data.steps)
        for i in 0...steps {
            let frac = CGFloat(i) / CGFloat(steps)
            let y = plot.maxY - plot.height * frac
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
                .foregroundColor: palette.subtleText
            ]
            AnalyticsDrawing.drawText(AnalyticsDrawing.axisLabel(forSeconds: data.max * frac, unit: data.unit),
                at: NSPoint(x: leftPad - 8, y: y), attributes: attrs, align: .right)
            let line = NSBezierPath()
            line.move(to: NSPoint(x: leftPad, y: y))
            line.line(to: NSPoint(x: plot.maxX, y: y))
            line.lineWidth = 1
            (i == 0 ? palette.gridLineMajor : palette.gridLine).setStroke()
            line.stroke()
        }

        guard !data.values.isEmpty else {
            AnalyticsDrawing.drawText("暂无专注数据", at: NSPoint(x: plot.midX, y: plot.midY),
                attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: palette.subtleText], align: .center)
            return
        }

        let slots = slotFrames(data.values.count, in: plot)
        let barW = displayedWidth
        let actualW = barW
        let topRadius = min(4, actualW / 2)

        for (i, slot) in slots.enumerated() {
            let centerX = slot.midX
            let selectedSlot = period != .day && isSelected(data.dates.indices.contains(i) ? data.dates[i] : selectedDate)
            if hoveredIndex == i {
                let band = CGRect(x: slot.minX + 1, y: plot.minY, width: max(0, slot.width - 2), height: plot.height)
                palette.nestedOverlay.setFill()
                NSBezierPath(roundedRect: band, xRadius: 5, yRadius: 5).fill()
            }
            let dimmed: CGFloat = (hoveredIndex == nil || hoveredIndex == i) ? 1 : 0.55

            // Planned column: stacked in each list's own color. Segments are
            // normalized in the service, so the stack height still equals the
            // authoritative plannedSeconds behind the headline number.
            let planSegments: [(cat: AnalyticsCategory, value: CGFloat)] = data.categories.enumerated().compactMap { j, cat in
                let seg = data.plannedMatrix[i][j]
                return seg > 0 ? (cat, seg) : nil
            }
            var planY = plot.maxY
            for (idx, seg) in planSegments.enumerated() {
                let h = plot.height * (seg.value / data.max)
                planY -= h
                let rect = CGRect(x: centerX - barW / 2, y: planY, width: barW, height: h)
                palette.categoryColor(seg.cat.colorHex).withAlphaComponent(0.85 * dimmed).setFill()
                let path: CGPath = idx == planSegments.count - 1
                    ? AnalyticsDrawing.topRoundedRect(rect, radius: topRadius)
                    : AnalyticsDrawing.roundedRect(rect, radius: 0)
                NSBezierPath(cgPath: path).fill()
            }

            // Actual focus: one green bar, never clipped to the plan. Category
            // detail remains in the hover tooltip via `matrix`.
            let actualH = plot.height * min(1, data.values[i] / data.max)
            if actualH > 0.5 {
                let rect = CGRect(x: centerX - actualW / 2, y: plot.maxY - actualH,
                                  width: actualW, height: actualH)
                palette.focusGreen.withAlphaComponent(dimmed).setFill()
                NSBezierPath(cgPath: AnalyticsDrawing.topRoundedRect(rect, radius: topRadius)).fill()
            }

            // X labels; sample when crowded.
            let stride = data.values.count > 16 ? 3 : (data.values.count > 9 ? 2 : 1)
            if i % stride == 0 && data.labels.indices.contains(i) {
                let labelText = (period == .week && data.dates.indices.contains(i))
                    ? weekAxisLabel(for: data.dates[i], fallback: data.labels[i])
                    : data.labels[i]
                AnalyticsDrawing.drawText(labelText,
                    at: NSPoint(x: centerX, y: bounds.height - bottomPad / 2 - 1),
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 10.5, weight: selectedSlot ? .semibold : .regular),
                        .foregroundColor: selectedSlot ? palette.primaryText : palette.subtleText
                    ],
                    align: .center)
            }
        }
    }

    private func weekAxisLabel(for date: Date, fallback: String) -> String {
        let idx = (calendar.component(.weekday, from: date) - 1 + 7) % 7
        if Locale.preferredLanguages.first?.hasPrefix("zh") == true {
            return ["日", "一", "二", "三", "四", "五", "六"][idx]
        }
        if calendar.shortWeekdaySymbols.indices.contains(idx) {
            return calendar.shortWeekdaySymbols[idx]
        }
        return fallback
    }

    private func drawLegend(rightEdge: CGFloat, centerY: CGFloat, categories: [AnalyticsCategory]) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .medium),
            .foregroundColor: palette.subtleText
        ]
        func textWidth(_ text: String) -> CGFloat {
            (text as NSString).size(withAttributes: attrs).width
        }

        // Rightmost: green swatch + 专注.
        let focusLabel = "专注"
        let focusW = textWidth(focusLabel)
        AnalyticsDrawing.drawText(focusLabel, at: NSPoint(x: rightEdge, y: centerY),
                                  attributes: attrs, align: .right)
        let focusSwatch = NSRect(x: rightEdge - focusW - 13, y: centerY - 4, width: 8, height: 8)
        palette.focusGreen.setFill()
        NSBezierPath(roundedRect: focusSwatch, xRadius: 2, yRadius: 2).fill()

        // To its left: two-tone list swatch + 计划 (plan bars use list colors).
        let planLabel = "计划"
        let planW = textWidth(planLabel)
        let planTextRight = focusSwatch.minX - 12
        AnalyticsDrawing.drawText(planLabel, at: NSPoint(x: planTextRight, y: centerY),
                                  attributes: attrs, align: .right)
        let planSwatch = NSRect(x: planTextRight - planW - 13, y: centerY - 4, width: 8, height: 8)
        let first = categories.first ?? .uncategorized
        let second = categories.count > 1 ? categories[1] : first
        let leftHalf = NSRect(x: planSwatch.minX, y: planSwatch.minY, width: 4, height: 8)
        let rightHalf = NSRect(x: planSwatch.minX + 4, y: planSwatch.minY, width: 4, height: 8)
        palette.categoryColor(first.colorHex).setFill()
        NSBezierPath(roundedRect: leftHalf, xRadius: 2, yRadius: 2).fill()
        palette.categoryColor(second.colorHex).setFill()
        NSBezierPath(roundedRect: rightHalf, xRadius: 2, yRadius: 2).fill()
    }
}
