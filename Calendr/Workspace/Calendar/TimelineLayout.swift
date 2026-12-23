//
//  TimelineLayout.swift
//  Calendr
//
//  Pure geometry, snapping, and overlap-column layout helpers for TimelineCanvasView.
//

import Foundation

struct TimelinePositionedItem: Equatable {
    let item: WorkspaceCalendarItem
    let dayIndex: Int
    let columnIndex: Int
    let columnCount: Int
    var frame: CGRect

}

struct TaskDropOptions {
    var sequential = false
    var minutes = 60

    func plan(tasks: [WorkspaceTaskItem], start: Date, optionPressed: Bool) -> [WorkspaceTimeBlockItem] {
        let stagger = sequential != optionPressed
        let duration = TimeInterval(minutes * 60)
        var seen = Set<UUID>()
        return tasks.filter { seen.insert($0.id).inserted }.enumerated().map { index, task in
            let date = stagger ? start.addingTimeInterval(Double(index) * duration) : start
            // Stable temporary identity while dragging. Storage generates a fresh block ID on drop.
            return WorkspaceTimeBlockItem(
                id: task.id, taskId: task.id, listId: task.listId, title: task.title,
                startDate: date, endDate: date.addingTimeInterval(duration),
                isCompleted: task.isCompleted, notes: task.notes
            )
        }
    }
}

enum TimelineLayout {

    static let rulerWidth: CGFloat = 64
    static let defaultHourHeight: CGFloat = 60
    static let totalHours: Int = 24
    static let totalHeight: CGFloat = CGFloat(totalHours) * defaultHourHeight

    private static let historyFocusBadgeHeight: CGFloat = 16
    private static let liveFocusCardHeight: CGFloat = 28
    private static let focusCardGap: CGFloat = 5
    private static let collisionGap: CGFloat = 1

    static func canDrawCard(_ rect: CGRect) -> Bool {
        rect.width.isFinite && rect.height.isFinite && rect.width > 0 && rect.height > 0
    }

    static func hasHistoryFocusBadge(_ item: WorkspaceCalendarItem) -> Bool {
        item.isFocusSession && !item.isActiveFocus
    }

    static func showsFocusCardText(_ rect: CGRect) -> Bool {
        canDrawCard(rect) && rect.height >= 14 && rect.width >= 26
    }

    static func cardFrame(column: CGRect, index: Int, count: Int, y: CGFloat, height: CGFloat) -> CGRect {
        let padding = min(4, column.width * 0.05)
        let gap = min(3, column.width / CGFloat(count) * 0.08)
        let width = (column.width - padding * 2 - gap * CGFloat(count - 1)) / CGFloat(count)
        return CGRect(x: column.minX + padding + CGFloat(index) * (width + gap), y: y, width: width, height: height)
    }

    static func projectedFrame(for entry: TimelinePositionedItem, in column: CGRect) -> CGRect {
        cardFrame(column: column, index: entry.columnIndex, count: entry.columnCount,
                  y: entry.frame.minY, height: entry.frame.height)
    }

    static func documentHeight(for entries: [TimelinePositionedItem], gridHeight: CGFloat = totalHeight) -> CGFloat {
        let bottom = entries.lazy.filter { $0.item.isFocusSession }.map(\.frame.maxY).max() ?? 0
        return bottom > gridHeight ? ceil(bottom + 8) : gridHeight
    }

    static func canSchedule(atY y: CGFloat) -> Bool { y >= 0 && y <= totalHeight }

    static func dayColumnWidth(canvasWidth: CGFloat, dayCount: Int) -> CGFloat {
        guard dayCount > 0 else { return 0 }
        return dayColumnFrames(canvasWidth: canvasWidth, weights: Array(repeating: 1, count: dayCount))
            .first?.width ?? 0
    }

    /// Column frames derived from normalized weights. Used by both the sticky
    /// header and the canvas so their geometry always matches, including while
    /// a 7D/5D reflow is in flight.
    static func dayColumnFrames(canvasWidth: CGFloat, weights: [CGFloat]) -> [CGRect] {
        guard !weights.isEmpty else { return [] }
        let total = weights.reduce(0) { $0 + max(0, $1) }
        let normalized: [CGFloat]
        if total > 0 {
            normalized = weights.map { max(0, $0) / total }
        } else {
            normalized = Array(repeating: 1 / CGFloat(weights.count), count: weights.count)
        }
        let usable = max(0, canvasWidth - rulerWidth)
        var frames: [CGRect] = []
        var x = rulerWidth
        for weight in normalized {
            let width = usable * weight
            frames.append(CGRect(x: x, y: 0, width: width, height: 0))
            x += width
        }
        return frames
    }

