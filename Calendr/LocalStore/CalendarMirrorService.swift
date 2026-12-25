//
//  CalendarMirrorService.swift
//  Calendr
//
//  Opt-in one-way mirror from Margin's local SQLite schedule (time blocks and
//  optionally local events) into an Apple Calendar / iCloud calendar via public
//  EventKit APIs so scheduled blocks appear natively on iPhone, iPad, and Apple Watch.
//  Margin's SQLite database always remains the single source of truth.
//

import AppKit
import EventKit
import Foundation
import RxSwift

enum CalendarMirrorAuthorizationStatus: Equatable, Sendable {
    case notDetermined
    case authorized
    case denied
}

struct MirrorTargetCalendar: Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let sourceTitle: String
}

struct MirrorEventPayload: Equatable, Sendable {
    let mirrorKey: String
    let title: String
    let startDate: Date
    let endDate: Date
    let isAllDay: Bool
    let notes: String
    let alertOffset: TimeInterval?
    let url: URL?
}

struct ManagedMirrorEvent: Equatable, Sendable {
    let eventIdentifier: String
    let mirrorKey: String
    let title: String
    let startDate: Date
    let endDate: Date
    let isAllDay: Bool
    let notes: String
    let alertOffset: TimeInterval?

    func matches(_ payload: MirrorEventPayload) -> Bool {
        title == payload.title
            && abs(startDate.timeIntervalSince(payload.startDate)) < 1
            && abs(endDate.timeIntervalSince(payload.endDate)) < 1
            && isAllDay == payload.isAllDay
            && notes == payload.notes
            && alertOffset == payload.alertOffset
    }
}

enum CalendarMirrorStatus: Equatable, Sendable {
    case disabled
    case needsPermission
    case permissionDenied
    case needsCalendar
    case syncing
    case synced(count: Int, at: Date)
    case failed(String)
}

struct CalendarMirrorSyncSummary: Equatable, Sendable {
    let created: Int
    let updated: Int
    let deleted: Int
    let totalMirrored: Int
}

protocol SystemCalendarMirroring: AnyObject {
    func authorizationStatus() -> CalendarMirrorAuthorizationStatus
    func requestAccess() async -> Bool
    func writableCalendars() -> [MirrorTargetCalendar]
    func createDedicatedCalendar(title: String) throws -> MirrorTargetCalendar
    func fetchManagedEvents(inCalendarId: String, from start: Date, to end: Date) -> [ManagedMirrorEvent]
    func upsertEvent(_ payload: MirrorEventPayload, existingIdentifier: String?, inCalendarId: String) throws -> String
    func deleteEvent(identifier: String, inCalendarId: String) throws
}

protocol CalendarMirrorControlling: AnyObject {
    var status: Observable<CalendarMirrorStatus> { get }
    var isEnabled: Observable<Bool> { get }
    var targetCalendarId: Observable<String?> { get }
    var includeLocalEvents: Observable<Bool> { get }

    func availableCalendars() -> [MirrorTargetCalendar]
    @MainActor func setEnabled(_ enabled: Bool) async
    @MainActor func selectTargetCalendar(_ id: String?)
    @MainActor func setIncludeLocalEvents(_ include: Bool)
    @MainActor func createDedicatedMarginCalendar() throws -> MirrorTargetCalendar
    @MainActor func syncNow()
}

// MARK: - Marker Tagging

enum CalendarMirrorMarker {
    private static let prefix = "[margin-mirror:"
    private static let suffix = "]"

    static func timeBlockKey(_ id: UUID) -> String { "tb:\(id.uuidString)" }
    static func eventKey(_ id: UUID) -> String { "ev:\(id.uuidString)" }

    static func formatNotes(userNotes: String?, mirrorKey: String) -> String {
        let marker = "\(prefix)\(mirrorKey)\(suffix)"
        let trimmed = userNotes?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? marker : "\(trimmed)\n\n\(marker)"
    }

