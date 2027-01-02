//
//  EventTitleParser.swift
//  Calendr
//

import Foundation

enum EventTitleTokenKind: Equatable {
    case date
    case time
    case duration
    case allDay
    case calendar
}

struct EventTitleToken: Equatable {
    let kind: EventTitleTokenKind
    let range: NSRange
}

struct EventTitleTime: Equatable {
    let hour: Int
    let minute: Int
}

struct EventTitleNumericDate: Equatable {
    let month: Int
    let day: Int
    let year: Int?
}

enum EventTitleWeekdayOccurrence: Equatable {
    case nearest
    case following
}

struct EventTitleWeekday: Equatable {
    let weekday: Int
    let occurrence: EventTitleWeekdayOccurrence
}

enum EventTitleDurationUnit: Equatable {
    case minute
    case hour
    case day
    case week
}

struct EventTitleDuration: Equatable {
    let value: Int
    let unit: EventTitleDurationUnit
}

struct EventTitleRelativeStart: Equatable {
    let value: Int
    let unit: EventTitleDurationUnit
}

struct EventTitleParseResult: Equatable {
    let cleanedTitle: String
    let dayOffset: Int?
    let numericDate: EventTitleNumericDate?
    let weekday: EventTitleWeekday?
    let time: EventTitleTime?
    let endTime: EventTitleTime?
    let relativeStart: EventTitleRelativeStart?
    let duration: EventTitleDuration?
    let isAllDay: Bool
    let calendarQuery: String?
    let tokens: [EventTitleToken]

    static func empty() -> Self {
        .init(
            cleanedTitle: "",
            dayOffset: nil,
            numericDate: nil,
            weekday: nil,
            time: nil,
            endTime: nil,
            relativeStart: nil,
            duration: nil,
            isAllDay: false,
            calendarQuery: nil,
            tokens: []
        )
    }
}

struct EventTitleDateMatch: Equatable {
    let dayOffset: Int?
    let time: EventTitleTime?
    let numericDate: EventTitleNumericDate?
    let weekday: EventTitleWeekday?
}

struct EventTitleTimeMatch: Equatable {
    let time: EventTitleTime
    let endTime: EventTitleTime?
}

struct EventTitleRelativeStartMatch: Equatable {
    let relativeStart: EventTitleRelativeStart
}

struct EventTitleDurationMatch: Equatable {
    let duration: EventTitleDuration
}

extension EventTitleInstructions {

    struct Item<Info: Equatable>: Equatable {
        let range: NSRange
        let info: Info
    }
}

typealias EventTitleDateMatchItem = EventTitleInstructions.Item<EventTitleDateMatch>
typealias EventTitleTimeMatchItem = EventTitleInstructions.Item<EventTitleTimeMatch>
typealias EventTitleRelativeStartMatchItem = EventTitleInstructions.Item<EventTitleRelativeStartMatch>
typealias EventTitleDurationMatchItem = EventTitleInstructions.Item<EventTitleDurationMatch>

/// Everything a language recognised in a title.
struct EventTitleInstructions {
    var dates: [EventTitleDateMatchItem] = []
    var times: [EventTitleTimeMatchItem] = []
    var relativeStarts: [EventTitleRelativeStartMatchItem] = []
    var durations: [EventTitleDurationMatchItem] = []
    var allDayRanges: [NSRange] = []
}

enum EventTitleParser {

    static func parse(
        _ text: String,
        calendar: Calendar,
        referenceDate: Date,
        language: EventTitleParserLanguage
    ) async -> EventTitleParseResult {
        let context = prepareContext(for: text)
        let instructions = await language.parser.instructions(
            in: text,
            calendar: calendar,
            referenceDate: referenceDate,
            excluding: context.excludedRanges,
            firstWordRange: context.firstWordRange
        )
        return finalizeResult(
            text: text,
            calendar: calendar,
            referenceDate: referenceDate,
            context: context,
            instructions: instructions
        )
    }

