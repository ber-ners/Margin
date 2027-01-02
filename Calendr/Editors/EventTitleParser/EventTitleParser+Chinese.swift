//
//  EventTitleParser+Chinese.swift
//  Calendr
//
//  Native Chinese natural-language date, time, duration, and all-day parser
//  supporting both spaced and space-free Simplified/Traditional Chinese input.
//

import Foundation

enum ChineseEventTitleParser: EventTitleParsing {

    static func instructions(
        in text: String,
        calendar: Calendar,
        referenceDate: Date,
        excluding excludedRanges: [NSRange],
        firstWordRange: NSRange?
    ) -> EventTitleInstructions {
        // In Chinese, users often write sentences without spaces (e.g. "明天下午3点写周报").
        // Only exclude non-first-word ranges (such as `/calendar`), and instead guard
        // against stripping the entire string into an empty title at the end.
        let baseExcluded: [NSRange]
        if let firstWordRange, containsCJK(in: text) {
            baseExcluded = excludedRanges.filter { $0 != firstWordRange }
        } else {
            baseExcluded = excludedRanges
        }

        var instructions = EventTitleInstructions()

        // 1. Relative starts ("30分钟后", "半小时后", "2小时后") take priority over plain duration.
        instructions.relativeStarts = relativeStartMatches(in: text, excluding: baseExcluded)
        let afterRelative = baseExcluded + instructions.relativeStarts.map(\.range)

        // 2. Explicit dates (compound shortcuts like "今晚8点" split cleanly into date + time).
        let (dateMatches, impliedTimes) = chineseDateMatches(
            in: text,
            calendar: calendar,
            excluding: afterRelative
        )
        instructions.dates = dateMatches
        let afterDates = afterRelative + dateMatches.map(\.range) + impliedTimes.map(\.range)

        // 3. Time ranges and single times ("下午3点到4点半", "14:00-15:30", "晚上8点半").
        let explicitTimes = chineseTimeMatches(in: text, excluding: afterDates)
        instructions.times = (impliedTimes + explicitTimes).sorted { $0.range.location < $1.range.location }
        let afterTimes = afterDates + explicitTimes.map(\.range)

        // 4. Durations ("1小时", "半小时", "1.5小时", "45分钟", "持续2天").
        instructions.durations = chineseDurationMatches(in: text, excluding: afterTimes)
        let afterDurations = afterTimes + instructions.durations.map(\.range)

        // 5. All-day markers ("全天", "整天", "一整天").
        instructions.allDayRanges = allDayExpression
            .matches(in: text, range: text.nsRange)
            .map(\.range)
            .filter { !$0.intersects(afterDurations) }

        // If removing every matched token would leave the title empty (e.g. user literally
        // typed "明天" alone), keep the text as title instead of stripping everything.
        let allTokenRanges = baseExcluded
            + instructions.dates.map(\.range)
            + instructions.times.map(\.range)
            + instructions.relativeStarts.map(\.range)
            + instructions.durations.map(\.range)
            + instructions.allDayRanges
        if remainingText(in: text, removing: allTokenRanges).isEmpty {
            return EventTitleInstructions()
        }

        return instructions
    }
}

// MARK: - Helpers

private func containsCJK(in text: String) -> Bool {
    text.unicodeScalars.contains { scalar in
        (0x4E00...0x9FFF).contains(scalar.value)
            || (0x3400...0x4DBF).contains(scalar.value)
            || (0xF900...0xFAFF).contains(scalar.value)
    }
}

private func remainingText(in text: String, removing ranges: [NSRange]) -> String {
    let swiftRanges = ranges.compactMap { Range($0, in: text) }
    return String(text.removingSubranges(RangeSet(swiftRanges)))
        .trimmingCharacters(in: .whitespacesAndNewlines)
}

private func regex(_ pattern: String) -> NSRegularExpression {
    try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
}

// MARK: - Chinese Numerals