    static func dayIndex(forX x: CGFloat, canvasWidth: CGFloat, dayCount: Int) -> Int? {
        guard x >= rulerWidth else { return nil }
        let frames = dayColumnFrames(canvasWidth: canvasWidth, weights: Array(repeating: 1, count: dayCount))
        return frames.firstIndex { x >= $0.minX && x < $0.maxX }
    }

    /// Hit-testing variant that follows animated column weights.
    static func dayIndex(forX x: CGFloat, columnFrames: [CGRect]) -> Int? {
        guard x >= rulerWidth else { return nil }
        return columnFrames.firstIndex { x >= $0.minX && x < $0.maxX }
    }

    static func snappedMinutes(forY y: CGFloat, hourHeight: CGFloat = defaultHourHeight, snap: WorkspaceSnapInterval) -> Int {
        let clampedY = max(0, min(CGFloat(totalHours) * hourHeight, y))
        let rawMinutes = Int(round((clampedY / hourHeight) * 60.0))
        return WorkspaceViewModel.snapMinutes(rawMinutes, interval: snap)
    }

    // Endpoints can reach midnight. Start slots must remain inside the day.
    static func endMinutes(forY y: CGFloat, snap: WorkspaceSnapInterval) -> Int {
        let step = max(1, snap.minutes)
        let minutes = max(0, min(totalHeight, y)) * 60 / defaultHourHeight
        return min(1440, Int((minutes / CGFloat(step)).rounded()) * step)
    }

    static func yOffset(for date: Date, dayStart: Date, hourHeight: CGFloat = defaultHourHeight,
                       calendar: Calendar = .current) -> CGFloat {
        let startComponents = calendar.dateComponents([.hour, .minute, .second], from: dayStart)
        let endComponents = calendar.dateComponents([.hour, .minute, .second], from: date)
        let startSeconds = Double(startComponents.hour ?? 0) * 3600
            + Double(startComponents.minute ?? 0) * 60 + Double(startComponents.second ?? 0)
        let endSeconds = Double(endComponents.hour ?? 0) * 3600
            + Double(endComponents.minute ?? 0) * 60 + Double(endComponents.second ?? 0)
        // Clipped overnight segments and selection previews end at the next midnight.
        if endSeconds == 0, date > dayStart, !calendar.isDate(date, inSameDayAs: dayStart) {
            return CGFloat(totalHours) * hourHeight
        }
        let seconds = max(0, min(24 * 3600, endSeconds - startSeconds))
        return CGFloat(seconds / 3600) * hourHeight
    }

    static func focusVerticalSpan(
        start: Date, end: Date, day: DateInterval, hourHeight: CGFloat = defaultHourHeight,
        calendar: Calendar, inset: CGFloat, isLive: Bool = false
    ) -> (y: CGFloat, height: CGFloat) {
        let dayBottom = CGFloat(totalHours) * hourHeight
        let top = yOffset(for: max(start, day.start), dayStart: day.start, hourHeight: hourHeight, calendar: calendar)
        // Today's slice ends at the final grid line. The visible card can
        // extend below it; its timestamp and duration never follow the label.
        let bottom = end >= day.end ? dayBottom
            : yOffset(for: end, dayStart: day.start, hourHeight: hourHeight, calendar: calendar)
        let y = min(top + inset, max(0, dayBottom - inset))
        let minimum = isLive ? liveFocusCardHeight : historyFocusBadgeHeight
        return (y, max(minimum, bottom - top - 2 * inset))
    }

    static func date(day: Date, minutes: Int, calendar: Calendar) -> Date {
        let start = calendar.startOfDay(for: day)
        // The grid measures wall time. Use the first occurrence of a repeated
        // hour and advance a nonexistent time to the next available slot.
        let days = Int(floor(Double(minutes) / 1440))
        let slot = minutes - days * 1440
        let target = calendar.date(byAdding: .day, value: days, to: start) ?? start
        return calendar.date(bySettingHour: slot / 60, minute: slot % 60, second: 0, of: target,
                             matchingPolicy: .nextTime, repeatedTimePolicy: .first) ?? target
    }