    /// Synchronous parse entry point for deterministic language parsers
    /// (Chinese / English / Czech) used by real-time Quick Capture previews.
    static func parseSynchronous(
        _ text: String,
        calendar: Calendar,
        referenceDate: Date,
        language: EventTitleParserLanguage
    ) -> EventTitleParseResult {
        let context = prepareContext(for: text)
        let instructions: EventTitleInstructions = switch language {
        case .chinese:
            ChineseEventTitleParser.instructions(
                in: text,
                calendar: calendar,
                referenceDate: referenceDate,
                excluding: context.excludedRanges,
                firstWordRange: context.firstWordRange
            )
        case .english, .universal:
            EnglishEventTitleParser.instructions(
                in: text,
                calendar: calendar,
                referenceDate: referenceDate,
                excluding: context.excludedRanges,
                firstWordRange: context.firstWordRange
            )
        case .czech:
            CzechEventTitleParser.instructions(
                in: text,
                calendar: calendar,
                referenceDate: referenceDate,
                excluding: context.excludedRanges,
                firstWordRange: context.firstWordRange
            )
        }
        return finalizeResult(
            text: text,
            calendar: calendar,
            referenceDate: referenceDate,
            context: context,
            instructions: instructions
        )
    }

    private struct ParseContext {
        let firstWordRange: NSRange?
        let calendarMatch: CalendarMatch?
        let calendarRanges: [NSRange]
        let excludedRanges: [NSRange]
    }

    private static func prepareContext(for text: String) -> ParseContext {
        let firstWordRange = firstWordRange(in: text)
        let calendarMatches = findCalendarMatches(in: text, firstWordRange: firstWordRange)
        let calendarMatch = calendarMatches.last
        let calendarRanges = calendarMatches.map(\.range)
        let excludedRanges = calendarRanges + [firstWordRange].compactMap { $0 }
        return ParseContext(
            firstWordRange: firstWordRange,
            calendarMatch: calendarMatch,
            calendarRanges: calendarRanges,
            excludedRanges: excludedRanges
        )
    }

    private static func finalizeResult(
        text: String,
        calendar: Calendar,
        referenceDate: Date,
        context: ParseContext,
        instructions initialInstructions: EventTitleInstructions
    ) -> EventTitleParseResult {
        var instructions = initialInstructions
        instructions.dates.removeAll { match in
            guard let numericDate = match.info.numericDate else { return false }
            return !isValid(numericDate, calendar: calendar, referenceDate: referenceDate)
        }

        let dateMatch = instructions.dates.first?.info
        let timeMatch = instructions.times.first?.info
        let relativeStartMatch = instructions.relativeStarts.first?.info
        let durationMatch = instructions.durations.first?.info
        let isAllDay = !instructions.allDayRanges.isEmpty

        var tokens = context.calendarRanges.map { EventTitleToken(kind: .calendar, range: $0) }
        tokens += instructions.dates.map { EventTitleToken(kind: .date, range: $0.range) }
        tokens += instructions.times.map { EventTitleToken(kind: .time, range: $0.range) }
        tokens += instructions.relativeStarts.map { EventTitleToken(kind: .time, range: $0.range) }
        tokens += instructions.durations.map { EventTitleToken(kind: .duration, range: $0.range) }
        tokens += instructions.allDayRanges.map { EventTitleToken(kind: .allDay, range: $0) }

        return .init(
            cleanedTitle: removing(tokens: tokens, from: text),
            dayOffset: dateMatch?.dayOffset,
            numericDate: dateMatch?.numericDate,
            weekday: dateMatch?.weekday,
            time: timeMatch?.time ?? dateMatch?.time,
            endTime: timeMatch?.endTime,
            relativeStart: relativeStartMatch?.relativeStart,
            duration: durationMatch?.duration,
            isAllDay: isAllDay,
            calendarQuery: context.calendarMatch?.query,
            tokens: tokens.sorted { $0.range.location < $1.range.location }
        )
    }
}

