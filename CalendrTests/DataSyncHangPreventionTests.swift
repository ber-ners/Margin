//
//  DataSyncHangPreventionTests.swift
//  CalendrTests
//
//  Regression tests covering parser ReDoS, EventKit echo loops & lock contention,
//  SQLite WAL read concurrency, DateFormatRenderer backtracking, and RecurrenceEngine
//  termination guards.
//

import Foundation
import RxSwift
import Testing
@testable import Calendr

struct DataSyncHangPreventionTests {

    private var utcCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        cal.locale = Locale(identifier: "en_US")
        return cal
    }

    private var referenceDate: Date {
        Date.make(year: 2026, month: 12, day: 25, hour: 10, minute: 0, second: 0)
    }

    // MARK: - 1. Parser & DateFormatRenderer ReDoS Guards

    @Test func adversarialReDoSInputs_finishUnder50ms() {
        let zhCal = utcCalendar.with(locale: Locale(identifier: "zh_CN"))
        let enCal = utcCalendar.with(locale: Locale(identifier: "en_US"))
        let csCal = utcCalendar.with(locale: Locale(identifier: "cs_CZ"))

        let cases: [(name: String, work: () -> Void)] = [
            ("Chinese spaces", {
                let input = "会议" + String(repeating: " ", count: 5_000)
                _ = EventTitleParser.parseSynchronous(input, calendar: zhCal, referenceDate: referenceDate, language: .chinese)
            }),
            ("Chinese period + spaces", {
                let input = "下午" + String(repeating: " ", count: 5_000)
                _ = EventTitleParser.parseSynchronous(input, calendar: zhCal, referenceDate: referenceDate, language: .chinese)
            }),
            ("Chinese clock + spaces + tail", {
                let input = "下午3点" + String(repeating: " ", count: 5_000) + "x"
                _ = EventTitleParser.parseSynchronous(input, calendar: zhCal, referenceDate: referenceDate, language: .chinese)
            }),
            ("Calendar slash + spaces + tail", {
                let input = " /a" + String(repeating: " ", count: 5_000) + "b"
                _ = EventTitleParser.parseSynchronous(input, calendar: enCal, referenceDate: referenceDate, language: .english)
            }),
            ("Calendar slash + spaces + nested slash", {
                let input = "Dinner /a" + String(repeating: " ", count: 5_000) + "b/c"
                _ = EventTitleParser.parseSynchronous(input, calendar: enCal, referenceDate: referenceDate, language: .english)
            }),
            ("English time + spaces + tail", {
                let input = "Meeting at 1" + String(repeating: " ", count: 5_000) + "x"
                _ = EventTitleParser.parseSynchronous(input, calendar: enCal, referenceDate: referenceDate, language: .english)
            }),
            ("English leading at 1 + spaces + tail", {
                let input = "at 1" + String(repeating: " ", count: 5_000) + "x"
                _ = EventTitleParser.parseSynchronous(input, calendar: enCal, referenceDate: referenceDate, language: .english)
            }),
            ("English dots + tail", {
                let input = String(repeating: ".", count: 5_000) + " x"
                _ = EventTitleParser.parseSynchronous(input, calendar: enCal, referenceDate: referenceDate, language: .english)
            }),
            ("Czech time + spaces + tail", {
                let input = "Schůzka v 1" + String(repeating: " ", count: 5_000) + "x"
                _ = EventTitleParser.parseSynchronous(input, calendar: csCal, referenceDate: referenceDate, language: .czech)
            }),
            ("Czech dots + tail", {
                let input = String(repeating: ".", count: 5_000) + " x"
                _ = EventTitleParser.parseSynchronous(input, calendar: csCal, referenceDate: referenceDate, language: .czech)
            }),
            ("DateFormatRenderer @GMTx", {
                let format = String(repeating: "a", count: 10_000) + "@GMTx"
                _ = DateFormatRenderer.render(format: format, date: referenceDate, calendar: enCal)
            }),
            ("DateFormatRenderer 20k @GMTx", {
                let format = String(repeating: "a", count: 20_000) + "@GMTx"
                _ = DateFormatRenderer.render(format: format, date: referenceDate, calendar: enCal)
            })
        ]

        for testCase in cases {
            let start = CFAbsoluteTimeGetCurrent()
            testCase.work()
            let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1_000
            #expect(elapsedMs < 50, "Adversarial case '\(testCase.name)' took \(elapsedMs)ms (limit 50ms)")
        }
    }

    @Test func calendarSlashScanner_preservesExactMatchingSemantics() {
        let single = EventTitleParser.parseSynchronous(
            "Dinner tomorrow at 14 /work",
            calendar: utcCalendar,
            referenceDate: referenceDate,
            language: .english
        )
        #expect(single.cleanedTitle == "Dinner")
        #expect(single.calendarQuery == "work")

        let multiWord = EventTitleParser.parseSynchronous(
            "Dinner /My Work   ",
            calendar: utcCalendar,
            referenceDate: referenceDate,
            language: .english
        )
        #expect(multiWord.cleanedTitle == "Dinner")
        #expect(multiWord.calendarQuery == "My Work")

        let multiple = EventTitleParser.parseSynchronous(
            "Dinner /work /personal",
            calendar: utcCalendar,
            referenceDate: referenceDate,
            language: .english
        )
        #expect(multiple.cleanedTitle == "Dinner")
        #expect(multiple.calendarQuery == "personal")
        #expect(multiple.tokens.filter { $0.kind == .calendar }.count == 2)

        let urlAndPath = EventTitleParser.parseSynchronous(
            "Check https://example.com/a/b and /foo/bar",
            calendar: utcCalendar,
            referenceDate: referenceDate,
            language: .english
        )
        #expect(urlAndPath.calendarQuery == nil)
        #expect(urlAndPath.cleanedTitle == "Check https://example.com/a/b and /foo/bar")

        let firstWordSlash = EventTitleParser.parseSynchronous(
            "/work meeting",
            calendar: utcCalendar,
            referenceDate: referenceDate,
            language: .english
        )
        #expect(firstWordSlash.calendarQuery == nil)

        let newlineSeparated = EventTitleParser.parseSynchronous(
            "Dinner /work\n/personal",
            calendar: utcCalendar,
            referenceDate: referenceDate,
            language: .english
        )
        #expect(newlineSeparated.calendarQuery == "personal")
        #expect(newlineSeparated.tokens.filter { $0.kind == .calendar }.count == 2)

        let newlineFollowedByText = EventTitleParser.parseSynchronous(
            "Dinner /work\nnotes",
            calendar: utcCalendar,
            referenceDate: referenceDate,
            language: .english
        )
        #expect(newlineFollowedByText.calendarQuery == nil)
    }

    @Test func quickCaptureParser_guardsOverlyLongClipboardPastes() {
        let longPaste = "明天下午3点开会 " + String(repeating: "会议纪要内容 https://example.com/doc #标签 ", count: 400)
        #expect(longPaste.count > QuickCaptureParser.maxLiveParseCharacterCount)

        let start = CFAbsoluteTimeGetCurrent()
        let result = QuickCaptureParser.parse(longPaste, referenceDate: referenceDate, calendar: utcCalendar)
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1_000

        #expect(elapsedMs < 50)
        #expect(!result.hasSchedule)
        #expect(result.timeBlockStart == nil)
        #expect(result.dueDate == nil)
        #expect(result.listQuery == nil)
        #expect(result.cleanedTitle == longPaste.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    // MARK: - 2. EventKit Outbound Echo Loop, Circuit Breaker & Inbound No-Op

    @Test func managedMirrorEvent_convergesOnLineEndingsTrimmedTitlesAndExtraDefaultAlarms() {
        let start = Date.make(year: 2026, month: 12, day: 25, hour: 14, minute: 0)
        let end = Date.make(year: 2026, month: 12, day: 25, hour: 15, minute: 0)
        let payload = MirrorEventPayload(
            mirrorKey: "tb:1",
            title: "  Design Review  ",
            startDate: start,
            endDate: end,
            isAllDay: false,
            notes: "Agenda line 1\nAgenda line 2\n\n[margin-mirror:tb:1]",
            alertOffset: -600,
            url: nil
        )

        let serverNormalized = ManagedMirrorEvent(
            eventIdentifier: "ek-1",
            mirrorKey: "tb:1",
            title: "Design Review",
            startDate: start,
            endDate: end,
            isAllDay: false,
            notes: "Agenda line 1\r\nAgenda line 2\r\n\r\n[margin-mirror:tb:1]\r\n",
            alertOffset: -900,
            alertOffsets: [-900, -599.8] // Default calendar alarm first, expected Margin alarm second
        )
        #expect(serverNormalized.matches(payload, calendar: utcCalendar))

        let missingExpectedAlarm = ManagedMirrorEvent(
            eventIdentifier: "ek-1",
            mirrorKey: "tb:1",
            title: "Design Review",
            startDate: start,
            endDate: end,
            isAllDay: false,
            notes: "Agenda line 1\r\nAgenda line 2\r\n\r\n[margin-mirror:tb:1]",
            alertOffset: -900,
            alertOffsets: [-900]
        )
        #expect(!missingExpectedAlarm.matches(payload, calendar: utcCalendar))
    }

    @Test @MainActor func calendarMirrorService_convergesOnServerNormalizationAndTripsCircuitBreakerOnDrift() throws {
        let startNow = Date.make(year: 2026, month: 12, day: 25, hour: 10, minute: 0)
        let dateProvider = MockDateProvider(calendar: utcCalendar, now: startNow)
        let localStorage = MockLocalStorageProvider()
        localStorage.calendarMirrorEnabled = true
        localStorage.calendarMirrorTargetId = "cal-icloud"

        let database = try LocalDatabase(path: ":memory:")
        let store = try LocalWorkspaceStore(database: database, now: { dateProvider.now })
        let mockMirror = DriftMockMirrorStore()

        let task = try store.createTask(title: "Focus Sprint", notes: "Line A\nLine B")
        _ = try store.createTimeBlock(
            taskId: task.id,
            startDate: Date.make(year: 2026, month: 12, day: 25, hour: 14, minute: 0),
            endDate: Date.make(year: 2026, month: 12, day: 25, hour: 15, minute: 0),
            alertOffset: -600
        )

        let syncScheduler = HistoricalScheduler(initialClock: startNow)
        let service = CalendarMirrorService(
            store: store,
            localStorage: localStorage,
            mirrorStore: mockMirror,
            dateProvider: dateProvider,
            syncScheduler: syncScheduler,
            debounceMilliseconds: 0
        )

        // Phase A: Server normalizes CRLF notes and prepends default alarm (-900) before -600.
        mockMirror.mode = .normalizeCRLFAndPrependDefaultAlarm
        let first = try #require(service.performSync())
        #expect(first.created == 1)
        #expect(mockMirror.upsertCalls == 1)

        // Delayed EKEventStoreChanged arrives -> must converge with zero writes!
        dateProvider.now = startNow.addingTimeInterval(3)
        mockMirror.emitStoreChanged()
        syncScheduler.start()
        #expect(mockMirror.upsertCalls == 1)

        // Phase B: Server permanently mutates title so it never converges -> cooldown + circuit breaker.
        mockMirror.mode = .permanentTitleDrift
        var editedTask = try store.record(LocalTask.self, task.id)
        editedTask.title = "Focus Sprint v2"
        try store.updateTask(editedTask)
        syncScheduler.start()
        // Updating task triggered localChanges sync (attempt 1 for v2).
        #expect(mockMirror.upsertCalls == 2)

        // Immediate delayed echo at +5s (within 60s cooldown) -> skipped!
        dateProvider.now = startNow.addingTimeInterval(8)
        mockMirror.emitStoreChanged()
        syncScheduler.start()
        #expect(mockMirror.upsertCalls == 2)

        // After 65s cooldown -> attempt 2
        dateProvider.now = startNow.addingTimeInterval(70)
        _ = service.performSync()
        #expect(mockMirror.upsertCalls == 3)

        // After another 65s cooldown -> attempt 3 (reaches maxConsecutiveNonConvergingAttempts)
        dateProvider.now = startNow.addingTimeInterval(135)
        _ = service.performSync()
        #expect(mockMirror.upsertCalls == 4)

        // Even 10 minutes later, circuit breaker remains open for identical payload!
        dateProvider.now = startNow.addingTimeInterval(735)
        _ = service.performSync()
        #expect(mockMirror.upsertCalls == 4)

        // Genuine local payload change resets the circuit breaker and writes immediately!
        editedTask.title = "Focus Sprint v3"
        try store.updateTask(editedTask)
        syncScheduler.start()
        #expect(mockMirror.upsertCalls == 5)
    }

    @Test @MainActor func inboundNoOpImport_emitsZeroChangeNotificationsAndSuppressesMirrorEcho() throws {
        let now = Date.make(year: 2026, month: 12, day: 25, hour: 10, minute: 0)
        let dateProvider = MockDateProvider(calendar: utcCalendar, now: now)
        let localStorage = MockLocalStorageProvider()
        localStorage.calendarImportEnabled = true
        localStorage.calendarImportSourceIds = ["apple-work"]

        let database = try LocalDatabase(path: ":memory:")
        let store = try LocalWorkspaceStore(database: database, now: { now })

        // Verify no-op cleanup on empty store emits zero notifications.
        var updates: [LocalWorkspaceStore.Update] = []
        let bag = DisposeBag()
        store.updates.subscribe(onNext: { updates.append($0) }).disposed(by: bag)

        #expect(try store.removeAllImportedAppleEvents() == 0)
        #expect(updates.isEmpty)

        // Seed a native event to verify targeted externalEventKey queries leave it untouched.
        let nativeCal = try #require(try store.collectionSnapshot().first { $0.kind == .calendar })
        let nativeEvent = try store.createEvent(LocalEvent(
            collectionId: nativeCal.id,
            title: "Native Margin Event",
            startDate: Date.make(year: 2026, month: 12, day: 25, hour: 9, minute: 0),
            endDate: Date.make(year: 2026, month: 12, day: 25, hour: 10, minute: 0)
        ))
        updates.removeAll()

        let mockMirror = DriftMockMirrorStore()
        mockMirror.readable = [
            ExternalCalendarDescriptor(
                id: "apple-work",
                title: "Work",
                sourceTitle: "iCloud",
                colorHex: "#4A90E2",
                allowsModifications: true
            )
        ]
        mockMirror.externalEvents = [
            ExternalCalendarEvent(
                externalKey: "apple-work::1::1",
                calendarId: "apple-work",
                title: "Standup",
                startDate: Date.make(year: 2026, month: 12, day: 25, hour: 11, minute: 0),
                endDate: Date.make(year: 2026, month: 12, day: 25, hour: 11, minute: 30),
                isAllDay: false,
                location: nil,
                url: nil,
                notes: nil,
                alertOffset: nil,
                timeZoneIdentifier: "UTC"
            )
        ]

        let syncScheduler = HistoricalScheduler(initialClock: now)
        let service = CalendarMirrorService(
            store: store,
            localStorage: localStorage,
            mirrorStore: mockMirror,
            dateProvider: dateProvider,
            syncScheduler: syncScheduler,
            debounceMilliseconds: 0
        )

        // First sync imports 1 event and tags the update as .mirrorInbound (so zero echo resync!).
        let first = try #require(service.performSync())
        syncScheduler.start()
        #expect(first.importedCreated == 1)
        #expect(updates.count == 1)
        #expect(updates[0].source == .mirrorInbound)
        #expect(updates[0].changes == [.collections, .events])
        #expect(mockMirror.fetchExternalCalls == 1)

        // Second sync is a pure no-op -> emits ZERO change notifications!
        updates.removeAll()
        let second = try #require(service.performSync())
        #expect(second.importedCreated == 0)
        #expect(second.importedUpdated == 0)
        #expect(second.importedDeleted == 0)
        #expect(updates.isEmpty)

        // Disabling import removes imported events once, then subsequent cleanup is a zero-broadcast no-op.
        localStorage.calendarImportEnabled = false
        _ = service.performSync()
        #expect(updates.count == 1)
        #expect(updates[0].source == .mirrorInbound)

        updates.removeAll()
        _ = service.performSync()
        #expect(updates.isEmpty)
        #expect(try store.record(LocalEvent.self, nativeEvent.id).title == "Native Margin Event")
    }

    @Test @MainActor func calendarMirrorService_mainActorReadsNeverBlockBehindSlowSyncAndCreatesOffMain() async throws {
        let now = Date.make(year: 2026, month: 12, day: 25, hour: 10, minute: 0)
        let dateProvider = MockDateProvider(calendar: utcCalendar, now: now)
        let localStorage = MockLocalStorageProvider()
        localStorage.calendarMirrorEnabled = true
        localStorage.calendarMirrorTargetId = "cal-1"

        let database = try LocalDatabase(path: ":memory:")
        let store = try LocalWorkspaceStore(database: database, now: { now })
        let blockingMirror = BlockingLockMirrorStore()

        let service = CalendarMirrorService(
            store: store,
            localStorage: localStorage,
            mirrorStore: blockingMirror,
            dateProvider: dateProvider,
            debounceMilliseconds: 0
        )

        // Start a background sync that blocks while holding the mirror store lock.
        let syncStarted = AsyncTestSignal()
        let releaseSync = DispatchSemaphore(value: 0)
        defer { releaseSync.signal() }
        blockingMirror.onFetchManagedEnter = {
            syncStarted.signal()
            _ = releaseSync.wait(timeout: .now() + 10)
        }
        let syncDone = AsyncTestSignal()
        DispatchQueue(label: "test.mirror.slowSync", qos: .userInitiated).async {
            _ = service.performSync()
            syncDone.signal()
        }
        await syncStarted.wait()

        // Main-thread UI calendar reads must return immediately from cache without waiting on the lock.
        let readStart = CFAbsoluteTimeGetCurrent()
        _ = service.availableCalendars()
        _ = service.readableCalendars()
        let readMs = (CFAbsoluteTimeGetCurrent() - readStart) * 1_000
        #expect(readMs < 50)

        // Release the background sync and verify async calendar creation executes off the main thread.
        releaseSync.signal()
        await syncDone.wait()
        blockingMirror.onFetchManagedEnter = nil

        let created = try await service.createDedicatedMarginCalendar()
        #expect(created.id == "created-dedicated")
        #expect(blockingMirror.createdOnMainThread == false)
        #expect(service.availableCalendars().contains(created))
    }

    // MARK: - 3. RecurrenceEngine Strict-Progress & Cap Guards

    @Test func recurrenceEngine_terminatesImmediatelyNearDistantFutureAndHugeCaps() {
        let startDates = [
            Date.distantFuture,
            Date.distantFuture.addingTimeInterval(-3600),
            Date(timeIntervalSinceReferenceDate: 1e15)
        ]
        let rules = [
            LocalRecurrenceRule(frequency: .daily, interval: Int.max),
            LocalRecurrenceRule(frequency: .weekdays, interval: Int.max),
            LocalRecurrenceRule(frequency: .weekly, interval: Int.max, weekdays: nil),
            LocalRecurrenceRule(frequency: .weekly, interval: Int.max, weekdays: [2, 4, 6]),
            LocalRecurrenceRule(frequency: .monthly, interval: Int.max)
        ]

        let wallStart = CFAbsoluteTimeGetCurrent()
        for anchor in startDates {
            for rule in rules {
                if let next = RecurrenceEngine.nextDate(after: anchor, rule: rule, calendar: utcCalendar) {
                    #expect(next > anchor)
                }

                let occurrences = RecurrenceEngine.futureOccurrences(
                    after: anchor,
                    duration: 1800,
                    rule: rule,
                    horizonDays: Int.max,
                    maxCount: Int.max,
                    calendar: utcCalendar
                )
                #expect(occurrences.count <= RecurrenceEngine.maxAllowedOccurrences)
                for (previous, current) in zip(occurrences, occurrences.dropFirst()) {
                    #expect(current.start > previous.start)
                }
            }
        }
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - wallStart) * 1_000
        #expect(elapsedMs < 200, "RecurrenceEngine boundary checks took \(elapsedMs)ms")
    }

    // MARK: - 4. SQLite WAL Concurrent Reads Never Block Behind Write Lock

    @Test func sqliteReads_useWALReadConnectionWithoutBlockingBehindActiveWriteLock() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("WALReadTest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let dbURL = folder.appendingPathComponent("margin.sqlite")
        let database = try LocalDatabase(url: dbURL)
        #expect(try database.rows("PRAGMA user_version") == ["5"])
        let extIndex = try database.rows(
            "SELECT name FROM sqlite_master WHERE type='index' AND name='events_external_key'"
        )
        #expect(extIndex == ["events_external_key"])

        let dateProvider = MockDateProvider(calendar: utcCalendar, now: referenceDate)
        let store = try LocalWorkspaceStore(database: database, now: { referenceDate })
        let focusStore = FocusStore(store: store, recoverInterruptedOnLaunch: false, scheduler: CurrentThreadScheduler.instance)
        let captureStore = SQLiteCaptureStore(database: database, dateProvider: dateProvider)
        let adapter = LocalWorkspaceDataAdapter(store: store, scheduler: MainScheduler.instance)
        let calendarProvider = LocalCalendarServiceProvider(store: store, dateProvider: dateProvider)

        // Seed committed baseline rows.
        let seededSession = try focusStore.create(.make(start: referenceDate, end: referenceDate.addingTimeInterval(600)))
        let seededCapture = try #require(captureStore.add(text: "Committed capture"))
        let task = try store.createTask(title: "Task with note")
        let block = try store.createTimeBlock(
            taskId: task.id,
            startDate: referenceDate,
            endDate: referenceDate.addingTimeInterval(1800)
        )
        let noteFile = NoteFile(name: "spec.txt", data: Data("hello".utf8))
        try database.inTransaction { db in
            try db.saveNoteFiles([noteFile], task: true, id: task.id)
        }
        let blockItem = try #require(adapter.timeBlock(id: block.id))

        // Hold the SQLite write lock in an active write transaction on a background thread.
        let writerEntered = AsyncTestSignal()
        let releaseWriter = DispatchSemaphore(value: 0)
        defer { releaseWriter.signal() }
        let writerDone = AsyncTestSignal()
        let writerState = LockedWriterState()

        DispatchQueue(label: "test.sqlite.walWriter", qos: .userInitiated).async {
            do {
                try database.inTransaction { db in
                    // Insert an uncommitted focus session visible ONLY to this writer.
                    let uncommitted = LocalFocusSession(
                        groupId: UUID(),
                        startDate: referenceDate.addingTimeInterval(3600),
                        endDate: referenceDate.addingTimeInterval(4200),
                        source: .manual,
                        createdAt: referenceDate,
                        updatedAt: referenceDate
                    )
                    let payload = String(decoding: try JSONEncoder().encode(uncommitted), as: UTF8.self)
                    try db.execute(
                        "INSERT INTO focus_sessions(id,payload) VALUES (?,?)",
                        [.text(uncommitted.id.uuidString), .text(payload)]
                    )
                    // Nested read inside write transaction MUST see uncommitted write.
                    writerState.setSawOwnUncommittedWrite(try store.allFocusSessions().count == 2)

                    writerEntered.signal()
                    _ = releaseWriter.wait(timeout: .now() + 10)
                }
            } catch {
                writerState.setError(error)
                writerEntered.signal()
            }
            writerDone.signal()
        }

        await writerEntered.wait()

        // While the writer holds LocalDatabase.lock, all WAL read paths must complete immediately
        // and observe only the committed snapshot!
        let readStart = CFAbsoluteTimeGetCurrent()
        let allFocus = try focusStore.allSessions()
        let rangedFocus = try focusStore.sessions(
            from: referenceDate.addingTimeInterval(-60),
            to: referenceDate.addingTimeInterval(7200)
        )
        let pointFocus = try focusStore.session(id: seededSession.id)
        var subscribedFocus: [FocusSession] = []
        let token = focusStore.sessions.take(1).subscribe(onNext: { subscribedFocus = $0 })
        token.dispose()

        let defaultCal = calendarProvider.defaultCalendar(forNew: .event)
        let notes = try adapter.noteFiles(for: .timeBlock(blockItem))
        let captureRows = try database.readTransaction { db in
            try db.rows("SELECT id FROM captures")
        }
        let readMs = (CFAbsoluteTimeGetCurrent() - readStart) * 1_000

        // Signal writer AFTER all reads finished — proving readers did NOT block on the write lock.
        releaseWriter.signal()
        await writerDone.wait()

        #expect(writerState.error == nil)
        #expect(writerState.sawOwnUncommittedWrite)
        #expect(readMs < 500)
        #expect(allFocus.map(\.id) == [seededSession.id])
        #expect(rangedFocus.map(\.id) == [seededSession.id])
        #expect(pointFocus?.id == seededSession.id)
        #expect(subscribedFocus.map(\.id) == [seededSession.id])
        #expect(defaultCal != nil)
        #expect(notes == [noteFile])
        #expect(captureRows == [seededCapture.id.uuidString])

        // After commit, reads immediately observe both focus sessions.
        #expect(try focusStore.allSessions().count == 2)
    }
}

