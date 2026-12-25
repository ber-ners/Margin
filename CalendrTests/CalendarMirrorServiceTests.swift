//
//  CalendarMirrorServiceTests.swift
//  CalendrTests
//

import Foundation
import RxSwift
import Testing
@testable import Calendr

struct CalendarMirrorServiceTests {

    private var utcCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    @Test func marker_roundTripsNotesCleanly() {
        let id = UUID()
        let key = CalendarMirrorMarker.timeBlockKey(id)
        let formatted = CalendarMirrorMarker.formatNotes(userNotes: "Bring design spec", mirrorKey: key)
        #expect(formatted.contains("Bring design spec"))
        #expect(CalendarMirrorMarker.extractKey(from: formatted) == key)

        let emptyNotes = CalendarMirrorMarker.formatNotes(userNotes: nil, mirrorKey: key)
        #expect(CalendarMirrorMarker.extractKey(from: emptyNotes) == key)
        #expect(CalendarMirrorMarker.extractKey(from: "Regular note without marker") == nil)
    }

    @Test func disabledByDefault_performsNoEventKitWork() throws {
        let now = Date.make(year: 2026, month: 12, day: 25, hour: 10, minute: 0)
        let dateProvider = MockDateProvider(calendar: utcCalendar, now: now)
        let localStorage = MockLocalStorageProvider()
        let database = try LocalDatabase(path: ":memory:")
        let store = try LocalWorkspaceStore(database: database, now: { now })
        let mockMirror = MockSystemCalendarMirrorStore()

        let service = CalendarMirrorService(
            store: store,
            localStorage: localStorage,
            mirrorStore: mockMirror,
            dateProvider: dateProvider,
            debounceMilliseconds: 0
        )

        #expect(service.performSync() == nil)
        #expect(mockMirror.upsertCalls == 0)
        #expect(mockMirror.deleteCalls == 0)
    }

    @Test func performSync_createsUpdatesDeduplicatesAndDeletesIdempotently() throws {
        let now = Date.make(year: 2026, month: 12, day: 25, hour: 10, minute: 0)
        let dateProvider = MockDateProvider(calendar: utcCalendar, now: now)
        let localStorage = MockLocalStorageProvider()
        localStorage.calendarMirrorEnabled = true
        localStorage.calendarMirrorTargetId = "cal-icloud-margin"

        let database = try LocalDatabase(path: ":memory:")
        let store = try LocalWorkspaceStore(database: database, now: { now })
        let mockMirror = MockSystemCalendarMirrorStore(authStatus: .authorized)

        let task = try store.createTask(title: "Write architecture doc", notes: "Focus on SQLite")
        let block = try store.createTimeBlock(
            taskId: task.id,
            startDate: Date.make(year: 2026, month: 12, day: 25, hour: 14, minute: 0),
            endDate: Date.make(year: 2026, month: 12, day: 25, hour: 15, minute: 30),
            alertOffset: -600
        )

        let service = CalendarMirrorService(
            store: store,
            localStorage: localStorage,
            mirrorStore: mockMirror,
            dateProvider: dateProvider,
            debounceMilliseconds: 0
        )

        // 1. Initial sync creates the mirrored event.
        let first = try #require(service.performSync())
        #expect(first == CalendarMirrorSyncSummary(created: 1, updated: 0, deleted: 0, totalMirrored: 1))
        #expect(mockMirror.events.count == 1)
        #expect(mockMirror.events.values.first?.title == "Write architecture doc")
        #expect(mockMirror.events.values.first?.alertOffset == -600)

        // 2. Second sync with identical state performs zero writes (idempotent).
        let second = try #require(service.performSync())
        #expect(second == CalendarMirrorSyncSummary(created: 0, updated: 0, deleted: 0, totalMirrored: 1))
        #expect(mockMirror.upsertCalls == 1)

        // 3. Completing the task updates the mirrored title with checkmark prefix.
        try store.setTaskCompleted(id: task.id, completed: true, at: now, calendar: utcCalendar)
        let third = try #require(service.performSync())
        #expect(third == CalendarMirrorSyncSummary(created: 0, updated: 1, deleted: 0, totalMirrored: 1))
        #expect(mockMirror.events.values.first?.title == "✓ Write architecture doc")

        // 4. Optional local event mirroring adds events when enabled, removes when disabled.
        let calCollection = try #require(try store.collectionSnapshot().first { $0.kind == .calendar })
        _ = try store.createEvent(LocalEvent(
            collectionId: calCollection.id,
            title: "Team Sync",
            startDate: Date.make(year: 2026, month: 12, day: 26, hour: 11, minute: 0),
            endDate: Date.make(year: 2026, month: 12, day: 26, hour: 12, minute: 0)
        ))
        localStorage.calendarMirrorIncludeEvents = true
        let withEvents = try #require(service.performSync())
        #expect(withEvents == CalendarMirrorSyncSummary(created: 1, updated: 0, deleted: 0, totalMirrored: 2))

        localStorage.calendarMirrorIncludeEvents = false
        let withoutEvents = try #require(service.performSync())
        #expect(withoutEvents == CalendarMirrorSyncSummary(created: 0, updated: 0, deleted: 1, totalMirrored: 1))

        // 5. Deleting the Margin time block removes the mirrored Apple Calendar event.
        try store.deleteTimeBlock(id: block.id)
        let afterDelete = try #require(service.performSync())
        #expect(afterDelete == CalendarMirrorSyncSummary(created: 0, updated: 0, deleted: 1, totalMirrored: 0))
        #expect(mockMirror.events.isEmpty)
    }

