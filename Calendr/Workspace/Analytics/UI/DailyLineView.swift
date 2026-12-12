//
//  DailyLineView.swift
//  Calendr
//
//  Layer 3 — daily per-hour focused time. Straight (non-smoothed) line with a
//  light gradient fill, real zeros for past empty hours, blank future hours on
//  today, a current-time marker and an interruptible path transition.
//

import AppKit

// MARK: - Header (date navigation + daily summary)

final class DailyLineHeaderView: NSView {

    var onStep: ((Int) -> Void)?
    var onToday: (() -> Void)?

    private var palette: AnalyticsPalette
    private let prev = AnalyticsTextButton(title: "‹", palette: AnalyticsPalette(isDark: true))
    private let next = AnalyticsTextButton(title: "›", palette: AnalyticsPalette(isDark: true))
    private let today = AnalyticsTextButton(title: "今天", palette: AnalyticsPalette(isDark: true))
    private var dateText = ""
    private var summaryText = ""
    private var isToday = true

    init(palette: AnalyticsPalette) {
        self.palette = palette
        super.init(frame: .zero)
        wantsLayer = true
        prev.palette = palette
        next.palette = palette
        today.palette = palette
        prev.onTap = { [weak self] in self?.onStep?(-1) }
        next.onTap = { [weak self] in self?.onStep?(1) }
        today.onTap = { [weak self] in self?.onToday?() }
        addSubview(prev)
        addSubview(next)
        addSubview(today)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    func updatePalette(_ palette: AnalyticsPalette) {
        self.palette = palette
        prev.palette = palette
        next.palette = palette
        today.palette = palette
        needsDisplay = true
    }

    func configure(detail: AnalyticsDailyDetail, calendar: Calendar, isToday: Bool, palette: AnalyticsPalette) {
        self.isToday = isToday
        self.palette = palette
        updatePalette(palette)
        let c = calendar.dateComponents([.month, .day], from: detail.date)
        let wd = calendar.shortWeekdaySymbols[(calendar.component(.weekday, from: detail.date) - 1) % 7]
        dateText = "\(c.month ?? 0)月\(c.day ?? 0)日 \(wd)"
        var summary = "当日累计 \(AnalyticsFormat.compactDuration(detail.totalSeconds))"
        if let peak = detail.peakHour, detail.peakSeconds > 0 {
            summary += "   ·   峰值 \(String(format: "%02d:00", peak))（\(AnalyticsFormat.compactDuration(detail.peakSeconds))）"
        }
        summaryText = summary
        next.isEnabled = !isToday
        today.isEnabled = !isToday
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        prev.frame = CGRect(x: 0, y: 0, width: 26, height: 22)
        today.frame = CGRect(x: 30, y: 0, width: 44, height: 22)
        next.frame = CGRect(x: 78, y: 0, width: 26, height: 22)
    }

    override func draw(_ dirtyRect: NSRect) {
        AnalyticsDrawing.drawText(dateText,
            at: NSPoint(x: 112, y: 11),
            attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold),
                         .foregroundColor: palette.primaryText])
        if isToday {
            let badge = NSString(string: "今天")
            let w = badge.size(withAttributes: [.font: NSFont.systemFont(ofSize: 10, weight: .medium)]).width + 10
            let rect = NSRect(x: 112 + (dateText as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold)]).width + 8,
                              y: 4, width: w, height: 15)
            palette.activeSegment.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7).fill()
            AnalyticsDrawing.drawText("今天", at: NSPoint(x: rect.midX, y: rect.midY),
                attributes: [.font: NSFont.systemFont(ofSize: 10, weight: .medium),
                             .foregroundColor: palette.primaryText], align: .center)
        }
        AnalyticsDrawing.drawText(summaryText,
            at: NSPoint(x: 0, y: 32),
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: palette.secondaryText])
    }
}

// MARK: - Chart

final class DailyLineView: NSView {

    var palette: AnalyticsPalette {
        didSet { updatePalette(palette) }
    }

    private let runner = MotionRunner()
    private let tooltip: AnalyticsTooltipView
    private var detail: AnalyticsDailyDetail?
    private var selectedDate: Date = Date()
    private var calendar: Calendar = .current
    private var now: Date = Date()
    private var highlightHour: Int?
    private var shownSeconds: [CGFloat] = Array(repeating: 0, count: 24)
    private var targetSeconds: [CGFloat] = Array(repeating: 0, count: 24)
    private var hoveredHour: Int?

    private let leftPad: CGFloat = 40
    private let rightPad: CGFloat = 12
    private let topPad: CGFloat = 12
    private let bottomPad: CGFloat = 22

    private var accent: NSColor {
        MarginTheme.color(fromHex: MarginTheme.presetPaletteHexes[0].hex) ?? palette.primaryText
    }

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

    private func updatePalette(_ palette: AnalyticsPalette) {
        tooltip.updatePalette(palette)
        needsDisplay = true
    }

