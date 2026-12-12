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

    var dropOptions = TaskDropOptions()
    var sidebarTasks: [UUID: WorkspaceTaskItem] = [:]
    var onScheduleTasks: (([WorkspaceTimeBlockItem]) -> Bool)?
    private var dropPlan: [WorkspaceTimeBlockItem] = [] {
        didSet {
            if oldValue != dropPlan { relayout() }
        }
    }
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

    /// Per-day width weights. All 1s is an ordinary week; weekend entries go
    /// to 0 during the 7D → 5D reflow. The header uses the same weights.
    var columnWeights: [CGFloat] = [] {
        didSet {
            if columnWeights != oldValue { relayout(immediate: true) }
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

    /// Transient horizontal offset and alpha used by date navigation.
    var contentOffsetX: CGFloat = 0 {
        didSet { if oldValue != contentOffsetX { needsDisplay = true } }
    }
    var contentAlpha: CGFloat = 1 {
        didSet { if oldValue != contentAlpha { needsDisplay = true } }
    }
    private var timeLineHighlight: CGFloat = 0

    var workspaceAppearance: WorkspaceAppearance = .glass {
        didSet { needsDisplay = true }
    }
    var calendar: Calendar = .current {
        didSet {
            relayout()
        }
    }
    var nowProvider: () -> Date = { Date() }

    private var positionedItems: [TimelinePositionedItem] = []

    // Geometry actually presented on screen. Drawn frames and hit-testing both
    // read these, so an in-flight reflow never desynchronizes them.
    private var renderedItems: [String: WorkspaceCalendarItem] = [:]
    private var renderOrder: [String] = []
    private var displayedFrames: [String: CGRect] = [:]
    private var displayedAlpha: [String: CGFloat] = [:]
    private var displayedDayIndex: [String: Int] = [:]
    private let motionRunner = MotionRunner()
    private let reflowKey = "timeline.reflow"

    private var hoveredItemId: String?
    private var dragPreview: WorkspaceCalendarItem? {
        didSet {
            if oldValue != dragPreview { relayout() }
        }
    }
    private var selectionPreview: DragPreview?

    private enum GestureMode {
        case none
        case move(item: WorkspaceCalendarItem, offsetMinutes: Int, duration: TimeInterval, startPoint: NSPoint)
        case resizeTop(item: WorkspaceCalendarItem)
        case resizeBottom(item: WorkspaceCalendarItem)
        case selectRange(dayIndex: Int, anchorMinutes: Int)
    }

    private var gesture: GestureMode = .none
    private var copyPreviewId: UUID?
    private var edgeTurnTimer: Timer?
    private var pendingEdgeDirection: Int = 0
    private var currentTimeRefreshTimer: Timer?
    private var lastCurrentTimeDay: Date?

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
        currentTimeRefreshTimer?.invalidate()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        currentTimeRefreshTimer?.invalidate()
        currentTimeRefreshTimer = nil
        guard window != nil else { return }
        scheduleCurrentTimeTimer()
    }

    private func scheduleCurrentTimeTimer() {
        let now = Date()
        let nextSecond = floor(now.timeIntervalSinceReferenceDate) + 1
        let timer = Timer(
            fire: Date(timeIntervalSinceReferenceDate: nextSecond),
            interval: 1,
            repeats: true
        ) { [weak self] _ in
            self?.refreshCurrentTimeIndicator()
        }
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        currentTimeRefreshTimer = timer
    }

    private func refreshCurrentTimeIndicator() {
        let now = nowProvider()
        let todayStart = calendar.startOfDay(for: now)
        if let lastDay = lastCurrentTimeDay, !calendar.isDate(lastDay, inSameDayAs: todayStart) {
            lastCurrentTimeDay = todayStart
            needsDisplay = true
            return
        }
        lastCurrentTimeDay = todayStart
        guard days.contains(where: { calendar.isDate($0, inSameDayAs: now) }) else { return }
        let nowY = TimelineLayout.yOffset(for: now, dayStart: todayStart, hourHeight: TimelineLayout.defaultHourHeight)
        let band = NSRect(x: 0, y: max(0, nowY - 22), width: bounds.width, height: 44)
        setNeedsDisplay(band)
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

    /// One-shot emphasis of the current-time line after "Today".
    func flashCurrentTime() {
        guard !MarginMotion.reduceMotionEnabled else { return }
        motionRunner.run("time.flash", timing: MarginMotion.navigation, update: { [weak self] progress in
            guard let self else { return }
            timeLineHighlight = 1 - progress
            needsDisplay = true
        })
    }

    func relayout() {
        relayout(immediate: false)
    }

    private func relayout(immediate: Bool) {
        var projected = items
        if let dragPreview {
            projected.removeAll { $0.id == dragPreview.id }
            projected.append(dragPreview)
        }
        projected.append(contentsOf: dropPlan.map(WorkspaceCalendarItem.timeBlock))
        positionedItems = TimelineLayout.layout(
            items: projected,
            days: days,
            canvasWidth: bounds.width,
            calendar: calendar,
            weights: columnWeights.isEmpty ? nil : columnWeights
        )

        let targets = Dictionary(uniqueKeysWithValues: positionedItems.map { ($0.item.id, $0.frame) })
        let currentItems = Dictionary(uniqueKeysWithValues: positionedItems.map { ($0.item.id, $0.item) })
        let indices = Dictionary(uniqueKeysWithValues: positionedItems.map { ($0.item.id, $0.dayIndex) })

        // Live dragging, column-weight interpolation and Reduce Motion must
        // land exactly, with no second easing layer on top.
        if immediate || dragPreview != nil || selectionPreview != nil || MarginMotion.reduceMotionEnabled {
            applyFramesImmediately(targets, positioned: positionedItems)
            return
        }

        // A reflow already in flight keeps running; only its destination moves.
        if motionRunner.isAnimating(reflowKey) {
            displayedDayIndex = indices
            return
        }

        guard !displayedFrames.isEmpty else {
            renderedItems = currentItems
            renderOrder = positionedItems.map(\.item.id)
            displayedFrames = targets
            displayedAlpha = Dictionary(uniqueKeysWithValues: targets.keys.map { ($0, 1.0) })
            displayedDayIndex = indices
            needsDisplay = true
            return
        }

        let previousFrames = displayedFrames
        var order = positionedItems.map(\.item.id)
        order.append(contentsOf: renderOrder.filter { !order.contains($0) })
        renderedItems = renderedItems.merging(currentItems) { _, new in new }
        displayedDayIndex = displayedDayIndex.merging(indices) { _, new in new }

        var starts: [String: CGRect] = [:]
        var ends: [String: CGRect] = [:]
        var startAlphas: [String: CGFloat] = [:]
        var endAlphas: [String: CGFloat] = [:]
        for id in order {
            let isTarget = targets[id] != nil
            let target = targets[id] ?? previousFrames[id] ?? .zero
            let start = previousFrames[id] ?? target
            starts[id] = start
            ends[id] = target
            startAlphas[id] = displayedAlpha[id] ?? 1
            endAlphas[id] = isTarget ? 1 : 0
        }

        renderOrder = order
        motionRunner.run(reflowKey, timing: MarginMotion.reflow, update: { [weak self] progress in
            guard let self else { return }
            for id in order {
                guard let from = starts[id], let to = ends[id] else { continue }
                displayedFrames[id] = MarginMotion.lerp(from, to, progress)
                displayedAlpha[id] = MarginMotion.lerp(
                    startAlphas[id] ?? 1,
                    endAlphas[id] ?? 0,
                    progress
                )
            }
            needsDisplay = true
        }, completion: { [weak self] in
            guard let self else { return }
            for id in order where (displayedAlpha[id] ?? 0) <= 0.001 {
                renderedItems[id] = nil
                displayedFrames[id] = nil
                displayedDayIndex[id] = nil
            }
            self.renderOrder = self.renderOrder.filter { self.renderedItems[$0] != nil }
            displayedFrames = targets
            for id in targets.keys { displayedAlpha[id] = 1 }
            needsDisplay = true
        })
    }

    private func applyFramesImmediately(_ frames: [String: CGRect], positioned: [TimelinePositionedItem]) {
        displayedFrames = frames
        displayedAlpha = Dictionary(uniqueKeysWithValues: frames.keys.map { ($0, CGFloat(1)) })
        displayedDayIndex = Dictionary(uniqueKeysWithValues: positioned.map { ($0.item.id, $0.dayIndex) })
        renderedItems = Dictionary(uniqueKeysWithValues: positioned.map { ($0.item.id, $0.item) })
        renderOrder = positioned.map(\.item.id)
        motionRunner.cancel(reflowKey)
        needsDisplay = true
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        let isDark = MarginTheme.isDark(effectiveAppearance)
        let hourHeight = TimelineLayout.defaultHourHeight

        // In glass mode the column's NSVisualEffectView sits beneath this view
        // (scroll view draws no background), so draw no opaque fill — let the
        // frosted wallpaper through. Opaque mode restores the previous solid fill.
        if workspaceAppearance == .opaque {
            MarginTheme.canvasBackground(isDark: isDark).setFill()
            dirtyRect.fill()
        }

        let columnFrames = TimelineLayout.dayColumnFrames(
            canvasWidth: bounds.width,
            weights: columnWeights.isEmpty ? Array(repeating: 1, count: days.count) : columnWeights
        )

        let now = nowProvider()
        let todayIndex = days.firstIndex { calendar.isDate($0, inSameDayAs: now) }
        if let todayIndex, columnFrames.indices.contains(todayIndex) {
            MarginTheme.todayColumnBackground(isDark: isDark).setFill()
            let frame = columnFrames[todayIndex]
            NSRect(x: frame.minX, y: 0, width: frame.width, height: bounds.height).fill()
        }

        let context = NSGraphicsContext.current?.cgContext
        context?.saveGState()
        context?.translateBy(x: contentOffsetX, y: 0)
        context?.setAlpha(contentAlpha)

        let nowY = TimelineLayout.yOffset(for: now, dayStart: calendar.startOfDay(for: now), hourHeight: hourHeight)
        drawHourGrid(isDark: isDark, hourHeight: hourHeight, nowY: todayIndex == nil ? nil : nowY)
        drawDayDividers(isDark: isDark, columnFrames: columnFrames)
        drawItems(isDark: isDark)
        if let todayIndex, columnFrames.indices.contains(todayIndex) {
            drawCurrentTimeLine(now: now, y: nowY, x: columnFrames[todayIndex].minX, colWidth: columnFrames[todayIndex].width)
        }

        if let preview = selectionPreview {
            drawPreview(preview, isDark: isDark, hourHeight: hourHeight, columnFrames: columnFrames)
        }
        context?.restoreGState()
    }

    private func drawHourGrid(isDark: Bool, hourHeight: CGFloat, nowY: CGFloat?) {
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
                if let nowY, abs(nowY - y) < 15 { continue }
                let label = String(format: "%02d:00", hour)
                let labelCenterY = hour == 0 ? 8 : y + 0.5
                MarginTheme.drawGlyphCentered(
                    label,
                    attributes: labelAttrs,
                    rightX: TimelineLayout.rulerWidth - 10,
                    centerY: labelCenterY
                )
            }
        }
    }

    private func drawDayDividers(isDark: Bool, columnFrames: [CGRect]) {
        MarginTheme.gridLineColor(isDark: isDark, major: true).setStroke()
        let boundaries = [TimelineLayout.rulerWidth] + columnFrames.map(\.maxX)
        for x in boundaries {
            let path = NSBezierPath()
            path.lineWidth = 1
            path.move(to: NSPoint(x: x + 0.5, y: 0))
            path.line(to: NSPoint(x: x + 0.5, y: bounds.height))
            path.stroke()
        }
    }

    private func drawCurrentTimeLine(now: Date, y: CGFloat, x: CGFloat, colWidth: CGFloat) {
        MarginTheme.currentTimeRed.setFill()
        let lineHeight = 1.5 + 2 * timeLineHighlight
        NSRect(x: x, y: y - lineHeight / 2, width: colWidth, height: lineHeight).fill()
        NSBezierPath(ovalIn: NSRect(x: x - 3.5, y: y - 3.5, width: 7, height: 7)).fill()

        let time = DateFormatter(format: "HH:mm:ss", calendar: calendar).string(from: now)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium),
            .foregroundColor: MarginTheme.currentTimeRed
        ]
        let clampedCenterY = min(bounds.height - 6, max(6, y))
        MarginTheme.drawGlyphCentered(
            time,
            attributes: attrs,
            rightX: TimelineLayout.rulerWidth - 10,
            centerY: clampedCenterY
        )
    }

    private func drawItems(isDark: Bool) {
        let previews = Set(dropPlan.map(\.id))
        for id in renderOrder {
            guard let item = renderedItems[id], let rect = displayedFrames[id] else { continue }
            let alpha = displayedAlpha[id] ?? 1
            guard alpha > 0.01, rect.intersects(visibleRect) else { continue }
            NSGraphicsContext.current?.cgContext.saveGState()
            NSGraphicsContext.current?.cgContext.setAlpha(alpha)
            defer { NSGraphicsContext.current?.cgContext.restoreGState() }
            let rawAccent = listColors[item.listId] ?? NSColor.systemBlue
            let accent = MarginTheme.readableAccent(rawAccent, isDark: isDark)
            let isPreview: Bool
            if case .timeBlock(let block) = item {
                isPreview = previews.contains(block.id)
            } else {
                isPreview = false
            }
            let isSelected = item.id == selectedItemId
            let isHovered = item.id == hoveredItemId

            let cardPath = NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5)
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            cardPath.addClip()
            MarginTheme.blockFill(accent: accent, isDark: isDark, isHovered: isHovered).setFill()
            cardPath.fill()

            if isPreview || item.id == dragPreview?.id {
                accent.setStroke()
                cardPath.lineWidth = 2
                cardPath.setLineDash([4, 3], count: 2, phase: 0)
                cardPath.stroke()
            } else if isSelected {
                accent.setStroke()
                cardPath.lineWidth = 3
                cardPath.stroke()
            }

            // Left crisp vertical accent bar
            let barRect = NSRect(x: rect.minX, y: rect.minY + 4, width: 3, height: max(8, rect.height - 8))
            accent.setFill()
            NSBezierPath(roundedRect: barRect, xRadius: 1.5, yRadius: 1.5).fill()

            // Optional inline completion circle for TimeBlocks
            var textLeading = rect.minX + 9
            if showsCompletion(item: item, rect: rect) {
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
                textLeading = checkRect.maxX + 4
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
            let titleRect = NSRect(x: textLeading, y: rect.minY + min(5, (rect.height - 16) / 2), width: availableWidth, height: 16)
            titleText.draw(with: titleRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: titleAttrs)

            if rect.height >= 40 && rect.width >= 48 {
                let timeRange = WorkspaceViewModel.formattedTimeRange(start: item.startDate, end: item.endDate, calendar: calendar)
                let timeAttrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular),
                    .foregroundColor: MarginTheme.secondaryText(isDark: isDark)
                ]
                let timeRect = NSRect(x: rect.minX + 9, y: rect.minY + 22, width: max(0, rect.width - 12), height: 14)
                let timeText = (timeRange as NSString).size(withAttributes: timeAttrs).width <= timeRect.width
                    ? timeRange : String(timeRange.prefix(5))
                (timeText as NSString).draw(with: timeRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: timeAttrs)
            }

            // Notes render inside the card. The cardPath clip above makes the card
            // behave like a small window: whatever doesn't fit is hidden automatically.
            if let notes = item.notes, !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let noteAttrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 10),
                    .foregroundColor: MarginTheme.secondaryText(isDark: isDark)
                ]
                let noteY = rect.minY + (rect.height >= 40 ? 37 : 22)
                let noteRect = NSRect(x: rect.minX + 9, y: noteY, width: max(0, rect.width - 12), height: 400)
                (notes as NSString).draw(with: noteRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: noteAttrs)
            }
        }
    }

    private func drawPreview(_ preview: DragPreview, isDark: Bool, hourHeight: CGFloat, columnFrames: [CGRect]) {
        guard preview.dayIndex >= 0, preview.dayIndex < days.count,
              columnFrames.indices.contains(preview.dayIndex) else { return }
        let dayStart = calendar.startOfDay(for: days[preview.dayIndex])
        let topY = TimelineLayout.yOffset(for: preview.startDate, dayStart: dayStart, hourHeight: hourHeight)
        let bottomY = max(topY + 22, TimelineLayout.yOffset(for: preview.endDate, dayStart: dayStart, hourHeight: hourHeight))
        let column = columnFrames[preview.dayIndex]
        let x = column.minX + 4
        let rect = NSRect(x: x, y: topY + 1, width: max(24, column.width - 8), height: bottomY - topY - 2)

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

    private func dayIndex(forX x: CGFloat) -> Int? {
        TimelineLayout.dayIndex(
            forX: x,
            columnFrames: TimelineLayout.dayColumnFrames(
                canvasWidth: bounds.width,
                weights: columnWeights.isEmpty ? Array(repeating: 1, count: days.count) : columnWeights
            )
        )
    }

    private func showsCompletion(_ entry: TimelinePositionedItem) -> Bool {
        showsCompletion(item: entry.item, rect: entry.frame)
    }

    private func showsCompletion(item: WorkspaceCalendarItem, rect: CGRect) -> Bool {
        item.isTimeBlock && rect.height >= 26 &&
            (rect.width >= 74 || (rect.width >= 30 && item.id == hoveredItemId))
    }

    private func completionHitRect(for cardRect: NSRect) -> NSRect {
        NSRect(x: cardRect.minX + 11, y: cardRect.minY + 7, width: 12, height: 12)
    }

    private func hitTestItem(at point: NSPoint) -> TimelinePositionedItem? {
        for id in renderOrder.reversed() {
            guard let item = renderedItems[id],
                  let frame = displayedFrames[id],
                  frame.contains(point) else { continue }
            return TimelinePositionedItem(
                item: item,
                dayIndex: displayedDayIndex[id] ?? 0,
                columnIndex: 0,
                columnCount: 1,
                frame: frame
            )
        }
        return nil
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let hit = hitTestItem(at: pt)
        if hoveredItemId != hit?.item.id {
            hoveredItemId = hit?.item.id
            toolTip = hit.map {
                let range = WorkspaceViewModel.formattedTimeRange(
                    start: $0.item.startDate, end: $0.item.endDate, calendar: calendar
                )
                return $0.item.title + " · " + range + ($0.item.isTimeBlock ? "\n" + Strings.Workspace.dayCopy : "")
            }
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
            toolTip = nil
            needsDisplay = true
        }
        NSCursor.arrow.set()
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)

        if let hit = hitTestItem(at: pt) {
            onSelectItem?(hit.item)

            if showsCompletion(hit), completionHitRect(for: hit.frame).insetBy(dx: -3, dy: -3).contains(pt) {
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
        if let dayIdx = dayIndex(forX: pt.x) {
            let anchorMinutes = TimelineLayout.snappedMinutes(forY: pt.y, snap: snapInterval)
            gesture = .selectRange(dayIndex: dayIdx, anchorMinutes: anchorMinutes)
        }
    }

    private func previewChange(_ item: WorkspaceCalendarItem, start: Date, end: Date) {
        switch item {
        case .timeBlock(var block):
            block.startDate = start
            block.endDate = end
            dragPreview = .timeBlock(block)
        case .event(var event):
            event.startDate = start
            event.endDate = end
            dragPreview = .event(event)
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
                if event.modifierFlags.contains(.option) {
                    dragPreview = nil
                    return
                }
                copyPreviewId = nil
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

            guard let dayIdx = dayIndex(forX: pt.x) else { return }
            let rawStart = TimelineLayout.snappedMinutes(forY: pt.y, snap: snapInterval) - offsetMinutes
            let snappedStart = max(0, min(24 * 60 - Int(duration / 60), WorkspaceViewModel.snapMinutes(rawStart, interval: snapInterval)))
            let startDate = TimelineLayout.date(day: days[dayIdx], minutes: snappedStart, calendar: calendar)
            let endDate = startDate.addingTimeInterval(duration)
            if case .timeBlock(let block) = item, event.modifierFlags.contains(.option) {
                let id = copyPreviewId ?? UUID()
                copyPreviewId = id
                dragPreview = .timeBlock(WorkspaceTimeBlockItem(
                    id: id, taskId: block.taskId, listId: block.listId, title: block.title,
                    startDate: startDate, endDate: endDate, isCompleted: block.isCompleted,
                    notes: block.notes, alertOffset: block.alertOffset
                ))
                NSCursor.dragCopy.set()
            } else {
                copyPreviewId = nil
                NSCursor.closedHand.set()
                previewChange(item, start: startDate, end: endDate)
            }

        case .resizeTop(let item):
            let dayStart = calendar.startOfDay(for: item.startDate)
            guard let dayIdx = days.firstIndex(where: { calendar.isDate($0, inSameDayAs: dayStart) }) else { return }
            let newStartMinutes = TimelineLayout.snappedMinutes(forY: pt.y, snap: snapInterval)
            let candidateStart = TimelineLayout.date(day: days[dayIdx], minutes: newStartMinutes, calendar: calendar)
            let minGap: TimeInterval = 300
            let clampedStart = min(candidateStart, item.endDate.addingTimeInterval(-minGap))
            previewChange(item, start: clampedStart, end: item.endDate)

        case .resizeBottom(let item):
            let dayStart = calendar.startOfDay(for: item.startDate)
            guard let dayIdx = days.firstIndex(where: { calendar.isDate($0, inSameDayAs: dayStart) }) else { return }
            let newEndMinutes = TimelineLayout.snappedMinutes(forY: pt.y, snap: snapInterval)
            let candidateEnd = TimelineLayout.date(day: days[dayIdx], minutes: max(snapInterval.minutes, newEndMinutes), calendar: calendar)
            let clampedEnd = max(candidateEnd, item.startDate.addingTimeInterval(300))
            previewChange(item, start: item.startDate, end: clampedEnd)

        case .selectRange(let dayIndex, let anchorMinutes):
            let currentMinutes = TimelineLayout.snappedMinutes(forY: pt.y, snap: snapInterval)
            let startMinutes = min(anchorMinutes, currentMinutes)
            let endMinutes = max(startMinutes + max(30, snapInterval.minutes), max(anchorMinutes, currentMinutes))
            let startDate = TimelineLayout.date(day: days[dayIndex], minutes: startMinutes, calendar: calendar)
            let endDate = TimelineLayout.date(day: days[dayIndex], minutes: min(24 * 60, endMinutes), calendar: calendar)
            selectionPreview = DragPreview(
                title: Strings.Workspace.newEvent,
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
        copyPreviewId = nil
        NSCursor.arrow.set()

        gesture = .none
        dragPreview = nil
        selectionPreview = nil
        needsDisplay = true

        switch currentGesture {
        case .move(let item, _, _, _), .resizeTop(let item), .resizeBottom(let item):
            if let preview {
                if case .move = currentGesture, case .timeBlock(let block) = preview,
                   event.modifierFlags.contains(.option) {
                    guard block.startDate != item.startDate,
                          dayIndex(forX: convert(event.locationInWindow, from: nil).x) != nil else { return }
                    if onScheduleTasks?([block]) != true { NSSound.beep() }
                } else {
                    onMoveOrResizeItem?(item, preview.startDate, preview.endDate)
                }
            }
        case .selectRange:
            if let selection {
                let dayStart = calendar.startOfDay(for: days[selection.dayIndex])
                let frames = TimelineLayout.dayColumnFrames(
                    canvasWidth: bounds.width,
                    weights: columnWeights.isEmpty ? Array(repeating: 1, count: days.count) : columnWeights
                )
                let column = frames.indices.contains(selection.dayIndex)
                    ? frames[selection.dayIndex]
                    : CGRect(x: TimelineLayout.rulerWidth, y: 0, width: 80, height: 0)
                let topY = TimelineLayout.yOffset(for: selection.startDate, dayStart: dayStart)
                let bottomY = TimelineLayout.yOffset(for: selection.endDate, dayStart: dayStart)
                let anchorRect = NSRect(
                    x: column.minX + 4,
                    y: topY,
                    width: max(40, column.width - 8),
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
        draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let point = convert(sender.draggingLocation, from: nil)
        autoScrollIfNeeded(at: point)
        handleCrossPeriodEdgeIfNeeded(at: point)
        dropPlan = taskDropPlan(for: sender)
        return dropPlan.isEmpty ? [] : .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        dropPlan = []
        cancelEdgeTurnTimer()
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        cancelEdgeTurnTimer()
        let plan = taskDropPlan(for: sender)
        dropPlan = []
        guard !plan.isEmpty else { return false }
        return onScheduleTasks?(plan) ?? false
    }

    private func taskDropPlan(for info: NSDraggingInfo) -> [WorkspaceTimeBlockItem] {
        let point = convert(info.draggingLocation, from: nil)
        guard let index = dayIndex(forX: point.x),
              let raw = info.draggingPasteboard.string(forType: .marginTaskIds) else { return [] }
        let ids = raw.split(separator: ",").compactMap { UUID(uuidString: String($0)) }
        let tasks = ids.compactMap { sidebarTasks[$0] }
        guard tasks.count == ids.count else { return [] }
        let minutes = TimelineLayout.snappedMinutes(forY: point.y, snap: snapInterval)
        let start = TimelineLayout.date(day: days[index], minutes: minutes, calendar: calendar)
        return dropOptions.plan(tasks: tasks, start: start, optionPressed: NSEvent.modifierFlags.contains(.option))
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