    static func layout(
        items: [WorkspaceCalendarItem],
        days: [Date],
        canvasWidth: CGFloat,
        hourHeight: CGFloat = defaultHourHeight,
        calendar: Calendar,
        weights: [CGFloat]? = nil
    ) -> [TimelinePositionedItem] {
        let combined = layoutColumns(items: items, days: days, canvasWidth: canvasWidth,
                                     hourHeight: hourHeight, calendar: calendar, weights: weights)
        guard combined.contains(where: { $0.item.isActiveFocus }) else { return combined }
        let hasHistory = combined.contains { $0.item.isFocusSession && !$0.item.isActiveFocus }
        let baseline = hasHistory
            ? Dictionary(grouping: layoutColumns(items: items.filter { !$0.isActiveFocus },
                                                  days: days, canvasWidth: canvasWidth, hourHeight: hourHeight,
                                                  calendar: calendar, weights: weights), by: \.dayIndex)
            : [:]
        let combinedByDay = Dictionary(grouping: combined, by: \.dayIndex)
        return days.indices.flatMap { dayIndex -> [TimelinePositionedItem] in
            let entries = combinedByDay[dayIndex] ?? []
            let live = entries.filter { $0.item.isActiveFocus }
            guard !live.isEmpty else { return entries }

            // Freeze history exactly as if the next timer had not started.
            // Reserve the normal green column for the live card where possible.
            let base = baseline[dayIndex] ?? []
            let history = base.filter { $0.item.isFocusSession }
            var plans = entries.filter { !$0.item.isFocusSession }
            if plans.contains(where: { plan in history.contains { plan.frame.intersects($0.frame) } }) {
                plans = base.filter { !$0.item.isFocusSession }
            }
            var positioned = plans + history
            for entry in live {
                positioned.append(placeLiveCard(entry, avoiding: positioned))
            }
            return positioned
        }
    }

