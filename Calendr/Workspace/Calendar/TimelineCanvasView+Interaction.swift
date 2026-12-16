//
//  TimelineCanvasView+Interaction.swift
//  Calendr
//
//  Mouse gestures, hit testing, and drag/drop handling for the workspace timeline canvas.
//

import AppKit

extension TimelineCanvasView {

    // MARK: - Hit Testing & Mouse Gestures

    private func dayIndex(forX x: CGFloat) -> Int? {
        guard !days.isEmpty, columnWeights.isEmpty || columnWeights.count == days.count else { return nil }
        return TimelineLayout.dayIndex(
            forX: x - contentOffsetX,
            columnFrames: TimelineLayout.dayColumnFrames(
                canvasWidth: bounds.width,
                weights: columnWeights.isEmpty ? Array(repeating: 1, count: days.count) : columnWeights
            )
        )
    }

    func showsCompletion(_ entry: TimelinePositionedItem) -> Bool {
        showsCompletion(item: entry.item, rect: entry.frame)
    }

    func showsCompletion(item: WorkspaceCalendarItem, rect: CGRect) -> Bool {
        item.isTimeBlock && rect.height >= 26 &&
            (rect.width >= 64 || (rect.width >= 44 && item.id == hoveredItemId))
    }

    func completionHitRect(for cardRect: NSRect) -> NSRect {
        NSRect(x: cardRect.minX + 11, y: cardRect.minY + 7, width: 12, height: 12)
    }

    func hitTestItem(at point: NSPoint) -> TimelinePositionedItem? {
        for id in renderOrder.reversed() {
            guard let item = renderedItems[id],
                  destination[id] != nil, (displayedAlpha[id] ?? 0) > 0.01,
                  point.x >= TimelineLayout.rulerWidth,
                  let frame = displayedFrames[id]?.offsetBy(dx: contentOffsetX, dy: 0),
                  TimelineLayout.canDrawCard(frame), frame.contains(point) else { continue }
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
                let range = timeRange(start: $0.item.startDate, end: $0.item.endDate)
                if $0.item.isActiveFocus {
                    let now = nowProvider()
                    let elapsed = Self.liveFocusElapsed(start: $0.item.startDate, now: now)
                    let start = Self.liveFocusStartTime($0.item.startDate, calendar: calendar)
                    return "\($0.item.title) · \(Strings.focusNote) · \(start) · \(elapsed)"
                }
                if $0.item.isFocusSession {
                    let duration = WorkspaceViewModel.formattedRecordedFocusDuration($0.item.endDate.timeIntervalSince($0.item.startDate))
                    let start = Self.liveFocusStartTime($0.item.startDate, calendar: calendar)
                    let end = Self.liveFocusStartTime($0.item.endDate, calendar: calendar)
                    return "\($0.item.title) · \(start)–\(end) · \(duration)"
                }
                return $0.item.title + " · " + range + ($0.item.isTimeBlock ? "\n" + Strings.Workspace.dayCopy : "")
            }
            needsDisplay = true
        }

