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
    let frame: CGRect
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

    // The running timer describes the scheduled task itself. Only independent
    // timers and saved (editable) focus records need a separate card.
    static func linkedTimer(in items: [WorkspaceCalendarItem]) -> WorkspaceFocusBlockItem? {
        guard case .focusSession(let timer)? = items.first(where: { $0.isActiveFocus }),
              let taskId = timer.taskId else { return nil }
        return items.contains { item in
            guard case .timeBlock(let block) = item else { return false }
            return block.taskId == taskId && block.startDate < timer.endDate && block.endDate > timer.startDate
        } ? timer : nil
    }

    static func cardFrame(column: CGRect, index: Int, count: Int, y: CGFloat, height: CGFloat) -> CGRect {
        let padding = min(4, column.width * 0.05)
        let gap = min(3, column.width / CGFloat(count) * 0.08)
        let width = (column.width - padding * 2 - gap * CGFloat(count - 1)) / CGFloat(count)
        return CGRect(x: column.minX + padding + CGFloat(index) * (width + gap), y: y, width: width, height: height)
    }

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

    static func yOffset(for date: Date, dayStart: Date, hourHeight: CGFloat = defaultHourHeight,
                       calendar: Calendar = .current) -> CGFloat {
        let startComponents = calendar.dateComponents([.hour, .minute, .second], from: dayStart)
        let endComponents = calendar.dateComponents([.hour, .minute, .second], from: date)
        let startSeconds = Double(startComponents.hour ?? 0) * 3600
            + Double(startComponents.minute ?? 0) * 60 + Double(startComponents.second ?? 0)
        let endSeconds = Double(endComponents.hour ?? 0) * 3600
            + Double(endComponents.minute ?? 0) * 60 + Double(endComponents.second ?? 0)
        let seconds = max(0, min(24 * 3600, endSeconds - startSeconds))
        return CGFloat(seconds / 3600) * hourHeight
    }

    static func date(day: Date, minutes: Int, calendar: Calendar) -> Date {
        let start = calendar.startOfDay(for: day)
        return calendar.date(byAdding: .minute, value: minutes, to: start) ?? start.addingTimeInterval(TimeInterval(minutes * 60))
    }

    static func layout(
        items: [WorkspaceCalendarItem],
        days: [Date],
        canvasWidth: CGFloat,
        hourHeight: CGFloat = defaultHourHeight,
        calendar: Calendar,
        weights: [CGFloat]? = nil
    ) -> [TimelinePositionedItem] {
        guard !days.isEmpty else { return [] }
        let columnFrames = dayColumnFrames(
            canvasWidth: canvasWidth,
            weights: weights ?? Array(repeating: 1, count: days.count)
        )
        var results: [TimelinePositionedItem] = []

        for (dayIdx, day) in days.enumerated() {
            guard columnFrames.indices.contains(dayIdx) else { continue }
            let dayStart = calendar.startOfDay(for: day)
            guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else { continue }

            // Use the same minimum height for painting, clustering and column reuse.
            func visualEnd(_ item: WorkspaceCalendarItem) -> Date {
                let start = max(item.startDate, dayStart)
                return max(start.addingTimeInterval(22 * 3600 / hourHeight), min(item.endDate, dayEnd))
            }

            let dayItems = items.filter { !$0.isAllDay && $0.endDate > dayStart && $0.startDate < dayEnd }
                .sorted {
                    if $0.startDate != $1.startDate { return $0.startDate < $1.startDate }
                    if $0.endDate != $1.endDate { return $0.endDate > $1.endDate }
                    if case .timeBlock(let a) = $0, case .timeBlock(let b) = $1, a.taskId != b.taskId {
                        return a.taskId.uuidString < b.taskId.uuidString
                    }
                    return $0.id < $1.id
                }

            // Sweep-line cluster assignment so concurrent items share column width cleanly.
            var clusters: [[WorkspaceCalendarItem]] = []
            var currentCluster: [WorkspaceCalendarItem] = []
            var clusterMaxEnd = Date.distantPast

            for item in dayItems {
                let clippedStart = max(item.startDate, dayStart)
                let clippedEnd = visualEnd(item)
                if currentCluster.isEmpty || clippedStart < clusterMaxEnd {
                    currentCluster.append(item)
                    if clippedEnd > clusterMaxEnd { clusterMaxEnd = clippedEnd }
                } else {
                    clusters.append(currentCluster)
                    currentCluster = [item]
                    clusterMaxEnd = clippedEnd
                }
            }
            if !currentCluster.isEmpty {
                clusters.append(currentCluster)
            }

            for cluster in clusters {
                var columnEndDates: [Date] = []
                var assigned: [(item: WorkspaceCalendarItem, col: Int)] = []

                for item in cluster {
                    let clippedStart = max(item.startDate, dayStart)
                    let clippedEnd = visualEnd(item)
                    if let freeCol = columnEndDates.firstIndex(where: { $0 <= clippedStart }) {
                        columnEndDates[freeCol] = clippedEnd
                        assigned.append((item, freeCol))
                    } else {
                        columnEndDates.append(clippedEnd)
                        assigned.append((item, columnEndDates.count - 1))
                    }
                }

                let totalCols = max(1, columnEndDates.count)
                for entry in assigned {
                    let clippedStart = max(entry.item.startDate, dayStart)
                    let clippedEnd = min(entry.item.endDate, dayEnd)
                    let topY = yOffset(for: clippedStart, dayStart: dayStart, hourHeight: hourHeight, calendar: calendar)
                    let bottomY = max(topY + 20, yOffset(for: clippedEnd, dayStart: dayStart, hourHeight: hourHeight, calendar: calendar))
                    let frame = cardFrame(column: columnFrames[dayIdx], index: entry.col, count: totalCols,
                                          y: topY + 1, height: max(20, bottomY - topY - 2))
                    results.append(TimelinePositionedItem(
                        item: entry.item,
                        dayIndex: dayIdx,
                        columnIndex: entry.col,
                        columnCount: totalCols,
                        frame: frame
                    ))
                }
            }
        }

        return results
    }
}