    static func extractKey(from notes: String?) -> String? {
        guard let notes, let start = notes.range(of: prefix, options: .backwards) else {
            return nil
        }
        let remainder = notes[start.upperBound...]
        guard let end = remainder.firstIndex(of: "]") else { return nil }
        let key = String(remainder[..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
        return key.isEmpty ? nil : key
    }
}

// MARK: - Production EventKit Store

final class EventKitCalendarMirrorStore: SystemCalendarMirroring {

    private let lock = NSLock()
    private var lazyStore: EKEventStore?

    /// Lazily instantiates `EKEventStore` only when mirroring is actively used.
    private var store: EKEventStore {
        lock.withLock {
            if let existing = lazyStore { return existing }
            let created = EKEventStore()
            lazyStore = created
            return created
        }
    }

    func authorizationStatus() -> CalendarMirrorAuthorizationStatus {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess, .writeOnly:
            return .authorized
        case .notDetermined:
            return .notDetermined
        case .denied, .restricted:
            return .denied
        @unknown default:
            return .denied
        }
    }

    func requestAccess() async -> Bool {
        if authorizationStatus() == .authorized { return true }
        do {
            return try await store.requestFullAccessToEvents()
        } catch {
            return false
        }
    }

    func writableCalendars() -> [MirrorTargetCalendar] {
        guard authorizationStatus() == .authorized else { return [] }
        return store.calendars(for: .event)
            .filter(\.allowsContentModifications)
            .map { cal in
                MirrorTargetCalendar(
                    id: cal.calendarIdentifier,
                    title: cal.title,
                    sourceTitle: cal.source?.title ?? ""
                )
            }
            .sorted {
                if $0.sourceTitle != $1.sourceTitle {
                    return $0.sourceTitle.localizedStandardCompare($1.sourceTitle) == .orderedAscending
                }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
    }

    func createDedicatedCalendar(title: String) throws -> MirrorTargetCalendar {
        guard authorizationStatus() == .authorized else {
            throw UnexpectedError(message: Strings.Settings.CalendarMirror.permissionDenied)
        }
        if let existing = store.calendars(for: .event).first(where: {
            $0.allowsContentModifications && $0.title.caseInsensitiveCompare(title) == .orderedSame
        }) {
            return MirrorTargetCalendar(
                id: existing.calendarIdentifier,
                title: existing.title,
                sourceTitle: existing.source?.title ?? ""
            )
        }

        let calendar = EKCalendar(for: .event, eventStore: store)
        calendar.title = title
        // Prefer iCloud / CalDAV source so mirrored blocks sync across iPhone & Apple Watch.
        let preferredSource = store.sources.first(where: {
            $0.sourceType == .calDAV && $0.title.localizedCaseInsensitiveContains("icloud")
        })
            ?? store.defaultCalendarForNewEvents?.source
            ?? store.sources.first(where: { $0.sourceType == .calDAV })
            ?? store.sources.first(where: { $0.sourceType == .local })

        guard let source = preferredSource else {
            throw UnexpectedError(message: Strings.Settings.CalendarMirror.noWritableSource)
        }
        calendar.source = source
        calendar.cgColor = MarginTheme.pomodoroGreen.cgColor
        try store.saveCalendar(calendar, commit: true)
        return MirrorTargetCalendar(
            id: calendar.calendarIdentifier,
            title: calendar.title,
            sourceTitle: source.title
        )
    }

    func fetchManagedEvents(inCalendarId: String, from start: Date, to end: Date) -> [ManagedMirrorEvent] {
        guard authorizationStatus() == .authorized,
              let calendar = store.calendar(withIdentifier: inCalendarId)
        else { return [] }

        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: [calendar])
        return store.events(matching: predicate).compactMap { event in
            guard let key = CalendarMirrorMarker.extractKey(from: event.notes),
                  let eventId = event.eventIdentifier
            else { return nil }
            let alertOffset = event.alarms?.first?.relativeOffset
            return ManagedMirrorEvent(
                eventIdentifier: eventId,
                mirrorKey: key,
                title: event.title ?? "",
                startDate: event.startDate,
                endDate: event.endDate,
                isAllDay: event.isAllDay,
                notes: event.notes ?? "",
                alertOffset: alertOffset
            )
        }
    }

    func upsertEvent(_ payload: MirrorEventPayload, existingIdentifier: String?, inCalendarId: String) throws -> String {
        guard let calendar = store.calendar(withIdentifier: inCalendarId) else {
            throw UnexpectedError(message: Strings.Settings.CalendarMirror.missingTarget)
        }
        let event: EKEvent
        if let existingIdentifier, let existing = store.event(withIdentifier: existingIdentifier),
           existing.calendar?.calendarIdentifier == inCalendarId {
            event = existing
        } else {
            event = EKEvent(eventStore: store)
            event.calendar = calendar
        }

        event.title = payload.title
        event.startDate = payload.startDate
        event.endDate = payload.endDate
        event.isAllDay = payload.isAllDay
        event.notes = payload.notes
        event.url = payload.url

        if let offset = payload.alertOffset {
            event.alarms = [EKAlarm(relativeOffset: offset)]
        } else {
            event.alarms = []
        }

        try store.save(event, span: .thisEvent, commit: true)
        return event.eventIdentifier
    }

    func deleteEvent(identifier: String, inCalendarId: String) throws {
        guard let event = store.event(withIdentifier: identifier),
              event.calendar?.calendarIdentifier == inCalendarId
        else { return }
        try store.remove(event, span: .thisEvent, commit: true)
    }
}

// MARK: - Mirror Sync Coordinator

final class CalendarMirrorService: CalendarMirrorControlling {

