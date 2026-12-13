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
        TimelineLayout.dayIndex(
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
            (rect.width >= 74 || (rect.width >= 30 && item.id == hoveredItemId))
    }

    func completionHitRect(for cardRect: NSRect) -> NSRect {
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