private func parseChineseInt(_ raw: String) -> Int? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if let arabic = Int(trimmed) { return arabic }

    let digits: [Character: Int] = [
        "零": 0, "〇": 0,
        "一": 1, "二": 2, "两": 2, "兩": 2, "俩": 2,
        "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9
    ]

    if trimmed == "十" { return 10 }
    if trimmed.count == 1, let ch = trimmed.first, let val = digits[ch] { return val }

    let chars = Array(trimmed)
    if let tenIndex = chars.firstIndex(of: "十") {
        let leftPart = chars[..<tenIndex]
        let rightPart = chars[(tenIndex + 1)...]
        let tens: Int
        if leftPart.isEmpty {
            tens = 1
        } else if leftPart.count == 1, let v = digits[leftPart[0]] {
            tens = v
        } else {
            return nil
        }
        let ones: Int
        if rightPart.isEmpty {
            ones = 0
        } else if rightPart.count == 1, let ch = rightPart.first, let v = digits[ch] {
            ones = v
        } else {
            return nil
        }
        return tens * 10 + ones
    }

    return nil
}

// MARK: - Date Matching

private let compoundDayPeriodExpression = regex(#"(今|明|后|後)(早|晨|晚)"#)
private let relativeDaysExpression = regex(#"((?<!\d)\d++|[一二两兩三四五六七八九十]{1,3})天[后後]"#)
private let relativeWeeksExpression = regex(#"((?<!\d)\d++|[一二两兩三四五六七八九十]{1,3})[个個]?(?:周|週|星期|礼拜|禮拜)[后後]"#)
private let simpleDayExpression = regex(#"(大后天|大後天|后天|後天|明天|明日|今天|今日|昨天|昨日|前天)"#)
private let chineseCalendarDateExpression = regex(#"(?:(\d{4})年)?(\d{1,2})月(\d{1,2})[日号號]"#)
private let chineseWeekdayExpression = regex(#"(下|本|这|這)?(?:周|週|星期|礼拜|禮拜)([一二三四五六日天])"#)
private let decimalQuantityExpression = regex(#"(?<!\d)\d++\.\d++\s*+(?:[个個]?(?:小时|小時|钟头|鐘頭|hrs?|h)|分钟|分鐘|天|周|週|月|年|km|公里|米|元|块|塊|%)"#)

private func chineseDateMatches(
    in text: String,
    calendar: Calendar,
    excluding excludedRanges: [NSRange]
) -> (dates: [EventTitleDateMatchItem], impliedTimes: [EventTitleTimeMatchItem]) {
    var dates: [EventTitleDateMatchItem] = []
    var impliedTimes: [EventTitleTimeMatchItem] = []

    // 1. Compound day+period ("今晚", "明早", "明晚", "后晚").
    // If an explicit time immediately follows (e.g. "今晚8点"), keep the period
    // available for the time parser and only consume the day character ("今")?
    // Even cleaner: consume the whole compound token and feed its meridiem/default time!
    for match in compoundDayPeriodExpression.matches(in: text, range: text.nsRange) {
        guard !match.range.intersects(excludedRanges + dates.map(\.range)),
              let dayRange = Range(match.range(at: 1), in: text),
              let periodRange = Range(match.range(at: 2), in: text)
        else { continue }

        let dayOffset: Int = switch text[dayRange] {
        case "今": 0
        case "明": 1
        case "后", "後": 2
        default: 0
        }
        let periodStr = String(text[periodRange])
        let defaultTime: EventTitleTime = (periodStr == "晚")
            ? EventTitleTime(hour: 19, minute: 0)
            : EventTitleTime(hour: 9, minute: 0)

        // Check if an explicit clock time immediately follows (e.g. "今晚8点半" / "明早9:30").
        let suffixStart = match.range.location + match.range.length
        let hasAdjacentTime = adjacentClockMatch(in: text, startingAt: suffixStart, meridiem: periodStr == "晚" ? .pm : .am)
        if let adjacent = hasAdjacentTime {
            let dateRange = match.range(at: 1)
            dates.append(.init(
                range: dateRange,
                info: EventTitleDateMatch(dayOffset: dayOffset, time: nil, numericDate: nil, weekday: nil)
            ))
            let combinedTimeRange = NSRange(
                location: match.range(at: 2).location,
                length: (adjacent.range.location + adjacent.range.length) - match.range(at: 2).location
            )
            impliedTimes.append(.init(range: combinedTimeRange, info: adjacent.info))
        } else {
            dates.append(.init(
                range: match.range,
                info: EventTitleDateMatch(dayOffset: dayOffset, time: defaultTime, numericDate: nil, weekday: nil)
            ))
        }
    }

    // 2. Relative days ("3天后", "两天后")
    for match in relativeDaysExpression.matches(in: text, range: text.nsRange) {
        guard !match.range.intersects(excludedRanges + dates.map(\.range)),
              let numRange = Range(match.range(at: 1), in: text),
              let count = parseChineseInt(String(text[numRange])),
              count > 0
        else { continue }
        dates.append(.init(
            range: match.range,
            info: EventTitleDateMatch(dayOffset: count, time: nil, numericDate: nil, weekday: nil)
        ))
    }

    // 3. Relative weeks ("一周后", "2周后")
    for match in relativeWeeksExpression.matches(in: text, range: text.nsRange) {
        guard !match.range.intersects(excludedRanges + dates.map(\.range)),
              let numRange = Range(match.range(at: 1), in: text),
              let count = parseChineseInt(String(text[numRange])),
              count > 0
        else { continue }
        dates.append(.init(
            range: match.range,
            info: EventTitleDateMatch(dayOffset: count * 7, time: nil, numericDate: nil, weekday: nil)
        ))
    }

    // 4. Simple day keywords ("今天", "明天", "后天", "大后天", "昨天", "前天")
    for match in simpleDayExpression.matches(in: text, range: text.nsRange) {
        guard !match.range.intersects(excludedRanges + dates.map(\.range)),
              let wordRange = Range(match.range(at: 1), in: text)
        else { continue }
        let offset: Int? = switch text[wordRange] {
        case "今天", "今日": 0
        case "明天", "明日": 1
        case "后天", "後天": 2
        case "大后天", "大後天": 3
        case "昨天", "昨日": -1
        case "前天": -2
        default: nil
        }
        if let offset {
            dates.append(.init(
                range: match.range,
                info: EventTitleDateMatch(dayOffset: offset, time: nil, numericDate: nil, weekday: nil)
            ))
        }
    }

    // 5. Chinese calendar dates ("2026年12月28日", "12月28号")
    for match in chineseCalendarDateExpression.matches(in: text, range: text.nsRange) {
        guard !match.range.intersects(excludedRanges + dates.map(\.range)),
              let monthRange = Range(match.range(at: 2), in: text),
              let dayRange = Range(match.range(at: 3), in: text),
              let month = Int(text[monthRange]), (1...12).contains(month),
              let day = Int(text[dayRange]), (1...31).contains(day)
        else { continue }
        let year = Range(match.range(at: 1), in: text).flatMap { Int(text[$0]) }
        dates.append(.init(
            range: match.range,
            info: EventTitleDateMatch(
                dayOffset: nil,
                time: nil,
                numericDate: EventTitleNumericDate(month: month, day: day, year: year),
                weekday: nil
            )
        ))
    }

    // 6. Weekdays ("周二", "本周五", "下周三", "下星期日")
    for match in chineseWeekdayExpression.matches(in: text, range: text.nsRange) {
        guard !match.range.intersects(excludedRanges + dates.map(\.range)),
              let dayRange = Range(match.range(at: 2), in: text),
              let weekday = chineseWeekdayNumber(String(text[dayRange]))
        else { continue }
        let modifier = Range(match.range(at: 1), in: text).map { String(text[$0]) }
        let occurrence: EventTitleWeekdayOccurrence = (modifier == "下") ? .following : .nearest
        dates.append(.init(
            range: match.range,
            info: EventTitleDateMatch(
                dayOffset: nil,
                time: nil,
                numericDate: nil,
                weekday: EventTitleWeekday(weekday: weekday, occurrence: occurrence)
            )
        ))
    }

    // 7. Numeric dates ("12/28", "12-28"), ignoring decimal quantities like "1.5小时" or "5.5公里".
    let decimalQuantityRanges = decimalQuantityExpression
        .matches(in: text, range: text.nsRange)
        .map(\.range)
    dates += ChineseEventTitleParser.numericDateMatches(
        in: text,
        calendar: calendar,
        excluding: excludedRanges + dates.map(\.range) + decimalQuantityRanges
    )

    return (dates, impliedTimes)
}

private func chineseWeekdayNumber(_ symbol: String) -> Int? {
    switch symbol {
    case "日", "天": return 1
    case "一": return 2
    case "二": return 3
    case "三": return 4
    case "四": return 5
    case "五": return 6
    case "六": return 7
    default: return nil
    }
}

// MARK: - Time Matching

private let periodPattern = #"(?:凌晨|清晨|早晨|早上|上午|中午|下午|傍晚|晚上|晚间|晚間|半夜|午夜)"#
private let singleClockPattern = #"(?:\d{1,2}[:：]\d{2}|(?:\d{1,2}|[一二两兩三四五六七八九十]{1,3})[点點](?:半|一刻|三刻|(?:\d{1,2}|[零一二三四五六七八九十]{1,3})分?)?)"#
private let periodOrBareClockPattern = "(?:" + periodPattern + #"\s*+"# + singleClockPattern + "|" + singleClockPattern + ")"

private let chineseTimeRangeExpression = regex(
    #"(?:从|從)?("# + periodOrBareClockPattern + #")\s*+(?:到|至|-|~|～)\s*+("# + periodOrBareClockPattern + #")"#
)

private let chineseSingleTimeExpression = regex(
    periodOrBareClockPattern
)

private let standalonePeriodExpression = regex(
    #"("# + periodPattern + #")"#
)

private let bareClockAfterCompoundExpression = regex(
    #"^\s*+("# + singleClockPattern + #")(?:\s*+(?:到|至|-|~|～)\s*+("# + periodOrBareClockPattern + #"))?"#
)

private func adjacentClockMatch(
    in text: String,
    startingAt utf16Offset: Int,
    meridiem: EventTitleMeridiem
) -> EventTitleTimeMatchItem? {
    guard utf16Offset < text.nsRange.length else { return nil }
    let searchRange = NSRange(location: utf16Offset, length: text.nsRange.length - utf16Offset)
    guard let match = bareClockAfterCompoundExpression.firstMatch(in: text, range: searchRange),
          let startRange = Range(match.range(at: 1), in: text),
          let startTime = parseChineseTimeValue(String(text[startRange]), inheritedMeridiem: meridiem)
    else { return nil }

    var endTime: EventTitleTime?
    if let endRange = Range(match.range(at: 2), in: text) {
        let endRaw = String(text[endRange])
        endTime = parseChineseTimeValue(endRaw, inheritedMeridiem: meridiem)
        if let parsedEnd = endTime, parsedEnd.hour < startTime.hour,
           parsedEnd.hour < 12, !containsPeriodWord(endRaw) {
            endTime = EventTitleTime(hour: parsedEnd.hour + 12, minute: parsedEnd.minute)
        }
    }

    return EventTitleTimeMatchItem(
        range: match.range,
        info: EventTitleTimeMatch(time: startTime, endTime: endTime)
    )
}

private func chineseTimeMatches(
    in text: String,
    excluding excludedRanges: [NSRange]
) -> [EventTitleTimeMatchItem] {
    var results: [EventTitleTimeMatchItem] = []

    // 1. Time ranges ("下午3点到4点半", "从10点到12点", "14:00-15:30")
    for match in chineseTimeRangeExpression.matches(in: text, range: text.nsRange) {
        guard !match.range.intersects(excludedRanges + results.map(\.range)),
              let startRange = Range(match.range(at: 1), in: text),
              let endRange = Range(match.range(at: 2), in: text)
        else { continue }

        let startRaw = String(text[startRange])
        let endRaw = String(text[endRange])
        let startPeriod = extractPeriodMeridiem(from: startRaw)
        guard let startTime = parseChineseTimeValue(startRaw, inheritedMeridiem: nil) else { continue }
        let inheritedForEnd: EventTitleMeridiem? = containsPeriodWord(endRaw) ? nil : startPeriod
        guard var endTime = parseChineseTimeValue(endRaw, inheritedMeridiem: inheritedForEnd) else { continue }

        // Handle implicit PM rollover like "下午11点到12点" or "13点到3点" -> 15:00
        if endTime.hour < startTime.hour, endTime.hour < 12, startTime.hour >= 12, !containsPeriodWord(endRaw) {
            endTime = EventTitleTime(hour: endTime.hour + 12, minute: endTime.minute)
        }

        results.append(.init(range: match.range, info: EventTitleTimeMatch(time: startTime, endTime: endTime)))
    }

    // 2. Single explicit clock times ("下午3点半", "晚上8点", "15:30", "十点一刻")
    for match in chineseSingleTimeExpression.matches(in: text, range: text.nsRange) {
        guard !match.range.intersects(excludedRanges + results.map(\.range)),
              let fullRange = Range(match.range, in: text),
              let time = parseChineseTimeValue(String(text[fullRange]), inheritedMeridiem: nil)
        else { continue }
        results.append(.init(range: match.range, info: EventTitleTimeMatch(time: time, endTime: nil)))
    }

    // 3. Standalone period keywords ("上午", "下午", "晚上", "中午", "午夜")
    if results.isEmpty {
        for match in standalonePeriodExpression.matches(in: text, range: text.nsRange) {
            guard !match.range.intersects(excludedRanges + results.map(\.range)),
                  let periodRange = Range(match.range(at: 1), in: text),
                  let defaultTime = defaultTimeForPeriod(String(text[periodRange]))
            else { continue }
            results.append(.init(range: match.range, info: EventTitleTimeMatch(time: defaultTime, endTime: nil)))
        }
    }

    return results
}

private func containsPeriodWord(_ text: String) -> Bool {
    standalonePeriodExpression.firstMatch(in: text, range: text.nsRange) != nil
}

private func extractPeriodMeridiem(from text: String) -> EventTitleMeridiem? {
    for word in ["下午", "傍晚", "晚上", "晚间", "晚間", "中午"] where text.contains(word) {
        return .pm
    }
    for word in ["凌晨", "清晨", "早晨", "早上", "上午", "半夜", "午夜"] where text.contains(word) {
        return .am
    }
    return nil
}

private func defaultTimeForPeriod(_ period: String) -> EventTitleTime? {
    switch period {
    case "半夜", "午夜": return EventTitleTime(hour: 0, minute: 0)
    case "凌晨": return EventTitleTime(hour: 5, minute: 0)
    case "清晨", "早晨", "早上", "上午": return EventTitleTime(hour: 9, minute: 0)
    case "中午": return EventTitleTime(hour: 12, minute: 0)
    case "下午": return EventTitleTime(hour: 14, minute: 0)
    case "傍晚": return EventTitleTime(hour: 18, minute: 0)
    case "晚上", "晚间", "晚間": return EventTitleTime(hour: 19, minute: 0)
    default: return nil
    }
}

private let colonTimeExpression = regex(#"(\d{1,2})[:：](\d{2})"#)
private let dianTimeExpression = regex(#"(\d{1,2}|[一二两兩三四五六七八九十]{1,3})[点點](?:(半|一刻|三刻)|(\d{1,2}|[零一二三四五六七八九十]{1,3})分?)?"#)

private func parseChineseTimeValue(
    _ raw: String,
    inheritedMeridiem: EventTitleMeridiem?
) -> EventTitleTime? {
    let explicitPeriod = extractPeriodMeridiem(from: raw)
    let meridiem = explicitPeriod ?? inheritedMeridiem
    let isMidnightPeriod = raw.contains("凌晨") || raw.contains("半夜") || raw.contains("午夜")

    var hour: Int
    var minute: Int

    if let match = colonTimeExpression.firstMatch(in: raw, range: raw.nsRange),
       let hRange = Range(match.range(at: 1), in: raw),
       let mRange = Range(match.range(at: 2), in: raw),
       let h = Int(raw[hRange]),
       let m = Int(raw[mRange]),
       (0...23).contains(h), (0...59).contains(m) {
        hour = h
        minute = m
    } else if let match = dianTimeExpression.firstMatch(in: raw, range: raw.nsRange),
              let hRange = Range(match.range(at: 1), in: raw),
              let h = parseChineseInt(String(raw[hRange])),
              (0...23).contains(h) {
        hour = h
        if let specialRange = Range(match.range(at: 2), in: raw) {
            switch raw[specialRange] {
            case "半": minute = 30
            case "一刻": minute = 15
            case "三刻": minute = 45
            default: minute = 0
            }
        } else if let minRange = Range(match.range(at: 3), in: raw),
                  let m = parseChineseInt(String(raw[minRange])),
                  (0...59).contains(m) {
            minute = m
        } else {
            minute = 0
        }
    } else {
        return nil
    }

    if let meridiem, hour <= 12 {
        switch meridiem {
        case .pm:
            if hour < 12 {
                // "中午12点" stays 12; "下午1点" -> 13; "晚上8点" -> 20.
                hour += 12
            }
        case .am:
            if hour == 12 && isMidnightPeriod {
                hour = 0
            }
        }
    }

    guard (0...23).contains(hour), (0...59).contains(minute) else { return nil }
    return EventTitleTime(hour: hour, minute: minute)
}

// MARK: - Relative Start & Duration Matching

private let halfHourLaterExpression = regex(#"半[个個]?(?:小时|小時)[后後]"#)
private let relativeMinutesLaterExpression = regex(#"((?<!\d)\d++|[一二两兩三四五六七八九十]{1,3})(?:分钟|分鐘|分)[后後]"#)
private let relativeHoursLaterExpression = regex(#"((?<!\d)\d++|[一二两兩三四五六七八九十]{1,3})[个個]?(?:小时|小時|钟头|鐘頭)[后後]"#)

private func relativeStartMatches(
    in text: String,
    excluding excludedRanges: [NSRange]
) -> [EventTitleRelativeStartMatchItem] {
    var results: [EventTitleRelativeStartMatchItem] = []

    for match in halfHourLaterExpression.matches(in: text, range: text.nsRange) {
        guard !match.range.intersects(excludedRanges + results.map(\.range)) else { continue }
        results.append(.init(
            range: match.range,
            info: EventTitleRelativeStartMatch(relativeStart: EventTitleRelativeStart(value: 30, unit: .minute))
        ))
    }

    for match in relativeMinutesLaterExpression.matches(in: text, range: text.nsRange) {
        guard !match.range.intersects(excludedRanges + results.map(\.range)),
              let numRange = Range(match.range(at: 1), in: text),
              let value = parseChineseInt(String(text[numRange])),
              value > 0
        else { continue }
        results.append(.init(
            range: match.range,
            info: EventTitleRelativeStartMatch(relativeStart: EventTitleRelativeStart(value: value, unit: .minute))
        ))
    }

    for match in relativeHoursLaterExpression.matches(in: text, range: text.nsRange) {
        guard !match.range.intersects(excludedRanges + results.map(\.range)),
              let numRange = Range(match.range(at: 1), in: text),
              let value = parseChineseInt(String(text[numRange])),
              value > 0
        else { continue }
        results.append(.init(
            range: match.range,
            info: EventTitleRelativeStartMatch(relativeStart: EventTitleRelativeStart(value: value, unit: .hour))
        ))
    }

    return results
}

private let durationPrefix = #"(?:持续|持續|共|约|約|大概)?"#
private let halfHourDurationExpression = regex(durationPrefix + #"半[个個]?(?:小时|小時)"#)
private let decimalHourDurationExpression = regex(durationPrefix + #"((?<!\d)\d++\.\d++)[个個]?(?:小时|小時|hrs?|h)"#)
private let hourDurationExpression = regex(durationPrefix + #"((?<!\d)\d++|[一二两兩三四五六七八九十]{1,3})[个個]?(?:小时|小時|钟头|鐘頭)"#)
private let minuteDurationExpression = regex(durationPrefix + #"((?<!\d)\d++|[一二两兩三四五六七八九十]{1,3})(?:分钟|分鐘)"#)
private let dayDurationExpression = regex(#"(?:持续|持續|共|为期|為期)((?<!\d)\d++|[一二两兩三四五六七八九十]{1,3})天"#)

private let allDayExpression = regex(#"(?:一整天|全天|整天)"#)

private func chineseDurationMatches(
    in text: String,
    excluding excludedRanges: [NSRange]
) -> [EventTitleDurationMatchItem] {
    var results: [EventTitleDurationMatchItem] = []

    for match in halfHourDurationExpression.matches(in: text, range: text.nsRange) {
        guard !match.range.intersects(excludedRanges + results.map(\.range)) else { continue }
        results.append(.init(
            range: match.range,
            info: EventTitleDurationMatch(duration: EventTitleDuration(value: 30, unit: .minute))
        ))
    }

    for match in decimalHourDurationExpression.matches(in: text, range: text.nsRange) {
        guard !match.range.intersects(excludedRanges + results.map(\.range)),
              let numRange = Range(match.range(at: 1), in: text),
              let hours = Double(text[numRange]),
              hours > 0
        else { continue }
        let minutes = max(1, Int((hours * 60).rounded()))
        results.append(.init(
            range: match.range,
            info: EventTitleDurationMatch(duration: EventTitleDuration(value: minutes, unit: .minute))
        ))
    }

    for match in hourDurationExpression.matches(in: text, range: text.nsRange) {
        guard !match.range.intersects(excludedRanges + results.map(\.range)),
              let numRange = Range(match.range(at: 1), in: text),
              let value = parseChineseInt(String(text[numRange])),
              value > 0
        else { continue }
        results.append(.init(
            range: match.range,
            info: EventTitleDurationMatch(duration: EventTitleDuration(value: value, unit: .hour))
        ))
    }

    for match in minuteDurationExpression.matches(in: text, range: text.nsRange) {
        guard !match.range.intersects(excludedRanges + results.map(\.range)),
              let numRange = Range(match.range(at: 1), in: text),
              let value = parseChineseInt(String(text[numRange])),
              value > 0
        else { continue }
        results.append(.init(
            range: match.range,
            info: EventTitleDurationMatch(duration: EventTitleDuration(value: value, unit: .minute))
        ))
    }

    for match in dayDurationExpression.matches(in: text, range: text.nsRange) {
        guard !match.range.intersects(excludedRanges + results.map(\.range)),
              let numRange = Range(match.range(at: 1), in: text),
              let value = parseChineseInt(String(text[numRange])),
              value > 0
        else { continue }
        results.append(.init(
            range: match.range,
            info: EventTitleDurationMatch(duration: EventTitleDuration(value: value, unit: .day))
        ))
    }

    return results
}