    static let pastWindowDays = 7
    static let futureWindowDays = 60

    private let store: LocalWorkspaceStore
    private let localStorage: LocalStorageProvider
    private let mirrorStore: SystemCalendarMirroring
    private let dateProvider: DateProviding
    private let syncScheduler: SchedulerType
    private let debounceMilliseconds: Int

    private let statusSubject: BehaviorSubject<CalendarMirrorStatus>
    private let enabledSubject: BehaviorSubject<Bool>
    private let targetIdSubject: BehaviorSubject<String?>
    private let includeEventsSubject: BehaviorSubject<Bool>

    private let disposeBag = DisposeBag()
    private var changeDisposeBag = DisposeBag()
    private let syncLock = NSLock()
    private var isSyncing = false

    var status: Observable<CalendarMirrorStatus> { statusSubject.asObservable().distinctUntilChanged() }
    var isEnabled: Observable<Bool> { enabledSubject.asObservable().distinctUntilChanged() }
    var targetCalendarId: Observable<String?> { targetIdSubject.asObservable().distinctUntilChanged() }
    var includeLocalEvents: Observable<Bool> { includeEventsSubject.asObservable().distinctUntilChanged() }

    init(
        store: LocalWorkspaceStore,
        localStorage: LocalStorageProvider,
        mirrorStore: SystemCalendarMirroring = EventKitCalendarMirrorStore(),
        dateProvider: DateProviding,
        syncScheduler: SchedulerType = SerialDispatchQueueScheduler(
            qos: .utility,
            internalSerialQueueName: "io.github.ber-ners.Margin.calendarMirror"
        ),
        debounceMilliseconds: Int = 500
    ) {
        self.store = store
        self.localStorage = localStorage
        self.mirrorStore = mirrorStore
        self.dateProvider = dateProvider
        self.syncScheduler = syncScheduler
        self.debounceMilliseconds = debounceMilliseconds

        let initialEnabled = localStorage.calendarMirrorEnabled
        let initialTarget = localStorage.calendarMirrorTargetId
        let initialInclude = localStorage.calendarMirrorIncludeEvents

        self.enabledSubject = BehaviorSubject(value: initialEnabled)
        self.targetIdSubject = BehaviorSubject(value: initialTarget)
        self.includeEventsSubject = BehaviorSubject(value: initialInclude)

        let initialStatus: CalendarMirrorStatus
        if !initialEnabled {
            initialStatus = .disabled
        } else if initialTarget == nil {
            initialStatus = .needsCalendar
        } else {
            initialStatus = .needsPermission
        }
        self.statusSubject = BehaviorSubject(value: initialStatus)

        if initialEnabled {
            startObservingChanges()
        }
    }

    func availableCalendars() -> [MirrorTargetCalendar] {
        mirrorStore.writableCalendars()
    }

