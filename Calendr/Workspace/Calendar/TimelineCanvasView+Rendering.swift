//
//  TimelineCanvasView+Rendering.swift
//  Calendr
//
//  Core Graphics drawing for the workspace timeline canvas.
//

import AppKit

extension TimelineCanvasView {

    func render(in dirtyRect: NSRect) {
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
            let frame = columnFrames[todayIndex]
            if frame.maxX > dirtyRect.minX && frame.minX < dirtyRect.maxX {
                MarginTheme.todayColumnBackground(isDark: isDark).setFill()
                NSRect(x: frame.minX, y: max(0, dirtyRect.minY), width: frame.width, height: dirtyRect.height).fill()
            }
        }

        let nowY = TimelineLayout.yOffset(for: now, dayStart: calendar.startOfDay(for: now), hourHeight: hourHeight, calendar: calendar)
        drawHourGrid(in: dirtyRect, isDark: isDark, hourHeight: hourHeight, nowY: todayIndex == nil ? nil : nowY)
        if bounds.height > TimelineLayout.totalHeight {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 9.5, weight: .medium),
                .foregroundColor: MarginTheme.subtleText(isDark: isDark)
            ]
            let label = Strings.focusOverflow as NSString
            label.draw(with: .init(x: 4, y: TimelineLayout.totalHeight + 4, width: TimelineLayout.rulerWidth - 8, height: 32),
                       options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attrs)
        }
        drawDayDividers(in: dirtyRect, isDark: isDark, columnFrames: columnFrames)
        if let todayIndex, columnFrames.indices.contains(todayIndex),
           dirtyRect.minY <= nowY + 16, dirtyRect.maxY >= nowY - 16 {
            drawCurrentTimeLine(now: now, y: nowY, x: columnFrames[todayIndex].minX, colWidth: columnFrames[todayIndex].width)
        }
        if dirtyRect.maxX > TimelineLayout.rulerWidth {
            let context = NSGraphicsContext.current?.cgContext
            context?.saveGState()
            context?.clip(to: CGRect(x: TimelineLayout.rulerWidth, y: 0,
                                     width: max(0, bounds.width - TimelineLayout.rulerWidth), height: bounds.height))
            context?.translateBy(x: contentOffsetX, y: 0)
            context?.setAlpha(contentAlpha)

            drawItems(isDark: isDark, dirtyRect: dirtyRect.offsetBy(dx: -contentOffsetX, dy: 0),
                      now: now, columnFrames: columnFrames)
            if let preview = dragPreview ?? dropPlan.first.map(WorkspaceCalendarItem.timeBlock) {
                drawDragTime(preview, isDark: isDark)
            }
            context?.restoreGState()

            if let preview = selectionPreview {
                drawPreview(preview, isDark: isDark, hourHeight: hourHeight, columnFrames: columnFrames)
            }
        }
    }

    private func drawHourGrid(in dirtyRect: CGRect, isDark: Bool, hourHeight: CGFloat, nowY: CGFloat?) {
        let labelAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular),
            .foregroundColor: MarginTheme.subtleText(isDark: isDark)
        ]

        let firstHour = max(0, Int(floor((dirtyRect.minY - 16) / hourHeight)))
        let lastHour = min(TimelineLayout.totalHours, Int(ceil((dirtyRect.maxY + 16) / hourHeight)))
        guard firstHour <= lastHour else { return }

        let lineMinX = max(TimelineLayout.rulerWidth, dirtyRect.minX)
        let lineMaxX = min(bounds.width, dirtyRect.maxX)
        if lineMinX < lineMaxX, let ctx = NSGraphicsContext.current?.cgContext {
            ctx.saveGState()
            ctx.setStrokeColor(MarginTheme.gridLineColor(isDark: isDark, major: true).withAlphaComponent(0.08).cgColor)
            ctx.setLineWidth(1)
            for hour in firstHour...lastHour {
                let y = CGFloat(hour) * hourHeight + 0.5
                ctx.move(to: CGPoint(x: lineMinX, y: y))
                ctx.addLine(to: CGPoint(x: lineMaxX, y: y))
            }
            ctx.strokePath()
            ctx.restoreGState()
        }

        if dirtyRect.minX < TimelineLayout.rulerWidth {
            for hour in firstHour...lastHour where hour < TimelineLayout.totalHours {
                let y = CGFloat(hour) * hourHeight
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

    private func drawDayDividers(in dirtyRect: CGRect, isDark: Bool, columnFrames: [CGRect]) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let minY = max(0, dirtyRect.minY)
        let maxY = min(bounds.height, dirtyRect.maxY)
        guard minY < maxY else { return }
        ctx.saveGState()
        ctx.setStrokeColor(MarginTheme.gridLineColor(isDark: isDark, major: false).cgColor)
        ctx.setLineWidth(1)
        let boundaries = [TimelineLayout.rulerWidth] + columnFrames.filter { $0.width > 0 }.map(\.maxX)
        for x in boundaries where x + 1 >= dirtyRect.minX && x - 1 <= dirtyRect.maxX {
            ctx.move(to: CGPoint(x: x + 0.5, y: minY))
            ctx.addLine(to: CGPoint(x: x + 0.5, y: maxY))
        }
        ctx.strokePath()
        ctx.restoreGState()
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
        let range = timeRange(start: item.startDate, end: item.endDate)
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

    func settle(_ ids: Set<String>) {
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

    private func drawItems(isDark: Bool, dirtyRect: CGRect, now: Date, columnFrames: [CGRect]) {
        let previews = Set(dropPlan.map(\.id))
        let skipKey: String? = (hoverCardLayer?.isHidden == false) ? hoverCardActiveKey : nil
        for id in renderOrder {
            if id == skipKey { continue }
            drawSingleItem(id: id, isDark: isDark, dirtyRect: dirtyRect, now: now, columnFrames: columnFrames, previews: previews)
        }
    }

    func renderHoverCardImage(id: String, rect: CGRect) -> CGImage? {
        guard !rect.isEmpty else { return nil }
        let isDark = MarginTheme.isDark(effectiveAppearance)
        let paddedRect = rect.insetBy(dx: -Self.drawingOutset, dy: -Self.drawingOutset)
        let scale = max(1, window?.backingScaleFactor ?? 2)
        let pixelWidth = max(1, Int(ceil(paddedRect.width * scale)))
        let pixelHeight = max(1, Int(ceil(paddedRect.height * scale)))
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: pixelWidth,
                  height: pixelHeight,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return nil }

        ctx.clear(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -paddedRect.minX, y: paddedRect.maxY)
        ctx.scaleBy(x: 1, y: -1)

        let columnFrames = TimelineLayout.dayColumnFrames(
            canvasWidth: bounds.width,
            weights: columnWeights.isEmpty ? Array(repeating: 1, count: days.count) : columnWeights
        )
        let previews = Set(dropPlan.map(\.id))
        let now = nowProvider()

        let previousContext = NSGraphicsContext.current
        let nsContext = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSGraphicsContext.current = nsContext
        effectiveAppearance.performAsCurrentDrawingAppearance {
            drawSingleItem(id: id, isDark: isDark, dirtyRect: paddedRect, now: now, columnFrames: columnFrames, previews: previews)
        }
        NSGraphicsContext.current = previousContext
        return ctx.makeImage()
    }

    private func drawSingleItem(
        id: String,
        isDark: Bool,
        dirtyRect: CGRect,
        now: Date,
        columnFrames: [CGRect],
        previews: Set<UUID>
    ) {
        do {
            guard let item = renderedItems[id], let rect = displayedFrames[id],
                  TimelineLayout.canDrawCard(rect) else { return }
            let widthAlpha = item.isActiveFocus ? 1 : min(1, rect.width / 16)
            let sourceOpacity: CGFloat = item.id == sidebarDragID ? 0.35 : 1
            let alpha = sourceOpacity * (displayedAlpha[id] ?? 1) * contentAlpha * widthAlpha
            guard alpha > 0.01 else { return }
            let focusAnchor: (y: CGFloat, column: CGRect)? = {
                guard item.isFocusSession, let dayIndex = displayedDayIndex[id],
                      days.indices.contains(dayIndex), columnFrames.indices.contains(dayIndex) else { return nil }
                let dayStart = calendar.startOfDay(for: days[dayIndex])
                let anchor = TimelineLayout.yOffset(for: max(item.startDate, dayStart), dayStart: dayStart, calendar: calendar)
                return abs(rect.minY - anchor - 1) > 1 ? (anchor, columnFrames[dayIndex]) : nil
            }()
            let startMarker: CGRect? = focusAnchor.flatMap { anchor, dayColumn in
                guard dayColumn.width >= 40 else { return nil }
                // Keep the actual start inside the same gutter used by the
                // layout; a narrow week's padding can be less than four.
                let size = min(3, dayColumn.width * 0.05 - 0.5)
                return CGRect(x: dayColumn.maxX - size - 0.25, y: max(0, anchor - size / 2),
                              width: size, height: size)
            }
            let dirtyCard = rect.insetBy(dx: -Self.drawingOutset, dy: -Self.drawingOutset)
            guard dirtyCard.intersects(dirtyRect) || startMarker?.intersects(dirtyRect) == true else { return }
            NSGraphicsContext.current?.cgContext.saveGState()
            NSGraphicsContext.current?.cgContext.setAlpha(alpha)
            defer { NSGraphicsContext.current?.cgContext.restoreGState() }
            let rawAccent: NSColor
            if item.isFocusSession {
                rawAccent = MarginTheme.pomodoroGreen
            } else {
                rawAccent = listColors[item.listId] ?? NSColor.systemBlue
            }
            let accent = resolvedReadableAccent(
                for: rawAccent,
                listId: item.isFocusSession ? nil : item.listId,
                isFocus: item.isFocusSession,
                isDark: isDark
            )
            if let startMarker {
                accent.setFill()
                NSBezierPath(ovalIn: startMarker).fill()
            }
            if item.isFocusSession && rect.height >= 14 && (rect.height < 22 || rect.width < 48) {
                // Keep a complete outlined card and its measured time even
                // on narrow week columns; the timestamp is never inferred
                // from the visual label's position.
                let radius = min(7, rect.height / 2, rect.width / 2)
                let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
                MarginTheme.blockFill(accent: accent, isDark: isDark, isHovered: item.id == hoveredItemId).setFill()
                path.fill()
                accent.withAlphaComponent(0.67).setStroke()
                path.lineWidth = 1
                path.addClip()
                path.stroke()
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: rect.width < 42 ? 8 : 9, weight: .medium),
                    .foregroundColor: MarginTheme.primaryText(isDark: isDark)
                ]
                if let label = bestTimeLabel(for: item, now: now, maxWidth: rect.width - 2, attributes: attrs,
                                             showsStart: focusAnchor != nil) {
                    MarginTheme.drawGlyphCentered(label.text, attributes: attrs, centerX: rect.midX, centerY: rect.midY)
                }
                return
            }
            if item.isFocusSession && !TimelineLayout.showsFocusCardText(rect) {
                // A tiny but clickable mark instead of trying to fit a label
                // bigger than the interval. Never clip/draw an empty path.
                accent.setFill()
                let radius = min(1.5, rect.width / 2, rect.height / 2)
                NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
                return
            }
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
            if selected > 0 && !item.isFocusSession {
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

            // Paint the actual resize edges of the just-saved block.
            if item.id == guideResizeItemID && rect.width > 28 && rect.height > 10 {
                let grips = NSBezierPath()
                for y in [rect.minY + 2.5, rect.maxY - 2.5] {
                    grips.move(to: NSPoint(x: rect.midX - 11, y: y))
                    grips.line(to: NSPoint(x: rect.midX + 11, y: y))
                }
                NSColor.controlAccentColor.setStroke()
                grips.lineWidth = 3
                grips.lineCapStyle = .round
                grips.stroke()
            }

            // Left crisp vertical accent bar
            let barRect = NSRect(x: rect.minX, y: rect.minY + 4, width: 3, height: max(8, rect.height - 8))
            accent.setFill()
            NSBezierPath(roundedRect: barRect, xRadius: 1.5, yRadius: 1.5).fill()

            // Optional inline completion circle for TimeBlocks
            let completionRect = showsCompletion(item: item, rect: rect) ? completionHitRect(for: rect) : nil
            let textLeading = completionRect.map { $0.maxX + 4 } ?? rect.minX + 9
            if let checkRect = completionRect {
                let checkPath = NSBezierPath(ovalIn: checkRect)
                if item.isCompleted {
                    accent.setFill()
                    checkPath.fill()
                } else {
                    MarginTheme.secondaryText(isDark: isDark).withAlphaComponent(0.7).setStroke()
                    checkPath.lineWidth = 1.2
                    checkPath.stroke()
                }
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

            let images = NoteOwner(item).flatMap { noteImages[$0] } ?? []
            var textRight = rect.maxX
            if let image = images.first, let tile = Self.compactThumbnail(in: rect, textLeading: textLeading) {
                drawThumbnail(image, in: tile)
                textRight = tile.minX
            }

            let isRoutineBlock: Bool = {
                if case .timeBlock(let block) = item {
                    return block.routineSeriesId != nil || block.recurrenceRule != nil
                }
                return false
            }()
            let resolvedTitle = item.isActiveFocus ? Strings.focusNote : (isRoutineBlock ? "↻ \(item.title)" : item.title)
            let titleText = resolvedTitle as NSString
            let noteY: CGFloat
            if !isSingleLine {
                let titleTop = rect.minY + (rect.height >= 40 ? 5 : (rect.height >= 34 ? 3 : 1))
                let titleHeight: CGFloat = rect.height >= 40 ? 16 : (rect.height >= 34 ? 15 : 13)
                let availableWidth = max(12, textRight - textLeading - 6)
                let titleRect = NSRect(x: textLeading, y: titleTop, width: availableWidth, height: titleHeight)
                titleText.draw(with: titleRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: titleAttrs)

                let timeTop = isCompactTwoLine ? titleTop + titleHeight : rect.minY + 22
                let timeRect = Self.twoLineTimeRect(
                    in: CGRect(x: rect.minX, y: rect.minY, width: textRight - rect.minX, height: rect.height),
                    top: timeTop, height: isCompactTwoLine ? 12 : 14, completionRect: completionRect
                )
                if let timeLabel = bestTimeLabel(for: item, now: now, maxWidth: timeRect.width, attributes: timeAttrs,
                                                 showsStart: focusAnchor != nil) {
                    (timeLabel.text as NSString).draw(with: timeRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: timeAttrs)
                }
                noteY = rect.height >= 40 ? rect.minY + 37 : rect.maxY
            } else {
                let lineHeight = min(15, max(11, rect.height - 2))
                let lineY = rect.minY + max(1, (rect.height - lineHeight) / 2)
                let rightEdge = textRight - 5
                let lineWidth = max(12, rightEdge - textLeading)
                let titleMinimum: CGFloat = 12
                let labelGap: CGFloat = 4
                if lineWidth >= 28,
                   let timeLabel = bestTimeLabel(for: item, now: now, maxWidth: lineWidth - titleMinimum - labelGap, attributes: timeAttrs) {
                    let titleWidth = lineWidth - timeLabel.width - labelGap
                    let titleRect = NSRect(x: textLeading, y: lineY, width: titleWidth, height: lineHeight)
                    titleText.draw(with: titleRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: titleAttrs)

                    let timeY = lineY + max(0, (lineHeight - 12) / 2)
                    let timeRect = NSRect(x: rightEdge - timeLabel.width, y: timeY, width: timeLabel.width, height: 12)
                    (timeLabel.text as NSString).draw(with: timeRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: timeAttrs)
                } else if item.isFocusSession, let timeLabel = bestTimeLabel(for: item, now: now, maxWidth: lineWidth, attributes: timeAttrs) {
                    let timeY = lineY + max(0, (lineHeight - 12) / 2)
                    let timeRect = NSRect(x: textLeading, y: timeY, width: lineWidth, height: 12)
                    (timeLabel.text as NSString).draw(with: timeRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: timeAttrs)
                } else {
                    let titleRect = NSRect(x: textLeading, y: lineY, width: lineWidth, height: lineHeight)
                    titleText.draw(with: titleRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: titleAttrs)
                }
                noteY = rect.maxY
            }
            var noteRect = NSRect(x: rect.minX + 9, y: noteY, width: max(0, textRight - rect.minX - 15),
                                  height: max(0, rect.maxY - noteY - 4))
            let notes = (item.isActiveFocus ? item.title : item.notes)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if textRight == rect.maxX, noteRect.height >= 16, !images.isEmpty {
                let imageWidth = notes.isEmpty ? noteRect.width : noteRect.width * 0.48
                let count = min(images.count, max(1, Int(imageWidth / 52)))
                let slot = (imageWidth - CGFloat(count - 1) * 4) / CGFloat(count)
                for image in images.prefix(count) where slot >= 16 && image.size.width > 0 && image.size.height > 0 {
                    let scale = min(slot / image.size.width, min(120, noteRect.height) / image.size.height)
                    let box = NSRect(x: noteRect.minX, y: noteRect.minY,
                                     width: image.size.width * scale, height: image.size.height * scale)
                    drawThumbnail(image, in: box)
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

    static func twoLineTimeRect(in card: CGRect, top: CGFloat, height: CGFloat, completionRect: CGRect?) -> CGRect {
        // Only indent when the time shares vertical space with the completion circle.
        let leading: CGFloat
        if let completionRect, completionRect.maxY + 1 > top, completionRect.minY < top + height {
            leading = completionRect.maxX + 4
        } else {
            leading = card.minX + 9
        }
        return CGRect(x: leading, y: top, width: max(0, card.maxX - leading - 4), height: height)
    }

    static func liveFocusElapsed(start: Date, now: Date) -> String {
        let seconds = Int(max(0, now.timeIntervalSince(start)))
        if seconds >= 3600 {
            return String(format: "%d:%02d:%02d", seconds / 3600, (seconds / 60) % 60, seconds % 60)
        }
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    static func liveFocusStartTime(_ start: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.hour, .minute, .second], from: start)
        return String(format: "%02d:%02d:%02d", parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
    }

    // Short cards cannot fit a useful preview below the title and time.
    static func compactThumbnail(in card: CGRect, textLeading: CGFloat) -> CGRect? {
        guard card.height < 90 else { return nil }
        let side = floor(min(card.height - 8, card.width * 0.36, card.maxX - textLeading - 32))
        guard side >= 12 else { return nil }
        return CGRect(x: card.maxX - side - 4, y: card.midY - side / 2, width: side, height: side)
    }

    private func drawThumbnail(_ image: NSImage, in box: CGRect) {
        guard image.size.width > 0, image.size.height > 0 else { return }
        let scale = max(box.width / image.size.width, box.height / image.size.height)
        let width = image.size.width * scale
        let height = image.size.height * scale
        let destination = CGRect(x: box.midX - width / 2, y: box.midY - height / 2, width: width, height: height)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3).addClip()
        image.draw(in: destination, from: .zero, operation: .sourceOver, fraction: 1,
                   respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
    }

    func bestTimeLabel(
        for item: WorkspaceCalendarItem,
        now: Date,
        maxWidth: CGFloat,
        attributes: [NSAttributedString.Key: Any],
        showsStart: Bool = false
    ) -> (text: String, width: CGFloat)? {
        guard maxWidth > 0 else { return nil }
        let candidates: [String]
        if item.isFocusSession {
            let duration = item.isActiveFocus ? Self.liveFocusElapsed(start: item.startDate, now: now)
                : WorkspaceViewModel.formattedRecordedFocusDuration(item.endDate.timeIntervalSince(item.startDate))
            // Saved cards display only recorded duration, regardless of
            // displacement. Their real times remain in the tooltip/detail.
            if item.isActiveFocus && showsStart {
                let start = Self.liveFocusStartTime(item.startDate, calendar: calendar)
                candidates = ["\(start) · \(duration)", "\(start.prefix(5)) · \(duration)", duration]
            } else {
                candidates = [duration]
            }
        } else {
            let timeRange = self.timeRange(start: item.startDate, end: item.endDate)
            let startText = String(timeRange.prefix(5))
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
            let rangeText = timeRange(start: preview.startDate, end: preview.endDate)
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

}
