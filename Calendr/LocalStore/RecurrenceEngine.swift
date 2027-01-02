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
    static let maxAllowedOccurrences = 1_000
    private static let maxHorizonDays = 3_650
    private static let maxInterval = 366

    /// Computes the next occurrence date strictly after `anchor` according to `rule`,
    /// preserving the time-of-day components of `anchor` in `calendar`.
    static func nextDate(
        after anchor: Date,
        rule: LocalRecurrenceRule,
        calendar: Calendar
    ) -> Date? {
        let step = min(maxInterval, max(1, rule.interval))
        let candidate: Date?

        switch rule.frequency {
        case .daily:
            candidate = adding(.day, value: step, to: anchor, calendar: calendar)

        case .weekdays:
            var cursor = anchor
            var remaining = step
            var found: Date?
            let maxSteps = step * 3 + 7
            var steps = 0
            while remaining > 0, steps < maxSteps {
                steps += 1
                guard let next = adding(.day, value: 1, to: cursor, calendar: calendar),
                      next > cursor
                else { return nil }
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
                candidate = adding(.weekOfYear, value: step, to: anchor, calendar: calendar)
            } else {
                candidate = nextWeeklyMatchingDate(after: anchor, intervalWeeks: step, weekdays: targets, calendar: calendar)
            }

        case .monthly:
            candidate = adding(.month, value: step, to: anchor, calendar: calendar)
        }

        guard let candidate, candidate > anchor else { return nil }
        if let endDate = rule.endDate, candidate > endDate {
            return nil
        }
        return candidate
    }

    /// Generates the series of future routine time-block intervals after `startDate`
    /// (excluding `startDate` itself) within `horizonDays` and capped at `maxCount`.
    /// Anchors monthly/daily/weekly step calculations to `startDate` so end-of-month
    /// dates (e.g. Jan 31 -> Feb 28 -> Mar 31) and DST transitions do not permanently drift.
    static func futureOccurrences(
        after startDate: Date,
        duration: TimeInterval,
        rule: LocalRecurrenceRule,
        horizonDays: Int = defaultHorizonDays,
        maxCount: Int = defaultMaxOccurrences,
        calendar: Calendar
    ) -> [(start: Date, end: Date)] {
        guard duration > 0, duration.isFinite, maxCount > 0, horizonDays > 0 else { return [] }
        let safeMaxCount = min(maxCount, Self.maxAllowedOccurrences)
        let safeHorizonDays = min(horizonDays, Self.maxHorizonDays)
        guard let horizonLimit = calendar.date(byAdding: .day, value: safeHorizonDays, to: startDate),
              horizonLimit > startDate
        else { return [] }
        let effectiveEnd = rule.endDate.map { min($0, horizonLimit) } ?? horizonLimit
        guard effectiveEnd > startDate else { return [] }
        let step = min(maxInterval, max(1, rule.interval))
        let anchorTime = calendar.dateComponents([.hour, .minute, .second], from: startDate)

        var results: [(start: Date, end: Date)] = []
        var cursor = startDate

        switch rule.frequency {
        case .daily, .monthly:
            let component: Calendar.Component = rule.frequency == .daily ? .day : .month
            for n in 1...safeMaxCount {
                let (offset, overflow) = step.multipliedReportingOverflow(by: n)
                guard !overflow,
                      let nextStart = adding(component, value: offset, to: startDate, preserving: anchorTime, calendar: calendar),
                      nextStart > cursor,
                      nextStart <= effectiveEnd
                else { break }
                results.append((start: nextStart, end: nextStart.addingTimeInterval(duration)))
                cursor = nextStart
            }

        case .weekly where (rule.weekdays?.filter { (1...7).contains($0) } ?? []).isEmpty:
            for n in 1...safeMaxCount {
                let (offset, overflow) = step.multipliedReportingOverflow(by: n)
                guard !overflow,
                      let nextStart = adding(.weekOfYear, value: offset, to: startDate, preserving: anchorTime, calendar: calendar),
                      nextStart > cursor,
                      nextStart <= effectiveEnd
                else { break }
                results.append((start: nextStart, end: nextStart.addingTimeInterval(duration)))
                cursor = nextStart
            }

        case .weekdays, .weekly:
            while results.count < safeMaxCount {
                guard let rawNext = nextDate(after: cursor, rule: rule, calendar: calendar) else { break }
                let nextStart = restoringWallClock(anchorTime, onto: rawNext, calendar: calendar)
                guard nextStart > cursor, nextStart <= effectiveEnd else { break }
                results.append((start: nextStart, end: nextStart.addingTimeInterval(duration)))
                cursor = nextStart
            }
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

    private static func adding(
        _ component: Calendar.Component,
        value: Int,
        to anchor: Date,
        preserving time: DateComponents? = nil,
        calendar: Calendar
    ) -> Date? {
        guard let shifted = calendar.date(byAdding: component, value: value, to: anchor) else { return nil }
        let targetTime = time ?? calendar.dateComponents([.hour, .minute, .second], from: anchor)
        return restoringWallClock(targetTime, onto: shifted, calendar: calendar)
    }

    private static func restoringWallClock(_ time: DateComponents, onto date: Date, calendar: Calendar) -> Date {
        guard let hour = time.hour, let minute = time.minute, let second = time.second else { return date }
        let current = calendar.dateComponents([.hour, .minute, .second], from: date)
        if current.hour == hour && current.minute == minute && current.second == second {
            return date
        }
        return calendar.date(
            bySettingHour: hour,
            minute: minute,
            second: second,
            of: date,
            matchingPolicy: .nextTimePreservingSmallerComponents
        ) ?? date
    }

    private static func nextWeeklyMatchingDate(
        after anchor: Date,
        intervalWeeks: Int,
        weekdays: Set<Int>,
        calendar: Calendar
    ) -> Date? {
        let currentWeekday = calendar.component(.weekday, from: anchor)
        let firstWeekday = (1...7).contains(calendar.firstWeekday) ? calendar.firstWeekday : 2
        let anchorIndex = (currentWeekday - firstWeekday + 7) % 7
        for delta in 1..<(7 - anchorIndex) {
            guard let next = adding(.day, value: delta, to: anchor, calendar: calendar) else { continue }
            if weekdays.contains(calendar.component(.weekday, from: next)) {
                return next
            }
        }

        guard let weekStart = adding(.day, value: -anchorIndex, to: anchor, calendar: calendar),
              let nextWeekStart = adding(.day, value: intervalWeeks * 7, to: weekStart, calendar: calendar)
        else { return nil }

        for offset in 0..<7 {
            guard let candidate = adding(.day, value: offset, to: nextWeekStart, calendar: calendar) else { continue }
            if weekdays.contains(calendar.component(.weekday, from: candidate)) {
                return candidate
            }
        }
        return nil
    }
}