        if let hit {
            if hit.item.isFocusSession {
                NSCursor.pointingHand.set()
            } else if resizeGesture(for: hit, at: pt) != nil {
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

    private func resizeGesture(for hit: TimelinePositionedItem, at point: NSPoint) -> GestureMode? {
        guard days.indices.contains(hit.dayIndex),
              let day = calendar.dateInterval(of: .day, for: days[hit.dayIndex]) else { return nil }
        // A continuation at midnight is not a resize handle.
        if abs(point.y - hit.frame.minY) <= 5, hit.item.startDate >= day.start {
            return .resizeTop(item: hit.item)
        }
        if abs(point.y - hit.frame.maxY) <= 5, hit.item.endDate <= day.end {
            return .resizeBottom(item: hit.item)
        }
        return nil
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

            guard days.indices.contains(hit.dayIndex),
                  let day = calendar.dateInterval(of: .day, for: days[hit.dayIndex]) else { return }
            gesture = resizeGesture(for: hit, at: pt) ??
                .move(item: hit.item, grabbedDay: day, startPoint: pt)
            return
        }

        onSelectItem?(nil)
        if TimelineLayout.canSchedule(atY: pt.y), let dayIdx = dayIndex(forX: pt.x) {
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

    private func copyPreview(of block: WorkspaceTimeBlockItem, start: Date, end: Date) -> WorkspaceTimeBlockItem {
        let id = copyPreviewId ?? UUID()
        copyPreviewId = id
        return WorkspaceTimeBlockItem(
            id: id, taskId: block.taskId, listId: block.listId, title: block.title,
            startDate: start, endDate: end, isCompleted: block.isCompleted,
            notes: block.notes, alertOffset: block.alertOffset
        )
    }

    override func mouseDragged(with event: NSEvent) {
        if case .none = gesture { return }
        var pt = convert(event.locationInWindow, from: nil)
        // Keep the original mouse sequence across the ruler and split divider.
        // A native drag session started mid-gesture can miss a fast release.
        if case .move(.timeBlock(let block), _, _) = gesture,
           pt.x < TimelineLayout.rulerWidth, !event.modifierFlags.contains(.option) {
            showSidebarPreview(for: block, at: event.locationInWindow)
            return
        }
        clearSidebarPreview()
        guard let dayIdx = dayIndex(forX: pt.x) else {
            dragPreview = nil
            if selectionPreview != nil {
                selectionPreview = nil
                needsDisplay = true
            }
            return
        }
        autoScrollIfNeeded(at: pt)
        pt = convert(event.locationInWindow, from: nil)
        if pt.y > TimelineLayout.totalHeight {
            dragPreview = nil
            selectionPreview = nil
            needsDisplay = true
            return
        }

        switch gesture {
        case .none:
            break

        case .move(let item, let grabbedDay, let origin):
            // Anchor to the grabbed segment, including the second half of an overnight block.
            let step = CGFloat(max(1, snapInterval.minutes))
            let delta = (min(max(0, pt.y), bounds.height) - origin.y) * 60 / TimelineLayout.defaultHourHeight
            let minutes = Int((delta / step).rounded() * step)
            let target: DateInterval
            let shifted: Date
            if days[dayIdx] >= grabbedDay.start, days[dayIdx] < grabbedDay.end {
                target = grabbedDay
                shifted = item.startDate
            } else {
                guard let day = calendar.dateInterval(of: .day, for: days[dayIdx]),
                      let offset = calendar.dateComponents([.day], from: grabbedDay.start, to: day.start).day,
                      let date = calendar.date(byAdding: .day, value: offset, to: item.startDate) else { return }
                target = day
                shifted = date
            }
            let duration = item.endDate.timeIntervalSince(item.startDate)
            var startDate = shifted.addingTimeInterval(TimeInterval(minutes * 60))
            if item.startDate >= grabbedDay.start, item.endDate <= grabbedDay.end {
                startDate = max(target.start, min(startDate, target.end.addingTimeInterval(-duration)))
            }
            let endDate = startDate.addingTimeInterval(duration)
            guard startDate != item.startDate else {
                dragPreview = nil
                return
            }
            let copying = item.isTimeBlock && event.modifierFlags.contains(.option)
            if let dragPreview, dragPreview.startDate == startDate, (dragPreview.id != item.id) == copying { return }
            if case .timeBlock(let block) = item, copying {
                dragPreview = .timeBlock(copyPreview(of: block, start: startDate, end: endDate))
                NSCursor.dragCopy.set()
            } else {
                copyPreviewId = nil
                NSCursor.closedHand.set()
                previewChange(item, start: startDate, end: endDate)
            }

        case .resizeTop(let item):
            let newStartMinutes = TimelineLayout.snappedMinutes(forY: pt.y, snap: snapInterval)
            let candidateStart = TimelineLayout.date(day: days[dayIdx], minutes: newStartMinutes, calendar: calendar)
            let minGap: TimeInterval = 300
            let clampedStart = min(candidateStart, item.endDate.addingTimeInterval(-minGap))
            previewChange(item, start: clampedStart, end: item.endDate)

        case .resizeBottom(let item):
            // Resolve the target column from the drag point so an overnight
            // card can be resized on the day where its bottom edge appears.
            let minutes = TimelineLayout.endMinutes(forY: pt.y, snap: snapInterval)
            guard let day = calendar.dateInterval(of: .day, for: days[dayIdx]) else { return }
            let candidateEnd = minutes == 1440 ? day.end :
                TimelineLayout.date(day: days[dayIdx], minutes: minutes, calendar: calendar)
            let clampedEnd = max(candidateEnd, item.startDate.addingTimeInterval(300))
            previewChange(item, start: item.startDate, end: clampedEnd)

        case .selectRange(let dayIndex, let anchorMinutes):
            let currentMinutes = TimelineLayout.endMinutes(forY: pt.y, snap: snapInterval)
            let startMinutes = min(anchorMinutes, currentMinutes)
            let endMinutes = max(startMinutes + max(30, snapInterval.minutes), max(anchorMinutes, currentMinutes))
            guard days.indices.contains(dayIndex) else { return }
            let startDate = TimelineLayout.date(day: days[dayIndex], minutes: startMinutes, calendar: calendar)
            let endDate = TimelineLayout.date(day: days[dayIndex], minutes: min(24 * 60, endMinutes), calendar: calendar)
            let preview = DragPreview(
                title: Strings.Workspace.newEvent,
                startDate: startDate,
                endDate: endDate,
                dayIndex: dayIndex,
                accentColor: NSColor.systemBlue
            )
            guard selectionPreview != preview else { return }
            selectionPreview = preview
            needsDisplay = true
        }
    }

    override func cancelOperation(_ sender: Any?) {
        clearSidebarPreview()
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
        defer { copyPreviewId = nil }
        NSCursor.arrow.set()

        gesture = .none
        defer { dragPreview = nil }
        selectionPreview = nil
        needsDisplay = true

        clearSidebarPreview()
        if case .move(.timeBlock(let block), _, _) = currentGesture,
           !event.modifierFlags.contains(.option), isOverSidebar(event.locationInWindow) {
            dragPreview = nil
            onUnscheduleTimeBlock?(block.id)
            return
        }

        guard convert(event.locationInWindow, from: nil).y <= TimelineLayout.totalHeight else { return }

        switch currentGesture {
        case .move(let item, _, _), .resizeTop(let item), .resizeBottom(let item):
            guard dayIndex(forX: convert(event.locationInWindow, from: nil).x) != nil else { return }
            if let preview, preview.startDate != item.startDate || preview.endDate != item.endDate {
                if case .move = currentGesture, case .timeBlock(let block) = preview,
                   event.modifierFlags.contains(.option) {
                    // Option can be pressed after the final mouseDragged event.
                    let copy = copyPreview(of: block, start: block.startDate, end: block.endDate)
                    dragPreview = nil
                    if !commitDrop([copy]) { NSSound.beep() }
                } else {
                    settle([item.id])
                    onMoveOrResizeItem?(item, preview.startDate, preview.endDate)
                }
            }
        case .selectRange:
            guard dayIndex(forX: convert(event.locationInWindow, from: nil).x) != nil else { return }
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
        guard TimelineLayout.canSchedule(atY: point.y), let index = dayIndex(forX: point.x),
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

extension TimelineCanvasView {
    private func isOverSidebar(_ location: NSPoint) -> Bool {
        guard let sidebar = sidebarDropTarget, let window, sidebar.window === window,
              !sidebar.isHiddenOrHasHiddenAncestor else { return false }
        return sidebar.visibleRect.contains(sidebar.convert(location, from: nil))
    }

    private func clearSidebarPreview() {
        guard sidebarDragID != nil else { return }
        sidebarPreview.removeFromSuperview()
        sidebarPreview.image = nil
        sidebarDragID = nil
    }

    private func showSidebarPreview(for block: WorkspaceTimeBlockItem, at location: NSPoint) {
        guard let host = window?.contentView else { return }
        if sidebarDragID == nil {
            sidebarDragID = WorkspaceCalendarItem.timeBlock(block).id
            copyPreviewId = nil
            dragPreview = nil
            sidebarPreview.image = sidebarImage(for: block)
            sidebarPreview.setFrameSize(sidebarPreview.image?.size ?? .zero)
            host.addSubview(sidebarPreview, positioned: .above, relativeTo: nil)
        }
        let point = host.convert(location, from: nil)
        sidebarPreview.setFrameOrigin(NSPoint(x: point.x - 16, y: point.y - sidebarPreview.frame.height / 2))
        sidebarPreview.alphaValue = isOverSidebar(location) ? 1 : 0.75
        NSCursor.closedHand.set()
    }

    private func sidebarImage(for block: WorkspaceTimeBlockItem) -> NSImage {
        let accent = listColors[block.listId] ?? .systemBlue
        let title = block.title
        let size = NSSize(width: 160, height: 30)
        let image = NSImage(size: size, flipped: true) { rect in
            NSColor.controlBackgroundColor.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7).fill()
            accent.setFill()
            NSBezierPath(roundedRect: NSRect(x: 5, y: 5, width: 3, height: 20), xRadius: 1.5, yRadius: 1.5).fill()
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail
            (title as NSString).draw(in: rect.insetBy(dx: 14, dy: 7), withAttributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .medium),
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: style
            ])
            return true
        }
        return image
    }
}
