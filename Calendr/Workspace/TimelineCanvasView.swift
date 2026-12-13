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
    var onScheduleTasks: (([WorkspaceTimeBlockItem]) -> [WorkspaceTimeBlockItem])?
    private var dropPlan: [WorkspaceTimeBlockItem] = [] {
        didSet {
            if oldValue != dropPlan { relayout(immediate: !dropPlan.isEmpty) }
        }
    }
    var onMoveOrResizeItem: ((WorkspaceCalendarItem, Date, Date) -> Void)?
    var onUnscheduleTimeBlock: ((UUID) -> Void)?
    var onToggleCompletion: ((WorkspaceCalendarItem) -> Void)?
    var onSelectItem: ((WorkspaceCalendarItem?) -> Void)?
    var onInspectItem: ((WorkspaceCalendarItem, NSRect) -> Void)?
    var onCreateRange: ((Date, Date, NSRect) -> Void)?
    var onCrossPeriodEdge: ((Int) -> Void)?

    private var days: [Date] = []
    private var items: [WorkspaceCalendarItem] = []
    private var linkedTimer: WorkspaceFocusBlockItem?
    // Invalidate both the old and new selection shadows on every reflow frame.
    private static let drawingOutset: CGFloat = 14

    private enum NoteOwner: Hashable {
        case task(UUID), event(UUID)

        init?(_ item: WorkspaceCalendarItem) {
            switch item {
            case .timeBlock(let block): self = .task(block.taskId)
            case .event(let event): self = .event(event.id)
            case .focusSession: return nil
            }
        }
    }

    // Keep only display-sized images for the current days. Drawing and animated
    // column changes never fetch the original attachments from SQLite.
    private var noteImages: [NoteOwner: [NSImage]] = [:]
    private var noteImageGenerations: [NoteOwner: Int] = [:]
    private var thumbnailCache: [Int: NSImage] = [:]
    private var noteImageQueue = DispatchQueue(label: "margin.timeline.thumbnails", qos: .utility)

    private static func thumbnailKey(_ file: NoteFile) -> Int {
        var hasher = Hasher()
        hasher.combine(file.name)
        hasher.combine(file.data.count)
        hasher.combine(file.data.prefix(64))
        return hasher.finalize()
    }

    func prepareNoteImages(for items: [WorkspaceCalendarItem], dates: [Date], calendar: Calendar,
                           load: (WorkspaceCalendarItem) -> [NoteFile]) {
        guard let start = dates.first, let last = dates.last,
              let end = calendar.date(byAdding: .day, value: 1, to: last) else { return }
        var owners = Set<NoteOwner>()
        for item in items where item.endDate > start && item.startDate < end {
            guard let owner = NoteOwner(item), owners.insert(owner).inserted, noteImages[owner] == nil else { continue }
            updateNoteImages(load(item), for: item)
        }
        noteImages = noteImages.filter { owners.contains($0.key) }
    }

    func updateNoteImages(_ files: [NoteFile], for item: WorkspaceCalendarItem) {
        guard let owner = NoteOwner(item) else { return }
        let generation = (noteImageGenerations[owner] ?? 0) + 1
        noteImageGenerations[owner] = generation
        let cached = files.compactMap { thumbnailCache[Self.thumbnailKey($0)] }
        if cached.count == files.count {
            noteImages[owner] = Array(cached.prefix(3))
            needsDisplay = true
            return
        }
        noteImages[owner] = Array(cached.prefix(3))
        noteImageQueue.async { [weak self] in
            let resolved = files.prefix(3).compactMap { file -> (NoteFile, NSImage)? in
                guard let image = file.preview(maxPixels: 360) else { return nil }
                return (file, image)
            }
            DispatchQueue.main.async {
                guard let self, self.noteImageGenerations[owner] == generation else { return }
                for (file, image) in resolved { self.thumbnailCache[Self.thumbnailKey(file)] = image }
                self.noteImages[owner] = resolved.map(\.1)
                self.needsDisplay = true
            }
        }
    }

    func configure(days: [Date], items: [WorkspaceCalendarItem], calendar: Calendar, weights: [CGFloat]) {
        let geometryChanged = self.days != days || self.calendar != calendar || columnWeights != weights
        guard geometryChanged || self.items != items else { return }
        self.days = days
        self.items = items
        self.calendar = calendar
        columnWeights = weights
        relayout(immediate: geometryChanged)
    }

    /// Per-day width weights. All 1s is an ordinary week; weekend entries go
    /// to 0 during the 7D → 5D reflow. The header uses the same weights.
    private(set) var columnWeights: [CGFloat] = []
    var isMorphing = false
    private var placements: [(String, TimelinePositionedItem)] = []

    // Clustering depends on time, not width. During a morph only project the
    // cached lane assignments onto the same columns used by the header.
    func interpolateColumns(_ weights: [CGFloat]) {
        columnWeights = weights
        let columns = TimelineLayout.dayColumnFrames(canvasWidth: bounds.width, weights: weights)
        for (key, entry) in placements where columns.indices.contains(entry.dayIndex) {
            let frame = TimelineLayout.cardFrame(column: columns[entry.dayIndex], index: entry.columnIndex,
                                                 count: entry.columnCount, y: entry.frame.minY, height: entry.frame.height)
            destination[key] = frame
            displayedFrames[key] = frame
        }
        needsDisplay = true
    }

    var listColors: [UUID: NSColor] = [:] {
        didSet {
            needsDisplay = true
        }
    }

    func nearestFrame(for taskID: UUID) -> CGRect? {
        let center = visibleRect.midY
        return placements.compactMap { key, entry -> CGRect? in
            guard case .timeBlock(let block) = entry.item, block.taskId == taskID,
                  let frame = destination[key], frame.width > 0 else { return nil }
            return frame
        }.min { abs($0.midY - center) < abs($1.midY - center) }
    }

    /// Displayed frames are keyed by segmentKey (`<itemID>@<day>`), because one
    /// overnight item can occupy more than one day column. Look up by the bare
    /// item id so callers revealing an event can check whether it is on screen.
    func frame(forItemId id: String) -> CGRect? {
        if let exact = displayedFrames[id] { return exact }
        return displayedFrames.first { key, _ in key.hasPrefix(id + "@") }?.value
    }

    var linkedTaskID: UUID? {
        didSet {
            guard oldValue != linkedTaskID else { return }
            let start = linkedStrength
            let target = linkedTaskID
            motionRunner.run("task.selection", timing: MarginMotion.selection, update: { [weak self] t in
                guard let self else { return }
                linkedStrength = start.mapValues { $0 * (1 - t) }.filter { $0.value > 0 }
                if let target { linkedStrength[target] = MarginMotion.lerp(start[target] ?? 0, 1, t) }
                needsDisplay = true
            })
        }
    }
    private var linkedStrength: [UUID: CGFloat] = [:]

    var selectedItemId: String? {
        didSet {
            guard selectedItemId != oldValue else { return }
            let start = selectionStrength
            let selected = selectedItemId
            motionRunner.run("selection", timing: MarginMotion.selection, update: { [weak self] t in
                guard let self else { return }
                selectionStrength = start.mapValues { $0 * (1 - t) }.filter { $0.value > 0 }
                if let selected {
                    selectionStrength[selected] = MarginMotion.lerp(start[selected] ?? 0, 1, t)
                }
                needsDisplay = true
            })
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
    private var settling: Set<String> = []
    private var lift: CGFloat = 0
    private var timeLineHighlight: CGFloat = 0

    var workspaceAppearance: WorkspaceAppearance = .glass {
        didSet { needsDisplay = true }
    }
    private var calendar: Calendar = .current {
        didSet {
            timeFormatter.calendar = calendar
            timeFormatter.timeZone = calendar.timeZone
            dateFormatter.calendar = calendar
            dateFormatter.timeZone = calendar.timeZone
        }
    }
    private let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()
    private let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM.dd"
        return formatter
    }()
    var nowProvider: () -> Date = { Date() }

    private var destination: [String: CGRect] = [:]
    private var selectionStrength: [String: CGFloat] = [:]

    private func segmentKey(_ entry: TimelinePositionedItem) -> String {
        // A single overnight appointment can occupy more than one column.
        "\(entry.item.id)@\(days[entry.dayIndex].timeIntervalSinceReferenceDate)"
    }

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
    override var acceptsFirstResponder: Bool { true }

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
        guard window != nil, !isHiddenOrHasHiddenAncestor else { return }
        scheduleCurrentTimeTimer()
    }

    override func viewDidHide() {
        super.viewDidHide()
        currentTimeRefreshTimer?.invalidate()
        currentTimeRefreshTimer = nil
        motionRunner.cancelAll()
        settling.removeAll()
        selectionStrength = selectedItemId.map { [$0: 1] } ?? [:]
        linkedStrength = linkedTaskID.map { [$0: 1] } ?? [:]
        timeLineHighlight = 0
        relayout(immediate: true)
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        if window != nil, currentTimeRefreshTimer == nil { scheduleCurrentTimeTimer() }
        needsDisplay = true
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
        guard window?.isVisible == true, !isHiddenOrHasHiddenAncestor else { return }
        let now = nowProvider()
        let todayStart = calendar.startOfDay(for: now)
        if let lastDay = lastCurrentTimeDay, !calendar.isDate(lastDay, inSameDayAs: todayStart) {
            lastCurrentTimeDay = todayStart
            needsDisplay = true
            return
        }
        lastCurrentTimeDay = todayStart
        guard days.contains(where: { calendar.isDate($0, inSameDayAs: now) }) else { return }
        let nowY = TimelineLayout.yOffset(for: now, dayStart: todayStart, hourHeight: TimelineLayout.defaultHourHeight, calendar: calendar)
        let band = NSRect(x: 0, y: max(0, nowY - 22), width: bounds.width, height: 44)
        setNeedsDisplay(band)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        relayout(immediate: true)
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
        linkedTimer = TimelineLayout.linkedTimer(in: projected)
        if linkedTimer != nil { projected.removeAll { $0.isActiveFocus } }
        let positionedItems = TimelineLayout.layout(
            items: projected,
            days: days,
            canvasWidth: bounds.width,
            calendar: calendar,
            weights: columnWeights.isEmpty ? nil : columnWeights
        )

        let entries = positionedItems.map { (segmentKey($0), $0) }
        placements = entries
        let targets = Dictionary(uniqueKeysWithValues: entries.map { ($0.0, $0.1.frame) })
        let currentItems = Dictionary(uniqueKeysWithValues: entries.map { ($0.0, $0.1.item) })
        let indices = Dictionary(uniqueKeysWithValues: entries.map { ($0.0, $0.1.dayIndex) })
        let order = entries.map { $0.0 }
        let unchanged = destination == targets && (motionRunner.isAnimating(reflowKey) || displayedFrames == targets)
        destination = targets

        if immediate || isMorphing || dragPreview != nil || !dropPlan.isEmpty || selectionPreview != nil ||
            isHiddenOrHasHiddenAncestor || window?.isVisible != true || MarginMotion.reduceMotionEnabled {
            motionRunner.cancel(reflowKey)
            renderedItems = currentItems
            renderOrder = order
            displayedFrames = targets
            displayedAlpha = targets.mapValues { _ in 1 }
            displayedDayIndex = indices
            needsDisplay = true
            return
        }

        renderedItems.merge(currentItems) { _, new in new }
        displayedDayIndex.merge(indices) { _, new in new }
        needsDisplay = true
        guard !unchanged else { return }

        let exiting = renderOrder.filter { targets[$0] == nil }
        renderOrder = order + exiting
        let moving = renderOrder.filter {
            targets[$0] != displayedFrames[$0] || displayedAlpha[$0] != 1
        }
        guard !moving.isEmpty else {
            motionRunner.cancel(reflowKey)
            return
        }
        let starts = displayedFrames
        let alphas = displayedAlpha
        motionRunner.run(reflowKey, timing: MarginMotion.reflow, update: { [weak self] t in
            guard let self else { return }
            for id in moving {
                guard let start = starts[id] ?? targets[id] else { continue }
                let frame = MarginMotion.lerp(start, targets[id] ?? start, t)
                let dirty = (displayedFrames[id] ?? frame).union(frame)
                displayedFrames[id] = frame
                displayedAlpha[id] = MarginMotion.lerp(alphas[id] ?? 0, targets[id] == nil ? 0 : 1, t)
                setNeedsDisplay(dirty.offsetBy(dx: contentOffsetX, dy: 0).insetBy(dx: -Self.drawingOutset, dy: -Self.drawingOutset))
            }
        }, completion: { [weak self] in
            guard let self else { return }
            for id in exiting {
                renderedItems[id] = nil
                displayedFrames[id] = nil
                displayedAlpha[id] = nil
                displayedDayIndex[id] = nil
            }
            renderOrder = order
        })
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
        } else {
            NSGraphicsContext.current?.cgContext.clear(dirtyRect)
        }

        let columnFrames = TimelineLayout.dayColumnFrames(
            canvasWidth: bounds.width,
            weights: columnWeights.isEmpty ? Array(repeating: 1, count: days.count) : columnWeights
        )

        let now = nowProvider()
        let todayIndex = days.indices.first {
            columnFrames.indices.contains($0) && columnFrames[$0].width > 1 && calendar.isDate(days[$0], inSameDayAs: now)
        }
        if let todayIndex, columnFrames.indices.contains(todayIndex) {
            MarginTheme.todayColumnBackground(isDark: isDark).setFill()
            let frame = columnFrames[todayIndex]
            NSRect(x: frame.minX, y: 0, width: frame.width, height: bounds.height).fill()
        }

        let nowY = TimelineLayout.yOffset(for: now, dayStart: calendar.startOfDay(for: now), hourHeight: hourHeight, calendar: calendar)
        drawHourGrid(isDark: isDark, hourHeight: hourHeight, nowY: todayIndex == nil ? nil : nowY)
        drawDayDividers(isDark: isDark, columnFrames: columnFrames)
        if let todayIndex, columnFrames.indices.contains(todayIndex) {
            drawCurrentTimeLine(now: now, y: nowY, x: columnFrames[todayIndex].minX, colWidth: columnFrames[todayIndex].width)
        }
        let context = NSGraphicsContext.current?.cgContext
        context?.saveGState()
        context?.clip(to: CGRect(x: TimelineLayout.rulerWidth, y: 0,
                                 width: max(0, bounds.width - TimelineLayout.rulerWidth), height: bounds.height))
        context?.translateBy(x: contentOffsetX, y: 0)
        context?.setAlpha(contentAlpha)

        drawItems(isDark: isDark, dirtyRect: dirtyRect.offsetBy(dx: -contentOffsetX, dy: 0))
        if let linkedTimer {
            drawTimerRail(linkedTimer, columns: columnFrames)
        }
        if let preview = dragPreview ?? dropPlan.first.map(WorkspaceCalendarItem.timeBlock) {
            drawDragTime(preview, isDark: isDark)
        }
        context?.restoreGState()

        if let preview = selectionPreview {
            drawPreview(preview, isDark: isDark, hourHeight: hourHeight, columnFrames: columnFrames)
        }
    }

    private func drawHourGrid(isDark: Bool, hourHeight: CGFloat, nowY: CGFloat?) {
        let labelAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular),
            .foregroundColor: MarginTheme.subtleText(isDark: isDark)
        ]

        for hour in 0...TimelineLayout.totalHours {
            let y = CGFloat(hour) * hourHeight
            MarginTheme.gridLineColor(isDark: isDark, major: true).withAlphaComponent(0.08).setStroke()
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
        MarginTheme.gridLineColor(isDark: isDark, major: false).setStroke()
        let boundaries = [TimelineLayout.rulerWidth] + columnFrames.filter { $0.width > 0 }.map(\.maxX)
        for x in boundaries {
            let path = NSBezierPath()
            path.lineWidth = 1
            path.move(to: NSPoint(x: x + 0.5, y: 0))
            path.line(to: NSPoint(x: x + 0.5, y: bounds.height))
            path.stroke()
        }
    }

    // Keep the entire interval visible, including overtime past the task or midnight.
    private func drawTimerRail(_ timer: WorkspaceFocusBlockItem, columns: [CGRect]) {
        for (index, date) in days.enumerated() where columns.indices.contains(index) {
            let column = columns[index]
            guard column.width >= 10, let day = calendar.dateInterval(of: .day, for: date),
                  timer.startDate < day.end, timer.endDate > day.start else { continue }
            let y = TimelineLayout.yOffset(for: max(timer.startDate, day.start), dayStart: day.start, calendar: calendar)
            let end = TimelineLayout.yOffset(for: min(timer.endDate, day.end), dayStart: day.start, calendar: calendar)
            let rail = CGRect(x: column.maxX - 7, y: y, width: 5, height: max(3, end - y))
            MarginTheme.pomodoroGreen.setFill()
            NSBezierPath(roundedRect: rail, xRadius: 2.5, yRadius: 2.5).fill()
        }
    }

    private func drawCurrentTimeLine(now: Date, y: CGFloat, x: CGFloat, colWidth: CGFloat) {
        MarginTheme.currentTimeRed.setFill()
        let lineHeight = 1.5 + 2 * timeLineHighlight
        NSRect(x: x, y: y - lineHeight / 2, width: colWidth, height: lineHeight).fill()
        NSBezierPath(ovalIn: NSRect(x: x - 3.5, y: y - 3.5, width: 7, height: 7)).fill()

        let time = timeFormatter.string(from: now)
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

    private func drawDragTime(_ item: WorkspaceCalendarItem, isDark: Bool) {
        guard let key = renderOrder.first(where: { renderedItems[$0]?.id == item.id }),
              let frame = displayedFrames[key] else { return }
        let date = dateFormatter.string(from: item.startDate)
        let range = WorkspaceViewModel.formattedTimeRange(start: item.startDate, end: item.endDate, calendar: calendar)
        let duration = WorkspaceViewModel.formattedDuration(item.endDate.timeIntervalSince(item.startDate))
        let label = "\(date)   \(range) · \(duration)" as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: MarginTheme.primaryText(isDark: isDark)
        ]
        let size = label.size(withAttributes: attributes)
        let x = max(TimelineLayout.rulerWidth + 4, min(frame.minX, bounds.width - size.width - 20))
        let y = frame.minY < visibleRect.minY + 28 ? frame.minY + 6 : frame.minY - 26
        let rect = CGRect(x: x, y: y, width: size.width + 16, height: size.height + 8)
        MarginTheme.canvasBackground(isDark: isDark).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
        label.draw(at: NSPoint(x: x + 8, y: y + 4), withAttributes: attributes)
    }

    private func settle(_ ids: Set<String>) {
        settling = ids
        lift = 1
        motionRunner.run("settle", timing: MarginMotion.drop, update: { [weak self] t in
            guard let self else { return }
            lift = 1 - t
            for (key, item) in renderedItems where ids.contains(item.id) {
                if let rect = displayedFrames[key] { setNeedsDisplay(rect.insetBy(dx: -Self.drawingOutset, dy: -Self.drawingOutset)) }
            }
        }, completion: { [weak self] in self?.settling.removeAll() })
    }

    private func drawItems(isDark: Bool, dirtyRect: CGRect) {
        let previews = Set(dropPlan.map(\.id))
        for id in renderOrder {
            guard let item = renderedItems[id], let rect = displayedFrames[id] else { continue }
            let alpha = (displayedAlpha[id] ?? 1) * contentAlpha * min(1, rect.width / 16)
            guard alpha > 0.01, rect.insetBy(dx: -Self.drawingOutset, dy: -Self.drawingOutset).intersects(dirtyRect) else { continue }
            NSGraphicsContext.current?.cgContext.saveGState()
            NSGraphicsContext.current?.cgContext.setAlpha(alpha)
            defer { NSGraphicsContext.current?.cgContext.restoreGState() }
            let rawAccent: NSColor
            if item.isFocusSession {
                rawAccent = MarginTheme.pomodoroGreen
            } else {
                rawAccent = listColors[item.listId] ?? NSColor.systemBlue
            }
            let accent = MarginTheme.readableAccent(rawAccent, isDark: isDark)
            let isPreview: Bool
            if case .timeBlock(let block) = item {
                isPreview = previews.contains(block.id)
            } else {
                isPreview = false
            }
            var selected = selectionStrength[item.id] ?? 0
            if case .timeBlock(let block) = item {
                selected = max(selected, linkedStrength[block.taskId] ?? 0)
            }
            if item.isActiveFocus {
                selected = max(selected, 1.0)
            }
            let isHovered = item.id == hoveredItemId

            let cardPath = NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5)
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            let elevation: CGFloat = isPreview || item.id == dragPreview?.id ? 1 : (settling.contains(item.id) ? lift : 0)
            if elevation > 0 && !MarginMotion.reduceMotionEnabled {
                NSGraphicsContext.saveGraphicsState()
                let shadow = NSShadow()
                shadow.shadowBlurRadius = 5 * elevation
                shadow.shadowOffset = NSSize(width: 0, height: -2 * elevation)
                shadow.shadowColor = NSColor.black.withAlphaComponent(0.16 * elevation)
                shadow.set()
                MarginTheme.blockFill(accent: accent, isDark: isDark).setFill()
                cardPath.fill()
                NSGraphicsContext.restoreGraphicsState()
            }
            // Sidebar-style highlight: a soft accent halo that fades with the selection animator.
            if selected > 0 {
                NSGraphicsContext.saveGraphicsState()
                let glow = NSShadow()
                glow.shadowColor = accent.withAlphaComponent(0.85 * selected)
                glow.shadowBlurRadius = 7
                glow.shadowOffset = .zero
                glow.set()
                accent.withAlphaComponent(selected).setStroke()
                cardPath.lineWidth = 3
                cardPath.stroke()
                NSGraphicsContext.restoreGraphicsState()
            }

            cardPath.addClip()
            MarginTheme.blockFill(accent: accent, isDark: isDark, isHovered: isHovered).setFill()
            cardPath.fill()

            if isPreview || item.id == dragPreview?.id {
                accent.setStroke()
                cardPath.lineWidth = 2
                cardPath.setLineDash([4, 3], count: 2, phase: 0)
                cardPath.stroke()
            } else if selected > 0 {
                accent.withAlphaComponent(selected).setStroke()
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
            let isCompactTwoLine = rect.height >= 28 && rect.height < 40
            let isSingleLine = rect.height < 28
            let titleFontSize: CGFloat = rect.height >= 34 ? (rect.height >= 40 ? 12 : 11.5) : 10.5
            var titleAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: titleFontSize, weight: .semibold),
                .foregroundColor: titleColor
            ]
            if item.isCompleted {
                titleAttrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            }

            let timeFontSize: CGFloat = rect.height >= 40 ? 10.5 : (rect.height >= 34 ? 10 : 9.5)
            let timeAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: timeFontSize, weight: .regular),
                .foregroundColor: MarginTheme.secondaryText(isDark: isDark)
            ]

            let titleText = item.title as NSString
            let noteY: CGFloat
            if !isSingleLine {
                let titleTop = rect.minY + (rect.height >= 40 ? 5 : (rect.height >= 34 ? 3 : 1))
                let titleHeight: CGFloat = rect.height >= 40 ? 16 : (rect.height >= 34 ? 15 : 13)
                let availableWidth = max(12, rect.maxX - textLeading - 6)
                let titleRect = NSRect(x: textLeading, y: titleTop, width: availableWidth, height: titleHeight)
                titleText.draw(with: titleRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: titleAttrs)

                let timeTop = isCompactTwoLine ? titleTop + titleHeight : rect.minY + 22
                let timeRect = NSRect(x: rect.minX + 9, y: timeTop, width: max(0, rect.width - 13), height: isCompactTwoLine ? 12 : 14)
                if let timeLabel = bestTimeLabel(for: item, maxWidth: timeRect.width, attributes: timeAttrs) {
                    (timeLabel.text as NSString).draw(with: timeRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: timeAttrs)
                }
                noteY = rect.height >= 40 ? rect.minY + 37 : rect.maxY
            } else {
                let lineHeight = min(15, max(11, rect.height - 2))
                let lineY = rect.minY + max(1, (rect.height - lineHeight) / 2)
                let rightEdge = rect.maxX - 5
                let lineWidth = max(12, rightEdge - textLeading)
                if lineWidth >= 28, let timeLabel = bestTimeLabel(for: item, maxWidth: lineWidth - 15, attributes: timeAttrs) {
                    let titleWidth = max(12, lineWidth - timeLabel.width - 4)
                    let titleRect = NSRect(x: textLeading, y: lineY, width: titleWidth, height: lineHeight)
                    titleText.draw(with: titleRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: titleAttrs)

                    let timeY = lineY + max(0, (lineHeight - 12) / 2)
                    let timeRect = NSRect(x: rightEdge - timeLabel.width, y: timeY, width: timeLabel.width, height: 12)
                    (timeLabel.text as NSString).draw(with: timeRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: timeAttrs)
                } else if item.isFocusSession, let timeLabel = bestTimeLabel(for: item, maxWidth: lineWidth, attributes: timeAttrs) {
                    let timeY = lineY + max(0, (lineHeight - 12) / 2)
                    let timeRect = NSRect(x: textLeading, y: timeY, width: lineWidth, height: 12)
                    (timeLabel.text as NSString).draw(with: timeRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: timeAttrs)
                } else {
                    let titleRect = NSRect(x: textLeading, y: lineY, width: lineWidth, height: lineHeight)
                    titleText.draw(with: titleRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: titleAttrs)
                }
                noteY = rect.maxY
            }
            var noteRect = NSRect(x: rect.minX + 9, y: noteY, width: max(0, rect.width - 15),
                                  height: max(0, rect.maxY - noteY - 4))
            let notes = item.notes?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if noteRect.height >= 16, let owner = NoteOwner(item), let images = noteImages[owner], !images.isEmpty {
                let imageWidth = notes.isEmpty ? noteRect.width : noteRect.width * 0.48
                let count = min(images.count, max(1, Int(imageWidth / 52)))
                let slot = (imageWidth - CGFloat(count - 1) * 4) / CGFloat(count)
                for image in images.prefix(count) where slot >= 16 && image.size.width > 0 && image.size.height > 0 {
                    let scale = min(slot / image.size.width, min(120, noteRect.height) / image.size.height)
                    let box = NSRect(x: noteRect.minX, y: noteRect.minY,
                                     width: image.size.width * scale, height: image.size.height * scale)
                    NSGraphicsContext.saveGraphicsState()
                    NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3).addClip()
                    image.draw(in: box, from: .zero, operation: .sourceOver, fraction: 1,
                               respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
                    NSGraphicsContext.restoreGraphicsState()
                    noteRect.origin.x += box.width + 5
                    noteRect.size.width -= box.width + 5
                }
            }
            if !notes.isEmpty, noteRect.width > 0, noteRect.height > 0 {
                let noteAttrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 10),
                    .foregroundColor: MarginTheme.secondaryText(isDark: isDark)
                ]
                (notes as NSString).draw(with: noteRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: noteAttrs)
            }
        }
    }

    private func bestTimeLabel(
        for item: WorkspaceCalendarItem,
        maxWidth: CGFloat,
        attributes: [NSAttributedString.Key: Any]
    ) -> (text: String, width: CGFloat)? {
        guard maxWidth > 0 else { return nil }
        let timeRange = WorkspaceViewModel.formattedTimeRange(start: item.startDate, end: item.endDate, calendar: calendar)
        let startText = String(timeRange.prefix(5))
        let candidates: [String]
        if item.isFocusSession {
            let durationText = WorkspaceViewModel.formattedDuration(item.endDate.timeIntervalSince(item.startDate))
            candidates = [
                "\(timeRange) · \(durationText)",
                timeRange,
                "\(startText) · \(durationText)",
                startText,
                durationText
            ]
        } else {
            candidates = [timeRange, startText]
        }
        for candidate in candidates {
            let width = ceil((candidate as NSString).size(withAttributes: attributes).width)
            if width <= maxWidth {
                return (candidate, width)
            }
        }
        return nil
    }

    private func drawPreview(_ preview: DragPreview, isDark: Bool, hourHeight: CGFloat, columnFrames: [CGRect]) {
        guard preview.dayIndex >= 0, preview.dayIndex < days.count,
              columnFrames.indices.contains(preview.dayIndex) else { return }
        let dayStart = calendar.startOfDay(for: days[preview.dayIndex])
        let topY = TimelineLayout.yOffset(for: preview.startDate, dayStart: dayStart, hourHeight: hourHeight, calendar: calendar)
        let bottomY = max(topY + 22, TimelineLayout.yOffset(for: preview.endDate, dayStart: dayStart, hourHeight: hourHeight, calendar: calendar))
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
            forX: x - contentOffsetX,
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
                  destination[id] != nil, (displayedAlpha[id] ?? 0) > 0.01,
                  point.x >= TimelineLayout.rulerWidth,
                  let frame = displayedFrames[id]?.offsetBy(dx: contentOffsetX, dy: 0),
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
                if $0.item.isFocusSession {
                    let duration = WorkspaceViewModel.formattedDuration($0.item.endDate.timeIntervalSince($0.item.startDate))
                    return "\($0.item.title) · \(range) · \(duration)"
                }
                return $0.item.title + " · " + range + ($0.item.isTimeBlock ? "\n" + Strings.Workspace.dayCopy : "")
            }
            needsDisplay = true
        }

        if let hit {
            if hit.item.isFocusSession {
                NSCursor.pointingHand.set()
            } else if abs(pt.y - hit.frame.minY) <= 5 || abs(pt.y - hit.frame.maxY) <= 5 {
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
        window?.makeFirstResponder(self)

        if let hit = hitTestItem(at: pt) {
            onSelectItem?(hit.item)

            if showsCompletion(hit), completionHitRect(for: hit.frame).insetBy(dx: -3, dy: -3).contains(pt) {
                onToggleCompletion?(hit.item)
                return
            }

            if hit.item.isFocusSession {
                if event.clickCount == 2 && !hit.item.isActiveFocus {
                    onInspectItem?(hit.item, hit.frame)
                }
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
                duration: max(300, hit.item.endDate.timeIntervalSince(hit.item.startDate)),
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
        case .focusSession:
            break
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
            let maxStartMinutes = max(0, 24 * 60 - Int(duration / 60))
            let snappedStart = max(0, min(maxStartMinutes, WorkspaceViewModel.snapMinutes(rawStart, interval: snapInterval)))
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
            // Resolve the target column from the drag point so an overnight
            // card can be resized on the day where its bottom edge appears.
            guard let dayIdx = dayIndex(forX: pt.x) else { return }
            let newEndMinutes = TimelineLayout.snappedMinutes(forY: pt.y, snap: snapInterval)
            let dayEnd = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: days[dayIdx])) ?? days[dayIdx].addingTimeInterval(86400)
            let candidateEnd = newEndMinutes >= 24 * 60
                ? dayEnd
                : TimelineLayout.date(day: days[dayIdx], minutes: max(snapInterval.minutes, newEndMinutes), calendar: calendar)
            let clampedEnd = max(candidateEnd, item.startDate.addingTimeInterval(300))
            previewChange(item, start: item.startDate, end: clampedEnd)

        case .selectRange(let dayIndex, let anchorMinutes):
            let currentMinutes = TimelineLayout.snappedMinutes(forY: pt.y, snap: snapInterval)
            let startMinutes = min(anchorMinutes, currentMinutes)
            let endMinutes = max(startMinutes + max(30, snapInterval.minutes), max(anchorMinutes, currentMinutes))
            guard days.indices.contains(dayIndex) else { return }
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

    override func cancelOperation(_ sender: Any?) {
        gesture = .none
        copyPreviewId = nil
        selectionPreview = nil
        dragPreview = nil
        dropPlan = []
        cancelEdgeTurnTimer()
        NSCursor.arrow.set()
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let preview = dragPreview
        let selection = selectionPreview
        let currentGesture = gesture
        copyPreviewId = nil
        NSCursor.arrow.set()

        gesture = .none
        defer { dragPreview = nil }
        selectionPreview = nil
        needsDisplay = true

        switch currentGesture {
        case .move(let item, _, _, _), .resizeTop(let item), .resizeBottom(let item):
            if let preview {
                if case .move = currentGesture, case .timeBlock(let block) = preview,
                   event.modifierFlags.contains(.option) {
                    guard block.startDate != item.startDate,
                          dayIndex(forX: convert(event.locationInWindow, from: nil).x) != nil else { return }
                    dragPreview = nil
                    if !commitDrop([block]) { NSSound.beep() }
                } else {
                    settle([item.id])
                    onMoveOrResizeItem?(item, preview.startDate, preview.endDate)
                }
            }
        case .selectRange:
            if let selection, days.indices.contains(selection.dayIndex) {
                let dayStart = calendar.startOfDay(for: days[selection.dayIndex])
                let frames = TimelineLayout.dayColumnFrames(
                    canvasWidth: bounds.width,
                    weights: columnWeights.isEmpty ? Array(repeating: 1, count: days.count) : columnWeights
                )
                let column = frames.indices.contains(selection.dayIndex)
                    ? frames[selection.dayIndex]
                    : CGRect(x: TimelineLayout.rulerWidth, y: 0, width: 80, height: 0)
                let topY = TimelineLayout.yOffset(for: selection.startDate, dayStart: dayStart, calendar: calendar)
                let bottomY = TimelineLayout.yOffset(for: selection.endDate, dayStart: dayStart, calendar: calendar)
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
        return commitDrop(plan)
    }

    private func commitDrop(_ plan: [WorkspaceTimeBlockItem]) -> Bool {
        guard let created = onScheduleTasks?(plan), created.count == plan.count else { return false }
        // Match storage-assigned IDs to the exact preview lanes, even if the
        // provider publishes its updates on a later run loop turn.
        for (preview, block) in zip(plan, created) {
            let source = WorkspaceCalendarItem.timeBlock(preview).id
            let saved = WorkspaceCalendarItem.timeBlock(block)
            for key in renderOrder where renderedItems[key]?.id == source {
                guard let index = displayedDayIndex[key], days.indices.contains(index),
                      let frame = displayedFrames[key] else { continue }
                let destinationKey = "\(saved.id)@\(days[index].timeIntervalSinceReferenceDate)"
                displayedFrames[destinationKey] = frame
                displayedAlpha[destinationKey] = 1
                displayedDayIndex[destinationKey] = index
                renderedItems[destinationKey] = saved
                displayedFrames[key] = nil
                displayedAlpha[key] = nil
                displayedDayIndex[key] = nil
                renderedItems[key] = nil
                if !renderOrder.contains(destinationKey) { renderOrder.append(destinationKey) }
            }
        }
        renderOrder.removeAll { renderedItems[$0] == nil }
        motionRunner.cancel(reflowKey)
        destination.removeAll()
        relayout()
        settle(Set(created.map { WorkspaceCalendarItem.timeBlock($0).id }))
        return true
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
            let timer = Timer(timeInterval: 0.6, repeats: false) { [weak self] _ in
                guard let self, pendingEdgeDirection != 0 else { return }
                onCrossPeriodEdge?(pendingEdgeDirection)
                pendingEdgeDirection = 0
            }
            RunLoop.main.add(timer, forMode: .common)
            edgeTurnTimer = timer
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
