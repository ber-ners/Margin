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

    @Test func performSync_outboundCreatesUpdatesDeduplicatesAndDeletesIdempotently() throws {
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

        // 4. Optional local event mirroring adds native events when enabled, removes when disabled.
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

    @Test func bidirectionalSync_importsAppleCalendarEventsWithoutOutboundLoop() throws {
        let now = Date.make(year: 2026, month: 12, day: 25, hour: 10, minute: 0)
        let dateProvider = MockDateProvider(calendar: utcCalendar, now: now)
        let localStorage = MockLocalStorageProvider()
        localStorage.calendarImportEnabled = true
        localStorage.calendarImportSourceIds = ["apple-work"]
        localStorage.calendarMirrorEnabled = true
        localStorage.calendarMirrorTargetId = "cal-icloud-margin"
        localStorage.calendarMirrorIncludeEvents = true

        let database = try LocalDatabase(path: ":memory:")
        let store = try LocalWorkspaceStore(database: database, now: { now })
        let mockMirror = MockSystemCalendarMirrorStore(
            authStatus: .authorized,
            readable: [
                ExternalCalendarDescriptor(
                    id: "apple-work",
                    title: "Work",
                    sourceTitle: "iCloud",
                    colorHex: "#FF5733",
                    allowsModifications: true
                ),
                ExternalCalendarDescriptor(
                    id: "cal-icloud-margin",
                    title: "Margin",
                    sourceTitle: "iCloud",
                    colorHex: "#22C55E",
                    allowsModifications: true
                )
            ]
        )

        let ext1Start = Date.make(year: 2026, month: 12, day: 25, hour: 11, minute: 0)
        let ext1End = Date.make(year: 2026, month: 12, day: 25, hour: 12, minute: 0)
        let ext2Start = Date.make(year: 2026, month: 12, day: 26, hour: 15, minute: 0)
        let ext2End = Date.make(year: 2026, month: 12, day: 26, hour: 16, minute: 0)

        mockMirror.externalEvents = [
            ExternalCalendarEvent(
                externalKey: "apple-work::evt1::1",
                calendarId: "apple-work",
                title: "Design Critique",
                startDate: ext1Start,
                endDate: ext1End,
                isAllDay: false,
                location: "Room 3B",
                url: URL(string: "https://meet.example.com/design"),
                notes: "Bring slides",
                alertOffset: -300,
                timeZoneIdentifier: "UTC"
            ),
            ExternalCalendarEvent(
                externalKey: "apple-work::evt2::1",
                calendarId: "apple-work",
                title: "1:1 Catchup",
                startDate: ext2Start,
                endDate: ext2End,
                isAllDay: false,
                location: nil,
                url: nil,
                notes: nil,
                alertOffset: nil,
                timeZoneIdentifier: nil
            )
        ]

        // Native Margin items (one time block + one native event)
        let task = try store.createTask(title: "Ship Sync")
        _ = try store.createTimeBlock(
            taskId: task.id,
            startDate: Date.make(year: 2026, month: 12, day: 25, hour: 14, minute: 0),
            endDate: Date.make(year: 2026, month: 12, day: 25, hour: 15, minute: 0)
        )
        let nativeCal = try #require(try store.collectionSnapshot().first { $0.kind == .calendar })
        let nativeEvent = try store.createEvent(LocalEvent(
            collectionId: nativeCal.id,
            title: "Margin Native Event",
            startDate: Date.make(year: 2026, month: 12, day: 27, hour: 9, minute: 0),
            endDate: Date.make(year: 2026, month: 12, day: 27, hour: 10, minute: 0)
        ))

        let service = CalendarMirrorService(
            store: store,
            localStorage: localStorage,
            mirrorStore: mockMirror,
            dateProvider: dateProvider,
            debounceMilliseconds: 0
        )

        // 1. Bidirectional sync imports 2 Apple events & mirrors ONLY Margin's 2 native items (NO ping-pong loop!)
        let first = try #require(service.performSync())
        #expect(first == CalendarMirrorSyncSummary(
            created: 2, updated: 0, deleted: 0, totalMirrored: 2,
            importedCreated: 2, importedUpdated: 0, importedDeleted: 0, totalImported: 2
        ))

        let workCollection = try #require(try store.collectionSnapshot().first { $0.externalCalendarId == "apple-work" })
        #expect(workCollection.title == "Work (iCloud)")
        #expect(workCollection.colorHex == "#FF5733")

        let importedEvents = try store.all(LocalEvent.self).filter { $0.externalEventKey != nil }
        #expect(importedEvents.count == 2)
        let critique = try #require(importedEvents.first { $0.externalEventKey == "apple-work::evt1::1" })
        #expect(critique.title == "Design Critique")
        #expect(critique.location == "Room 3B")
        #expect(critique.collectionId == workCollection.id)

        // Verify Outbound never echoed imported Apple events back to Apple Calendar
        #expect(mockMirror.events.count == 2)
        #expect(!mockMirror.events.values.contains { $0.title == "Design Critique" })

        // 2. Second sync is completely idempotent (zero writes in either direction)
        let second = try #require(service.performSync())
        #expect(second == CalendarMirrorSyncSummary(
            created: 0, updated: 0, deleted: 0, totalMirrored: 2,
            importedCreated: 0, importedUpdated: 0, importedDeleted: 0, totalImported: 2
        ))

        // 3. Updating one Apple event and deleting the other updates in-place (same UUID) and removes deleted
        mockMirror.externalEvents = [
            ExternalCalendarEvent(
                externalKey: "apple-work::evt1::1",
                calendarId: "apple-work",
                title: "Design Critique (Updated)",
                startDate: ext1Start,
                endDate: ext1End.addingTimeInterval(1800),
                isAllDay: false,
                location: "Room 4A",
                url: nil,
                notes: nil,
                alertOffset: nil,
                timeZoneIdentifier: "UTC"
            )
        ]
        let third = try #require(service.performSync())
        #expect(third.importedUpdated == 1)
        #expect(third.importedDeleted == 1)
        #expect(third.totalImported == 1)

        let updatedCritique = try store.record(LocalEvent.self, critique.id)
        #expect(updatedCritique.title == "Design Critique (Updated)")
        #expect(updatedCritique.location == "Room 4A")

        // 4. Disabling import cleans up imported events & empty external collection without touching native Margin data
        localStorage.calendarImportEnabled = false
        let fourth = try #require(service.performSync())
        #expect(fourth.importedDeleted == 1)
        #expect(fourth.totalImported == 0)
        #expect(try store.all(LocalEvent.self).filter { $0.externalEventKey != nil }.isEmpty)
        #expect(try store.collectionSnapshot().filter { $0.externalCalendarId != nil }.isEmpty)
        #expect(try store.record(LocalEvent.self, nativeEvent.id).title == "Margin Native Event")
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

        await service.setImportEnabled(true)
        #expect(observedStatuses.last == .permissionDenied)
        #expect(!localStorage.calendarImportEnabled)
    }

    @Test func outboundAllDayEvent_convertsInclusiveEventKitEndDateIdempotently() {
        let start = Date.make(year: 2026, month: 12, day: 25, hour: 0, minute: 0)
        let exclusiveEnd = Date.make(year: 2026, month: 12, day: 26, hour: 0, minute: 0)

        let inclusiveEnd = EventKitCalendarMirrorStore.eventKitAllDayEndDate(
            start: start,
            exclusiveEnd: exclusiveEnd,
            calendar: utcCalendar
        )
        #expect(utcCalendar.isDate(inclusiveEnd, inSameDayAs: start))

        let roundTripped = ManagedMirrorEvent.normalizedAllDayExclusiveEnd(
            start: start,
            end: inclusiveEnd,
            calendar: utcCalendar
        )
        #expect(roundTripped == exclusiveEnd)

        let payload = MirrorEventPayload(
            mirrorKey: "ev:test",
            title: "Holiday",
            startDate: start,
            endDate: exclusiveEnd,
            isAllDay: true,
            notes: "Note",
            alertOffset: nil,
            url: nil
        )
        let existingFromEventKit = ManagedMirrorEvent(
            eventIdentifier: "ek-1",
            mirrorKey: "ev:test",
            title: "Holiday",
            startDate: start,
            endDate: inclusiveEnd,
            isAllDay: true,
            notes: "Note",
            alertOffset: -900 // Calendar server default alarm should not trigger perpetual rewrite
        )
        #expect(existingFromEventKit.matches(payload, calendar: utcCalendar))
    }

    @Test func agedOutMirroredHistory_isPreservedInAppleCalendarWhileDeletedItemsAreRemoved() throws {
        let now = Date.make(year: 2026, month: 12, day: 25, hour: 10, minute: 0)
        let dateProvider = MockDateProvider(calendar: utcCalendar, now: now)
        let localStorage = MockLocalStorageProvider()
        localStorage.calendarMirrorEnabled = true
        localStorage.calendarMirrorTargetId = "cal-icloud-margin"

        let database = try LocalDatabase(path: ":memory:")
        let store = try LocalWorkspaceStore(database: database, now: { now })
        let mockMirror = MockSystemCalendarMirrorStore(authStatus: .authorized)

        // Create an older block 15 days in the past (outside the -7d..+60d outbound window)
        let task = try store.createTask(title: "Old Sprint Review")
        let oldStart = Date.make(year: 2026, month: 12, day: 10, hour: 14, minute: 0)
        let oldEnd = Date.make(year: 2026, month: 12, day: 10, hour: 15, minute: 0)
        let oldBlock = try store.createTimeBlock(taskId: task.id, startDate: oldStart, endDate: oldEnd)
        let oldKey = CalendarMirrorMarker.timeBlockKey(oldBlock.id)

        // Also seed a mirrored entry for a block that was genuinely deleted from Margin
        let deletedKey = CalendarMirrorMarker.timeBlockKey(UUID())
        mockMirror.events["ek-old"] = ManagedMirrorEvent(
            eventIdentifier: "ek-old",
            mirrorKey: oldKey,
            title: "Old Sprint Review",
            startDate: oldStart,
            endDate: oldEnd,
            isAllDay: false,
            notes: CalendarMirrorMarker.formatNotes(userNotes: nil, mirrorKey: oldKey),
            alertOffset: nil
        )
        mockMirror.events["ek-deleted"] = ManagedMirrorEvent(
            eventIdentifier: "ek-deleted",
            mirrorKey: deletedKey,
            title: "Deleted Block",
            startDate: Date.make(year: 2026, month: 12, day: 24, hour: 10, minute: 0),
            endDate: Date.make(year: 2026, month: 12, day: 24, hour: 11, minute: 0),
            isAllDay: false,
            notes: CalendarMirrorMarker.formatNotes(userNotes: nil, mirrorKey: deletedKey),
            alertOffset: nil
        )
        localStorage.calendarMirrorEventMap = [oldKey: "ek-old", deletedKey: "ek-deleted"]

        let service = CalendarMirrorService(
            store: store,
            localStorage: localStorage,
            mirrorStore: mockMirror,
            dateProvider: dateProvider,
            debounceMilliseconds: 0
        )

        let summary = try #require(service.performSync())
        // Deleted item removed; historical existing block preserved intact in Apple Calendar while map stays bounded.
        #expect(summary.deleted == 1)
        #expect(mockMirror.events["ek-old"] != nil)
        #expect(mockMirror.events["ek-deleted"] == nil)
        #expect(localStorage.calendarMirrorEventMap[oldKey] == nil)
        #expect(localStorage.calendarMirrorEventMap[deletedKey] == nil)
    }
}

