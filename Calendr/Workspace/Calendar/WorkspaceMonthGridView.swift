//
//  WorkspaceMonthGridView.swift
//  Calendr
//
//  Month grid and its GPU-composited transition snapshot.
//

import AppKit
import QuartzCore

final class CalendarSnapshot: NSImageView {
    var shift: CGFloat = 0 { didSet { applyLayerTransform() } }
    var scale: CGFloat = 1 { didSet { applyLayerTransform() } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.contentsGravity = .resize
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    static func capture(_ view: NSView, rect: CGRect) -> CalendarSnapshot? {
        guard !rect.isEmpty, let rep = view.bitmapImageRepForCachingDisplay(in: rect) else { return nil }
        view.cacheDisplay(in: rect, to: rep)
        let snapshot = CalendarSnapshot(frame: rect)
        snapshot.clipsToBounds = true
        if let cgImage = rep.cgImage {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            snapshot.layer?.contents = cgImage
            snapshot.layer?.contentsScale = max(1, view.window?.backingScaleFactor ?? 2)
            CATransaction.commit()
        } else {
            let image = NSImage(size: rect.size)
            image.addRepresentation(rep)
            snapshot.image = image
        }
        return snapshot
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func applyLayerTransform() {
        guard let layer else {
            needsDisplay = true
            return
        }
        var transform = CATransform3DIdentity
        if shift != 0 {
            transform = CATransform3DTranslate(transform, shift, 0, 0)
        }
        if scale != 1 {
            let dx = bounds.width * (0.5 - layer.anchorPoint.x)
            let dy = bounds.height * (0.5 - layer.anchorPoint.y)
            transform = CATransform3DTranslate(transform, dx, dy, 0)
            transform = CATransform3DScale(transform, scale, scale, 1)
            transform = CATransform3DTranslate(transform, -dx, -dy, 0)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = transform
        CATransaction.commit()
    }
}

final class WorkspaceMonthGridView: NSView {

    private struct CellModel {
        let dayText: NSString
        let isCurrentMonth: Bool
        let isToday: Bool
        let chips: [WorkspaceCalendarItem]
    }

    var offsetX: CGFloat = 0 {
        didSet {
            guard oldValue != offsetX else { return }
            if let layer {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer.transform = offsetX == 0
                    ? CATransform3DIdentity
                    : CATransform3DMakeTranslation(offsetX, 0, 0)
                CATransaction.commit()
            } else {
                needsDisplay = true
            }
        }
    }

    var onSelectDate: ((Date) -> Void)?
    var listColors: [UUID: NSColor] = [:] {
        didSet {
            guard oldValue != listColors else { return }
            readableAccentCache.removeAll(keepingCapacity: true)
            needsDisplay = true
        }
    }

    private struct AccentKey: Hashable {
        let listId: UUID?
        let isFocus: Bool
        let isDark: Bool
    }

    private var dates: [Date] = []
    private var focusDate: Date = Date()
    private var today: Date = Date()
    private var items: [WorkspaceCalendarItem] = []
    private var calendar: Calendar = .current
    private var cells: [CellModel] = []
    private var weekdayHeaders: [NSString] = []
    private var readableAccentCache: [AccentKey: NSColor] = [:]

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(dates: [Date], focusDate: Date, today: Date, items: [WorkspaceCalendarItem], calendar: Calendar) {
        self.dates = dates
        self.focusDate = focusDate
        self.today = today
        self.items = items
        self.calendar = calendar
        rebuildCells()
        needsDisplay = true
    }

    private func rebuildCells() {
        let weekdaySymbols = calendar.shortWeekdaySymbols
        weekdayHeaders = (0..<7).map { c in
            let idx = (calendar.firstWeekday - 1 + c) % 7
            return weekdaySymbols[idx].uppercased() as NSString
        }
        guard !dates.isEmpty else {
            cells = []
            return
        }

        let focusMonth = calendar.component(.month, from: focusDate)
        let intervals: [(start: Date, end: Date)] = dates.map { date in
            let start = calendar.startOfDay(for: date)
            let end = calendar.dateInterval(of: .day, for: start)?.end ?? start
            return (start, end)
        }

        var buckets = Array(repeating: [WorkspaceCalendarItem](), count: dates.count)
        if let gridStart = intervals.first?.start, let gridEnd = intervals.last?.end {
            for item in items where item.endDate > gridStart && item.startDate < gridEnd {
                for (i, interval) in intervals.enumerated() where item.endDate > interval.start && item.startDate < interval.end {
                    if buckets[i].count < 3 {
                        buckets[i].append(item)
                    }
                }
            }
        }

        cells = dates.enumerated().map { i, date in
            CellModel(
                dayText: "\(calendar.component(.day, from: date))" as NSString,
                isCurrentMonth: calendar.component(.month, from: date) == focusMonth,
                isToday: calendar.isDate(date, inSameDayAs: today),
                chips: buckets[i]
            )
        }
    }

    private func resolvedAccent(for item: WorkspaceCalendarItem, isDark: Bool) -> NSColor {
        let key = AccentKey(listId: item.isFocusSession ? nil : item.listId, isFocus: item.isFocusSession, isDark: isDark)
        if let cached = readableAccentCache[key] {
            return cached
        }
        let rawAccent = item.isFocusSession ? MarginTheme.pomodoroGreen : (listColors[item.listId] ?? .systemBlue)
        let resolved = MarginTheme.readableAccent(rawAccent, isDark: isDark)
        if readableAccentCache.count >= 64 {
            readableAccentCache.removeAll(keepingCapacity: true)
        }
        readableAccentCache[key] = resolved
        return resolved
    }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = MarginTheme.isDark(effectiveAppearance)

        guard !cells.isEmpty else { return }
        let cols = 7
        let rows = max(1, Int(ceil(Double(cells.count) / 7.0)))
        let headerHeight: CGFloat = 28
        let cellW = bounds.width / CGFloat(cols)
        let cellH = (bounds.height - headerHeight) / CGFloat(rows)

        if dirtyRect.minY < headerHeight {
            let headerAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 10.5, weight: .semibold),
                .foregroundColor: MarginTheme.secondaryText(isDark: isDark)
            ]
            for c in 0..<cols where c < weekdayHeaders.count {
                let label = weekdayHeaders[c]
                let size = label.size(withAttributes: headerAttrs)
                label.draw(at: NSPoint(x: CGFloat(c) * cellW + (cellW - size.width) / 2, y: 7), withAttributes: headerAttrs)
            }
        }

        let primaryText = MarginTheme.primaryText(isDark: isDark)
        let subtleText = MarginTheme.subtleText(isDark: isDark)
        let todayAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .bold),
            .foregroundColor: MarginTheme.currentTimeRed
        ]
        let currentMonthAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: primaryText
        ]
        let otherMonthAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: subtleText
        ]
        let chipAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .medium),
            .foregroundColor: primaryText
        ]

        // Batch grid lines once instead of allocating 42 NSBezierPaths.
        if let ctx = NSGraphicsContext.current?.cgContext {
            ctx.saveGState()
            ctx.setStrokeColor(MarginTheme.gridLineColor(isDark: isDark, major: true).cgColor)
            ctx.setLineWidth(1)
            for r in 0...rows {
                let y = headerHeight + CGFloat(r) * cellH
                ctx.move(to: CGPoint(x: 0, y: y))
                ctx.addLine(to: CGPoint(x: bounds.width, y: y))
            }
            for c in 0...cols {
                let x = CGFloat(c) * cellW
                ctx.move(to: CGPoint(x: x, y: headerHeight))
                ctx.addLine(to: CGPoint(x: x, y: headerHeight + CGFloat(rows) * cellH))
            }
            ctx.strokePath()
            ctx.restoreGState()
        }

        for (i, cell) in cells.enumerated() {
            let r = i / cols
            let c = i % cols
            let rect = NSRect(x: CGFloat(c) * cellW, y: headerHeight + CGFloat(r) * cellH, width: cellW, height: cellH)
            guard rect.intersects(dirtyRect) else { continue }

            let attrs = cell.isToday ? todayAttrs : (cell.isCurrentMonth ? currentMonthAttrs : otherMonthAttrs)
            cell.dayText.draw(at: NSPoint(x: rect.minX + 8, y: rect.minY + 6), withAttributes: attrs)

            for (chipIdx, item) in cell.chips.enumerated() {
                let chipY = rect.minY + 26 + CGFloat(chipIdx) * 18
                guard chipY + 15 <= rect.maxY - 4 else { break }
                let chipRect = NSRect(x: rect.minX + 6, y: chipY, width: rect.width - 12, height: 15)
                let accent = resolvedAccent(for: item, isDark: isDark)
                MarginTheme.blockFill(accent: accent, isDark: isDark).setFill()
                NSBezierPath(roundedRect: chipRect, xRadius: 4, yRadius: 4).fill()
                (item.title as NSString).draw(
                    with: chipRect.insetBy(dx: 5, dy: 1),
                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                    attributes: chipAttrs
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
        let c = max(0, min(6, Int(pt.x / cellW)))
        let r = max(0, min(rows - 1, Int((pt.y - headerHeight) / cellH)))
        let idx = r * 7 + c
        if idx < dates.count {
            onSelectDate?(dates[idx])
        }
    }
}
