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

    private func hitsCompletion(_ entry: TimelinePositionedItem, at point: NSPoint) -> Bool {
        showsCompletion(entry) && completionHitRect(for: entry.frame).insetBy(dx: -3, dy: -3).contains(point)
    }

    func hitTestItem(at point: NSPoint) -> TimelinePositionedItem? {
        hitTestEntry(at: point)?.entry
    }

    private func hitTestEntry(at point: NSPoint) -> (key: String, entry: TimelinePositionedItem)? {
        for id in renderOrder.reversed() {
            guard let item = renderedItems[id],
                  destination[id] != nil, (displayedAlpha[id] ?? 0) > 0.01,
                  point.x >= TimelineLayout.rulerWidth,
                  let frame = displayedFrames[id]?.offsetBy(dx: contentOffsetX, dy: 0),
                  TimelineLayout.canDrawCard(frame), frame.contains(point) else { continue }
            let entry = TimelinePositionedItem(
                item: item,
                dayIndex: displayedDayIndex[id] ?? 0,
                columnIndex: 0,
                columnCount: 1,
                frame: frame
            )
            return (id, entry)
        }
        return nil
    }

    func clearHoverOnScroll() {
        if let old = hoveredItemId {
            hoveredItemId = nil
            toolTip = nil
            invalidateCards(forItemId: old)
        }
        clearHoverCardTilt()
        setActiveCursor(.arrow)
    }

    private func setActiveCursor(_ cursor: NSCursor) {
        guard activeCursor !== cursor else { return }
        activeCursor = cursor
        cursor.set()
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let hitResult = hitTestEntry(at: pt)
        let hit = hitResult?.entry
        if hoveredItemId != hit?.item.id {
            let previousHoverId = hoveredItemId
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
            invalidateCards(forItemId: previousHoverId)
            invalidateCards(forItemId: hoveredItemId)
        }

        let isAnimatingCanvas: Bool
        if case .none = gesture {
            isAnimatingCanvas = isMorphing
                || motionRunner.isAnimating(reflowKey)
                || motionRunner.isAnimating("selection")
                || motionRunner.isAnimating("task.selection")
                || motionRunner.isAnimating("settle")
        } else {
            isAnimatingCanvas = true
        }

        // Keep the button stationary and draw it live instead of tilting a snapshot.
        if let hit, hitsCompletion(hit, at: pt) {
            if hoverCardActiveKey != nil { clearHoverCardTilt() }
            setActiveCursor(.pointingHand)
            return
        }
        if let hitResult,
           !MarginMotion.reduceMotionEnabled,
           !isAnimatingCanvas,
           hitResult.entry.frame.height >= 18,
           hitResult.entry.frame.width >= 24,
           (!hitResult.entry.item.isFocusSession || TimelineLayout.showsFocusCardText(hitResult.entry.frame)) {
            updateHoverCardTilt(key: hitResult.key, rect: hitResult.entry.frame, pointer: pt)
        } else if hitResult == nil {
            resetHoverCardTilt(animated: true)
        } else {
            clearHoverCardTilt()
        }

        if let hit {
            if hit.item.isFocusSession {
                setActiveCursor(.pointingHand)
            } else if resizeGesture(for: hit, at: pt) != nil {
                setActiveCursor(.resizeUpDown)
            } else {
                setActiveCursor(.openHand)
            }
        } else {
            setActiveCursor(.arrow)
        }
    }

    override func mouseExited(with event: NSEvent) {
        if let old = hoveredItemId {
            hoveredItemId = nil
            toolTip = nil
            invalidateCards(forItemId: old)
        }
        resetHoverCardTilt(animated: true)
        setActiveCursor(.arrow)
    }

    private func ensureHoverCardLayers() -> (card: CALayer, spotlight: CAGradientLayer)? {
        if let card = hoverCardLayer, let spotlight = hoverSpotlightLayer {
            return (card, spotlight)
        }
        guard let rootLayer = layer else { return nil }
        let card = CALayer()
        card.isHidden = true
        card.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        card.contentsGravity = .resize
        card.zPosition = 20

        let spotlight = CAGradientLayer()
        spotlight.type = .radial
        spotlight.isGeometryFlipped = true
        spotlight.cornerRadius = 5
        spotlight.masksToBounds = true
        spotlight.opacity = 0
        spotlight.zPosition = 1
        card.addSublayer(spotlight)

        rootLayer.addSublayer(card)
        hoverCardLayer = card
        hoverSpotlightLayer = spotlight
        return (card, spotlight)
    }

    private func updateHoverCardTilt(key: String, rect: CGRect, pointer: NSPoint) {
        guard let (card, spotlight) = ensureHoverCardLayers() else { return }
        let isDark = MarginTheme.isDark(effectiveAppearance)
        let unshiftedRect = rect.offsetBy(dx: -contentOffsetX, dy: 0)
        let needsSnapshot = hoverCardActiveKey != key
            || hoverCardRect != rect
            || hoverCardIsResetting
            || hoverCardIsDark != isDark
            || card.isHidden

        if needsSnapshot {
            guard let snapshot = renderHoverCardImage(id: key, rect: unshiftedRect) else {
                clearHoverCardTilt()
                return
            }
            hoverCardGeneration += 1
            let paddedRect = rect.insetBy(dx: -Self.drawingOutset, dy: -Self.drawingOutset)
            let scale = max(1, window?.backingScaleFactor ?? 2)
            let alpha = HoverTiltGeometry.spotlightAlpha(isDark: isDark, boosted: true)
            let cornerRadius: CGFloat = (renderedItems[key]?.isFocusSession == true && (rect.height < 22 || rect.width < 48))
                ? min(7, rect.height / 2, rect.width / 2)
                : 5

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            card.removeAnimation(forKey: "hoverTilt")
            spotlight.removeAnimation(forKey: "spotlightOpacity")
            card.frame = paddedRect
            card.contents = snapshot
            card.contentsScale = scale
            card.isHidden = false

            spotlight.frame = CGRect(
                x: Self.drawingOutset,
                y: Self.drawingOutset,
                width: rect.width,
                height: rect.height
            )
            spotlight.cornerRadius = cornerRadius
            spotlight.colors = [
                NSColor.white.withAlphaComponent(alpha).cgColor,
                NSColor.white.withAlphaComponent(0).cgColor
            ]
            spotlight.locations = [0.0, 1.0]
            CATransaction.commit()

            hoverCardActiveKey = key
            hoverCardRect = rect
            hoverCardIsDark = isDark
            hoverCardIsResetting = false
            setNeedsDisplay(paddedRect)
        }

        let paddedSize = CGSize(
            width: rect.width + Self.drawingOutset * 2,
            height: rect.height + Self.drawingOutset * 2
        )
        let normalized = HoverTiltGeometry.normalizedOffset(for: pointer, in: rect)
        let angles = HoverTiltGeometry.rotationAngles(
            normalized: normalized,
            maxAngleDegrees: 3.2,
            isFlipped: true
        )
        let transform = HoverTiltGeometry.tiltTransform(
            size: paddedSize,
            anchorPoint: card.anchorPoint,
            pitchX: angles.pitchX,
            yawY: angles.yawY,
            perspective: 520
        )

        let unitX = max(0, min(1, (pointer.x - rect.minX) / max(1, rect.width)))
        let unitY = max(0, min(1, (pointer.y - rect.minY) / max(1, rect.height)))
        let spotRadius: CGFloat = 0.72
        let now = CACurrentMediaTime()

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        spotlight.startPoint = CGPoint(x: unitX, y: unitY)
        spotlight.endPoint = CGPoint(x: unitX + spotRadius, y: unitY + spotRadius)

        if needsSnapshot {
            hoverCardEnterEnd = now + MarginMotion.hover.duration
            spotlight.opacity = 1
            let opacityAnim = CABasicAnimation(keyPath: "opacity")
            opacityAnim.fromValue = 0
            opacityAnim.toValue = 1
            opacityAnim.duration = MarginMotion.hover.duration
            opacityAnim.timingFunction = MarginMotion.hover.mediaTiming
            spotlight.add(opacityAnim, forKey: "spotlightOpacity")

            let fromTransform = card.presentation()?.transform ?? card.transform
            card.transform = transform
            let tiltAnim = CABasicAnimation(keyPath: "transform")
            tiltAnim.fromValue = fromTransform
            tiltAnim.toValue = transform
            tiltAnim.duration = MarginMotion.hover.duration
            tiltAnim.timingFunction = MarginMotion.hover.mediaTiming
            card.add(tiltAnim, forKey: "hoverTilt")
        } else {
            let remaining = hoverCardEnterEnd - now
            if remaining > 0.016 {
                let fromTransform = card.presentation()?.transform ?? card.transform
                card.transform = transform
                let tiltAnim = CABasicAnimation(keyPath: "transform")
                tiltAnim.fromValue = fromTransform
                tiltAnim.toValue = transform
                tiltAnim.duration = remaining
                tiltAnim.timingFunction = MarginMotion.hover.mediaTiming
                card.add(tiltAnim, forKey: "hoverTilt")
            } else {
                // Keep 3D tilt locked 1:1 with the specular highlight without CA animation spam.
                card.removeAnimation(forKey: "hoverTilt")
                card.transform = transform
            }
        }
        CATransaction.commit()
    }

    func resetHoverCardTilt(animated: Bool) {
        guard let card = hoverCardLayer,
              let spotlight = hoverSpotlightLayer,
              hoverCardActiveKey != nil,
              !card.isHidden
        else { return }

        guard animated, MarginMotion.canAnimate(in: self), !hoverCardIsResetting else {
            clearHoverCardTilt()
            return
        }

        hoverCardIsResetting = true
        hoverCardGeneration += 1
        let generation = hoverCardGeneration

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, self.hoverCardGeneration == generation else { return }
            self.clearHoverCardTilt()
        }

        let fromTransform = card.presentation()?.transform ?? card.transform
        card.transform = CATransform3DIdentity
        let tiltAnim = CABasicAnimation(keyPath: "transform")
        tiltAnim.fromValue = fromTransform
        tiltAnim.toValue = CATransform3DIdentity
        tiltAnim.duration = MarginMotion.hover.duration
        tiltAnim.timingFunction = MarginMotion.hover.mediaTiming
        card.add(tiltAnim, forKey: "hoverTilt")

        let fromOpacity = spotlight.presentation()?.opacity ?? spotlight.opacity
        spotlight.opacity = 0
        let opacityAnim = CABasicAnimation(keyPath: "opacity")
        opacityAnim.fromValue = fromOpacity
        opacityAnim.toValue = 0
        opacityAnim.duration = MarginMotion.hover.duration
        opacityAnim.timingFunction = MarginMotion.hover.mediaTiming
        spotlight.add(opacityAnim, forKey: "spotlightOpacity")
        CATransaction.commit()
    }

    func clearHoverCardTilt() {
        let dirty = hoverCardActiveKey != nil ? hoverCardRect.insetBy(dx: -Self.drawingOutset, dy: -Self.drawingOutset) : .zero
        hoverCardGeneration += 1
        hoverCardActiveKey = nil
        hoverCardRect = .zero
        hoverCardIsResetting = false
        if let card = hoverCardLayer {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            card.removeAllAnimations()
            card.transform = CATransform3DIdentity
            card.contents = nil
            card.isHidden = true
            hoverSpotlightLayer?.removeAllAnimations()
            hoverSpotlightLayer?.opacity = 0
            CATransaction.commit()
        }
        if !dirty.isEmpty {
            setNeedsDisplay(dirty)
        }
    }

    private func resizeGesture(for hit: TimelinePositionedItem, at point: NSPoint) -> GestureMode? {
        guard let day = cachedDayInterval(at: hit.dayIndex) else { return nil }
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
        clearHoverCardTilt()
        let pt = convert(event.locationInWindow, from: nil)
        window?.makeFirstResponder(self)

        if let hit = hitTestItem(at: pt) {
            onSelectItem?(hit.item)

            if hitsCompletion(hit, at: pt) {
                if let done = onToggleCompletion?(hit.item) {
                    displayCompletion(done, for: hit.item.rawUUID)
                }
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
            var startDate = shifted
            if minutes != 0 {
                let clock = calendar.dateComponents([.hour, .minute, .second, .nanosecond], from: shifted)
                let slot = (clock.hour ?? 0) * 60 + (clock.minute ?? 0) + minutes
                let seconds = Double(clock.second ?? 0) + Double(clock.nanosecond ?? 0) / 1_000_000_000
                startDate = TimelineLayout.date(day: shifted, minutes: slot, calendar: calendar).addingTimeInterval(seconds)
            }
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
            let endSlot = min(24 * 60, endMinutes)
            let candidateEnd = TimelineLayout.date(day: days[dayIndex], minutes: endSlot, calendar: calendar)
            // A selection inside a skipped hour can map both ends to the same instant.
            let endDate = candidateEnd > startDate ? candidateEnd
                : startDate.addingTimeInterval(TimeInterval((endSlot - startMinutes) * 60))
            let preview = DragPreview(
                title: Strings.Workspace.newEvent,
                startDate: startDate,
                endDate: endDate,
                dayIndex: dayIndex,
                accentColor: NSColor.systemBlue
            )
            guard selectionPreview != preview else { return }
            let previousPreview = selectionPreview
            selectionPreview = preview
            invalidateSelectionPreviewRect(previousPreview)
            invalidateSelectionPreviewRect(preview)
        }
    }

    override func cancelOperation(_ sender: Any?) {
        clearHoverCardTilt()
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
        if case .none = gesture { return }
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
        cachedDragTasks = []
        cachedDragPasteboardChangeCount = -1
        cancelEdgeTurnTimer()
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        cancelEdgeTurnTimer()
        let plan = taskDropPlan(for: sender)
        dropPlan = []
        cachedDragTasks = []
        cachedDragPasteboardChangeCount = -1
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
        guard TimelineLayout.canSchedule(atY: point.y), let index = dayIndex(forX: point.x) else { return [] }
        let changeCount = info.draggingPasteboard.changeCount
        let tasks: [WorkspaceTaskItem]
        if changeCount == cachedDragPasteboardChangeCount, !cachedDragTasks.isEmpty {
            tasks = cachedDragTasks
        } else {
            guard let raw = info.draggingPasteboard.string(forType: .marginTaskIds) else { return [] }
            let ids = raw.split(separator: ",").compactMap { UUID(uuidString: String($0)) }
            let resolved = ids.compactMap { sidebarTasks[$0] }
            guard resolved.count == ids.count else { return [] }
            cachedDragPasteboardChangeCount = changeCount
            cachedDragTasks = resolved
            tasks = resolved
        }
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
