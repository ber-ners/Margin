//
//  WorkspaceDayHeaderView.swift
//  Calendr
//
//  Sticky weekday header for the calendar timeline.
//

import AppKit

final class WorkspaceDayHeaderView: NSView {

    private var days: [Date] = []
    private var today: Date = Date()
    private var calendar: Calendar = .current
    var columnWeights: [CGFloat] = [] {
        didSet { if oldValue != columnWeights { needsDisplay = true } }
    }
    var contentOffsetX: CGFloat = 0 {
        didSet { if oldValue != contentOffsetX { needsDisplay = true } }
    }
    var contentAlpha: CGFloat = 1 {
        didSet { if oldValue != contentAlpha { needsDisplay = true } }
    }

    override var isFlipped: Bool { true }

    private var labels: [(weekday: String, number: String)] = []
    private var formatterCalendar: Calendar?
    private var weekdayFormatter: DateFormatter?
    private var dayFormatter: DateFormatter?

    func configure(days: [Date], today: Date, calendar: Calendar) {
        guard self.days != days || self.calendar != calendar || !calendar.isDate(self.today, inSameDayAs: today) else { return }
        if self.days != days || self.calendar != calendar {
            if formatterCalendar != calendar {
                formatterCalendar = calendar
                weekdayFormatter = DateFormatter(template: "EEE", calendar: calendar)
                dayFormatter = DateFormatter(format: "d", calendar: calendar)
            }
            let weekday = weekdayFormatter ?? DateFormatter(template: "EEE", calendar: calendar)
            let day = dayFormatter ?? DateFormatter(format: "d", calendar: calendar)
            labels = days.map { (weekday.string(from: $0), day.string(from: $0)) }
        }
        self.days = days
        self.today = today
        self.calendar = calendar
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = MarginTheme.isDark(effectiveAppearance)

        guard !days.isEmpty else { return }
        let columnFrames = TimelineLayout.dayColumnFrames(
            canvasWidth: bounds.width,
            weights: columnWeights.isEmpty ? Array(repeating: 1, count: days.count) : columnWeights
        )

        let context = NSGraphicsContext.current?.cgContext
        context?.saveGState()
        context?.translateBy(x: contentOffsetX, y: 0)
        context?.setAlpha(contentAlpha)

        for (idx, day) in days.enumerated() {
            guard columnFrames.indices.contains(idx) else { continue }
            let column = columnFrames[idx]
            let colWidth = column.width
            guard colWidth > 1 else { continue }
            context?.saveGState()
            defer { context?.restoreGState() }
            context?.clip(to: CGRect(x: column.minX, y: 0, width: colWidth, height: bounds.height))
            context?.setAlpha(contentAlpha * min(1, colWidth / 34))
            let x = column.minX
            let isToday = calendar.isDate(day, inSameDayAs: today)

            if isToday {
                MarginTheme.todayColumnBackground(isDark: isDark).setFill()
                NSRect(x: x, y: 0, width: colWidth, height: bounds.height).fill()
            }
            let weekday = labels[idx].weekday as NSString
            let wAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11, weight: .medium),
                .foregroundColor: MarginTheme.secondaryText(isDark: isDark)
            ]
            let wSize = weekday.size(withAttributes: wAttrs)
            let labelWidth = min(wSize.width, max(0, colWidth - 34))
            let dayNum = labels[idx].number
            let dAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .bold),
                .foregroundColor: isToday ? NSColor.white : MarginTheme.primaryText(isDark: isDark)
            ]
            let center = NSPoint(x: x + (colWidth - labelWidth - 6) / 2, y: bounds.midY)
            if isToday {
                MarginTheme.currentTimeRed.setFill()
                NSBezierPath(ovalIn: NSRect(x: center.x - 12, y: center.y - 12, width: 24, height: 24)).fill()
            }
            let weekdayRect = NSRect(x: center.x + 18, y: center.y - wSize.height / 2,
                                     width: labelWidth, height: ceil(wSize.height))
            weekday.draw(in: weekdayRect, withAttributes: wAttrs)
            MarginTheme.drawGlyphCentered(dayNum, attributes: dAttrs, centerX: center.x, centerY: center.y)
        }
        context?.restoreGState()
    }
}
