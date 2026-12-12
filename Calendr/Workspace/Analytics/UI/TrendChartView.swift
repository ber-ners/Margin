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
        let matrix: [[CGFloat]]   // [bucket][category]
        let max: CGFloat

        static let empty = ChartData(values: [], planned: [], labels: [], dates: [],
                                     categories: [], matrix: [], max: 1)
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
        for p in points {
            for total in p.effectiveByCategory where !cats.contains(where: { $0.id == total.category.id }) {
                cats.append(total.category)
            }
        }
        let values = points.map { CGFloat($0.effectiveSeconds) }
        let planned = points.map { CGFloat($0.plannedSeconds) }
        let matrix = points.map { p in
            cats.map { cat in CGFloat(p.effectiveByCategory.first(where: { $0.category.id == cat.id })?.seconds ?? 0) }
        }
        let peak = max((values + planned).max() ?? 0, 1)
        let maxValue = niceCeil(peak)

        let newData = ChartData(values: values, planned: planned,
                                labels: points.map { $0.label }, dates: points.map { $0.date },
                                categories: cats, matrix: matrix, max: maxValue)
        let current = interpolated(fromData, toData, progress)

        let slotWidth = (bounds.width - leftPad - rightPad) / CGFloat(max(1, points.count))
        let newWidth = max(4, min(slotWidth * 0.6, 30))

        fromData = current
        toData = newData
        fromWidth = displayedWidth
        toWidth = newWidth

        if animated, window?.isVisible == true {
            let p = progress
            runner.run("trend.bars", timing: MarginMotion.drop, update: { [weak self] t in
                guard let self else { return }
                self.progress = MarginMotion.lerp(p, 1, t)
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
        needsDisplay = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        let slot = (bounds.width - leftPad - rightPad) / CGFloat(max(1, toData.values.count))
        displayedWidth = max(4, min(slot * 0.6, 30))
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
        let matrix = (0..<count).map { i -> [CGFloat] in
            b.categories.enumerated().map { j, cat in
                let av = a.matrix.indices.contains(i) && a.categories.contains(where: { $0.id == cat.id })
                    ? a.matrix[i][a.categories.firstIndex(where: { $0.id == cat.id })!] : 0
                let bv = b.matrix[i][j]
                return MarginMotion.lerp(av, bv, t)
            }
        }
        return ChartData(values: values, planned: planned,
                         labels: count == b.labels.count ? b.labels : [],
                         dates: count == b.dates.count ? b.dates : [],
                         categories: b.categories, matrix: matrix, max: max)
    }

    private func currentData() -> ChartData { interpolated(fromData, toData, progress) }

    private func niceCeil(_ value: CGFloat) -> CGFloat {
        guard value > 0 else { return 1 }
        let exp = pow(10, floor(log10(value)))
        let normalized = value / exp
        let step: CGFloat = normalized <= 1 ? 1 : normalized <= 2 ? 2 : normalized <= 5 ? 5 : 10
        return step * exp
    }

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
            return calendar.component(.yearForWeekOfYear, from: date) == calendar.component(.yearForWeekOfYear, from: selectedDate)
                && calendar.component(.weekOfYear, from: date) == calendar.component(.weekOfYear, from: selectedDate)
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
            var lines: [NSAttributedString] = [
                styled(data.labels[hit], font: .systemFont(ofSize: 12, weight: .semibold), color: palette.primaryText),
                styled("计划 \(AnalyticsFormat.duration(TimeInterval(plan)))  ·  实际 \(AnalyticsFormat.duration(TimeInterval(actual)))",
                       font: .systemFont(ofSize: 11, weight: .regular), color: palette.secondaryText)
            ]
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

        // Y grid + labels.
        let unit = axisUnit(data.max)
        for i in 0...4 {
            let frac = CGFloat(i) / 4
            let y = plot.maxY - plot.height * frac
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 10, weight: .regular),
                .foregroundColor: palette.subtleText
            ]
            AnalyticsDrawing.drawText(axisLabel(data.max * frac, unit: unit),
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
        let actualW = max(3, barW * 0.62)
        let selectedBand = palette.nestedOverlay

        for (i, slot) in slots.enumerated() {
            let centerX = slot.midX
            if isSelected(data.dates.indices.contains(i) ? data.dates[i] : selectedDate) {
                var band = slot.insetBy(dx: 1, dy: 0)
                band = CGRect(x: band.minX, y: plot.minY, width: band.width, height: plot.height)
                if i % 2 == 0 { selectedBand.setFill() } else { selectedBand.withAlphaComponent(0.6).setFill() }
                NSBezierPath(roundedRect: band, xRadius: 5, yRadius: 5).fill()
            }

            let planH = plot.height * min(1, data.planned[i] / data.max)
            if planH > 0.5 {
                let planRect = CGRect(x: centerX - barW / 2, y: plot.minY, width: barW, height: planH)
                palette.nestedOverlay.withAlphaComponent(0.9).setFill()
                NSBezierPath(cgPath: AnalyticsDrawing.topRoundedRect(planRect, radius: 4)).fill()
                // Target cap line — visually distinct from actual categories.
                let cap = NSBezierPath()
                cap.move(to: NSPoint(x: planRect.minX, y: planRect.maxY - 0.5))
                cap.line(to: NSPoint(x: planRect.maxX, y: planRect.maxY - 0.5))
                cap.lineWidth = 2
                palette.warningOrange.withAlphaComponent(0.75).setStroke()
                cap.stroke()
            }

            // Actual stacked column (never clipped to plan).
            var y = plot.minY
            let total = data.values[i]
            if total > 0 {
                for (j, cat) in data.categories.enumerated() {
                    let seg = data.matrix[i][j]
                    guard seg > 0 else { continue }
                    let h = plot.height * (seg / data.max)
                    let rect = CGRect(x: centerX - actualW / 2, y: y, width: actualW, height: h)
                    let color = palette.categoryColor(cat.colorHex)
                    let dimmed: CGFloat = (hoveredIndex == nil || hoveredIndex == i) ? 1 : 0.55
                    color.withAlphaComponent(dimmed).setFill()
                    let isTop = y + h >= plot.minY + plot.height * (total / data.max) - 0.5
                    let path = isTop
                        ? AnalyticsDrawing.topRoundedRect(rect, radius: min(4, actualW / 2))
                        : AnalyticsDrawing.roundedRect(rect, radius: 0)
                    NSBezierPath(cgPath: path).fill()
                    y += h
                }
            }

            if hoveredIndex == i {
                let ring = NSBezierPath(roundedRect: slot.insetBy(dx: 0.5, dy: 0), xRadius: 5, yRadius: 5)
                ring.lineWidth = 1
                palette.hairline.setStroke()
                ring.stroke()
            }

            // X labels; sample when crowded.
            let stride = data.values.count > 16 ? 3 : (data.values.count > 9 ? 2 : 1)
            if i % stride == 0 && data.labels.indices.contains(i) {
                AnalyticsDrawing.drawText(data.labels[i],
                    at: NSPoint(x: centerX, y: bounds.height - bottomPad / 2 - 1),
                    attributes: [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: palette.subtleText],
                    align: .center)
            }
        }

        drawLegend(in: CGRect(x: leftPad, y: 4, width: plot.width, height: 18))
    }

    private func drawLegend(in rect: CGRect) {
        var x = rect.minX
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10), .foregroundColor: palette.secondaryText
        ]
        // Planned cap swatch.
        let cap = NSBezierPath()
        cap.move(to: NSPoint(x: x, y: rect.midY))
        cap.line(to: NSPoint(x: x + 16, y: rect.midY))
        cap.lineWidth = 2
        palette.warningOrange.withAlphaComponent(0.75).setStroke()
        cap.stroke()
        x += 21
        AnalyticsDrawing.drawText("计划", at: NSPoint(x: x, y: rect.midY), attributes: attrs)
        x += (("计划" as NSString).size(withAttributes: attrs)).width + 14

        for cat in toData.categories {
            let dot = NSRect(x: x, y: rect.midY - 4, width: 8, height: 8)
            palette.categoryColor(cat.colorHex).setFill()
            NSBezierPath(roundedRect: dot, xRadius: 2, yRadius: 2).fill()
            x += 12
            let name = cat.name
            AnalyticsDrawing.drawText(name, at: NSPoint(x: x, y: rect.midY), attributes: attrs)
            x += (name as NSString).size(withAttributes: attrs).width + 12
            if x > rect.maxX - 40 { break }
        }
    }

    private enum Unit { case seconds, minutes, hours }

    private func axisUnit(_ max: CGFloat) -> Unit {
        if max >= 3600 { return .hours }
        if max >= 60 { return .minutes }
        return .seconds
    }

    private func axisLabel(_ value: CGFloat, unit: Unit) -> String {
        let v = Int(value.rounded())
        switch unit {
        case .hours: return "\(v)h"
        case .minutes: return "\(v)m"
        case .seconds: return "\(v)s"
        }
    }
}