// MARK: - Test Doubles

/// Non-blocking one-shot signal so async Swift Testing tests never stall `@MainActor`
/// or the Swift Concurrency cooperative thread pool with synchronous `DispatchSemaphore.wait()`.
private final class AsyncTestSignal: @unchecked Sendable {
    private let lock = NSLock()
    private var signaled = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func signal() {
        let pending: [CheckedContinuation<Void, Never>] = lock.withLock {
            guard !signaled else { return [] }
            signaled = true
            let current = waiters
            waiters.removeAll()
            return current
        }
        pending.forEach { $0.resume() }
    }

    func wait() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let alreadySignaled = lock.withLock { () -> Bool in
                if signaled { return true }
                waiters.append(continuation)
                return false
            }
            if alreadySignaled {
                continuation.resume()
            }
        }
    }
}

private final class LockedWriterState: @unchecked Sendable {
    private let lock = NSLock()
    private var _sawOwnUncommittedWrite = false
    private var _error: Error?

    var sawOwnUncommittedWrite: Bool { lock.withLock { _sawOwnUncommittedWrite } }
    var error: Error? { lock.withLock { _error } }

    func setSawOwnUncommittedWrite(_ value: Bool) {
        lock.withLock { _sawOwnUncommittedWrite = value }
    }

    func setError(_ error: Error) {
        lock.withLock { _error = error }
    }
}

