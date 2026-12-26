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
    var dropPlan: [WorkspaceTimeBlockItem] = [] {
        didSet {
            if oldValue != dropPlan { relayout(immediate: !dropPlan.isEmpty) }
        }
    }
    var onMoveOrResizeItem: ((WorkspaceCalendarItem, Date, Date) -> Void)?
    var onUnscheduleTimeBlock: ((UUID) -> Void)?
    var onToggleCompletion: ((WorkspaceCalendarItem) -> Bool?)?
    var onSelectItem: ((WorkspaceCalendarItem?) -> Void)?
    var onInspectItem: ((WorkspaceCalendarItem, NSRect) -> Void)?
    var onCreateRange: ((Date, Date, NSRect) -> Void)?
    var onCrossPeriodEdge: ((Int) -> Void)?
    var onDocumentHeightChange: ((CGFloat) -> Void)?
    private(set) var documentHeight = TimelineLayout.totalHeight

    var days: [Date] = []
    private var items: [WorkspaceCalendarItem] = []
    // Invalidate both the old and new selection shadows on every reflow frame.
    static let drawingOutset: CGFloat = 14

    enum NoteOwner: Hashable {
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
    var noteImages: [NoteOwner: [NSImage]] = [:]
    private final class ThumbnailRequest: Sendable {
        let files: [NoteFile]

        init(files: [NoteFile]) { self.files = files }
    }

    private var thumbnailRequests: [NoteOwner: ThumbnailRequest] = [:]
    private var asyncLoadOwners = Set<NoteOwner>()
    private var asyncNoteLoadGeneration: UInt64 = 0
    private let noteImageQueue = DispatchQueue(label: "margin.timeline.thumbnails", qos: .utility)

    func clearNoteImages() {
        asyncNoteLoadGeneration &+= 1
        asyncLoadOwners.removeAll()
        thumbnailRequests.removeAll()
        noteImages.removeAll()
    }

    func prepareNoteImages(for items: [WorkspaceCalendarItem], dates: [Date], calendar: Calendar,
                           load: (WorkspaceCalendarItem) -> [NoteFile]?) {
        guard let start = dates.first, let last = dates.last,
              let end = calendar.dateInterval(of: .day, for: last)?.end else {
            clearNoteImages()
            return
        }
        var owners = Set<NoteOwner>()
        for item in items where !item.isAllDay && item.endDate > start && item.startDate < end {
            guard let owner = NoteOwner(item), owners.insert(owner).inserted, noteImages[owner] == nil,
                  let files = load(item) else { continue }
            updateNoteImages(files, for: item)
        }
        thumbnailRequests = thumbnailRequests.filter { owners.contains($0.key) }
        noteImages = noteImages.filter { owners.contains($0.key) }
    }

    func updateNoteImages(_ files: [NoteFile], for item: WorkspaceCalendarItem) {
        guard let owner = NoteOwner(item) else { return }
        thumbnailRequests[owner] = nil
        if noteImages[owner]?.isEmpty == false { invalidatePreviews(for: owner) }
        noteImages[owner] = []
        guard !files.isEmpty else { return }

        // Clipboard images often share their name, size and image header.
        // Reuse only the current owner's previews. Dropping a request frees
        // queued file data and makes any in-flight result ineligible.
        let request = ThumbnailRequest(files: files)
        thumbnailRequests[owner] = request
        noteImageQueue.async { [weak self, weak request] in
            guard let request else { return }
            var images: [NSImage] = []
            for file in request.files {
                if let image = file.preview(maxPixels: 360) { images.append(image) }
                if images.count == 3 { break }
            }
            DispatchQueue.main.async { [weak self, weak request, images] in
                guard let self, let request, self.thumbnailRequests[owner] === request else { return }
                self.thumbnailRequests[owner] = nil
                self.noteImages[owner] = images
                if !images.isEmpty { self.invalidatePreviews(for: owner) }
            }
        }
    }

    private func invalidatePreviews(for owner: NoteOwner) {
        for (key, item) in renderedItems where NoteOwner(item) == owner {
            if hoverCardActiveKey == key { clearHoverCardTilt() }
            invalidateCard(key)
        }
    }

    func configure(days: [Date], items: [WorkspaceCalendarItem], calendar: Calendar, weights: [CGFloat]) {
        let geometryChanged = self.days != days || self.calendar != calendar || columnWeights != weights
        guard geometryChanged || self.items != items else { return }
        if self.days != days || self.calendar != calendar {
            cachedDayIntervals = days.map { calendar.dateInterval(of: .day, for: $0) }
        }
        self.days = days
        self.items = items
        self.calendar = calendar
        columnWeights = weights
        relayout(immediate: geometryChanged)
        syncCurrentTimeTimer()
    }

    /// Async counterpart of `prepareNoteImages` for live UI navigation: fetches attachment
    /// existence/BLOBs and generates thumbnails completely off the main thread.
    func prepareNoteImagesAsync(
        for items: [WorkspaceCalendarItem],
        dates: [Date],
        calendar: Calendar,
        load: @escaping (WorkspaceCalendarItem) -> [NoteFile]?
    ) {
        guard let start = dates.first, let last = dates.last,
              let end = calendar.dateInterval(of: .day, for: last)?.end else {
            clearNoteImages()
            return
        }
        var owners = Set<NoteOwner>()
        var toLoad: [(owner: NoteOwner, item: WorkspaceCalendarItem)] = []
        for item in items where !item.isAllDay && item.endDate > start && item.startDate < end {
            guard let owner = NoteOwner(item), owners.insert(owner).inserted else { continue }
            if noteImages[owner] == nil && asyncLoadOwners.insert(owner).inserted {
                toLoad.append((owner, item))
            }
        }
        thumbnailRequests = thumbnailRequests.filter { owners.contains($0.key) }
        asyncLoadOwners = asyncLoadOwners.intersection(owners)
        // Retain recently visible thumbnails up to a small bound so Month <-> Week
        // or Prev <-> Next browsing stays instant without unbounded memory growth.
        if noteImages.count > 48 {
            noteImages = noteImages.filter { owners.contains($0.key) }
        }
        guard !toLoad.isEmpty else { return }
        let generation = asyncNoteLoadGeneration
        noteImageQueue.async { [weak self] in
            var loaded: [(owner: NoteOwner, images: [NSImage]?)] = []
            loaded.reserveCapacity(toLoad.count)
            for entry in toLoad {
                guard let files = load(entry.item) else {
                    loaded.append((entry.owner, nil))
                    continue
                }
                var images: [NSImage] = []
                for file in files {
                    if let image = file.preview(maxPixels: 360) { images.append(image) }
                    if images.count == 3 { break }
                }
                loaded.append((entry.owner, images))
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.asyncNoteLoadGeneration == generation else { return }
                for entry in loaded {
                    self.asyncLoadOwners.remove(entry.owner)
                    guard let images = entry.images else { continue }
                    if self.thumbnailRequests[entry.owner] == nil {
                        self.noteImages[entry.owner] = images
                        if !images.isEmpty {
                            self.invalidatePreviews(for: entry.owner)
                        }
                    }
                }
            }
        }
    }

    /// Paint the committed check and strike-through on every visible day of
    /// this block. Its times and lanes haven't changed, so no reflow is needed.
    func displayCompletion(_ done: Bool, for blockID: UUID) {
        guard let index = items.firstIndex(where: { $0.isTimeBlock && $0.rawUUID == blockID }),
              case .timeBlock(var block) = items[index] else { return }
        block.isCompleted = done
        let item = WorkspaceCalendarItem.timeBlock(block)
        items[index] = item
        for key in renderOrder {
            guard case .timeBlock(let rendered) = renderedItems[key], rendered.id == blockID else { continue }
            renderedItems[key] = item
            invalidateCard(key)
        }
    }

    func invalidateCard(_ key: String) {
        guard let frame = displayedFrames[key] else { return }
        setNeedsDisplay(frame.offsetBy(dx: contentOffsetX, dy: 0)
            .insetBy(dx: -Self.drawingOutset, dy: -Self.drawingOutset))
    }

    func invalidateCards(forItemId id: String?) {
        guard let id else { return }
        for (key, item) in renderedItems where item.id == id {
            invalidateCard(key)
        }
    }

    func cachedDayInterval(at dayIndex: Int) -> DateInterval? {
        if cachedDayIntervals.indices.contains(dayIndex) {
            return cachedDayIntervals[dayIndex]
        }
        guard days.indices.contains(dayIndex) else { return nil }
        return calendar.dateInterval(of: .day, for: days[dayIndex])
    }

    func resolvedReadableAccent(for rawColor: NSColor, listId: UUID?, isFocus: Bool, isDark: Bool) -> NSColor {
        let key = AccentCacheKey(listId: listId, isFocus: isFocus, isDark: isDark)
        if let cached = readableAccentCache[key] {
            return cached
        }
        let resolved = MarginTheme.readableAccent(rawColor, isDark: isDark)
        if readableAccentCache.count >= 64 {
            readableAccentCache.removeAll(keepingCapacity: true)
        }
        readableAccentCache[key] = resolved
        return resolved
    }

    func invalidateSelectionPreviewRect(_ preview: DragPreview?) {
        guard let preview, days.indices.contains(preview.dayIndex) else { return }
        let columnFrames = TimelineLayout.dayColumnFrames(
            canvasWidth: bounds.width,
            weights: columnWeights.isEmpty ? Array(repeating: 1, count: days.count) : columnWeights
        )
        guard columnFrames.indices.contains(preview.dayIndex) else { return }
        let dayStart = cachedDayInterval(at: preview.dayIndex)?.start ?? calendar.startOfDay(for: days[preview.dayIndex])
        let hourHeight = TimelineLayout.defaultHourHeight
        let topY = TimelineLayout.yOffset(for: preview.startDate, dayStart: dayStart, hourHeight: hourHeight, calendar: calendar)
        let bottomY = max(topY + 22, TimelineLayout.yOffset(for: preview.endDate, dayStart: dayStart, hourHeight: hourHeight, calendar: calendar))
        let column = columnFrames[preview.dayIndex]
        let rect = NSRect(x: column.minX, y: topY - 4, width: column.width, height: bottomY - topY + 12)
        setNeedsDisplay(rect.insetBy(dx: -8, dy: -8))
    }

    /// Per-day width weights. All 1s is an ordinary week; weekend entries go
    /// to 0 during the 7D → 5D reflow. The header uses the same weights.
    private(set) var columnWeights: [CGFloat] = []
    var isMorphing = false
    private var placements: [(String, TimelinePositionedItem)] = []

    // Clustering depends on time, not width. During a morph only project the
    // cached lane assignments onto the same columns used by the header.
    func interpolateColumns(_ weights: [CGFloat]) {
        clearHoverCardTilt()
        columnWeights = weights
        let columns = TimelineLayout.dayColumnFrames(canvasWidth: bounds.width, weights: weights)
        for (key, entry) in placements where columns.indices.contains(entry.dayIndex) {
            let frame = TimelineLayout.projectedFrame(for: entry, in: columns[entry.dayIndex])
            destination[key] = frame
            displayedFrames[key] = frame
        }
        needsDisplay = true
    }

    func finishColumnTransition(days: [Date], weights: [CGFloat]) {
        configure(days: days, items: items, calendar: calendar, weights: weights)
    }

    var listColors: [UUID: NSColor] = [:] {
        didSet {
            guard oldValue != listColors else { return }
            readableAccentCache.removeAll(keepingCapacity: true)
            clearHoverCardTilt()
            needsDisplay = true
        }
    }

    func hasVisibleSelection(id: String) -> Bool {
        guard selectedItemId == id, case .none = gesture else { return false }
        return renderOrder.contains { key in
            guard renderedItems[key]?.id == id, destination[key] != nil,
                  (displayedAlpha[key] ?? 0) > 0.01,
                  let frame = displayedFrames[key] else { return false }
            return frame.offsetBy(dx: contentOffsetX, dy: 0).intersects(visibleRect)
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
            clearHoverCardTilt()
            let start = linkedStrength
            let target = linkedTaskID
            motionRunner.run("task.selection", timing: MarginMotion.selection, update: { [weak self] t in
                guard let self else { return }
                linkedStrength = start.mapValues { $0 * (1 - t) }.filter { $0.value > 0 }
                if let target { linkedStrength[target] = MarginMotion.lerp(start[target] ?? 0, 1, t) }
                for (key, item) in renderedItems {
                    guard case .timeBlock(let block) = item,
                          start[block.taskId] != nil || block.taskId == target else { continue }
                    invalidateCard(key)
                }
            })
        }
    }
    var linkedStrength: [UUID: CGFloat] = [:]

    /// Paint-only resize affordance: never intercepts the timeline's drag.
    var guideResizeItemID: String? {
        didSet { if oldValue != guideResizeItemID { clearHoverCardTilt(); needsDisplay = true } }
    }

    var selectedItemId: String? {
        didSet {
            guard selectedItemId != oldValue else { return }
            clearHoverCardTilt()
            let start = selectionStrength
            let selected = selectedItemId
            motionRunner.run("selection", timing: MarginMotion.selection, update: { [weak self] t in
                guard let self else { return }
                selectionStrength = start.mapValues { $0 * (1 - t) }.filter { $0.value > 0 }
                if let selected {
                    selectionStrength[selected] = MarginMotion.lerp(start[selected] ?? 0, 1, t)
                }
                for (key, item) in renderedItems where start[item.id] != nil || item.id == selected {
                    invalidateCard(key)
                }
            })
        }
    }

    var snapInterval: WorkspaceSnapInterval = .fifteenMinutes

    /// Transient horizontal offset and alpha used by date navigation.
    var contentOffsetX: CGFloat = 0 {
        didSet { if oldValue != contentOffsetX { clearHoverCardTilt(); needsDisplay = true } }
    }
    var contentAlpha: CGFloat = 1 {
        didSet { if oldValue != contentAlpha { clearHoverCardTilt(); needsDisplay = true } }
    }
    var settling: Set<String> = []
    var lift: CGFloat = 0
    var timeLineHighlight: CGFloat = 0

    var workspaceAppearance: WorkspaceAppearance = .glass {
        didSet { clearHoverCardTilt(); needsDisplay = true }
    }
    var calendar: Calendar = .current {
        didSet {
            guard oldValue != calendar else { return }
            rangeFormatter = DateFormatter(format: "HH:mm", calendar: calendar)
            timeFormatter.calendar = calendar
            timeFormatter.timeZone = calendar.timeZone
            dateFormatter.calendar = calendar
            dateFormatter.timeZone = calendar.timeZone
        }
    }
    private lazy var rangeFormatter = DateFormatter(format: "HH:mm", calendar: calendar)

    func timeRange(start: Date, end: Date) -> String {
        "\(rangeFormatter.string(from: start)) - \(rangeFormatter.string(from: end))"
    }

    let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()
    let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM.dd"
        return formatter
    }()
    var nowProvider: () -> Date = { Date() }

    var destination: [String: CGRect] = [:]
    var selectionStrength: [String: CGFloat] = [:]

    func segmentKey(_ entry: TimelinePositionedItem) -> String {
        // A single overnight appointment can occupy more than one column.
        "\(entry.item.id)@\(days[entry.dayIndex].timeIntervalSinceReferenceDate)"
    }

    // Geometry actually presented on screen. Drawn frames and hit-testing both
    // read these, so an in-flight reflow never desynchronizes them.
    var renderedItems: [String: WorkspaceCalendarItem] = [:]
    var renderOrder: [String] = []
    var displayedFrames: [String: CGRect] = [:]
    var displayedAlpha: [String: CGFloat] = [:]
    var displayedDayIndex: [String: Int] = [:]
    let motionRunner = MotionRunner()
    let reflowKey = "timeline.reflow"

    weak var sidebarDropTarget: NSView?
    let sidebarPreview = CalendarSnapshot()
    var sidebarDragID: String? {
        didSet { if oldValue != sidebarDragID { needsDisplay = true } }
    }
    private struct AccentCacheKey: Hashable {
        let listId: UUID?
        let isFocus: Bool
        let isDark: Bool
    }

    private var cachedDayIntervals: [DateInterval?] = []
    private var readableAccentCache: [AccentCacheKey: NSColor] = [:]
    private var lastBoundsWidth: CGFloat = 0
    var activeCursor: NSCursor?
    var hoveredItemId: String?
    var hoverCardLayer: CALayer?
    var hoverSpotlightLayer: CAGradientLayer?
    var hoverCardActiveKey: String?
    var hoverCardRect: CGRect = .zero
    var hoverCardIsResetting = false
    var hoverCardIsDark = false
    var hoverCardGeneration = 0
    var hoverCardEnterEnd: CFTimeInterval = 0
    var cachedDragTasks: [WorkspaceTaskItem] = []
    var cachedDragPasteboardChangeCount: Int = -1
    var dragPreview: WorkspaceCalendarItem? {
        didSet {
            if oldValue != dragPreview { relayout(immediate: sidebarDragID != nil) }
        }
    }
    var selectionPreview: DragPreview?

    enum GestureMode {
        case none
        case move(item: WorkspaceCalendarItem, grabbedDay: DateInterval, startPoint: NSPoint)
        case resizeTop(item: WorkspaceCalendarItem)
        case resizeBottom(item: WorkspaceCalendarItem)
        case selectRange(dayIndex: Int, anchorMinutes: Int)
    }

    var gesture: GestureMode = .none
    var copyPreviewId: UUID?
    var edgeTurnTimer: Timer?
    var pendingEdgeDirection: Int = 0
    private var currentTimeRefreshTimer: Timer?
    private var lastCurrentTimeDay: Date?
    private var lastCurrentTimeLineY: CGFloat?
    private var windowVisibilityObservers: [NSObjectProtocol] = []

    var isCurrentTimeTimerActive: Bool { currentTimeRefreshTimer != nil }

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
        stopCurrentTimeTimer()
        removeWindowVisibilityObservers()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        removeWindowVisibilityObservers()
        if let window {
            installWindowVisibilityObservers(for: window)
        }
        syncCurrentTimeTimer(refreshIfStarting: true)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            clearHoverCardTilt()
            if sidebarDragID != nil { cancelOperation(nil) }
            stopCurrentTimeTimer()
            removeWindowVisibilityObservers()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        clearHoverCardTilt()
    }

    override func viewDidHide() {
        clearHoverCardTilt()
        if sidebarDragID != nil { cancelOperation(nil) }
        super.viewDidHide()
        stopCurrentTimeTimer()
        motionRunner.cancelAll()
        settling.removeAll()
        selectionStrength = selectedItemId.map { [$0: 1] } ?? [:]
        linkedStrength = linkedTaskID.map { [$0: 1] } ?? [:]
        timeLineHighlight = 0
        relayout(immediate: true)
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        lastCurrentTimeLineY = nil
        syncCurrentTimeTimer()
        needsDisplay = true
    }

    private var shouldRunCurrentTimeTimer: Bool {
        guard let window,
              window.isVisible,
              !window.isMiniaturized,
              window.occlusionState.contains(.visible),
              !isHiddenOrHasHiddenAncestor else {
            return false
        }
        let now = nowProvider()
        if days.contains(where: { calendar.isDate($0, inSameDayAs: now) }) {
            return true
        }
        return items.contains(where: \.isActiveFocus) || renderedItems.values.contains(where: \.isActiveFocus)
    }

    private func installWindowVisibilityObservers(for window: NSWindow) {
        let nc = NotificationCenter.default
        let names: [Notification.Name] = [
            NSWindow.didChangeOcclusionStateNotification,
            NSWindow.willCloseNotification,
            NSWindow.didMiniaturizeNotification,
            NSWindow.didDeminiaturizeNotification,
            NSWindow.didBecomeKeyNotification
        ]
        windowVisibilityObservers = names.map { name in
            nc.addObserver(forName: name, object: window, queue: .main) { [weak self] note in
                guard let self else { return }
                if note.name == NSWindow.willCloseNotification || note.name == NSWindow.didMiniaturizeNotification {
                    self.stopCurrentTimeTimer()
                } else {
                    self.syncCurrentTimeTimer(refreshIfStarting: true)
                }
            }
        }
    }

    private func removeWindowVisibilityObservers() {
        guard !windowVisibilityObservers.isEmpty else { return }
        let nc = NotificationCenter.default
        for observer in windowVisibilityObservers {
            nc.removeObserver(observer)
        }
        windowVisibilityObservers.removeAll()
    }

    private func stopCurrentTimeTimer() {
        currentTimeRefreshTimer?.invalidate()
        currentTimeRefreshTimer = nil
    }

    func syncCurrentTimeTimer(refreshIfStarting: Bool = false) {
        guard shouldRunCurrentTimeTimer else {
            stopCurrentTimeTimer()
            return
        }
        let wasStopped = currentTimeRefreshTimer == nil
        if wasStopped {
            scheduleCurrentTimeTimer()
            if refreshIfStarting {
                refreshCurrentTimeIndicator(forceLineRedraw: true)
            }
        }
    }

    private func scheduleCurrentTimeTimer() {
        stopCurrentTimeTimer()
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

    private func refreshCurrentTimeIndicator(forceLineRedraw: Bool = false) {
        guard shouldRunCurrentTimeTimer else {
            stopCurrentTimeTimer()
            return
        }
        let now = nowProvider()
        let todayStart = calendar.startOfDay(for: now)
        if let lastDay = lastCurrentTimeDay, !calendar.isDate(lastDay, inSameDayAs: todayStart) {
            lastCurrentTimeDay = todayStart
            lastCurrentTimeLineY = nil
            needsDisplay = true
            return
        }
        lastCurrentTimeDay = todayStart
        if days.contains(where: { calendar.isDate($0, inSameDayAs: now) }) {
            let nowY = TimelineLayout.yOffset(for: now, dayStart: todayStart, hourHeight: TimelineLayout.defaultHourHeight, calendar: calendar)
            // At 60 pt/h the horizontal red line moves 0.5 pt every 30 s. Redraw the full-width
            // band only when the line advances by >= 0.5 pt; on intermediate seconds repaint only
            // the narrow ruler timestamp (`HH:mm:ss`) so cards and grid lines are untouched.
            let quantizedY = (nowY * 2).rounded() / 2
            let dirtyTarget: NSRect
            if forceLineRedraw || lastCurrentTimeLineY != quantizedY {
                let minY = min(lastCurrentTimeLineY ?? nowY, nowY)
                let maxY = max(lastCurrentTimeLineY ?? nowY, nowY)
                lastCurrentTimeLineY = quantizedY
                dirtyTarget = NSRect(x: 0, y: max(0, minY - 22), width: bounds.width, height: (maxY - minY) + 44)
            } else {
                dirtyTarget = NSRect(x: 0, y: max(0, nowY - 14), width: TimelineLayout.rulerWidth, height: 28)
            }
            let clipped = dirtyTarget.intersection(visibleRect)
            if !clipped.isNull && !clipped.isEmpty {
                setNeedsDisplay(clipped)
            }
        }
        // The live clock is near the actual start; at long durations the
        // moving now-line no longer invalidates that part of its card.
        for (id, item) in renderedItems where item.isActiveFocus {
            if id == hoverCardActiveKey {
                clearHoverCardTilt()
            }
            if let frame = displayedFrames[id] {
                let clipped = frame.offsetBy(dx: contentOffsetX, dy: 0).intersection(visibleRect)
                if !clipped.isNull && !clipped.isEmpty {
                    setNeedsDisplay(clipped)
                }
            }
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = abs(newSize.width - lastBoundsWidth) > 0.01
        super.setFrameSize(newSize)
        lastBoundsWidth = bounds.width
        guard widthChanged else { return }
        if !placements.isEmpty, !isMorphing, dragPreview == nil, dropPlan.isEmpty, selectionPreview == nil {
            // Width changes never alter time clustering; horizontally re-project cached placements in O(N).
            clearHoverCardTilt()
            motionRunner.cancel(reflowKey)
            let weights = columnWeights.isEmpty ? Array(repeating: 1, count: days.count) : columnWeights
            let columns = TimelineLayout.dayColumnFrames(canvasWidth: bounds.width, weights: weights)
            for (key, entry) in placements where columns.indices.contains(entry.dayIndex) {
                let frame = TimelineLayout.projectedFrame(for: entry, in: columns[entry.dayIndex])
                destination[key] = frame
                displayedFrames[key] = frame
            }
            needsDisplay = true
        } else {
            relayout(immediate: true)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        render(in: dirtyRect)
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
        let now = nowProvider()
        let todayStart = calendar.startOfDay(for: now)
        let nowY = TimelineLayout.yOffset(for: now, dayStart: todayStart, hourHeight: TimelineLayout.defaultHourHeight, calendar: calendar)
        let band = NSRect(x: 0, y: max(0, nowY - 22), width: bounds.width, height: 44)
        motionRunner.run("time.flash", timing: MarginMotion.navigation, update: { [weak self] progress in
            guard let self else { return }
            timeLineHighlight = 1 - progress
            setNeedsDisplay(band)
        })
    }

    func relayout() {
        relayout(immediate: false)
    }

    func relayout(immediate: Bool) {
        clearHoverCardTilt()
        var projected = items
        if let dragPreview {
            projected.removeAll { $0.id == dragPreview.id }
            projected.append(dragPreview)
        }
        projected.append(contentsOf: dropPlan.map(WorkspaceCalendarItem.timeBlock))
        let positionedItems = TimelineLayout.layout(
            items: projected,
            days: days,
            canvasWidth: bounds.width,
            calendar: calendar,
            weights: columnWeights.isEmpty ? nil : columnWeights
        )
        let wantedHeight = TimelineLayout.documentHeight(for: positionedItems)
        if wantedHeight != documentHeight {
            documentHeight = wantedHeight
            onDocumentHeightChange?(wantedHeight)
        }

        let entries = positionedItems.map { (segmentKey($0), $0) }
        placements = entries
        let targets = Dictionary(uniqueKeysWithValues: entries.map { ($0.0, $0.1.frame) })
        let currentItems = Dictionary(uniqueKeysWithValues: entries.map { ($0.0, $0.1.item) })
        let indices = Dictionary(uniqueKeysWithValues: entries.map { ($0.0, $0.1.dayIndex) })
        let order = entries.map { $0.0 }
        let unchanged = destination == targets && (motionRunner.isAnimating(reflowKey) || displayedFrames == targets)
        // The live preview and saved fragment have different identities. Do
        // not crossfade both cards into the same tiny region after a pause.
        let oldFocusFrames = destination.filter { renderedItems[$0.key]?.isFocusSession == true }
        let newFocusFrames = targets.filter { currentItems[$0.key]?.isFocusSession == true }
        let focusPlacementChanged = oldFocusFrames != newFocusFrames
        destination = targets

        if immediate || focusPlacementChanged || isMorphing || dragPreview != nil || !dropPlan.isEmpty || selectionPreview != nil ||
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

        var changedContentKeys: [String] = []
        for (key, newItem) in currentItems {
            if renderedItems[key] != newItem {
                changedContentKeys.append(key)
            }
        }
        renderedItems.merge(currentItems) { _, new in new }
        displayedDayIndex.merge(indices) { _, new in new }
        for key in changedContentKeys {
            invalidateCard(key)
        }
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

}