    @MainActor
    func setEnabled(_ enabled: Bool) async {
        guard enabled else {
            localStorage.calendarMirrorEnabled = false
            enabledSubject.onNext(false)
            changeDisposeBag = DisposeBag()
            statusSubject.onNext(.disabled)
            return
        }

        let granted = await mirrorStore.requestAccess()
        guard granted else {
            localStorage.calendarMirrorEnabled = false
            enabledSubject.onNext(false)
            statusSubject.onNext(.permissionDenied)
            return
        }
        localStorage.calendarMirrorEnabled = true
        enabledSubject.onNext(true)
        startObservingChanges()
        if localStorage.calendarMirrorTargetId == nil {
            statusSubject.onNext(.needsCalendar)
        } else {
            syncNow()
        }
    }

    @MainActor
    func selectTargetCalendar(_ id: String?) {
        let previous = localStorage.calendarMirrorTargetId
        if previous != id {
            // Reset cached EventKit identifiers when switching target calendar.
            localStorage.calendarMirrorEventMap = [:]
        }
        localStorage.calendarMirrorTargetId = id
        targetIdSubject.onNext(id)
        if localStorage.calendarMirrorEnabled {
            if id == nil {
                statusSubject.onNext(.needsCalendar)
            } else {
                syncNow()
            }
        }
    }

    @MainActor
    func setIncludeLocalEvents(_ include: Bool) {
        localStorage.calendarMirrorIncludeEvents = include
        includeEventsSubject.onNext(include)
        if localStorage.calendarMirrorEnabled, localStorage.calendarMirrorTargetId != nil {
            syncNow()
        }
    }

    @MainActor
    func createDedicatedMarginCalendar() throws -> MirrorTargetCalendar {
        let created = try mirrorStore.createDedicatedCalendar(title: BuildConfig.appName)
        selectTargetCalendar(created.id)
        return created
    }

    @MainActor
    func syncNow() {
        Task.detached(priority: .utility) { [weak self] in
            _ = self?.performSync()
        }
    }

    /// Deterministic synchronous reconciliation (also invoked directly in unit tests).
    @discardableResult
    func performSync() -> CalendarMirrorSyncSummary? {
        guard localStorage.calendarMirrorEnabled else {
            statusSubject.onNext(.disabled)
            return nil
        }

        let auth = mirrorStore.authorizationStatus()
        guard auth == .authorized else {
            statusSubject.onNext(auth == .denied ? .permissionDenied : .needsPermission)
            return nil
        }

        guard let targetCalendarId = localStorage.calendarMirrorTargetId, !targetCalendarId.isEmpty else {
            statusSubject.onNext(.needsCalendar)
            return nil
        }

        guard syncLock.withLock({
            guard !isSyncing else { return false }
            isSyncing = true
            return true
        }) else { return nil }
        defer { syncLock.withLock { isSyncing = false } }

        statusSubject.onNext(.syncing)

        let calendar = dateProvider.calendar
        let now = dateProvider.now
        let windowStart = calendar.date(byAdding: .day, value: -Self.pastWindowDays, to: calendar.startOfDay(for: now)) ?? now
        let windowEnd = calendar.date(byAdding: .day, value: Self.futureWindowDays, to: calendar.startOfDay(for: now)) ?? now

        do {
            let desiredPayloads = try buildDesiredPayloads(
                from: windowStart,
                to: windowEnd,
                includeEvents: localStorage.calendarMirrorIncludeEvents
            )
            let existingEvents = mirrorStore.fetchManagedEvents(
                inCalendarId: targetCalendarId,
                from: windowStart,
                to: windowEnd
            )

            var existingByKey: [String: ManagedMirrorEvent] = [:]
            var duplicateIdentifiers: [String] = []
            for event in existingEvents {
                if existingByKey[event.mirrorKey] == nil {
                    existingByKey[event.mirrorKey] = event
                } else {
                    duplicateIdentifiers.append(event.eventIdentifier)
                }
            }

            var storedMap = localStorage.calendarMirrorEventMap
            var createdCount = 0
            var updatedCount = 0
            var deletedCount = 0

            // Clean up any duplicate managed events first.
            for dupId in duplicateIdentifiers {
                try? mirrorStore.deleteEvent(identifier: dupId, inCalendarId: targetCalendarId)
                deletedCount += 1
            }

            let desiredKeys = Set(desiredPayloads.map(\.mirrorKey))

            for payload in desiredPayloads {
                if let existing = existingByKey[payload.mirrorKey] {
                    storedMap[payload.mirrorKey] = existing.eventIdentifier
                    if !existing.matches(payload) {
                        let updatedId = try mirrorStore.upsertEvent(
                            payload,
                            existingIdentifier: existing.eventIdentifier,
                            inCalendarId: targetCalendarId
                        )
                        storedMap[payload.mirrorKey] = updatedId
                        updatedCount += 1
                    }
                } else {
                    let mappedId = storedMap[payload.mirrorKey]
                    let savedId = try mirrorStore.upsertEvent(
                        payload,
                        existingIdentifier: mappedId,
                        inCalendarId: targetCalendarId
                    )
                    storedMap[payload.mirrorKey] = savedId
                    createdCount += 1
                }
            }

            // Delete managed events in the window that no longer exist in Margin.
            for (key, existing) in existingByKey where !desiredKeys.contains(key) {
                try mirrorStore.deleteEvent(identifier: existing.eventIdentifier, inCalendarId: targetCalendarId)
                storedMap.removeValue(forKey: key)
                deletedCount += 1
            }

            // Prune stale map entries whose keys are no longer desired (e.g., deleted blocks).
            for key in Array(storedMap.keys) where !desiredKeys.contains(key) {
                if let id = storedMap[key] {
                    try? mirrorStore.deleteEvent(identifier: id, inCalendarId: targetCalendarId)
                }
                storedMap.removeValue(forKey: key)
            }

            localStorage.calendarMirrorEventMap = storedMap

            let summary = CalendarMirrorSyncSummary(
                created: createdCount,
                updated: updatedCount,
                deleted: deletedCount,
                totalMirrored: desiredPayloads.count
            )
            statusSubject.onNext(.synced(count: desiredPayloads.count, at: dateProvider.now))
            return summary
        } catch {
            statusSubject.onNext(.failed(error.localizedDescription))
            return nil
        }
    }

