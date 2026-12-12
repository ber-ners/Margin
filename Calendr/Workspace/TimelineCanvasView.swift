//
//  TimelineCanvasView.swift
//  Calendr
//
//  Native Core Graphics + AppKit scrollable time-blocking week/day canvas.
//  Supports drag-in task scheduling with dashed snap preview, move/resize gestures,
//  drag-out back to sidebar to unschedule, drag-select creation, and inline completion.
//

import AppKit

final class TimelineCanvasView: NSView {

    struct DragPreview: Equatable {
        let title: String
        let startDate: Date
        let endDate: Date
        let dayIndex: Int
        let accentColor: NSColor?
    }

    var onScheduleTasks: (([UUID], Date, TimeInterval) -> Void)?
    var onMoveOrResizeItem: ((WorkspaceCalendarItem, Date, Date) -> Void)?
    var onUnscheduleTimeBlock: ((UUID) -> Void)?
    var onToggleCompletion: ((WorkspaceCalendarItem) -> Void)?
    var onSelectItem: ((WorkspaceCalendarItem?) -> Void)?
    var onInspectItem: ((WorkspaceCalendarItem, NSRect) -> Void)?
    var onCreateRange: ((Date, Date, NSRect) -> Void)?
    var onCrossPeriodEdge: ((Int) -> Void)?

    var days: [Date] = [] {
        didSet {
            relayout()
        }
    }

    var items: [WorkspaceCalendarItem] = [] {
        didSet {
            relayout()
        }
    }

    var listColors: [UUID: NSColor] = [:] {
        didSet {
            needsDisplay = true
        }
    }

    var selectedItemId: String? {
        didSet {
            needsDisplay = true
        }
    }

    var snapInterval: WorkspaceSnapInterval = .fifteenMinutes
    var calendar: Calendar = .current {
        didSet {
            relayout()
        }
    }
    var nowProvider: () -> Date = { Date() }

    private var positionedItems: [TimelinePositionedItem] = []
    private var hoveredItemId: String?
    private var dragPreview: DragPreview?
    private var selectionPreview: DragPreview?

    private enum GestureMode {
        case none
        case move(item: WorkspaceCalendarItem, offsetMinutes: Int, duration: TimeInterval, startPoint: NSPoint)
        case resizeTop(item: WorkspaceCalendarItem)
        case resizeBottom(item: WorkspaceCalendarItem)
        case selectRange(dayIndex: Int, anchorMinutes: Int)
    }

