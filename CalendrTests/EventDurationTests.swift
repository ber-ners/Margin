//
//  EventDurationTests.swift
//  CalendrTests
//
//  Created by Paker on 02/11/2026.
//

import Foundation
import Testing
@testable import Calendr

class EventDurationTests {

    @Test func testDuration_withDifferentTimeZone_shouldUseTimeZoneAndRestoreFormatter() {

        let formatter = makeFormatter()
        let timeZone = TimeZone(abbreviation: "GMT-3")!

        let duration = EventDuration.duration(
            from: .make(year: 2021, month: 1, day: 1, hour: 15),
            to: .make(year: 2021, month: 1, day: 1, hour: 16),
            timeZone: timeZone,
            formatter: formatter
        )

        #expect(duration == "12:00 - 1:00 PM (GMT-3)")
        #expect(formatter.timeZone == .utc)
    }

    @Test func testDuration_withFormatterTimeZone_shouldNotAppendTimeZone() {

        let formatter = makeFormatter()

        let duration = EventDuration.duration(
            from: .make(year: 2021, month: 1, day: 1, hour: 15),
            to: .make(year: 2021, month: 1, day: 1, hour: 16),
            timeZone: .utc,
            formatter: formatter
        )

        #expect(duration == "3:00 - 4:00 PM")
    }

    @Test func testDuration_forSingleDayAllDayEvent_withoutPreferredDateStyle_shouldUseLongDateStyle() {

        let dateProvider = MockDateProvider()
        dateProvider.m_calendar.locale = Locale(identifier: "en_US")

        let duration = EventDuration.duration(
            for: .make(
                start: .make(year: 2021, month: 1, day: 1),
                end: .make(year: 2021, month: 1, day: 1),
                isAllDay: true
            ),
            using: dateProvider,
            preferredDateStyle: .none,
            preferredTimeStyle: .short,
            forceLocalTimeZone: false
        )

        #expect(duration == "January 1, 2021")
    }

    @Test func testDuration_forMultiDayAllDayEvent_excludesExclusiveEndDay() {

        let dateProvider = MockDateProvider()
        dateProvider.m_calendar.locale = Locale(identifier: "en_US")

        let duration = EventDuration.duration(
            for: .make(
                start: .make(year: 2021, month: 1, day: 1),
                end: .make(year: 2021, month: 1, day: 4),
                isAllDay: true
            ),
            using: dateProvider,
            preferredDateStyle: .medium,
            preferredTimeStyle: .none,
            forceLocalTimeZone: false
        )

        #expect(duration == "Jan 1 - 3, 2021")
    }

    @Test func testUcfirstHandlesEmptyString() {
        #expect("".ucfirst == "")
        #expect("hello".ucfirst == "Hello")
    }

    @Test func testHtmlStripsTagsAndEntitiesWithoutWebKit() {
        let attributed = "<b>Hello</b>&nbsp;&amp;<br>world".html(font: .systemFont(ofSize: 12), color: .labelColor)
        #expect(attributed?.string == "Hello &\nworld")
    }

    @Test func testDuration_forMultiDayAllDayEvent_withoutPreferredDateStyle_shouldUseLongDateStyle() {

        let dateProvider = MockDateProvider()
        dateProvider.m_calendar.locale = Locale(identifier: "en_US")

        let duration = EventDuration.duration(
            for: .make(
                start: .make(year: 2021, month: 1, day: 1),
                end: .make(year: 2021, month: 1, day: 2),
                isAllDay: true
            ),
            using: dateProvider,
            preferredDateStyle: .none,
            preferredTimeStyle: .short,
            forceLocalTimeZone: false
        )

        #expect(duration == "January 1, 2021")
    }
}

private func makeFormatter() -> Calendr.DateIntervalFormatter {

    let formatter = Calendr.DateIntervalFormatter()
    formatter.calendar = .gregorian.with(timeZone: .utc)
    formatter.locale = Locale(identifier: "en_US")
    formatter.timeZone = .utc
    formatter.dateStyle = .none
    formatter.timeStyle = .short
    return formatter
}
