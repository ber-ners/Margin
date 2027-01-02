//
//  QuickCaptureParser.swift
//  Calendr
//
//  Deterministic natural-language parser for Quick Capture & Workspace rapid entry.
//  Extracts cleaned title, optional scheduled time-block range or due date,
//  `/list` query, `#tags`, and safe URLs without requiring network or WebView.
//

import Foundation

struct QuickCaptureParseResult: Equatable, Sendable {
    let rawText: String
    let cleanedTitle: String
    let dueDate: Date?
    let isAllDayDue: Bool
    let timeBlockStart: Date?
    let timeBlockEnd: Date?
    let listQuery: String?
    let urls: [URL]
    let tags: [String]

    var hasSchedule: Bool {
        timeBlockStart != nil || dueDate != nil
    }

    var schedulePreviewLabel: String? {
        guard hasSchedule else { return nil }
        let dateFormatter = DateFormatter()
        dateFormatter.doesRelativeDateFormatting = true
        dateFormatter.dateStyle = .short
        dateFormatter.timeStyle = .none

        if let start = timeBlockStart, let end = timeBlockEnd {
            let timeFormatter = DateFormatter()
            timeFormatter.dateFormat = "HH:mm"
            let dayPart = dateFormatter.string(from: start)
            return "\(dayPart) \(timeFormatter.string(from: start))–\(timeFormatter.string(from: end))"
        }
        if let dueDate {
            return dateFormatter.string(from: dueDate)
        }
        return nil
    }
}

enum QuickCaptureParser {

    /// Skip live natural-language schedule parsing above this length so huge
    /// clipboard pastes never stall live typing on the main thread.
    static let maxLiveParseCharacterCount = 1_024

    static func parse(
        _ rawText: String,
        referenceDate: Date = Date(),
        calendar: Calendar = .current,
        defaultDurationMinutes: Int = 60,
        preferredLanguage: EventTitleParserLanguage? = nil
    ) -> QuickCaptureParseResult {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return QuickCaptureParseResult(
                rawText: rawText,
                cleanedTitle: "",
                dueDate: nil,
                isAllDayDue: false,
                timeBlockStart: nil,
                timeBlockEnd: nil,
                listQuery: nil,
                urls: [],
                tags: []
            )
        }

        if let limitIndex = trimmed.index(
            trimmed.startIndex,
            offsetBy: maxLiveParseCharacterCount,
            limitedBy: trimmed.endIndex
        ), limitIndex < trimmed.endIndex {
            return QuickCaptureParseResult(
                rawText: rawText,
                cleanedTitle: trimmed,
                dueDate: nil,
                isAllDayDue: false,
                timeBlockStart: nil,
                timeBlockEnd: nil,
                listQuery: nil,
                urls: [],
                tags: []
            )
        }

        let metadata = CaptureItem.extractMetadata(from: trimmed)
        let language = resolvedLanguage(for: trimmed, preferred: preferredLanguage)
        let parsed = EventTitleParser.parseSynchronous(
            trimmed,
            calendar: calendar,
            referenceDate: referenceDate,
            language: language
        )

        let title = parsed.cleanedTitle.isEmpty ? trimmed : parsed.cleanedTitle
        let defaultDuration = TimeInterval(max(5, defaultDurationMinutes) * 60)

        let resolved = resolveSchedule(
            from: parsed,
            referenceDate: referenceDate,
            calendar: calendar,
            defaultDuration: defaultDuration
        )