private final class MockSystemCalendarMirrorStore: SystemCalendarMirroring {
    private let storeChangedSubject = PublishSubject<Void>()
    var storeChanged: Observable<Void> { storeChangedSubject.asObservable() }

    var authStatus: CalendarMirrorAuthorizationStatus
    var grantOnRequest: Bool
    var calendars: [MirrorTargetCalendar]
    var readable: [ExternalCalendarDescriptor]
    var events: [String: ManagedMirrorEvent] = [:]
    var externalEvents: [ExternalCalendarEvent] = []
    var upsertCalls = 0
    var deleteCalls = 0

    init(
        authStatus: CalendarMirrorAuthorizationStatus = .notDetermined,
        grantOnRequest: Bool = true,
        calendars: [MirrorTargetCalendar] = [
            MirrorTargetCalendar(id: "cal-icloud-margin", title: "Margin", sourceTitle: "iCloud")
        ],
        readable: [ExternalCalendarDescriptor] = []
    ) {
        self.authStatus = authStatus
        self.grantOnRequest = grantOnRequest
        self.calendars = calendars
        self.readable = readable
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

    func readableCalendars() -> [ExternalCalendarDescriptor] {
        authStatus == .authorized ? readable : []
    }

    func createDedicatedCalendar(title: String) throws -> MirrorTargetCalendar {
        let cal = MirrorTargetCalendar(id: "created-\(title)", title: title, sourceTitle: "iCloud")
        calendars.append(cal)
        return cal
    }

    func fetchManagedEvents(inCalendarId: String, from start: Date, to end: Date) -> [ManagedMirrorEvent] {
        events.values.filter { $0.endDate > start && $0.startDate < end }
    }

    func fetchExternalEvents(inCalendarIds: [String], from start: Date, to end: Date) -> [ExternalCalendarEvent] {
        let ids = Set(inCalendarIds)
        return externalEvents.filter { ids.contains($0.calendarId) && $0.endDate > start && $0.startDate < end }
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