    func configure(
        detail: AnalyticsDailyDetail,
        selectedDate: Date,
        calendar: Calendar,
        now: Date,
        highlightHour: Int?,
        palette: AnalyticsPalette,
        animated: Bool
    ) {
        self.detail = detail
        self.selectedDate = selectedDate
        self.calendar = calendar
        self.now = now
        self.highlightHour = highlightHour
        self.palette = palette

        var points: [Int: CGFloat] = [:]
        var isFuture: [Int: Bool] = [:]
        for p in detail.points {
            points[p.hour] = CGFloat(p.seconds)
            isFuture[p.hour] = p.isFuture
        }
        let targets = (0..<24).map { h -> CGFloat in
            if isFuture[h] == true { return -1 }   // sentinel: blank
            return points[h] ?? 0
        }
        targetSeconds = targets

        if shownSeconds.count != 24 { shownSeconds = targets }
        if animated, window?.isVisible == true {
            let from = shownSeconds
            runner.run("line.path", timing: MarginMotion.navigation, update: { [weak self] t in
                guard let self else { return }
                for h in 0..<24 {
                    let a = from[h]
                    let b = targets[h]
                    self.shownSeconds[h] = (a < 0 || b < 0) ? b : MarginMotion.lerp(a, b, t)
                }
                self.needsDisplay = true
            })
        } else {
            runner.cancel("line.path")
            shownSeconds = targets
        }
        hoveredHour = nil
        tooltip.hide()
        needsDisplay = true
    }

    func flashCurrentTime() {
        guard !MarginMotion.reduceMotionEnabled else { return }
        runner.run("time.flash", timing: MarginMotion.navigation, update: { [weak self] _ in
            self?.needsDisplay = true
        })
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        hoveredHour = nil
        tooltip.isHidden = true
    }

    override func viewDidHide() {
        super.viewDidHide()
        runner.finishAll()
    }

    // MARK: - Geometry

    private func plotRect() -> CGRect {
        CGRect(x: leftPad, y: topPad,
               width: max(0, bounds.width - leftPad - rightPad),
               height: max(0, bounds.height - topPad - bottomPad))
    }

    private func xForHour(_ hour: Int, in plot: CGRect, fraction: CGFloat = 0) -> CGFloat {
        plot.minX + plot.width * (CGFloat(hour) + fraction) / 24
    }

    private var scaleMax: CGFloat {
        let peak = shownSeconds.filter { $0 >= 0 }.max() ?? 0
        return max(niceCeil(max(peak, 1)), 60)  // at least a minute scale
    }

    private func niceCeil(_ value: CGFloat) -> CGFloat {
        guard value > 0 else { return 1 }
        let exp = pow(10, floor(log10(value)))
        let n = value / exp
        let step: CGFloat = n <= 1 ? 1 : n <= 2 ? 2 : n <= 5 ? 5 : 10
        return step * exp
    }

    private enum Unit { case seconds, minutes, hours }
    private func axisUnit() -> Unit {
        let m = scaleMax
        if m >= 3600 { return .hours }
        if m >= 60 { return .minutes }
        return .seconds
    }
    private func axisLabel(_ v: CGFloat) -> String {
        let i = Int(v.rounded())
        switch axisUnit() {
        case .hours: return "\(i)h"
        case .minutes: return "\(i)m"
        case .seconds: return "\(i)s"
        }
    }