private final class DriftMockMirrorStore: SystemCalendarMirroring {
    enum Mode {
        case exact
        case normalizeCRLFAndPrependDefaultAlarm
        case permanentTitleDrift
    }

    private let storeChangedSubject = PublishSubject<Void>()
    var storeChanged: Observable<Void> { storeChangedSubject.asObservable() }

    var mode: Mode = .exact
    var readable: [ExternalCalendarDescriptor] = []
    var externalEvents: [ExternalCalendarEvent] = []
    var events: [String: ManagedMirrorEvent] = [:]
    var upsertCalls = 0
    var deleteCalls = 0
    var fetchExternalCalls = 0

    func emitStoreChanged() {
        storeChangedSubject.onNext(())
    }

    func authorizationStatus() -> CalendarMirrorAuthorizationStatus { .authorized }
    func requestAccess() async -> Bool { true }
    func writableCalendars() -> [MirrorTargetCalendar] {
        [MirrorTargetCalendar(id: "cal-icloud", title: "Margin", sourceTitle: "iCloud")]
    }
    func readableCalendars() -> [ExternalCalendarDescriptor] { readable }

    func createDedicatedCalendar(title: String) throws -> MirrorTargetCalendar {
        MirrorTargetCalendar(id: "created-\(title)", title: title, sourceTitle: "iCloud")
    }

