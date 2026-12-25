//
//  RecurrenceEngine.swift
//  Calendr
//
//  Pure deterministic recurrence calculator for recurring tasks and routine time blocks.
//

import Foundation

enum RecurrenceEngine {

    static let defaultHorizonDays = 60
    static let defaultMaxOccurrences = 45

    /// Computes the next occurrence date strictly after `anchor` according to `rule`,
    /// preserving the time-of-day components of `anchor` in `calendar`.
    static func nextDate(
        after anchor: Date,
        rule: LocalRecurrenceRule,
        calendar: Calendar
    ) -> Date? {
        let step = max(1, rule.interval)
        let candidate: Date?

        switch rule.frequency {
        case .daily:
            candidate = calendar.date(byAdding: .day, value: step, to: anchor)

        case .weekdays:
            var cursor = anchor
            var remaining = step
            var found: Date?
            while remaining > 0 {
                guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { return nil }
                cursor = next
                let wd = calendar.component(.weekday, from: cursor)
                if (2...6).contains(wd) {
                    remaining -= 1
                    if remaining == 0 { found = cursor }
                }
            }
            candidate = found

        case .weekly:
            let targets = Set(rule.weekdays?.filter { (1...7).contains($0) } ?? [])
            if targets.isEmpty {
                candidate = calendar.date(byAdding: .weekOfYear, value: step, to: anchor)
            } else {
                candidate = nextWeeklyMatchingDate(after: anchor, intervalWeeks: step, weekdays: targets, calendar: calendar)
            }

        case .monthly:
            candidate = calendar.date(byAdding: .month, value: step, to: anchor)
        }

        guard let candidate else { return nil }
        if let endDate = rule.endDate, candidate > endDate {
            return nil
        }
        return candidate
    }

    /// Generates the series of future routine time-block intervals after `startDate`
    /// (excluding `startDate` itself) within `horizonDays` and capped at `maxCount`.
    static func futureOccurrences(
        after startDate: Date,
        duration: TimeInterval,
        rule: LocalRecurrenceRule,
        horizonDays: Int = defaultHorizonDays,
        maxCount: Int = defaultMaxOccurrences,
        calendar: Calendar
    ) -> [(start: Date, end: Date)] {
        guard duration > 0, maxCount > 0, horizonDays > 0 else { return [] }
        let horizonLimit = calendar.date(byAdding: .day, value: horizonDays, to: startDate) ?? startDate
        let effectiveEnd = rule.endDate.map { min($0, horizonLimit) } ?? horizonLimit

        var results: [(start: Date, end: Date)] = []
        var cursor = startDate

        while results.count < maxCount {
            guard let nextStart = nextDate(after: cursor, rule: rule, calendar: calendar),
                  nextStart <= effectiveEnd
            else { break }
            results.append((start: nextStart, end: nextStart.addingTimeInterval(duration)))
            cursor = nextStart
        }

        return results
    }

    static func localizedTitle(for rule: LocalRecurrenceRule?) -> String {
        guard let rule else { return Strings.Recurrence.never }
        switch rule.frequency {
        case .daily: return Strings.Recurrence.daily
        case .weekdays: return Strings.Recurrence.weekdays
        case .weekly: return Strings.Recurrence.weekly
        case .monthly: return Strings.Recurrence.monthly
        }
    }

    private static func nextWeeklyMatchingDate(
        after anchor: Date,
        intervalWeeks: Int,
        weekdays: Set<Int>,
        calendar: Calendar
    ) -> Date? {
        let currentWeekday = calendar.component(.weekday, from: anchor)
        // First look for a later matching weekday within the same calendar week (Mon..Sun).
        let anchorIndex = (currentWeekday - 2 + 7) % 7 // Mon=0 .. Sun=6
        for delta in 1..<(7 - anchorIndex) {
            guard let next = calendar.date(byAdding: .day, value: delta, to: anchor) else { continue }
            if weekdays.contains(calendar.component(.weekday, from: next)) {
                return next
            }
        }

        // Otherwise advance `intervalWeeks` weeks from the start of the current Monday-based week.
        guard let weekMonday = calendar.date(byAdding: .day, value: -anchorIndex, to: anchor),
              let nextWeekMonday = calendar.date(byAdding: .day, value: intervalWeeks * 7, to: weekMonday)
        else { return nil }

        for offset in 0..<7 {
            guard let candidate = calendar.date(byAdding: .day, value: offset, to: nextWeekMonday) else { continue }
            if weekdays.contains(calendar.component(.weekday, from: candidate)) {
                return candidate
            }
        }
        return nil
    }
}