    // MARK: - Interaction

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow], owner: self))
    }

    private func hitHour(_ p: NSPoint) -> Int? {
        let plot = plotRect()
        guard plot.contains(p), let detail else { return nil }
        let hour = Int((p.x - plot.minX) / (plot.width / 24))
        guard (0..<24).contains(hour), let point = detail.points.first(where: { $0.hour == hour }),
              !point.isFuture else { return nil }
        return hour
    }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let hour = hitHour(p)
        guard hour != hoveredHour else { return }
        hoveredHour = hour
        needsDisplay = true
        if let hour, let value = detail?.points.first(where: { $0.hour == hour }) {
            tooltip.show([
                NSAttributedString(string: String(format: "%02d:00 – %02d:00", hour, (hour + 1) % 24),
                    attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: palette.primaryText]),
                NSAttributedString(string: "专注 \(AnalyticsFormat.duration(value.seconds))",
                    attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: palette.secondaryText])
            ], anchor: p, in: bounds)
        } else {
            tooltip.hide()
        }
    }

    override func mouseExited(with event: NSEvent) {
        hoveredHour = nil
        tooltip.hide()
        needsDisplay = true
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        let plot = plotRect()
        guard !plot.isEmpty else { return }

        // Horizontal guides.
        for i in 0...4 {
            let frac = CGFloat(i) / 4
            let y = plot.maxY - plot.height * frac
            AnalyticsDrawing.drawText(axisLabel(scaleMax * frac),
                at: NSPoint(x: leftPad - 8, y: y),
                attributes: [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: palette.subtleText],
                align: .right)
            let line = NSBezierPath()
            line.move(to: NSPoint(x: leftPad, y: y))
            line.line(to: NSPoint(x: plot.maxX, y: y))
            line.lineWidth = 1
            (i == 0 ? palette.gridLineMajor : palette.gridLine).setStroke()
            line.stroke()
        }

        // Hour labels.
        for hour in [0, 3, 6, 9, 12, 15, 18, 21, 23] {
            AnalyticsDrawing.drawText("\(hour)",
                at: NSPoint(x: xForHour(hour, in: plot), y: bounds.height - bottomPad / 2),
                attributes: [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: palette.subtleText],
                align: .center)
        }

        // Hidden highlight band from a heatmap click.
        if let h = highlightHour {
            let bandX = xForHour(h, in: plot)
            let step = plot.width / 24
            palette.nestedOverlay.withAlphaComponent(0.9).setFill()
            NSBezierPath(roundedRect: CGRect(x: bandX + 0.5, y: plot.minY, width: step - 1, height: plot.height),
                         xRadius: 3, yRadius: 3).fill()
        }

        // Collect drawn points: skip future hours entirely.
        let sampled: [(hour: Int, value: CGFloat)] = (0..<24).compactMap { h in
            guard shownSeconds[h] >= 0 else { return nil }
            return (h, shownSeconds[h])
        }

        // Area fill.
        if sampled.count > 1 {
            let area = CGMutablePath()
            area.move(to: CGPoint(x: xForHour(sampled[0].hour, in: plot), y: plot.minY))
            for s in sampled {
                area.addLine(to: CGPoint(x: xForHour(s.hour, in: plot),
                                         y: plot.minY + plot.height * min(1, s.value / scaleMax)))
            }
            area.addLine(to: CGPoint(x: xForHour(sampled.last!.hour, in: plot), y: plot.minY))
            area.closeSubpath()
            if let grad = NSGradient(starting: accent.withAlphaComponent(0.26),
                                     ending: accent.withAlphaComponent(0.01)) {
                grad.draw(in: NSBezierPath(cgPath: area), angle: 90)
            }
        }

        // Line — straight segments, no smoothing.
        if sampled.count > 1 {
            let path = NSBezierPath()
            for (i, s) in sampled.enumerated() {
                let p = NSPoint(x: xForHour(s.hour, in: plot),
                                y: plot.minY + plot.height * min(1, s.value / scaleMax))
                if i == 0 { path.move(to: p) } else { path.line(to: p) }
            }
            path.lineWidth = 2
            path.lineJoinStyle = .round
            path.lineCapStyle = .round
            accent.setStroke()
            path.stroke()
        }

        // Nodes.
        for s in sampled {
            let p = NSPoint(x: xForHour(s.hour, in: plot),
                            y: plot.minY + plot.height * min(1, s.value / scaleMax))
            let emphasized = hoveredHour == s.hour || highlightHour == s.hour
            let r: CGFloat = emphasized ? 4 : (s.value > 0 ? 2.6 : 1.8)
            let dot = NSRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
            accent.withAlphaComponent(s.value > 0 || emphasized ? 1 : 0.5).setFill()
            NSBezierPath(roundedRect: dot, xRadius: r, yRadius: r).fill()
            if emphasized {
                let ring = NSRect(x: p.x - r - 2, y: p.y - r - 2, width: (r + 2) * 2, height: (r + 2) * 2)
                accent.withAlphaComponent(0.35).setStroke()
                let ringPath = NSBezierPath(roundedRect: ring, xRadius: r + 2, yRadius: r + 2)
                ringPath.lineWidth = 1
                ringPath.stroke()
            }
        }

        // Hover guide.
        if let h = hoveredHour {
            let x = xForHour(h, in: plot)
            let guide = NSBezierPath()
            guide.move(to: NSPoint(x: x, y: plot.minY))
            guide.line(to: NSPoint(x: x, y: plot.maxY))
            guide.lineWidth = 1
            palette.hairline.setStroke()
            guide.stroke()
        }

        // Current-time line (today only, during the elapsed part of the day).
        if calendar.isDateInToday(selectedDate) {
            let comps = calendar.dateComponents([.hour, .minute], from: now)
            let fraction = (CGFloat(comps.hour ?? 0) + CGFloat(comps.minute ?? 0) / 60) / 24
            let x = plot.minX + plot.width * min(1, max(0, fraction))
            let line = NSBezierPath()
            line.move(to: NSPoint(x: x, y: plot.minY))
            line.line(to: NSPoint(x: x, y: plot.maxY))
            line.lineWidth = 1
            palette.currentTimeRed.withAlphaComponent(0.8).setStroke()
            line.stroke()
            AnalyticsDrawing.drawText("现在", at: NSPoint(x: x + 4, y: plot.minY + 8),
                attributes: [.font: NSFont.systemFont(ofSize: 9), .foregroundColor: palette.currentTimeRed])
        }

        if sampled.isEmpty {
            AnalyticsDrawing.drawText("暂无专注记录",
                at: NSPoint(x: plot.midX, y: plot.midY),
                attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: palette.subtleText],
                align: .center)
        }
    }
}