    func fetchManagedEvents(inCalendarId: String, from start: Date, to end: Date) -> [ManagedMirrorEvent] {
        events.values.filter { $0.endDate > start && $0.startDate < end }
    }

    func fetchExternalEvents(inCalendarIds: [String], from start: Date, to end: Date) -> [ExternalCalendarEvent] {
        fetchExternalCalls += 1
        let ids = Set(inCalendarIds)
        return externalEvents.filter { ids.contains($0.calendarId) && $0.endDate > start && $0.startDate < end }
    }

    func upsertEvent(_ payload: MirrorEventPayload, existingIdentifier: String?, inCalendarId: String) throws -> String {
        upsertCalls += 1
        let id = existingIdentifier ?? UUID().uuidString
        switch mode {
        case .exact:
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
        case .normalizeCRLFAndPrependDefaultAlarm:
            let crlfNotes = payload.notes.replacingOccurrences(of: "\n", with: "\r\n") + "\r\n"
            let offsets: [TimeInterval] = if let expected = payload.alertOffset {
                [-900, expected]
            } else {
                [-900]
            }
            events[id] = ManagedMirrorEvent(
                eventIdentifier: id,
                mirrorKey: payload.mirrorKey,
                title: " \(payload.title) ",
                startDate: payload.startDate,
                endDate: payload.endDate,
                isAllDay: payload.isAllDay,
                notes: crlfNotes,
                alertOffset: offsets.first,
                alertOffsets: offsets
            )
        case .permanentTitleDrift:
            events[id] = ManagedMirrorEvent(
                eventIdentifier: id,
                mirrorKey: payload.mirrorKey,
                title: "[ServerMutated] \(payload.title)",
                startDate: payload.startDate,
                endDate: payload.endDate,
                isAllDay: payload.isAllDay,
                notes: payload.notes,
                alertOffset: payload.alertOffset
            )
        }
        return id
    }