        return QuickCaptureParseResult(
            rawText: rawText,
            cleanedTitle: title,
            dueDate: resolved.dueDate,
            isAllDayDue: resolved.isAllDay,
            timeBlockStart: resolved.blockStart,
            timeBlockEnd: resolved.blockEnd,
            listQuery: parsed.calendarQuery,
            urls: metadata.urls,
            tags: metadata.tags
        )
    }

    /// Matches a `/list` query against available task lists (exact -> prefix -> substring).
    static func matchListId(query: String?, in lists: [WorkspaceListItem]) -> UUID? {
        guard let rawQuery = query?.trimmingCharacters(in: .whitespacesAndNewlines), !rawQuery.isEmpty else {
            return nil
        }
        let needle = rawQuery.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).lowercased()
        let normalized = lists.map { (id: $0.id, name: $0.title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).lowercased()) }
        if let exact = normalized.first(where: { $0.name == needle }) { return exact.id }
        if let prefix = normalized.first(where: { $0.name.hasPrefix(needle) }) { return prefix.id }
        if let contains = normalized.first(where: { $0.name.contains(needle) }) { return contains.id }
        return nil
    }

    static func scheduleSummary(
        for result: QuickCaptureParseResult,
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> String? {
        guard result.hasSchedule else { return nil }
        let dateFormatter = DateFormatter()
        dateFormatter.calendar = calendar
        dateFormatter.locale = locale
        dateFormatter.doesRelativeDateFormatting = true
        dateFormatter.dateStyle = .short
        dateFormatter.timeStyle = .none

        if let start = result.timeBlockStart, let end = result.timeBlockEnd {
            let timeFormatter = DateFormatter()
            timeFormatter.calendar = calendar
            timeFormatter.locale = locale
            timeFormatter.dateFormat = "HH:mm"
            return "\(dateFormatter.string(from: start)) \(timeFormatter.string(from: start))–\(timeFormatter.string(from: end))"
        }
        if let due = result.dueDate {
            return dateFormatter.string(from: due)
        }
        return nil
    }

    private static func resolvedLanguage(
        for text: String,
        preferred: EventTitleParserLanguage?
    ) -> EventTitleParserLanguage {
        if text.unicodeScalars.contains(where: {
            (0x4E00...0x9FFF).contains($0.value)
                || (0x3400...0x4DBF).contains($0.value)
                || (0xF900...0xFAFF).contains($0.value)
        }) {
            return .chinese
        }
        if let preferred, preferred != .universal {
            return preferred
        }
        return .english
    }

    private static func resolveSchedule(
        from parsed: EventTitleParseResult,
        referenceDate: Date,
        calendar: Calendar,
        defaultDuration: TimeInterval
    ) -> (dueDate: Date?, isAllDay: Bool, blockStart: Date?, blockEnd: Date?) {
        let explicitDuration = durationInterval(from: parsed.duration)

        // 1. Relative start ("in 30 minutes", "半小时后", "2小时后")
        if let relative = parsed.relativeStart {
            let delta = durationInterval(value: relative.value, unit: relative.unit)
            let start = referenceDate.addingTimeInterval(delta)
            let end = start.addingTimeInterval(explicitDuration ?? defaultDuration)
            return (calendar.startOfDay(for: start), false, start, end)
        }

        // 2. Resolve base calendar day if any date token was matched.
        let baseDay = resolveDay(from: parsed, referenceDate: referenceDate, calendar: calendar)

        // 3. Explicit clock time (with optional date; defaults to today if date omitted).
        if !parsed.isAllDay, let startClock = parsed.time {
            let day = baseDay ?? calendar.startOfDay(for: referenceDate)
            guard let start = calendar.date(bySettingHour: startClock.hour, minute: startClock.minute, second: 0, of: day) else {
                return (day, true, nil, nil)
            }

            let end: Date
            if let endClock = parsed.endTime,
               var candidateEnd = calendar.date(bySettingHour: endClock.hour, minute: endClock.minute, second: 0, of: day) {
                if candidateEnd <= start {
                    candidateEnd = calendar.date(byAdding: .day, value: 1, to: candidateEnd) ?? start.addingTimeInterval(defaultDuration)
                }
                end = candidateEnd
            } else {
                end = start.addingTimeInterval(explicitDuration ?? defaultDuration)
            }
            return (calendar.startOfDay(for: start), false, start, end)
        }

        // 4. Date-only or explicit all-day.
        if let baseDay {
            return (baseDay, true, nil, nil)
        }
        if parsed.isAllDay {
            return (calendar.startOfDay(for: referenceDate), true, nil, nil)
        }

        return (nil, false, nil, nil)
    }

    private static func resolveDay(
        from parsed: EventTitleParseResult,
        referenceDate: Date,
        calendar: Calendar
    ) -> Date? {
        let today = calendar.startOfDay(for: referenceDate)

        if let offset = parsed.dayOffset {
            return calendar.date(byAdding: .day, value: offset, to: today)
        }

        if let numeric = parsed.numericDate {
            let currentYear = calendar.component(.year, from: today)
            var components = DateComponents(year: numeric.year ?? currentYear, month: numeric.month, day: numeric.day)
            if var candidate = calendar.date(from: components) {
                if numeric.year == nil, candidate < today {
                    components.year = currentYear + 1
                    candidate = calendar.date(from: components) ?? candidate
                }
                return calendar.startOfDay(for: candidate)
            }
        }

        if let weekdaySpec = parsed.weekday {
            let currentWeekday = calendar.component(.weekday, from: today)
            var delta = (weekdaySpec.weekday - currentWeekday + 7) % 7
            switch weekdaySpec.occurrence {
            case .nearest:
                if delta == 0 { delta = 0 }
            case .following:
                // "下周X" moves into next week (using Monday-start week convention).
                let daysToNextMonday = ((2 - currentWeekday + 7) % 7)
                let mondayOffset = daysToNextMonday == 0 ? 7 : daysToNextMonday
                let targetFromMonday = (weekdaySpec.weekday - 2 + 7) % 7
                delta = mondayOffset + targetFromMonday
            }
            return calendar.date(byAdding: .day, value: delta, to: today)
        }

        return nil
    }

    private static func durationInterval(from duration: EventTitleDuration?) -> TimeInterval? {
        guard let duration else { return nil }
        return durationInterval(value: duration.value, unit: duration.unit)
    }

    private static func durationInterval(value: Int, unit: EventTitleDurationUnit) -> TimeInterval {
        switch unit {
        case .minute: return TimeInterval(value * 60)
        case .hour: return TimeInterval(value * 3600)
        case .day: return TimeInterval(value * 86400)
        case .week: return TimeInterval(value * 7 * 86400)
        }
    }
}
