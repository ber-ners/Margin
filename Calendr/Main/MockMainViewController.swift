//
//  MockMainViewController.swift
//  Calendr
//
//  Created by Paker on 11/07/2021.
//

#if DEBUG

import AppKit.NSWorkspace
import UserNotifications
import RxSwift

class MockMainViewController: MainViewController {

    init() {

        let dateProvider = MockDateProvider(now: .make(year: 2021, month: 1, day: 1, hour: 15, minute: 45))

        let localStorage = LocalStorageProvider.shared

        registerDefaultPrefs(in: localStorage)

        localStorage.firstWeekday = dateProvider.calendar.firstWeekday
        localStorage.statusItemDateStyle = DateFormatter.Style.full.rawValue
        localStorage.showWeekNumbers = true
        localStorage.showEventStatusItem = true
        localStorage.transparencyLevel = 5

        let notificationCenter = NotificationCenter.default
        let distributedNotificationCenter = DistributedNotificationCenter.default()

        let focusStore = MockFocusStore()
        let timeAnalyticsService = MockTimeAnalyticsService(dateProvider: dateProvider)
        let pomodoroTimer = PomodoroTimer(recorder: focusStore, now: { dateProvider.now })

        super.init(
            deeplink: .empty(),
            launchServices: MockLaunchServiceProvider(),
            autoLauncher: MockAutoLauncher(),
            autoUpdater: MockAutoUpdater(),
            workspace: MockWorkspaceServiceProvider(),
            calendarService: MockCalendarServiceProvider(dateProvider: dateProvider),
            workspaceDataProvider: InMemoryWorkspaceDataProvider(),
            focusStore: focusStore,
            timeAnalyticsService: timeAnalyticsService,
            pomodoroTimer: pomodoroTimer,
            geocoder: MockGeocodeServiceProvider(),
            weatherService: MockWeatherServiceProvider(),
            dateProvider: dateProvider,
            screenProvider: ScreenProvider(
                notificationCenter: notificationCenter,
                distributedNotificationCenter: distributedNotificationCenter,
                scheduler: MainScheduler.instance
            ),

            notificationProvider: MockLocalNotificationProvider(),
            networkProvider: MockNetworkServiceProvider(),
            localStorage: localStorage,
            notificationCenter: notificationCenter,
            fileProvider: MockFileProvider()
        )
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// In-memory focus dependencies for UI testing. No SQLite file or real timer
/// side effects: the timer still drives its own observable but records into
/// this no-op store.
private final class MockFocusStore: FocusStoring, FocusRecording {
    private let sessionsSubject = BehaviorSubject<[FocusSession]>(value: [])

    var sessions: Observable<[FocusSession]> { sessionsSubject.asObservable() }

    func allSessions() throws -> [FocusSession] { [] }
    func sessions(from start: Date, to end: Date) throws -> [FocusSession] { [] }
    @discardableResult func create(_ session: FocusSession) throws -> FocusSession { session }
    func update(_ session: FocusSession) throws {}
    func delete(id: UUID) throws {}

    @discardableResult
    func start(taskId: UUID?, listId: UUID?, taskTitle: String?, at date: Date) throws -> UUID { UUID() }
    func pause(sessionId: UUID, at date: Date) throws {}
    func resume(sessionId: UUID, at date: Date, target: FocusRecordingTarget?) throws {}
    func stop(sessionId: UUID, at date: Date) throws {}
    @discardableResult
    func recordManual(taskId: UUID?, listId: UUID?, taskTitle: String?, from start: Date, to end: Date) throws -> UUID { UUID() }
}

/// Empty analytics snapshot so the workspace can open under UI testing without
/// touching storage. Observable streams still reflect control changes so the
/// calendar/analytics date linkage can be exercised.
private final class MockTimeAnalyticsService: TimeAnalyticsProviding {
    private let periodSubject = BehaviorSubject<AnalyticsPeriod>(value: .week)
    private let selectedDateSubject: BehaviorSubject<Date>
    private let filterSubject = BehaviorSubject<UUID?>(value: nil)
    private let bottomModeSubject = BehaviorSubject<AnalyticsBottomMode>(value: .heatmap)
    private let snapshotSubject: BehaviorSubject<AnalyticsSnapshot>

    let snapshot: Observable<AnalyticsSnapshot>
    let period: Observable<AnalyticsPeriod>
    let selectedDate: Observable<Date>
    let filterCategoryId: Observable<UUID?>
    let bottomMode: Observable<AnalyticsBottomMode>

    init(dateProvider: DateProviding) {
        let today = dateProvider.calendar.startOfDay(for: dateProvider.now)
        selectedDateSubject = BehaviorSubject(value: today)
        snapshotSubject = BehaviorSubject(value: AnalyticsSnapshot(
            period: .week,
            range: DateInterval(start: today, duration: 7 * 24 * 60 * 60),
            selectedDate: today,
            filterCategoryId: nil,
            effectiveSeconds: 0,
            plannedSeconds: 0,
            dailyAverageSeconds: 0,
            trend: [],
            distribution: [],
            heatmap: [],
            daily: AnalyticsDailyDetail(date: today, points: [], totalSeconds: 0, peakHour: nil, peakSeconds: 0),
            plannedHeatmap: [],
            plannedDaily: AnalyticsDailyDetail(date: today, points: [], totalSeconds: 0, peakHour: nil, peakSeconds: 0),
            plannedAverageSeconds: 0,
            plannedTaskCount: 0,
            completedPlannedSeconds: 0
        ))

        snapshot = snapshotSubject.asObservable()
        period = periodSubject.asObservable()
        selectedDate = selectedDateSubject.asObservable()
        filterCategoryId = filterSubject.asObservable()
        bottomMode = bottomModeSubject.asObservable()
    }

    func refreshTime() {}
    func setPeriod(_ period: AnalyticsPeriod) { periodSubject.onNext(period) }
    func selectDate(_ date: Date) { selectedDateSubject.onNext(date) }
    func stepDay(_ delta: Int) {}
    func goToday() {}
    func selectCategory(_ id: UUID?) { filterSubject.onNext(id) }
    func setBottomMode(_ mode: AnalyticsBottomMode) { bottomModeSubject.onNext(mode) }
}

private typealias TimeFactory = (_ hour: Int, _ minute: Int) -> Date
private typealias EventFactory = (TimeFactory) -> [EventModel]

private func eventsIn(year: Int, month: Int, day: Int, factory: EventFactory) -> [EventModel] {

    func time(hour: Int, minute: Int) -> Date {
        .make(year: year, month: month, day: day, hour: hour, minute: minute)
    }

    return factory(time)
}

private extension CalendarModel {

    private static var uuid: String { UUID().uuidString  }

    static let gmail = make(id: uuid, account: "Google", title: "Gmail", color: .systemRed)
    static let personal = make(id: uuid, account: "iCloud", title: "Personal", color: .systemYellow)
    static let reminders = make(id: uuid, account: "iCloud", title: "Reminders", color: .systemOrange)
    static let birthdays = make(id: uuid, account: "Other", title: "Birthdays", color: .systemGray)
    static let meetings = make(id: uuid, account: "Work", title: "Meetings", color: .systemGreen)
    static let tasks = make(id: uuid, account: "Work", title: "Tasks", color: .systemTeal)

    static let all: [Self] = [.gmail, .personal, .reminders, .birthdays, .meetings, .tasks]
}

private extension EventModel {

    static func testEvent(year: Int, month: Int, start: Int, end: Int) -> EventModel {
        .make(
            start: .make(year: year, month: month, day: start),
            end: .make(year: year, month: month, day: end),
            title: "Test event 🚧",
            calendar: .personal
        )
    }
}

private extension MockCalendarServiceProvider {

    convenience init(dateProvider: DateProviding) {
        self.init(
            events: [
                eventsIn(year: 2021, month: 1, day: 1) { time in
                    [
                        .make(
                            start: time(15, 30),
                            end: time(15, 50),
                            title: "Drink some tea 🫖",
                            calendar: .personal
                        ),
                        .make(
                            start: time(16, 00),
                            end: time(17, 00),
                            title: "Update Calendr screenshot 📷",
                            calendar: .tasks
                        ),
                        .make(
                            start: time(17, 00),
                            end: time(18, 00),
                            title: "Some meeting 👔",
                            location: "https://zoom.us/j/9999999999",
                            calendar: .meetings
                        ),
                        .make(
                            start: time(18, 30),
                            end: time(18, 45),
                            title: "Declined event 🙅🏻‍♂️",
                            notes: "Not interested",
                            type: .event(.declined),
                            calendar: .gmail
                        ),
                        .make(
                            start: time(19, 00),
                            title: "Take the trash out",
                            type: .reminder(completed: false),
                            calendar: .reminders
                        )
                    ]
                },
                [
                    .testEvent(year: 2020, month: 12, start: 28, end: 30),
                    .testEvent(year: 2021, month: 1, start: 4, end: 8),
                    .testEvent(year: 2021, month: 1, start: 11, end: 15),
                    .testEvent(year: 2021, month: 1, start: 18, end: 22),
                    .testEvent(year: 2021, month: 1, start: 25, end: 29),
                    .testEvent(year: 2021, month: 2, start: 1, end: 5)
                ]
            ]
            .flatten(),
            calendars: CalendarModel.all,
            dateProvider: dateProvider
        )
    }
}

#endif
