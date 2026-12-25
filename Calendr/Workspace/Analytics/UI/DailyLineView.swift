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
    private let navContainer = NSView()
    private let prev: AnalyticsTextButton
    private let next: AnalyticsTextButton
    private let today: AnalyticsTextButton
    private var summaryText = ""
    private var isToday = true
    private var currentDate = Date()

    init(palette: AnalyticsPalette) {
        self.palette = palette
        self.prev = AnalyticsTextButton(title: "‹", palette: palette)
        self.today = AnalyticsTextButton(title: Strings.analyticsToday, palette: palette)
        self.next = AnalyticsTextButton(title: "›", palette: palette)
        super.init(frame: .zero)
        wantsLayer = true

        navContainer.wantsLayer = true
        navContainer.layer?.cornerRadius = 11
        navContainer.layer?.borderWidth = 1
        navContainer.layer?.backgroundColor = palette.segmentedBackground.cgColor
        navContainer.layer?.borderColor = palette.hairline.cgColor

        [prev, today, next].forEach {
            $0.cornerRadius = 9
            $0.font = .systemFont(ofSize: 11, weight: .medium)
            navContainer.addSubview($0)
        }

        prev.onTap = { [weak self] in self?.onStep?(-1) }
        next.onTap = { [weak self] in self?.onStep?(1) }
        today.onTap = { [weak self] in self?.onToday?() }
        addSubview(navContainer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    func updatePalette(_ palette: AnalyticsPalette) {
        self.palette = palette
        prev.palette = palette
        next.palette = palette
        today.palette = palette
        navContainer.layer?.backgroundColor = palette.segmentedBackground.cgColor
        navContainer.layer?.borderColor = palette.hairline.cgColor
        needsDisplay = true
    }

    func configure(detail: AnalyticsDailyDetail, metric: AnalyticsMetric, calendar: Calendar, isToday: Bool, palette: AnalyticsPalette) {
        self.isToday = isToday
        self.currentDate = detail.date
        updatePalette(palette)
        let c = calendar.dateComponents([.month, .day], from: detail.date)
        var summary = Strings.analyticsDateSuffix(c.month ?? 0, c.day ?? 0) + " · \(metric.title) \(AnalyticsFormat.compactDuration(detail.totalSeconds))"
        if let peak = detail.peakHour, detail.peakSeconds > 0 {
            summary += Strings.analyticsPeak(AnalyticsFormat.clock(peak))
        }
        summaryText = summary
        next.isEnabled = metric == .plan || calendar.startOfDay(for: currentDate) <= calendar.startOfDay(for: Date())
        today.isEnabled = !isToday
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let y = (bounds.height - 22) / 2
        navContainer.frame = CGRect(x: 0, y: y, width: 88, height: 22)
        prev.frame = CGRect(x: 3, y: 2, width: 22, height: 18)
        today.frame = CGRect(x: 25, y: 2, width: 38, height: 18)
        next.frame = CGRect(x: 63, y: 2, width: 22, height: 18)
    }

    override func draw(_ dirtyRect: NSRect) {
        AnalyticsDrawing.drawText(summaryText,
            at: NSPoint(x: 96, y: bounds.midY),
            attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
                         .foregroundColor: palette.secondaryText])
    }
}

// MARK: - Chart

final class DailyLineView: NSView {

    var palette: AnalyticsPalette {
        didSet { updatePalette(palette) }
    }

    private let runner = MotionRunner()
    private let tooltip: AnalyticsTooltipView
    private(set) var detail: AnalyticsDailyDetail?
    private var metric: AnalyticsMetric = .plan
    var annotationOpacity: CGFloat = 1 {
        didSet { if annotationOpacity != oldValue { needsDisplay = true } }
    }
    private var selectedDate: Date = Date()
    private var calendar: Calendar = .current
    private var now: Date = Date()
    var highlightHour: Int? { didSet { needsDisplay = true } }
    private var shownSeconds: [CGFloat] = Array(repeating: 0, count: 24)
    private var targetSeconds: [CGFloat] = Array(repeating: 0, count: 24)
    private var hoveredHour: Int?
    private var timePulse: CGFloat = 0

    private let leftPad: CGFloat = 40
    private let rightPad: CGFloat = 12
    private let topPad: CGFloat = 12
    private let bottomPad: CGFloat = 22

    private static let rgbColorSpace = CGColorSpaceCreateDeviceRGB()
    private static let defaultPlanAccent = MarginTheme.color(fromHex: MarginTheme.presetPaletteHexes[0].hex) ?? .systemBlue

    private struct GradientKey: Equatable {
        let metric: AnalyticsMetric
        let isDark: Bool
    }
    private var cachedGradientKey: GradientKey?
    private var cachedAreaGradient: CGGradient?

    private var accent: NSColor {
        metric == .focus ? palette.focusGreen : Self.defaultPlanAccent
    }