    func deleteEvent(identifier: String, inCalendarId: String) throws {
        deleteCalls += 1
        events.removeValue(forKey: identifier)
    }
}

private final class BlockingLockMirrorStore: SystemCalendarMirroring {
    private let lock = NSRecursiveLock()
    private let storeChangedSubject = PublishSubject<Void>()
    var storeChanged: Observable<Void> { storeChangedSubject.asObservable() }

    var onFetchManagedEnter: (() -> Void)?
    var createdOnMainThread: Bool?
    private var writable: [MirrorTargetCalendar] = [
        MirrorTargetCalendar(id: "cal-1", title: "Margin", sourceTitle: "iCloud")
    ]
    private var readable: [ExternalCalendarDescriptor] = [
        ExternalCalendarDescriptor(
            id: "cal-1",
            title: "Margin",
            sourceTitle: "iCloud",
            colorHex: "#22C55E",
            allowsModifications: true
        )
    ]

    func authorizationStatus() -> CalendarMirrorAuthorizationStatus { .authorized }
    func requestAccess() async -> Bool { true }

    func writableCalendars() -> [MirrorTargetCalendar] {
        lock.withLock { writable }
    }

    func readableCalendars() -> [ExternalCalendarDescriptor] {
        lock.withLock { readable }
    }

    func createDedicatedCalendar(title: String) throws -> MirrorTargetCalendar {
        lock.withLock {
            createdOnMainThread = Thread.isMainThread
            let created = MirrorTargetCalendar(id: "created-dedicated", title: title, sourceTitle: "iCloud")
            writable.append(created)
            return created
        }
    }

    func fetchManagedEvents(inCalendarId: String, from start: Date, to end: Date) -> [ManagedMirrorEvent] {
        lock.withLock {
            onFetchManagedEnter?()
            return []
        }
    }

    func fetchExternalEvents(inCalendarIds: [String], from start: Date, to end: Date) -> [ExternalCalendarEvent] {
        lock.withLock { [] }
    }

    func upsertEvent(_ payload: MirrorEventPayload, existingIdentifier: String?, inCalendarId: String) throws -> String {
        lock.withLock { existingIdentifier ?? UUID().uuidString }
    }

    func deleteEvent(identifier: String, inCalendarId: String) throws {
        lock.withLock {}
    }
}
