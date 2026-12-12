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

    static func dayColumnWidth(canvasWidth: CGFloat, dayCount: Int) -> CGFloat {
        guard dayCount > 0 else { return 0 }
        return max(1, (canvasWidth - rulerWidth) / CGFloat(dayCount))
    }

    static func dayIndex(forX x: CGFloat, canvasWidth: CGFloat, dayCount: Int) -> Int? {
        guard dayCount > 0, x >= rulerWidth else { return nil }
        let colWidth = dayColumnWidth(canvasWidth: canvasWidth, dayCount: dayCount)
        guard colWidth > 0 else { return nil }
        let idx = Int(floor((x - rulerWidth) / colWidth))
        return max(0, min(dayCount - 1, idx))
    }

    static func snappedMinutes(forY y: CGFloat, hourHeight: CGFloat = defaultHourHeight, snap: WorkspaceSnapInterval) -> Int {
        let clampedY = max(0, min(CGFloat(totalHours) * hourHeight, y))
        let rawMinutes = Int(round((clampedY / hourHeight) * 60.0))
        return WorkspaceViewModel.snapMinutes(rawMinutes, interval: snap)
    }

    static func yOffset(for date: Date, dayStart: Date, hourHeight: CGFloat = defaultHourHeight) -> CGFloat {
        let minutes = max(0, min(24 * 60, date.timeIntervalSince(dayStart) / 60.0))
        return (CGFloat(minutes) / 60.0) * hourHeight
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
        calendar: Calendar
    ) -> [TimelinePositionedItem] {
        guard !days.isEmpty else { return [] }
        let colWidth = dayColumnWidth(canvasWidth: canvasWidth, dayCount: days.count)
        var results: [TimelinePositionedItem] = []

        for (dayIdx, day) in days.enumerated() {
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
                let innerPadding = min(4, colWidth * 0.05)
                let gap = min(3, colWidth / CGFloat(totalCols) * 0.08)
                let usableWidth = colWidth - innerPadding * 2 - gap * CGFloat(totalCols - 1)
                let itemWidth = usableWidth / CGFloat(totalCols)

                for entry in assigned {
                    let clippedStart = max(entry.item.startDate, dayStart)
                    let clippedEnd = min(entry.item.endDate, dayEnd)
                    let topY = yOffset(for: clippedStart, dayStart: dayStart, hourHeight: hourHeight)
                    let bottomY = max(topY + 20, yOffset(for: clippedEnd, dayStart: dayStart, hourHeight: hourHeight))
                    let x = rulerWidth + CGFloat(dayIdx) * colWidth + innerPadding + CGFloat(entry.col) * (itemWidth + gap)
                    let frame = CGRect(x: x, y: topY + 1, width: itemWidth, height: max(20, bottomY - topY - 2))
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