    private var gesture: GestureMode = .none
    private var edgeTurnTimer: Timer?
    private var pendingEdgeDirection: Int = 0
    private var minuteRefreshTimer: Timer?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.marginTaskIds])
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        edgeTurnTimer?.invalidate()
        minuteRefreshTimer?.invalidate()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        minuteRefreshTimer?.invalidate()
        guard window != nil else { return }
        minuteRefreshTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            self?.needsDisplay = true
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        relayout()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow],
            owner: self
        ))
    }

    func relayout() {
        positionedItems = TimelineLayout.layout(
            items: items,
            days: days,
            canvasWidth: bounds.width,
            calendar: calendar
        )
        needsDisplay = true
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        let isDark = MarginTheme.isDark(effectiveAppearance)
        let hourHeight = TimelineLayout.defaultHourHeight
        let colWidth = TimelineLayout.dayColumnWidth(canvasWidth: bounds.width, dayCount: days.count)

        MarginTheme.canvasBackground(isDark: isDark).setFill()
        dirtyRect.fill()

        drawHourGrid(isDark: isDark, hourHeight: hourHeight, colWidth: colWidth)
        drawDayDividers(isDark: isDark, colWidth: colWidth)
        drawCurrentTimeLine(isDark: isDark, hourHeight: hourHeight, colWidth: colWidth)
        drawItems(isDark: isDark)

        if let preview = dragPreview ?? selectionPreview {
            drawPreview(preview, isDark: isDark, hourHeight: hourHeight, colWidth: colWidth)
        }
    }

    private func drawHourGrid(isDark: Bool, hourHeight: CGFloat, colWidth: CGFloat) {
        let labelAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular),
            .foregroundColor: MarginTheme.subtleText(isDark: isDark)
        ]

        for hour in 0...TimelineLayout.totalHours {
            let y = CGFloat(hour) * hourHeight
            MarginTheme.gridLineColor(isDark: isDark, major: true).setStroke()
            let line = NSBezierPath()
            line.lineWidth = 1
            line.move(to: NSPoint(x: TimelineLayout.rulerWidth, y: y + 0.5))
            line.line(to: NSPoint(x: bounds.width, y: y + 0.5))
            line.stroke()

            if hour < TimelineLayout.totalHours {
                let halfY = y + hourHeight / 2
                MarginTheme.gridLineColor(isDark: isDark, major: false).setStroke()
                let halfLine = NSBezierPath()
                halfLine.lineWidth = 1
                halfLine.move(to: NSPoint(x: TimelineLayout.rulerWidth, y: halfY + 0.5))
                halfLine.line(to: NSPoint(x: bounds.width, y: halfY + 0.5))
                halfLine.stroke()

                let label = String(format: "%02d:00", hour) as NSString
                let size = label.size(withAttributes: labelAttrs)
                let labelY = hour == 0 ? 4 : y - size.height / 2
                label.draw(at: NSPoint(x: TimelineLayout.rulerWidth - size.width - 10, y: labelY), withAttributes: labelAttrs)
            }
        }
    }

    private func drawDayDividers(isDark: Bool, colWidth: CGFloat) {
        MarginTheme.gridLineColor(isDark: isDark, major: true).setStroke()
        for idx in 0...days.count {
            let x = TimelineLayout.rulerWidth + CGFloat(idx) * colWidth
            let path = NSBezierPath()
            path.lineWidth = 1
            path.move(to: NSPoint(x: x + 0.5, y: 0))
            path.line(to: NSPoint(x: x + 0.5, y: bounds.height))
            path.stroke()
        }
    }

    private func drawCurrentTimeLine(isDark: Bool, hourHeight: CGFloat, colWidth: CGFloat) {
        let now = nowProvider()
        guard let todayIdx = days.firstIndex(where: { calendar.isDate($0, inSameDayAs: now) }) else {
            return
        }
        let dayStart = calendar.startOfDay(for: days[todayIdx])
        let y = TimelineLayout.yOffset(for: now, dayStart: dayStart, hourHeight: hourHeight)

        MarginTheme.currentTimeRed.setStroke()
        let fullLine = NSBezierPath()
        fullLine.lineWidth = 1.25
        fullLine.move(to: NSPoint(x: TimelineLayout.rulerWidth, y: y))
        fullLine.line(to: NSPoint(x: bounds.width, y: y))
        fullLine.stroke()

        let dotX = TimelineLayout.rulerWidth + CGFloat(todayIdx) * colWidth - 3.5
        let dotRect = NSRect(x: max(TimelineLayout.rulerWidth - 3.5, dotX), y: y - 3.5, width: 7, height: 7)
        MarginTheme.currentTimeRed.setFill()
        NSBezierPath(ovalIn: dotRect).fill()
    }

    private func drawItems(isDark: Bool) {
        for entry in positionedItems {
            let item = entry.item
            let rect = entry.frame
            let rawAccent = listColors[item.listId] ?? NSColor.systemBlue
            let accent = MarginTheme.readableAccent(rawAccent, isDark: isDark)
            let isSelected = item.id == selectedItemId
            let isHovered = item.id == hoveredItemId

            let cardPath = NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8)
            MarginTheme.blockFill(accent: accent, isDark: isDark, isHovered: isHovered).setFill()
            cardPath.fill()

            MarginTheme.blockBorder(accent: accent, isDark: isDark, isSelected: isSelected).setStroke()
            cardPath.lineWidth = isSelected ? 1.5 : 1
            cardPath.stroke()

            // Left crisp vertical accent bar
            let barRect = NSRect(x: rect.minX + 3, y: rect.minY + 5, width: 3, height: max(8, rect.height - 10))
            accent.setFill()
            NSBezierPath(roundedRect: barRect, xRadius: 1.5, yRadius: 1.5).fill()

            // Optional inline completion circle for TimeBlocks
            var textLeading = rect.minX + 12
            if item.isTimeBlock && rect.height >= 26 {
                let checkRect = completionHitRect(for: rect)
                let checkPath = NSBezierPath(ovalIn: checkRect)
                if item.isCompleted {
                    accent.setFill()
                    checkPath.fill()
                } else {
                    MarginTheme.secondaryText(isDark: isDark).withAlphaComponent(0.7).setStroke()
                    checkPath.lineWidth = 1.2
                    checkPath.stroke()
                }
                textLeading = checkRect.maxX + 6
            }

            let titleColor = item.isCompleted
                ? MarginTheme.subtleText(isDark: isDark)
                : MarginTheme.primaryText(isDark: isDark)
            var titleAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                .foregroundColor: titleColor
            ]
            if item.isCompleted {
                titleAttrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            }

            let availableWidth = max(12, rect.maxX - textLeading - 8)
            let titleText = item.title as NSString
            let titleRect = NSRect(x: textLeading, y: rect.minY + 5, width: availableWidth, height: 16)
            titleText.draw(with: titleRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: titleAttrs)

            if rect.height >= 40 {
                let timeRange = WorkspaceViewModel.formattedTimeRange(start: item.startDate, end: item.endDate, calendar: calendar)
                let timeAttrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular),
                    .foregroundColor: MarginTheme.secondaryText(isDark: isDark)
                ]
                let timeRect = NSRect(x: textLeading, y: rect.minY + 23, width: availableWidth, height: 14)
                (timeRange as NSString).draw(with: timeRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: timeAttrs)
            }
        }
    }

    private func drawPreview(_ preview: DragPreview, isDark: Bool, hourHeight: CGFloat, colWidth: CGFloat) {
        guard preview.dayIndex >= 0, preview.dayIndex < days.count else { return }
        let dayStart = calendar.startOfDay(for: days[preview.dayIndex])
        let topY = TimelineLayout.yOffset(for: preview.startDate, dayStart: dayStart, hourHeight: hourHeight)
        let bottomY = max(topY + 22, TimelineLayout.yOffset(for: preview.endDate, dayStart: dayStart, hourHeight: hourHeight))
        let x = TimelineLayout.rulerWidth + CGFloat(preview.dayIndex) * colWidth + 4
        let rect = NSRect(x: x, y: topY + 1, width: max(24, colWidth - 8), height: bottomY - topY - 2)

        let accent = MarginTheme.readableAccent(preview.accentColor ?? NSColor.systemBlue, isDark: isDark)
        let path = NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8)
        accent.withAlphaComponent(0.20).setFill()
        path.fill()

        MarginTheme.primaryText(isDark: isDark).withAlphaComponent(0.65).setStroke()
        path.lineWidth = 1.4
        path.setLineDash([5, 4], count: 2, phase: 0)
        path.stroke()

        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: MarginTheme.primaryText(isDark: isDark)
        ]
        (preview.title as NSString).draw(
            with: NSRect(x: rect.minX + 10, y: rect.minY + 6, width: max(12, rect.width - 20), height: 16),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
            attributes: titleAttrs
        )

        if rect.height >= 38 {
            let rangeText = WorkspaceViewModel.formattedTimeRange(start: preview.startDate, end: preview.endDate, calendar: calendar)
            let timeAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium),
                .foregroundColor: MarginTheme.secondaryText(isDark: isDark)
            ]
            (rangeText as NSString).draw(
                with: NSRect(x: rect.minX + 10, y: rect.minY + 24, width: max(12, rect.width - 20), height: 14),
                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                attributes: timeAttrs
            )
        }
    }

    // MARK: - Hit Testing & Mouse Gestures

    private func completionHitRect(for cardRect: NSRect) -> NSRect {
        NSRect(x: cardRect.minX + 11, y: cardRect.minY + 7, width: 12, height: 12)
    }

    private func hitTestItem(at point: NSPoint) -> TimelinePositionedItem? {
        positionedItems.last { $0.frame.contains(point) }
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let hit = hitTestItem(at: pt)
        if hoveredItemId != hit?.item.id {
            hoveredItemId = hit?.item.id
            needsDisplay = true
        }

        if let hit {
            if abs(pt.y - hit.frame.minY) <= 5 || abs(pt.y - hit.frame.maxY) <= 5 {
                NSCursor.resizeUpDown.set()
            } else {
                NSCursor.openHand.set()
            }
        } else {
            NSCursor.arrow.set()
        }
    }

    override func mouseExited(with event: NSEvent) {
        if hoveredItemId != nil {
            hoveredItemId = nil
            needsDisplay = true
        }
        NSCursor.arrow.set()
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)

        if let hit = hitTestItem(at: pt) {
            onSelectItem?(hit.item)

            if hit.item.isTimeBlock, hit.frame.height >= 26, completionHitRect(for: hit.frame).insetBy(dx: -3, dy: -3).contains(pt) {
                onToggleCompletion?(hit.item)
                return
            }

            if event.clickCount == 2 {
                onInspectItem?(hit.item, hit.frame)
                return
            }

            if abs(pt.y - hit.frame.minY) <= 5 {
                gesture = .resizeTop(item: hit.item)
                return
            }
            if abs(pt.y - hit.frame.maxY) <= 5 {
                gesture = .resizeBottom(item: hit.item)
                return
            }

            let dayStart = calendar.startOfDay(for: days[hit.dayIndex])
            let clickMinutes = TimelineLayout.snappedMinutes(forY: pt.y, snap: snapInterval)
            let startMinutes = Int(round(hit.item.startDate.timeIntervalSince(dayStart) / 60))
            let offsetMinutes = clickMinutes - startMinutes
            gesture = .move(
                item: hit.item,
                offsetMinutes: offsetMinutes,
                duration: max(900, hit.item.endDate.timeIntervalSince(hit.item.startDate)),
                startPoint: pt
            )
            return
        }

        onSelectItem?(nil)
        if let dayIdx = TimelineLayout.dayIndex(forX: pt.x, canvasWidth: bounds.width, dayCount: days.count) {
            let anchorMinutes = TimelineLayout.snappedMinutes(forY: pt.y, snap: snapInterval)
            gesture = .selectRange(dayIndex: dayIdx, anchorMinutes: anchorMinutes)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        autoScrollIfNeeded(at: pt)

        switch gesture {
        case .none:
            break

        case .move(let item, let offsetMinutes, let duration, _):
            // Dragging a TimeBlock past the left edge triggers system drag session so it can drop onto the left sidebar!
            if item.isTimeBlock, pt.x < TimelineLayout.rulerWidth - 16 {
                gesture = .none
                dragPreview = nil
                needsDisplay = true
                let pbItem = NSPasteboardItem()
                pbItem.setString(item.rawUUID.uuidString, forType: .marginTimeBlockId)
                let draggingItem = NSDraggingItem(pasteboardWriter: pbItem)
                draggingItem.setDraggingFrame(NSRect(x: pt.x - 40, y: pt.y - 14, width: 120, height: 28), contents: nil)
                beginDraggingSession(with: [draggingItem], event: event, source: self)
                return
            }

            guard let dayIdx = TimelineLayout.dayIndex(forX: pt.x, canvasWidth: bounds.width, dayCount: days.count) else { return }
            let rawStart = TimelineLayout.snappedMinutes(forY: pt.y, snap: snapInterval) - offsetMinutes
            let snappedStart = max(0, min(24 * 60 - Int(duration / 60), WorkspaceViewModel.snapMinutes(rawStart, interval: snapInterval)))
            let startDate = TimelineLayout.date(day: days[dayIdx], minutes: snappedStart, calendar: calendar)
            let endDate = startDate.addingTimeInterval(duration)
            dragPreview = DragPreview(
                title: item.title,
                startDate: startDate,
                endDate: endDate,
                dayIndex: dayIdx,
                accentColor: listColors[item.listId]
            )
            needsDisplay = true

        case .resizeTop(let item):
            let dayStart = calendar.startOfDay(for: item.startDate)
            guard let dayIdx = days.firstIndex(where: { calendar.isDate($0, inSameDayAs: dayStart) }) else { return }
            let newStartMinutes = TimelineLayout.snappedMinutes(forY: pt.y, snap: snapInterval)
            let candidateStart = TimelineLayout.date(day: days[dayIdx], minutes: newStartMinutes, calendar: calendar)
            let minGap = snapInterval.timeInterval
            let clampedStart = min(candidateStart, item.endDate.addingTimeInterval(-minGap))
            dragPreview = DragPreview(
                title: item.title,
                startDate: clampedStart,
                endDate: item.endDate,
                dayIndex: dayIdx,
                accentColor: listColors[item.listId]
            )
            needsDisplay = true

        case .resizeBottom(let item):
            let dayStart = calendar.startOfDay(for: item.startDate)
            guard let dayIdx = days.firstIndex(where: { calendar.isDate($0, inSameDayAs: dayStart) }) else { return }
            let newEndMinutes = TimelineLayout.snappedMinutes(forY: pt.y, snap: snapInterval)
            let candidateEnd = TimelineLayout.date(day: days[dayIdx], minutes: max(snapInterval.rawValue, newEndMinutes), calendar: calendar)
            let clampedEnd = max(candidateEnd, item.startDate.addingTimeInterval(snapInterval.timeInterval))
            dragPreview = DragPreview(
                title: item.title,
                startDate: item.startDate,
                endDate: clampedEnd,
                dayIndex: dayIdx,
                accentColor: listColors[item.listId]
            )
            needsDisplay = true

        case .selectRange(let dayIndex, let anchorMinutes):
            let currentMinutes = TimelineLayout.snappedMinutes(forY: pt.y, snap: snapInterval)
            let startMinutes = min(anchorMinutes, currentMinutes)
            let endMinutes = max(startMinutes + max(30, snapInterval.rawValue), max(anchorMinutes, currentMinutes))
            let startDate = TimelineLayout.date(day: days[dayIndex], minutes: startMinutes, calendar: calendar)
            let endDate = TimelineLayout.date(day: days[dayIndex], minutes: min(24 * 60, endMinutes), calendar: calendar)
            selectionPreview = DragPreview(
                title: "新建日程",
                startDate: startDate,
                endDate: endDate,
                dayIndex: dayIndex,
                accentColor: NSColor.systemBlue
            )
            needsDisplay = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        let preview = dragPreview
        let selection = selectionPreview
        let currentGesture = gesture

        gesture = .none
        dragPreview = nil
        selectionPreview = nil
        needsDisplay = true

        switch currentGesture {
        case .move(let item, _, _, _), .resizeTop(let item), .resizeBottom(let item):
            if let preview {
                onMoveOrResizeItem?(item, preview.startDate, preview.endDate)
            }
        case .selectRange:
            if let selection {
                let dayStart = calendar.startOfDay(for: days[selection.dayIndex])
                let colWidth = TimelineLayout.dayColumnWidth(canvasWidth: bounds.width, dayCount: days.count)
                let topY = TimelineLayout.yOffset(for: selection.startDate, dayStart: dayStart)
                let bottomY = TimelineLayout.yOffset(for: selection.endDate, dayStart: dayStart)
                let anchorRect = NSRect(
                    x: TimelineLayout.rulerWidth + CGFloat(selection.dayIndex) * colWidth + 4,
                    y: topY,
                    width: max(40, colWidth - 8),
                    height: max(24, bottomY - topY)
                )
                onCreateRange?(selection.startDate, selection.endDate, anchorRect)
            }
        case .none:
            break
        }
    }

    // MARK: - NSDraggingDestination (Drop Tasks from Left Sidebar)

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        updateTaskDropPreview(for: sender)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        updateTaskDropPreview(for: sender)
        return dragPreview != nil ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        dragPreview = nil
        cancelEdgeTurnTimer()
        needsDisplay = true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        cancelEdgeTurnTimer()
        defer {
            dragPreview = nil
            needsDisplay = true
        }
        guard let rawIds = sender.draggingPasteboard.string(forType: .marginTaskIds),
              let preview = dragPreview else {
            return false
        }
        let ids = rawIds.split(separator: ",").compactMap { UUID(uuidString: String($0)) }
        guard !ids.isEmpty else { return false }
        onScheduleTasks?(ids, preview.startDate, 3600)
        return true
    }

    private func updateTaskDropPreview(for info: NSDraggingInfo) {
        let pt = convert(info.draggingLocation, from: nil)
        autoScrollIfNeeded(at: pt)
        handleCrossPeriodEdgeIfNeeded(at: pt)

        guard let dayIdx = TimelineLayout.dayIndex(forX: pt.x, canvasWidth: bounds.width, dayCount: days.count) else {
            dragPreview = nil
            needsDisplay = true
            return
        }

        let startMinutes = TimelineLayout.snappedMinutes(forY: pt.y, snap: snapInterval)
        let startDate = TimelineLayout.date(day: days[dayIdx], minutes: startMinutes, calendar: calendar)
        let endDate = startDate.addingTimeInterval(3600)
        let title = info.draggingPasteboard.string(forType: .string) ?? "Scheduled Task"

        dragPreview = DragPreview(
            title: title,
            startDate: startDate,
            endDate: endDate,
            dayIndex: dayIdx,
            accentColor: nil
        )
        needsDisplay = true
    }

    private func autoScrollIfNeeded(at point: NSPoint) {
        guard let scrollView = enclosingScrollView else { return }
        let visible = scrollView.contentView.bounds
        let edge: CGFloat = 34
        if point.y < visible.minY + edge {
            scroll(NSPoint(x: 0, y: max(0, visible.minY - 14)))
        } else if point.y > visible.maxY - edge {
            scroll(NSPoint(x: 0, y: min(bounds.height - visible.height, visible.minY + 14)))
        }
    }

    private func handleCrossPeriodEdgeIfNeeded(at point: NSPoint) {
        let direction: Int
        if point.x >= TimelineLayout.rulerWidth && point.x <= TimelineLayout.rulerWidth + 14 {
            direction = -1
        } else if point.x >= bounds.width - 14 {
            direction = 1
        } else {
            direction = 0
        }

        if direction == 0 {
            cancelEdgeTurnTimer()
        } else if direction != pendingEdgeDirection {
            pendingEdgeDirection = direction
            edgeTurnTimer?.invalidate()
            edgeTurnTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self] _ in
                guard let self, pendingEdgeDirection != 0 else { return }
                onCrossPeriodEdge?(pendingEdgeDirection)
                pendingEdgeDirection = 0
            }
        }
    }

    private func cancelEdgeTurnTimer() {
        pendingEdgeDirection = 0
        edgeTurnTimer?.invalidate()
        edgeTurnTimer = nil
    }
}

extension TimelineCanvasView: NSDraggingSource {
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }
}