    @Test func permissionDenied_revertsEnabledAndPublishesDeniedStatus() async throws {
        let now = Date.make(year: 2026, month: 12, day: 25, hour: 10, minute: 0)
        let dateProvider = MockDateProvider(calendar: utcCalendar, now: now)
        let localStorage = MockLocalStorageProvider()
        let database = try LocalDatabase(path: ":memory:")
        let store = try LocalWorkspaceStore(database: database, now: { now })
        let mockMirror = MockSystemCalendarMirrorStore(authStatus: .denied, grantOnRequest: false)

        let service = CalendarMirrorService(
            store: store,
            localStorage: localStorage,
            mirrorStore: mockMirror,
            dateProvider: dateProvider,
            debounceMilliseconds: 0
        )

        var observedStatuses: [CalendarMirrorStatus] = []
        let bag = DisposeBag()
        service.status
            .subscribe(onNext: { status in
                observedStatuses.append(status)
            })
            .disposed(by: bag)

        await service.setEnabled(true)
        #expect(observedStatuses.last == .permissionDenied)
        #expect(!localStorage.calendarMirrorEnabled)
    }
}

private final class MockSystemCalendarMirrorStore: SystemCalendarMirroring {
    var authStatus: CalendarMirrorAuthorizationStatus
    var grantOnRequest: Bool
    var calendars: [MirrorTargetCalendar]
    var events: [String: ManagedMirrorEvent] = [:]
    var upsertCalls = 0
    var deleteCalls = 0

    init(
        authStatus: CalendarMirrorAuthorizationStatus = .notDetermined,
        grantOnRequest: Bool = true,
        calendars: [MirrorTargetCalendar] = [
            MirrorTargetCalendar(id: "cal-icloud-margin", title: "Margin", sourceTitle: "iCloud")
        ]
    ) {
        self.authStatus = authStatus
        self.grantOnRequest = grantOnRequest
        self.calendars = calendars
    }

    func authorizationStatus() -> CalendarMirrorAuthorizationStatus { authStatus }

    func requestAccess() async -> Bool {
        if grantOnRequest {
            authStatus = .authorized
            return true
        }
        authStatus = .denied
        return false
    }

    func writableCalendars() -> [MirrorTargetCalendar] {
        authStatus == .authorized ? calendars : []
    }

    func createDedicatedCalendar(title: String) throws -> MirrorTargetCalendar {
        let cal = MirrorTargetCalendar(id: "created-\(title)", title: title, sourceTitle: "iCloud")
        calendars.append(cal)
        return cal
    }

    func fetchManagedEvents(inCalendarId: String, from start: Date, to end: Date) -> [ManagedMirrorEvent] {
        events.values.filter { $0.endDate > start && $0.startDate < end }
    }

    func upsertEvent(_ payload: MirrorEventPayload, existingIdentifier: String?, inCalendarId: String) throws -> String {
        upsertCalls += 1
        let id = existingIdentifier ?? UUID().uuidString
        events[id] = ManagedMirrorEvent(
            eventIdentifier: id,
            mirrorKey: payload.mirrorKey,
            title: payload.title,
            startDate: payload.startDate,
            endDate: payload.endDate,
            isAllDay: payload.isAllDay,
            notes: payload.notes,
            alertOffset: payload.alertOffset
        )
        return id
    }

    func deleteEvent(identifier: String, inCalendarId: String) throws {
        deleteCalls += 1
        events.removeValue(forKey: identifier)
    }
}