    private func areaGradient() -> CGGradient? {
        let key = GradientKey(metric: metric, isDark: palette.isDark)
        if cachedGradientKey == key, let cachedAreaGradient {
            return cachedAreaGradient
        }
        let colors = [
            accent.withAlphaComponent(0.24).cgColor,
            accent.withAlphaComponent(0.01).cgColor
        ] as CFArray
        let grad = CGGradient(colorsSpace: Self.rgbColorSpace, colors: colors, locations: [0, 1])
        cachedGradientKey = key
        cachedAreaGradient = grad
        return grad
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
        detail: AnalyticsDailyDetail, metric: AnalyticsMetric,
        selectedDate: Date,
        calendar: Calendar,
        now: Date,
        palette: AnalyticsPalette,
        animated: Bool
    ) {
        self.metric = metric
        self.detail = detail
        self.selectedDate = selectedDate
        self.calendar = calendar
        self.now = now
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
        let previousScale = axisScale.maxSeconds
        targetSeconds = targets

        if shownSeconds.count != 24 { shownSeconds = targets }
        if animated, MarginMotion.canAnimate(in: self) {
            // Preserve pixel heights when the target changes scale. Re-selecting
            // tick intervals on each frame would make a descending line jump.
            let scaleRatio = axisScale.maxSeconds / previousScale
            let from = shownSeconds.map { $0 < 0 ? $0 : $0 * scaleRatio }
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

    func updateNow(_ now: Date) {
        self.now = now
        needsDisplay = true
    }

    func flashCurrentTime() {
        guard !MarginMotion.reduceMotionEnabled else { return }
        timePulse = 1
        let plot = plotRect()
        let comps = calendar.dateComponents([.hour, .minute], from: now)
        let fraction = (CGFloat(comps.hour ?? 0) + CGFloat(comps.minute ?? 0) / 60) / 23
        let x = plot.minX + plot.width * min(1, max(0, fraction))
        let dirty = CGRect(x: x - 14, y: plot.minY - 14, width: 28, height: 28)
        runner.run("time.flash", timing: MarginMotion.navigation, update: { [weak self] t in
            guard let self else { return }
            self.timePulse = 1 - t
            self.setNeedsDisplay(dirty)
        })
    }

    override func setFrameSize(_ newSize: NSSize) {
        guard newSize != frame.size else { return }
        super.setFrameSize(newSize)
        clearHover()
    }

    func clearHover() {
        hoveredHour = nil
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
               width: max(0, bounds.width - leftPad - rightPad),
               height: max(0, bounds.height - topPad - bottomPad))
    }

    private func xForHour(_ hour: Int, in plot: CGRect) -> CGFloat {
        plot.minX + plot.width * CGFloat(hour) / 23
    }

    private var axisScale: AnalyticsDrawing.AxisScale {
        let targetPeak = targetSeconds.filter { $0 >= 0 }.max() ?? 0
        return AnalyticsDrawing.axisScale(forPeakSeconds: targetPeak, defaultEmptySeconds: 1800)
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
        guard plot.width > 0, plot.insetBy(dx: -6, dy: -4).contains(p), let detail else { return nil }
        let hour = min(23, max(0, Int(((p.x - plot.minX) / (plot.width / 23)).rounded())))
        guard let point = detail.points.first(where: { $0.hour == hour }),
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
                NSAttributedString(string: "\(metric.title) \(AnalyticsFormat.duration(value.seconds))",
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
        let scale = axisScale
        let steps = max(1, scale.steps)
        for i in 0...steps {
            let frac = CGFloat(i) / CGFloat(steps)
            let y = plot.maxY - plot.height * frac
            AnalyticsDrawing.drawText(AnalyticsDrawing.axisLabel(forSeconds: scale.maxSeconds * frac, unit: scale.unit),
                at: NSPoint(x: leftPad - 8, y: y),
                attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
                             .foregroundColor: AnalyticsDrawing.scalingAlpha(of: palette.subtleText, by: annotationOpacity)],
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
                attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
                             .foregroundColor: AnalyticsDrawing.scalingAlpha(of: palette.subtleText, by: annotationOpacity)],
                align: .center)
        }

        // Highlight band from a heatmap click.
        if let h = highlightHour {
            let hx = xForHour(h, in: plot)
            let step = plot.width / 23
            let left = max(plot.minX, hx - step / 2)
            let right = min(plot.maxX, hx + step / 2)
            let bandRect = CGRect(x: left, y: plot.minY, width: max(0, right - left), height: plot.height)
            accent.withAlphaComponent(0.14).setFill()
            NSBezierPath(roundedRect: bandRect, xRadius: 3, yRadius: 3).fill()

            let guide = NSBezierPath()
            guide.move(to: NSPoint(x: hx, y: plot.minY))
            guide.line(to: NSPoint(x: hx, y: plot.maxY))
            guide.lineWidth = 1
            accent.withAlphaComponent(0.45).setStroke()
            guide.stroke()
        }

        // Collect drawn points: skip future hours entirely.
        let sampled: [(hour: Int, value: CGFloat)] = (0..<24).compactMap { h in
            guard shownSeconds[h] >= 0 else { return nil }
            return (h, shownSeconds[h])
        }

        if detail?.totalSeconds == 0 && !sampled.contains(where: { $0.value > 0 }) {
            AnalyticsDrawing.drawText(metric.emptyMessage,
                at: NSPoint(x: plot.midX, y: plot.midY),
                attributes: [.font: NSFont.systemFont(ofSize: 13),
                             .foregroundColor: AnalyticsDrawing.scalingAlpha(of: palette.subtleText, by: annotationOpacity)],
                align: .center)
        }

        // Area fill.
        if sampled.count > 1, let ctx = NSGraphicsContext.current?.cgContext {
            let area = CGMutablePath()
            var minY = plot.maxY
            area.move(to: CGPoint(x: xForHour(sampled[0].hour, in: plot), y: plot.maxY))
            for s in sampled {
                let py = plot.maxY - plot.height * min(1, s.value / scale.maxSeconds)
                minY = min(minY, py)
                area.addLine(to: CGPoint(x: xForHour(s.hour, in: plot), y: py))
            }
            area.addLine(to: CGPoint(x: xForHour(sampled.last!.hour, in: plot), y: plot.maxY))
            area.closeSubpath()
            if let grad = areaGradient() {
                ctx.saveGState()
                ctx.addPath(area)
                ctx.clip()
                ctx.drawLinearGradient(
                    grad,
                    start: CGPoint(x: 0, y: minY),
                    end: CGPoint(x: 0, y: plot.maxY),
                    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
                )
                ctx.restoreGState()
            }
        }

        // Line — straight segments, no smoothing.
        if sampled.count > 1 {
            let path = NSBezierPath()
            for (i, s) in sampled.enumerated() {
                let p = NSPoint(x: xForHour(s.hour, in: plot),
                                y: plot.maxY - plot.height * min(1, s.value / scale.maxSeconds))
                if i == 0 { path.move(to: p) } else { path.line(to: p) }
            }
            path.lineWidth = 2
            path.lineJoinStyle = .round
            path.lineCapStyle = .round
            accent.setStroke()
            path.stroke()
        }

        // Nodes — only active hours or hovered/highlighted points.
        for s in sampled {
            let emphasized = hoveredHour == s.hour || highlightHour == s.hour
            guard s.value > 0 || emphasized else { continue }
            let p = NSPoint(x: xForHour(s.hour, in: plot),
                            y: plot.maxY - plot.height * min(1, s.value / scale.maxSeconds))
            let r: CGFloat = emphasized ? 4.5 : 3.2
            let dot = NSRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
            accent.setFill()
            NSBezierPath(roundedRect: dot, xRadius: r, yRadius: r).fill()
            if emphasized {
                let ring = NSRect(x: p.x - r - 2.5, y: p.y - r - 2.5, width: (r + 2.5) * 2, height: (r + 2.5) * 2)
                accent.withAlphaComponent(0.35).setStroke()
                let ringPath = NSBezierPath(roundedRect: ring, xRadius: r + 2.5, yRadius: r + 2.5)
                ringPath.lineWidth = 1.5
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
        if calendar.isDate(selectedDate, inSameDayAs: now) {
            let comps = calendar.dateComponents([.hour, .minute], from: now)
            let fraction = (CGFloat(comps.hour ?? 0) + CGFloat(comps.minute ?? 0) / 60) / 23
            let x = plot.minX + plot.width * min(1, max(0, fraction))
            let line = NSBezierPath()
            line.move(to: NSPoint(x: x, y: plot.minY))
            line.line(to: NSPoint(x: x, y: plot.maxY))
            line.lineWidth = 1
            palette.currentTimeRed.withAlphaComponent(0.8).setStroke()
            line.stroke()

            let capRect = NSRect(x: x - 2.5, y: plot.minY - 2.5, width: 5, height: 5)
            palette.currentTimeRed.setFill()
            NSBezierPath(roundedRect: capRect, xRadius: 2.5, yRadius: 2.5).fill()

            if timePulse > 0.001 {
                let pulseR = 2.5 + 6 * (1 - timePulse)
                let pulseRect = NSRect(x: x - pulseR, y: plot.minY - pulseR, width: pulseR * 2, height: pulseR * 2)
                palette.currentTimeRed.withAlphaComponent(0.45 * timePulse).setStroke()
                let pulsePath = NSBezierPath(roundedRect: pulseRect, xRadius: pulseR, yRadius: pulseR)
                pulsePath.lineWidth = 1.5
                pulsePath.stroke()
            }

            let nearRight = x + 28 > plot.maxX
            AnalyticsDrawing.drawText(Strings.analyticsNow,
                at: NSPoint(x: nearRight ? x - 5 : x + 5, y: plot.minY + 8),
                attributes: [.font: NSFont.systemFont(ofSize: 9.5, weight: .medium),
                             .foregroundColor: AnalyticsDrawing.scalingAlpha(of: palette.currentTimeRed, by: annotationOpacity)],
                align: nearRight ? .right : .left)
        }
    }
}
