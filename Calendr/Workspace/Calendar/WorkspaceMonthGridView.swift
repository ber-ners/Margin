//
//  WorkspaceMonthGridView.swift
//  Calendr
//
//  Month grid and its cached transition snapshot.
//

import AppKit

final class CalendarSnapshot: NSImageView {
    var shift: CGFloat = 0 { didSet { needsDisplay = true } }
    var scale: CGFloat = 1 { didSet { needsDisplay = true } }

    static func capture(_ view: NSView, rect: CGRect) -> CalendarSnapshot? {
        guard !rect.isEmpty, let rep = view.bitmapImageRepForCachingDisplay(in: rect) else { return nil }
        view.cacheDisplay(in: rect, to: rep)
        let image = NSImage(size: rect.size)
        image.addRepresentation(rep)
        let snapshot = CalendarSnapshot(frame: rect)
        snapshot.image = image
        snapshot.clipsToBounds = true
        return snapshot
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: bounds.width * (1 - scale) / 2, dy: bounds.height * (1 - scale) / 2)
        image?.draw(in: rect.offsetBy(dx: shift, dy: 0))
    }
}

final class WorkspaceMonthGridView: NSView {
    var offsetX: CGFloat = 0 { didSet { needsDisplay = true } }

    var onSelectDate: ((Date) -> Void)?
    var listColors: [UUID: NSColor] = [:] {
        didSet { if oldValue != listColors { needsDisplay = true } }
    }

    private var dates: [Date] = []
    private var focusDate: Date = Date()
    private var today: Date = Date()
    private var items: [WorkspaceCalendarItem] = []
    private var calendar: Calendar = .current

    override var isFlipped: Bool { true }

    func configure(dates: [Date], focusDate: Date, today: Date, items: [WorkspaceCalendarItem], calendar: Calendar) {
        self.dates = dates
        self.focusDate = focusDate
        self.today = today
        self.items = items
        self.calendar = calendar
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = MarginTheme.isDark(effectiveAppearance)

        guard !dates.isEmpty else { return }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current?.cgContext.translateBy(x: offsetX, y: 0)
        let cols = 7
        let rows = max(1, Int(ceil(Double(dates.count) / 7.0)))
        let headerHeight: CGFloat = 28
        let cellW = bounds.width / CGFloat(cols)
        let cellH = (bounds.height - headerHeight) / CGFloat(rows)

        let weekdaySymbols = calendar.shortWeekdaySymbols
        for c in 0..<cols {
            let idx = (calendar.firstWeekday - 1 + c) % 7
            let label = weekdaySymbols[idx].uppercased() as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 10.5, weight: .semibold),
                .foregroundColor: MarginTheme.secondaryText(isDark: isDark)
            ]
            let size = label.size(withAttributes: attrs)
            label.draw(at: NSPoint(x: CGFloat(c) * cellW + (cellW - size.width) / 2, y: 7), withAttributes: attrs)
        }

        let focusMonth = calendar.component(.month, from: focusDate)
        for (i, date) in dates.enumerated() {
            let r = i / cols
            let c = i % cols
            let rect = NSRect(x: CGFloat(c) * cellW, y: headerHeight + CGFloat(r) * cellH, width: cellW, height: cellH)

            MarginTheme.gridLineColor(isDark: isDark, major: true).setStroke()
            NSBezierPath(rect: rect).stroke()

            let isCurrentMonth = calendar.component(.month, from: date) == focusMonth
            let isToday = calendar.isDate(date, inSameDayAs: today)
            let dayText = "\(calendar.component(.day, from: date))" as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: isToday ? .bold : .medium),
                .foregroundColor: isToday
                    ? MarginTheme.currentTimeRed
                    : (isCurrentMonth ? MarginTheme.primaryText(isDark: isDark) : MarginTheme.subtleText(isDark: isDark))
            ]
            dayText.draw(at: NSPoint(x: rect.minX + 8, y: rect.minY + 6), withAttributes: attrs)

            let dayStart = calendar.startOfDay(for: date)
            let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart
            let dayItems = items.filter { $0.endDate > dayStart && $0.startDate < dayEnd }
            for (chipIdx, item) in dayItems.prefix(3).enumerated() {
                let chipY = rect.minY + 26 + CGFloat(chipIdx) * 18
                guard chipY + 15 <= rect.maxY - 4 else { break }
                let chipRect = NSRect(x: rect.minX + 6, y: chipY, width: rect.width - 12, height: 15)
                let rawAccent: NSColor
                if item.isFocusSession {
                    rawAccent = MarginTheme.pomodoroGreen
                } else {
                    rawAccent = listColors[item.listId] ?? .systemBlue
                }
                let accent = MarginTheme.readableAccent(rawAccent, isDark: isDark)
                MarginTheme.blockFill(accent: accent, isDark: isDark).setFill()
                NSBezierPath(roundedRect: chipRect, xRadius: 4, yRadius: 4).fill()
                (item.title as NSString).draw(
                    with: chipRect.insetBy(dx: 5, dy: 1),
                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 10.5, weight: .medium),
                        .foregroundColor: MarginTheme.primaryText(isDark: isDark)
                    ]
                )
            }
        }
    }

    override func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let headerHeight: CGFloat = 28
        guard pt.y >= headerHeight, !dates.isEmpty else { return }
        guard bounds.width.isFinite, bounds.width > 0,
              bounds.height.isFinite, bounds.height > headerHeight else { return }
        let rows = max(1, Int(ceil(Double(dates.count) / 7.0)))
        let cellW = bounds.width / 7.0
        let cellH = (bounds.height - headerHeight) / CGFloat(rows)
        let c = max(0, min(6, Int((pt.x - offsetX) / cellW)))
        let r = max(0, min(rows - 1, Int((pt.y - headerHeight) / cellH)))
        let idx = r * 7 + c
        if idx < dates.count {
            onSelectDate?(dates[idx])
        }
    }
}