private func isValid(
    _ numericDate: EventTitleNumericDate,
    calendar: Calendar,
    referenceDate: Date
) -> Bool {
    let components = DateComponents(
        year: numericDate.year ?? calendar.component(.year, from: referenceDate),
        month: numericDate.month,
        day: numericDate.day
    )
    guard let date = calendar.date(from: components) else { return false }

    let resolved = calendar.dateComponents([.year, .month, .day], from: date)
    return resolved.year == components.year
        && resolved.month == components.month
        && resolved.day == components.day
}

private typealias CalendarMatch = (range: NSRange, query: String)

private let firstWordExpression = try! NSRegularExpression(pattern: #"\S+"#)

/// Single-pass $O(N)$ scanner equivalent to `(?:^|\s)(/([^/\n]+?))(?=\s+(?=/)|\s*$)`,
/// avoiding quadratic backtracking on adversarial inputs like `" /a" + spaces + "b"`.
private func findCalendarMatches(in text: String, firstWordRange: NSRange?) -> [CalendarMatch] {
    let scalars = text.unicodeScalars
    let whitespace = CharacterSet.whitespacesAndNewlines
    var matches: [CalendarMatch] = []

    var index = scalars.startIndex
    var utf16Offset = 0
    var prevWasBoundary = true

    while index < scalars.endIndex {
        let scalar = scalars[index]

        guard scalar == "/", prevWasBoundary else {
            prevWasBoundary = whitespace.contains(scalar)
            utf16Offset += scalar.utf16.count
            index = scalars.index(after: index)
            continue
        }

        let slashStartUTF16 = utf16Offset
        utf16Offset += scalar.utf16.count
        index = scalars.index(after: index)

        let contentStart = index
        var lastNonWhitespace = contentStart
        var lastNonWhitespaceUTF16 = utf16Offset

        while index < scalars.endIndex {
            let current = scalars[index]
            if current == "/" || current == "\n" {
                break
            }
            let nextUTF16 = utf16Offset + current.utf16.count
            let nextIndex = scalars.index(after: index)
            if !whitespace.contains(current) {
                lastNonWhitespace = nextIndex
                lastNonWhitespaceUTF16 = nextUTF16
            }
            utf16Offset = nextUTF16
            index = nextIndex
        }

        let isValidTerminator: Bool
        if index == scalars.endIndex {
            isValidTerminator = true
            prevWasBoundary = false
        } else if scalars[index] == "/" {
            let hadPrecedingWhitespace = index > contentStart
                && whitespace.contains(scalars[scalars.index(before: index)])
            isValidTerminator = lastNonWhitespace < index && hadPrecedingWhitespace
            prevWasBoundary = hadPrecedingWhitespace
        } else {
            // scalars[index] == "\n": consume all contiguous whitespace (including newlines)
            // because `\s+(?=/)` and `\s*$` both permit newlines inside whitespace.
            while index < scalars.endIndex && whitespace.contains(scalars[index]) {
                utf16Offset += scalars[index].utf16.count
                index = scalars.index(after: index)
            }
            isValidTerminator = index == scalars.endIndex || scalars[index] == "/"
            prevWasBoundary = true
        }

        if isValidTerminator, lastNonWhitespace > contentStart {
            let range = NSRange(location: slashStartUTF16, length: lastNonWhitespaceUTF16 - slashStartUTF16)
            if !overlaps(range, firstWordRange),
               let query = String(scalars[contentStart..<lastNonWhitespace]).trimmed.notEmpty {
                matches.append((range, query))
            }
        }
    }

    return matches
}

private func removing(tokens: [EventTitleToken], from text: String) -> String {

    String(text.removingSubranges(RangeSet(tokens.compactMap { Range($0.range, in: text) })))
        .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        .trimmingCharacters(in: .whitespacesAndNewlines)
}

private func firstWordRange(in text: String) -> NSRange? {
    firstWordExpression
        .firstMatch(in: text, range: text.nsRange)
        .map(\.range)
}

private func overlaps(_ range: NSRange, _ excludedRange: NSRange?) -> Bool {
    guard let excludedRange else { return false }
    return NSIntersectionRange(range, excludedRange).length > 0
}
