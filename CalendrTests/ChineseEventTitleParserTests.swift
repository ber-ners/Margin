//
//  ChineseEventTitleParserTests.swift
//  CalendrTests
//

import Foundation
import Testing
@testable import Calendr

struct ChineseEventTitleParserTests {

    private var utcCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        cal.locale = Locale(identifier: "zh_CN")
        return cal
    }

    private var referenceDate: Date {
        Date.make(year: 2026, month: 12, day: 25, hour: 10, minute: 0, second: 0) // Friday
    }

    @Test func languageDetection_selectsChineseForSimplifiedAndTraditional() {
        #expect(EventTitleParserLanguage(preferredLocalizations: ["zh-Hans"]) == .chinese)
        #expect(EventTitleParserLanguage(preferredLocalizations: ["zh-Hant-TW"]) == .chinese)
        #expect(EventTitleParserLanguage(preferredLocalizations: ["zh"]) == .chinese)
        #expect(EventTitleParserLanguage.chinese.parser == ChineseEventTitleParser.self)
    }

    @Test func chineseParser_parsesSpacedRangeAndListQuery() async {
        let result = await EventTitleParser.parse(
            "写周报 明天下午3点到4点半 /工作",
            calendar: utcCalendar,
            referenceDate: referenceDate,
            language: .chinese
        )

        #expect(result.cleanedTitle == "写周报")
        #expect(result.dayOffset == 1)
        #expect(result.time == EventTitleTime(hour: 15, minute: 0))
        #expect(result.endTime == EventTitleTime(hour: 16, minute: 30))
        #expect(result.calendarQuery == "工作")
    }

    @Test func chineseParser_parsesSpaceFreeSentence() async {
        let result = await EventTitleParser.parse(
            "明天下午3点写周报",
            calendar: utcCalendar,
            referenceDate: referenceDate,
            language: .chinese
        )

        #expect(result.cleanedTitle == "写周报")
        #expect(result.dayOffset == 1)
        #expect(result.time == EventTitleTime(hour: 15, minute: 0))
        #expect(result.endTime == nil)
    }

    @Test func chineseParser_parsesFollowingWeekdayAndDecimalDuration() async {
        let result = await EventTitleParser.parse(
            "下周二上午10点半 开会 1.5小时",
            calendar: utcCalendar,
            referenceDate: referenceDate,
            language: .chinese
        )

        #expect(result.cleanedTitle == "开会")
        #expect(result.weekday == EventTitleWeekday(weekday: 3, occurrence: .following))
        #expect(result.time == EventTitleTime(hour: 10, minute: 30))
        #expect(result.duration == EventTitleDuration(value: 90, unit: .minute))
    }

    @Test func chineseParser_parsesCompoundDayPeriodAndHalfHourDuration() async {
        let result = await EventTitleParser.parse(
            "今晚8点半 跑步 半小时",
            calendar: utcCalendar,
            referenceDate: referenceDate,
            language: .chinese
        )

        #expect(result.cleanedTitle == "跑步")
        #expect(result.dayOffset == 0)
        #expect(result.time == EventTitleTime(hour: 20, minute: 30))
        #expect(result.duration == EventTitleDuration(value: 30, unit: .minute))
    }

    @Test func chineseParser_parsesCalendarDateAndAllDay() async {
        let result = await EventTitleParser.parse(
            "2026年12月28日 全天 年终总结",
            calendar: utcCalendar,
            referenceDate: referenceDate,
            language: .chinese
        )

        #expect(result.cleanedTitle == "年终总结")
        #expect(result.numericDate == EventTitleNumericDate(month: 12, day: 28, year: 2026))
        #expect(result.isAllDay)
    }

    @Test func chineseParser_parsesRelativeStart() async {
        let result = await EventTitleParser.parse(
            "30分钟后 回产品电话",
            calendar: utcCalendar,
            referenceDate: referenceDate,
            language: .chinese
        )

        #expect(result.cleanedTitle == "回产品电话")
        #expect(result.relativeStart == EventTitleRelativeStart(value: 30, unit: .minute))
    }

    @Test func chineseParser_preservesLoneDateWordAsTitle() async {
        let result = await EventTitleParser.parse(
            "明天",
            calendar: utcCalendar,
            referenceDate: referenceDate,
            language: .chinese
        )

        #expect(result.cleanedTitle == "明天")
        #expect(result.dayOffset == nil)
        #expect(result.tokens.isEmpty)
    }

    @Test func quickCaptureParser_resolvesChineseTimeBlockAndList() {
        let parsed = QuickCaptureParser.parse(
            "写周报 明天下午3点到4点半 #季度 /开发",
            referenceDate: referenceDate,
            calendar: utcCalendar
        )

        #expect(parsed.cleanedTitle == "写周报 #季度")
        #expect(parsed.listQuery == "开发")
        #expect(parsed.tags == ["季度"])
        #expect(parsed.timeBlockStart == Date.make(year: 2026, month: 12, day: 26, hour: 15, minute: 0))
        #expect(parsed.timeBlockEnd == Date.make(year: 2026, month: 12, day: 26, hour: 16, minute: 30))
    }

    @Test func quickCaptureParser_doesNotFalsePositiveOnEnglishFirstWord() {
        let parsed = QuickCaptureParser.parse(
            "Tomorrow's task",
            referenceDate: referenceDate,
            calendar: utcCalendar
        )

        #expect(parsed.cleanedTitle == "Tomorrow's task")
        #expect(!parsed.hasSchedule)
        #expect(parsed.timeBlockStart == nil)
        #expect(parsed.dueDate == nil)
    }

    @Test @MainActor func workspaceQuickCapture_schedulesParsedChineseInputDirectly() throws {
        let dateProvider = MockDateProvider(calendar: utcCalendar, now: referenceDate)
        let database = try LocalDatabase(path: ":memory:")
        let store = try LocalWorkspaceStore(database: database, now: { dateProvider.now })
        let adapter = LocalWorkspaceDataAdapter(store: store)
        let vm = WorkspaceViewModel(
            dataProvider: adapter,
            dateProvider: dateProvider,
            undoManager: UndoManager(),
            focusStore: FocusStore(store: store)
        )

        let created = try #require(vm.quickCaptureTask(title: "写周报 明天下午3点到4点半"))
        #expect(created.title == "写周报")

        let blocks = try store.all(LocalTimeBlock.self, "WHERE task_id = ?", [.text(created.id.uuidString)])
        #expect(blocks.count == 1)
        #expect(blocks[0].startDate == Date.make(year: 2026, month: 12, day: 26, hour: 15, minute: 0))
        #expect(blocks[0].endDate == Date.make(year: 2026, month: 12, day: 26, hour: 16, minute: 30))
    }
}
