//
//  FocusTimeAccounting.swift
//  Calendr
//
//  Shared wall-clock accounting for the workbench, Edge Dock and Agent API.
//

import Foundation

enum FocusTimeAccounting {
    static let minimumRecordedSeconds: TimeInterval = 60
    static let minimumNewPomodoroSegmentSeconds: TimeInterval = 3 * 60

    static func retainsNewPomodoroSegment(_ duration: TimeInterval) -> Bool {
        duration >= minimumNewPomodoroSegmentSeconds
    }

    private static func group(_ session: FocusSession) -> UUID { session.groupId ?? session.id }

    /// Exclude future or open intervals and preserve the existing accounting
    /// of previously recorded data. FocusStore applies the new per-segment
    /// rule before closing a new Pomodoro; period clipping never re-tests it.
    static func recorded(
        _ sessions: [FocusSession], before now: Date, in range: DateInterval? = nil
    ) -> [FocusSession] {
        let candidates = sessions.filter {
            ($0.source == .pomodoro || $0.source == .manual)
                && $0.startDate < now && $0.duration > 0
        }
        let relevantGroups = range.map { window in
            Set(candidates.lazy.filter {
                $0.startDate < window.end && min($0.endDate, now) > window.start
            }.map(group))
        }
        let grouped = Dictionary(grouping: candidates.filter {
            relevantGroups?.contains(group($0)) != false
        }, by: group)

        let qualified = Set(grouped.compactMap { id, values -> UUID? in
            var lastEnd = Date.distantPast
            var elapsed: TimeInterval = 0
            for session in values.sorted(by: { $0.startDate < $1.startDate }) {
                let end = min(session.endDate, now)
                elapsed += max(0, end.timeIntervalSince(max(lastEnd, session.startDate)))
                if elapsed >= minimumRecordedSeconds { return id }
                lastEnd = max(lastEnd, end)
            }
            return nil
        })
        return candidates.compactMap { session in
            guard qualified.contains(group(session)) else { return nil }
            let lower = max(session.startDate, range?.start ?? session.startDate)
            let upper = min(session.endDate, now, range?.end ?? now)
            guard upper > lower else { return nil }
            var clipped = session
            clipped.startDate = lower
            clipped.endDate = upper
            return clipped
        }
    }

    struct Share {
        let categoryID: UUID
        let titles: [String]
    }

    struct Slice {
        let start: Date
        let end: Date
        let shares: [Share]

        func seconds(from lower: Date, to upper: Date) -> TimeInterval {
            max(0, min(end, upper).timeIntervalSince(max(start, lower)))
        }

        func secondsPerShare(from lower: Date, to upper: Date) -> TimeInterval {
            seconds(from: lower, to: upper) / Double(shares.count)
        }
    }

    /// Make non-overlapping pieces. Sum wall-clock time once and split only
    /// simultaneous minutes equally among distinct lists, not among records.
    /// Legacy estimated plans contribute only where no recorded focus exists.
    static func slices(
        recorded: [FocusSession], estimates: [FocusSession] = [],
        categoryID: (UUID?) -> UUID = { _ in AnalyticsCategory.uncategorized.id }
    ) -> [Slice] {
        struct Entry {
            let category: UUID
            let title: String?
            let measured: Bool
        }
        struct Boundary {
            let date: Date
            let index: Int
            let starts: Bool
        }
        let sessions = recorded + estimates
        var entries: [Entry] = []
        var boundaries: [Boundary] = []
        for (index, interval) in sessions.enumerated() where interval.endDate > interval.startDate {
            boundaries.append(Boundary(date: interval.startDate, index: entries.count, starts: true))
            boundaries.append(Boundary(date: interval.endDate, index: entries.count, starts: false))
            entries.append(Entry(category: categoryID(interval.listId), title: interval.taskTitle,
                                 measured: index < recorded.count))
        }
        let ordered = boundaries.sorted { $0.date < $1.date }
        guard let first = ordered.first else { return [] }
        var measured: [Int: Entry] = [:]
        var estimated: [Int: Entry] = [:]
        var previous = first.date
        var result: [Slice] = []
        for boundary in ordered {
            let active = measured.isEmpty ? estimated : measured
            if previous < boundary.date, !active.isEmpty {
                let byCategory = Dictionary(grouping: active.values, by: \.category)
                let shares = byCategory.map { id, values in
                    Share(categoryID: id, titles: Set(values.compactMap(\.title)).sorted())
                }.sorted { $0.categoryID.uuidString < $1.categoryID.uuidString }
                result.append(Slice(start: previous, end: boundary.date, shares: shares))
            }

            let entry = entries[boundary.index]
            if entry.measured {
                measured[boundary.index] = boundary.starts ? entry : nil
            } else {
                estimated[boundary.index] = boundary.starts ? entry : nil
            }
            previous = boundary.date
        }
        return result
    }
}