    private func startObservingChanges() {
        changeDisposeBag = DisposeBag()
        let stream = store.typedChanges
            .filter { !$0.isDisjoint(with: [.tasks, .timeBlocks, .events, .collections]) }

        let scheduled: Observable<WorkspaceChange> = debounceMilliseconds > 0
            ? stream.debounce(.milliseconds(debounceMilliseconds), scheduler: syncScheduler)
            : stream.observe(on: syncScheduler)

        scheduled
            .subscribe(onNext: { [weak self] _ in
                _ = self?.performSync()
            })
            .disposed(by: changeDisposeBag)
    }

    private func buildDesiredPayloads(
        from start: Date,
        to end: Date,
        includeEvents: Bool
    ) throws -> [MirrorEventPayload] {
        try store.database.readTransaction { _ in
            var payloads: [MirrorEventPayload] = []

            let blocks = try store.intersecting(LocalTimeBlock.self, start, end)
            let taskMap = try store.tasks(with: Set(blocks.map(\.taskId)))

            for block in blocks {
                guard let task = taskMap[block.taskId] else { continue }
                let done = block.isCompleted ?? task.isCompleted
                let title = done ? "✓ \(task.title)" : task.title
                let key = CalendarMirrorMarker.timeBlockKey(block.id)
                payloads.append(MirrorEventPayload(
                    mirrorKey: key,
                    title: title,
                    startDate: block.startDate,
                    endDate: block.endDate,
                    isAllDay: false,
                    notes: CalendarMirrorMarker.formatNotes(userNotes: task.notes, mirrorKey: key),
                    alertOffset: block.alertOffset,
                    url: nil
                ))
            }

            if includeEvents {
                let events = try store.intersecting(LocalEvent.self, start, end)
                for event in events {
                    let key = CalendarMirrorMarker.eventKey(event.id)
                    payloads.append(MirrorEventPayload(
                        mirrorKey: key,
                        title: event.title,
                        startDate: event.startDate,
                        endDate: event.endDate,
                        isAllDay: event.isAllDay,
                        notes: CalendarMirrorMarker.formatNotes(userNotes: event.notes, mirrorKey: key),
                        alertOffset: event.alertOffset,
                        url: event.url
                    ))
                }
            }

            return payloads
        }
    }
}