    private static func layoutColumns(
        items: [WorkspaceCalendarItem], days: [Date], canvasWidth: CGFloat,
        hourHeight: CGFloat, calendar: Calendar, weights: [CGFloat]?
    ) -> [TimelinePositionedItem] {
        guard !days.isEmpty, hourHeight.isFinite, hourHeight > 0 else { return [] }
        let columnFrames = dayColumnFrames(
            canvasWidth: canvasWidth,
            weights: weights ?? Array(repeating: 1, count: days.count)
        )
        var results: [TimelinePositionedItem] = []

        for (dayIdx, day) in days.enumerated() {
            guard columnFrames.indices.contains(dayIdx) else { continue }
            let dayStart = calendar.startOfDay(for: day)
            guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else { continue }
            let dayInterval = DateInterval(start: dayStart, end: dayEnd)

            let dayBottom = CGFloat(totalHours) * hourHeight
            let dayItems = items.filter { !$0.isAllDay && $0.endDate > dayStart && $0.startDate < dayEnd }
            let sortedFocus = dayItems.filter(\.isFocusSession).sorted {
                // An arriving timer may move only its own label.
                if $0.isActiveFocus != $1.isActiveFocus { return !$0.isActiveFocus }
                if $0.startDate != $1.startDate { return $0.startDate < $1.startDate }
                if $0.endDate != $1.endDate { return $0.endDate < $1.endDate }
                return $0.id < $1.id
            }

            // All focus labels share a single vertical sequence. Pack the
            // labels before choosing the green/blue widths so adding space
            // for a later focus card cannot overlap a blue plan below it.
            var focusSpans: [String: (y: CGFloat, height: CGFloat)] = [:]
            var priorBottom: CGFloat = -.infinity
            var priorID: String?
            var connectedFocus = Set<String>()
            for item in sortedFocus {
                let natural = focusVerticalSpan(start: item.startDate, end: item.endDate, day: dayInterval,
                                                hourHeight: hourHeight, calendar: calendar, inset: 1,
                                                isLive: item.isActiveFocus)
                let earliest = priorBottom + focusCardGap
                let y = max(natural.y, earliest)
                if let priorID, y == earliest { connectedFocus.insert(priorID) }
                focusSpans[item.id] = (y, natural.height)
                priorBottom = y + natural.height
                priorID = item.id
            }

            func offset(_ date: Date) -> CGFloat {
                yOffset(for: date, dayStart: dayStart, hourHeight: hourHeight, calendar: calendar)
            }
            func collisionStart(_ item: WorkspaceCalendarItem) -> CGFloat {
                if let focus = focusSpans[item.id] { return focus.y - 1 }
                return offset(max(item.startDate, dayStart))
            }
            func collisionEnd(_ item: WorkspaceCalendarItem) -> CGFloat {
                if let focus = focusSpans[item.id] {
                    // Bridge blank space only between adjacent green cards.
                    // A following blue plan does not inherit the green gap.
                    return focus.y + focus.height + (connectedFocus.contains(item.id) ? focusCardGap : collisionGap)
                }
                let end = item.endDate >= dayEnd ? dayBottom : offset(item.endDate)
                return max(collisionStart(item) + 22, end)
            }

            let sortedItems = dayItems.sorted {
                let lhs = collisionStart($0), rhs = collisionStart($1)
                if lhs != rhs { return lhs < rhs }
                if $0.startDate != $1.startDate { return $0.startDate < $1.startDate }
                if $0.endDate != $1.endDate { return $0.endDate > $1.endDate }
                if case .timeBlock(let a) = $0, case .timeBlock(let b) = $1, a.taskId != b.taskId {
                    return a.taskId.uuidString < b.taskId.uuidString
                }
                return $0.id < $1.id
            }

            // A visually connected band gets one focus column. Blue plans
            // may still have multiple columns when their actual times overlap.
            var clusters: [[WorkspaceCalendarItem]] = []
            var currentCluster: [WorkspaceCalendarItem] = []
            var clusterEnd: CGFloat = -.infinity
            for item in sortedItems {
                let start = collisionStart(item), end = collisionEnd(item)
                if !currentCluster.isEmpty && start >= clusterEnd {
                    clusters.append(currentCluster)
                    currentCluster.removeAll(keepingCapacity: true)
                    clusterEnd = -.infinity
                }
                currentCluster.append(item)
                clusterEnd = max(clusterEnd, end)
            }
            if !currentCluster.isEmpty { clusters.append(currentCluster) }

            for cluster in clusters {
                let plans = cluster.filter { !$0.isFocusSession }
                let focus = cluster.filter(\.isFocusSession)
                var planColumnEnds: [CGFloat] = []
                var assigned: [(WorkspaceCalendarItem, Int)] = []
                for item in plans {
                    let start = collisionStart(item), end = collisionEnd(item)
                    if let free = planColumnEnds.firstIndex(where: { $0 <= start }) {
                        planColumnEnds[free] = end
                        assigned.append((item, free))
                    } else {
                        assigned.append((item, planColumnEnds.count))
                        planColumnEnds.append(end)
                    }
                }
                let greenColumn = planColumnEnds.count
                assigned.append(contentsOf: focus.map { ($0, greenColumn) })
                let total = max(1, greenColumn + (focus.isEmpty ? 0 : 1))
                for (item, index) in assigned {
                    let span: (y: CGFloat, height: CGFloat)
                    if let packed = focusSpans[item.id] {
                        span = packed
                    } else {
                        let top = offset(max(item.startDate, dayStart))
                        let end = offset(min(item.endDate, dayEnd))
                        span = (top + 1, max(20, end - top - 2))
                    }
                    results.append(TimelinePositionedItem(item: item, dayIndex: dayIdx, columnIndex: index,
                        columnCount: total, frame: cardFrame(column: columnFrames[dayIdx], index: index,
                                                          count: total, y: span.y, height: span.height)))
                }
            }
        }
        return results
    }

    private static func placeLiveCard(
        _ entry: TimelinePositionedItem, avoiding positioned: [TimelinePositionedItem]
    ) -> TimelinePositionedItem {
        var result = entry
        // The combined layout already accommodates all saved cards. Only
        // push forward further if restoring their previous blue/green
        // geometry exposed another obstacle. Never move an earlier card.
        let obstacles = positioned.filter {
            $0.item.isFocusSession || ($0.frame.maxX > entry.frame.minX && entry.frame.maxX > $0.frame.minX)
        }.sorted { $0.frame.minY < $1.frame.minY }
        for obstacle in obstacles {
            let rect = obstacle.frame
            let gap = obstacle.item.isFocusSession ? focusCardGap : collisionGap
            if rect.maxY + gap <= result.frame.minY { continue }
            if result.frame.maxY + focusCardGap <= rect.minY { break }
            if result.frame.maxY + gap <= rect.minY { continue }
            result.frame.origin.y = rect.maxY + gap
        }
        return result
    }
}
