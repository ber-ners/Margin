//
//  CalendarMirrorService.swift
//  Calendr
//
//  Opt-in Apple Calendar / iCloud sync for Margin supporting both directions
//  independently with strict loop prevention:
//  - Inbound (Apple Calendar -> Margin): imports selected Apple Calendar events
//    (iCloud, subscribed, Google/Exchange via Calendar.app) into local SQLite
//    calendar collections so meetings appear on Margin's timeline, Edge Dock,
//    and Desktop Sticky card.
//  - Outbound (Margin -> Apple Calendar): mirrors Margin time blocks (and
//    optionally native local events) one-way to a target Apple Calendar so they
//    appear on iPhone, iPad, and Apple Watch.
//  Disabled by default; never initializes EKEventStore or requests permission
//  until the user explicitly enables either direction.
//  Public macOS APIs only.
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

struct ExternalCalendarDescriptor: Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let sourceTitle: String
    let colorHex: String
    let allowsModifications: Bool
}

struct ExternalCalendarEvent: Equatable, Sendable {
    let externalKey: String
    let calendarId: String
    let title: String
    let startDate: Date
    let endDate: Date
    let isAllDay: Bool
    let location: String?
    let url: URL?
    let notes: String?
    let alertOffset: TimeInterval?
    let timeZoneIdentifier: String?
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
    let alertOffsets: [TimeInterval]

    init(
        eventIdentifier: String,
        mirrorKey: String,
        title: String,
        startDate: Date,
        endDate: Date,
        isAllDay: Bool,
        notes: String,
        alertOffset: TimeInterval?,
        alertOffsets: [TimeInterval]? = nil
    ) {
        self.eventIdentifier = eventIdentifier
        self.mirrorKey = mirrorKey
        self.title = title
        self.startDate = startDate
        self.endDate = endDate
        self.isAllDay = isAllDay
        self.notes = notes
        self.alertOffset = alertOffset ?? alertOffsets?.first
        if let alertOffsets {
            self.alertOffsets = alertOffsets
        } else if let alertOffset {
            self.alertOffsets = [alertOffset]
        } else {
            self.alertOffsets = []
        }
    }

    static func normalizedTitle(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func normalizedNotes(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func matches(_ payload: MirrorEventPayload, calendar: Calendar = .current) -> Bool {
        let datesMatch: Bool
        if isAllDay && payload.isAllDay {
            let lhsStart = calendar.startOfDay(for: startDate)
            let rhsStart = calendar.startOfDay(for: payload.startDate)
            let lhsEnd = Self.normalizedAllDayExclusiveEnd(start: startDate, end: endDate, calendar: calendar)
            let rhsEnd = Self.normalizedAllDayExclusiveEnd(start: payload.startDate, end: payload.endDate, calendar: calendar)
            datesMatch = abs(lhsStart.timeIntervalSince(rhsStart)) < 1
                && abs(lhsEnd.timeIntervalSince(rhsEnd)) < 1
        } else {
            datesMatch = abs(startDate.timeIntervalSince(payload.startDate)) < 1
                && abs(endDate.timeIntervalSince(payload.endDate)) < 1
        }
        // When payload specifies an alert, match against any relative alarm on the EventKit event
        // so server/calendar default alarms never cause perpetual mismatch. When payload specifies
        // no alert, accept either no alarm or a server default alarm once written.
        let alertsMatch: Bool = if let expected = payload.alertOffset {
            alertOffsets.contains { abs($0 - expected) < 1 }
        } else {
            true
        }
        return Self.normalizedTitle(title) == Self.normalizedTitle(payload.title)
            && datesMatch
            && isAllDay == payload.isAllDay
            && Self.normalizedNotes(notes) == Self.normalizedNotes(payload.notes)
            && alertsMatch
    }

    static func normalizedAllDayExclusiveEnd(start: Date, end: Date, calendar: Calendar) -> Date {
        let startDay = calendar.startOfDay(for: start)
        guard end > startDay else {
            return calendar.date(byAdding: .day, value: 1, to: startDay) ?? end
        }
        let endDayStart = calendar.startOfDay(for: end)
        if abs(end.timeIntervalSince(endDayStart)) < 1 {
            return endDayStart
        }
        return calendar.date(byAdding: .day, value: 1, to: endDayStart) ?? end
    }
}

enum CalendarMirrorStatus: Equatable, Sendable {
    case disabled
    case needsPermission
    case permissionDenied
    case needsCalendar
    case syncing
    case synced(imported: Int, mirrored: Int, at: Date)
    case failed(String)
}

struct CalendarMirrorSyncSummary: Equatable, Sendable {
    let created: Int
    let updated: Int
    let deleted: Int
    let totalMirrored: Int
    let importedCreated: Int
    let importedUpdated: Int
    let importedDeleted: Int
    let totalImported: Int

    init(
        created: Int = 0,
        updated: Int = 0,
        deleted: Int = 0,
        totalMirrored: Int = 0,
        importedCreated: Int = 0,
        importedUpdated: Int = 0,
        importedDeleted: Int = 0,
        totalImported: Int = 0
    ) {
        self.created = created
        self.updated = updated
        self.deleted = deleted
        self.totalMirrored = totalMirrored
        self.importedCreated = importedCreated
        self.importedUpdated = importedUpdated
        self.importedDeleted = importedDeleted
        self.totalImported = totalImported
    }
}

protocol SystemCalendarMirroring: AnyObject {
    var storeChanged: Observable<Void> { get }

    func authorizationStatus() -> CalendarMirrorAuthorizationStatus
    func requestAccess() async -> Bool

    // Outbound (Margin -> Apple Calendar)
    func writableCalendars() -> [MirrorTargetCalendar]
    func createDedicatedCalendar(title: String) throws -> MirrorTargetCalendar
    func fetchManagedEvents(inCalendarId: String, from start: Date, to end: Date) -> [ManagedMirrorEvent]
    func upsertEvent(_ payload: MirrorEventPayload, existingIdentifier: String?, inCalendarId: String) throws -> String
    func deleteEvent(identifier: String, inCalendarId: String) throws

    // Inbound (Apple Calendar -> Margin)
    func readableCalendars() -> [ExternalCalendarDescriptor]
    func fetchExternalEvents(inCalendarIds: [String], from start: Date, to end: Date) -> [ExternalCalendarEvent]
}

protocol CalendarMirrorControlling: AnyObject {
    var status: Observable<CalendarMirrorStatus> { get }
    var isEnabled: Observable<Bool> { get }
    var targetCalendarId: Observable<String?> { get }
    var includeLocalEvents: Observable<Bool> { get }
    var isImportEnabled: Observable<Bool> { get }
    var importSourceIds: Observable<[String]> { get }
    var writableCalendars: Observable<[MirrorTargetCalendar]> { get }
    var readableCalendarsStream: Observable<[ExternalCalendarDescriptor]> { get }

    func availableCalendars() -> [MirrorTargetCalendar]
    func readableCalendars() -> [ExternalCalendarDescriptor]
    func refreshCalendarList()
    @MainActor func setEnabled(_ enabled: Bool) async
    @MainActor func selectTargetCalendar(_ id: String?)
    @MainActor func setIncludeLocalEvents(_ include: Bool)
    @MainActor func setImportEnabled(_ enabled: Bool) async
    @MainActor func setImportSourceIds(_ ids: [String])
    @MainActor func toggleImportSourceCalendar(_ id: String)
    @MainActor func createDedicatedMarginCalendar() async throws -> MirrorTargetCalendar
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

    private let lock = NSRecursiveLock()
    private let stateLock = NSLock()
    private var _eventStore: EKEventStore?
    private let storeChangedSubject = PublishSubject<Void>()
    private var storeObserver: NSObjectProtocol?
    private var suppressStoreChangedUntil: Date = .distantPast

    var storeChanged: Observable<Void> { storeChangedSubject.asObservable() }

    private var store: EKEventStore {
        lock.withLock {
            if let existing = _eventStore { return existing }
            let created = EKEventStore()
            _eventStore = created
            storeObserver = NotificationCenter.default.addObserver(
                forName: .EKEventStoreChanged,
                object: created,
                queue: nil
            ) { [weak self] _ in
                guard let self else { return }
                let shouldEmit = self.stateLock.withLock { Date() >= self.suppressStoreChangedUntil }
                if shouldEmit {
                    self.storeChangedSubject.onNext(())
                }
            }
            return created
        }
    }

    deinit {
        if let observer = storeObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func prepareObserverIfAuthorized() {
        guard authorizationStatus() == .authorized else { return }
        _ = store
    }

    private func markSelfWriteWindow() {
        stateLock.withLock {
            suppressStoreChangedUntil = Date().addingTimeInterval(1.5)
        }
    }

    func authorizationStatus() -> CalendarMirrorAuthorizationStatus {
        let raw = EKEventStore.authorizationStatus(for: .event)
        switch raw {
        case .fullAccess, .authorized:
            return .authorized
        case .denied, .restricted, .writeOnly:
            return .denied
        case .notDetermined:
            return .notDetermined
        @unknown default:
            return .denied
        }
    }

    func requestAccess() async -> Bool {
        if authorizationStatus() == .authorized {
            await Task.detached(priority: .userInitiated) { [weak self] in
                self?.prepareObserverIfAuthorized()
            }.value
            return true
        }
        let eventStore = await Task.detached(priority: .userInitiated) {
            self.lock.withLock { self.store }
        }.value
        do {
            return try await eventStore.requestFullAccessToEvents()
        } catch {
            return false
        }
    }

    func writableCalendars() -> [MirrorTargetCalendar] {
        guard authorizationStatus() == .authorized else { return [] }
        return lock.withLock {
            store.calendars(for: .event)
                .filter(\.allowsContentModifications)
                .sorted {
                    let lhsSrc = $0.source?.title ?? ""
                    let rhsSrc = $1.source?.title ?? ""
                    if lhsSrc != rhsSrc { return lhsSrc.localizedStandardCompare(rhsSrc) == .orderedAscending }
                    return $0.title.localizedStandardCompare($1.title) == .orderedAscending
                }
                .map {
                    MirrorTargetCalendar(
                        id: $0.calendarIdentifier,
                        title: $0.title,
                        sourceTitle: $0.source?.title ?? ""
                    )
                }
        }
    }

    func readableCalendars() -> [ExternalCalendarDescriptor] {
        guard authorizationStatus() == .authorized else { return [] }
        return lock.withLock {
            store.calendars(for: .event)
                .sorted {
                    let lhsSrc = $0.source?.title ?? ""
                    let rhsSrc = $1.source?.title ?? ""
                    if lhsSrc != rhsSrc { return lhsSrc.localizedStandardCompare(rhsSrc) == .orderedAscending }
                    return $0.title.localizedStandardCompare($1.title) == .orderedAscending
                }
                .map { cal in
                    ExternalCalendarDescriptor(
                        id: cal.calendarIdentifier,
                        title: cal.title,
                        sourceTitle: cal.source?.title ?? "",
                        colorHex: Self.hexString(from: cal.cgColor) ?? "#4A90E2",
                        allowsModifications: cal.allowsContentModifications
                    )
                }
        }
    }

    func createDedicatedCalendar(title: String) throws -> MirrorTargetCalendar {
        try lock.withLock {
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
            markSelfWriteWindow()
            try store.saveCalendar(calendar, commit: true)
            return MirrorTargetCalendar(
                id: calendar.calendarIdentifier,
                title: calendar.title,
                sourceTitle: source.title
            )
        }
    }

    func fetchManagedEvents(inCalendarId: String, from start: Date, to end: Date) -> [ManagedMirrorEvent] {
        guard authorizationStatus() == .authorized else { return [] }
        return lock.withLock {
            guard let calendar = store.calendar(withIdentifier: inCalendarId) else { return [] }
            let predicate = store.predicateForEvents(withStart: start, end: end, calendars: [calendar])
            let cal = Calendar.current
            return store.events(matching: predicate).compactMap { event in
                guard let key = CalendarMirrorMarker.extractKey(from: event.notes),
                      let eventId = event.eventIdentifier
                else { return nil }
                let relativeAlertOffsets: [TimeInterval] = (event.alarms ?? []).compactMap { alarm in
                    alarm.absoluteDate == nil ? alarm.relativeOffset : nil
                }
                let normalizedStart: Date
                let normalizedEnd: Date
                if event.isAllDay {
                    normalizedStart = cal.startOfDay(for: event.startDate)
                    normalizedEnd = ManagedMirrorEvent.normalizedAllDayExclusiveEnd(
                        start: event.startDate,
                        end: event.endDate,
                        calendar: cal
                    )
                } else {
                    normalizedStart = event.startDate
                    normalizedEnd = event.endDate
                }
                return ManagedMirrorEvent(
                    eventIdentifier: eventId,
                    mirrorKey: key,
                    title: event.title ?? "",
                    startDate: normalizedStart,
                    endDate: normalizedEnd,
                    isAllDay: event.isAllDay,
                    notes: event.notes ?? "",
                    alertOffset: relativeAlertOffsets.first,
                    alertOffsets: relativeAlertOffsets
                )
            }
        }
    }

    func fetchExternalEvents(inCalendarIds: [String], from start: Date, to end: Date) -> [ExternalCalendarEvent] {
        guard authorizationStatus() == .authorized, !inCalendarIds.isEmpty else { return [] }
        return lock.withLock {
            let selectedCalendars = inCalendarIds.compactMap { store.calendar(withIdentifier: $0) }
            guard !selectedCalendars.isEmpty else { return [] }

            let predicate = store.predicateForEvents(withStart: start, end: end, calendars: selectedCalendars)
            var seenKeys = Set<String>()
            var results: [ExternalCalendarEvent] = []
            let cal = Calendar.current

            for event in store.events(matching: predicate) {
                // Never import events that Margin itself mirrored outbound (prevents ping-pong loops).
                if CalendarMirrorMarker.extractKey(from: event.notes) != nil { continue }
                guard let calId = event.calendar?.calendarIdentifier,
                      let startDate = event.startDate,
                      let endDate = event.endDate,
                      endDate >= startDate
                else { continue }

                let baseId = event.calendarItemExternalIdentifier ?? event.eventIdentifier ?? UUID().uuidString
                let occStamp = Int((event.occurrenceDate ?? startDate).timeIntervalSince1970)
                let externalKey = "\(calId)::\(baseId)::\(occStamp)"
                guard seenKeys.insert(externalKey).inserted else { continue }

                let resolvedStart: Date
                let resolvedEnd: Date
                if event.isAllDay {
                    resolvedStart = cal.startOfDay(for: startDate)
                    resolvedEnd = ManagedMirrorEvent.normalizedAllDayExclusiveEnd(
                        start: startDate,
                        end: endDate,
                        calendar: cal
                    )
                } else {
                    resolvedStart = startDate
                    resolvedEnd = endDate > startDate ? endDate : startDate.addingTimeInterval(1800)
                }
                let alertOffset = event.alarms?.first.flatMap { $0.absoluteDate == nil ? $0.relativeOffset : nil }

                results.append(ExternalCalendarEvent(
                    externalKey: externalKey,
                    calendarId: calId,
                    title: event.title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                        ? (event.title ?? "")
                        : Strings.Settings.CalendarMirror.untitledEvent,
                    startDate: resolvedStart,
                    endDate: resolvedEnd,
                    isAllDay: event.isAllDay,
                    location: event.location?.trimmingCharacters(in: .whitespacesAndNewlines).notEmpty,
                    url: event.url,
                    notes: event.notes?.trimmingCharacters(in: .whitespacesAndNewlines).notEmpty,
                    alertOffset: alertOffset,
                    timeZoneIdentifier: event.timeZone?.identifier
                ))
            }

            return results
        }
    }

    static func eventKitAllDayEndDate(start: Date, exclusiveEnd: Date, calendar: Calendar = .current) -> Date {
        guard exclusiveEnd > start else { return exclusiveEnd }
        let endDayStart = calendar.startOfDay(for: exclusiveEnd)
        if abs(exclusiveEnd.timeIntervalSince(endDayStart)) < 1 {
            // Margin stores exclusive next-midnight for all-day events; EventKit treats
            // all-day endDate inclusively, so subtract 1s to avoid stretching into an extra day.
            return max(start, exclusiveEnd.addingTimeInterval(-1))
        }
        return exclusiveEnd
    }

    func upsertEvent(_ payload: MirrorEventPayload, existingIdentifier: String?, inCalendarId: String) throws -> String {
        try lock.withLock {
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
            event.endDate = payload.isAllDay
                ? Self.eventKitAllDayEndDate(start: payload.startDate, exclusiveEnd: payload.endDate)
                : payload.endDate
            event.isAllDay = payload.isAllDay
            event.notes = payload.notes
            event.url = payload.url

            if let offset = payload.alertOffset {
                event.alarms = [EKAlarm(relativeOffset: offset)]
            } else {
                event.alarms = []
            }

            markSelfWriteWindow()
            try store.save(event, span: .thisEvent, commit: true)
            return event.eventIdentifier
        }
    }

    func deleteEvent(identifier: String, inCalendarId: String) throws {
        try lock.withLock {
            guard let event = store.event(withIdentifier: identifier),
                  event.calendar?.calendarIdentifier == inCalendarId
            else { return }
            markSelfWriteWindow()
            try store.remove(event, span: .thisEvent, commit: true)
        }
    }

    private static func hexString(from cgColor: CGColor?) -> String? {
        guard let cgColor, let nsColor = NSColor(cgColor: cgColor)?.usingColorSpace(.sRGB) else { return nil }
        let r = Int((nsColor.redComponent * 255).rounded())
        let g = Int((nsColor.greenComponent * 255).rounded())
        let b = Int((nsColor.blueComponent * 255).rounded())
        return String(format: "#%02X%02X%02X", max(0, min(255, r)), max(0, min(255, g)), max(0, min(255, b)))
    }
}

// MARK: - Mirror & Import Sync Coordinator

final class CalendarMirrorService: CalendarMirrorControlling {

    static let pastWindowDays = 7
    static let futureWindowDays = 60
    static let identicalPayloadCooldownSeconds: TimeInterval = 60
    static let maxConsecutiveNonConvergingAttempts = 3

    private struct MirrorPayloadFingerprint: Equatable, Hashable {
        let targetCalendarId: String
        let mirrorKey: String
        let title: String
        let startSeconds: Int64
        let endSeconds: Int64
        let isAllDay: Bool
        let notes: String
        let alertOffsetSeconds: Int64?
        let urlString: String?

        init(payload: MirrorEventPayload, targetCalendarId: String, calendar: Calendar) {
            self.targetCalendarId = targetCalendarId
            self.mirrorKey = payload.mirrorKey
            self.title = ManagedMirrorEvent.normalizedTitle(payload.title)
            if payload.isAllDay {
                let start = calendar.startOfDay(for: payload.startDate)
                let end = ManagedMirrorEvent.normalizedAllDayExclusiveEnd(
                    start: payload.startDate,
                    end: payload.endDate,
                    calendar: calendar
                )
                self.startSeconds = Int64(start.timeIntervalSinceReferenceDate.rounded())
                self.endSeconds = Int64(end.timeIntervalSinceReferenceDate.rounded())
            } else {
                self.startSeconds = Int64(payload.startDate.timeIntervalSinceReferenceDate.rounded())
                self.endSeconds = Int64(payload.endDate.timeIntervalSinceReferenceDate.rounded())
            }
            self.isAllDay = payload.isAllDay
            self.notes = ManagedMirrorEvent.normalizedNotes(payload.notes)
            self.alertOffsetSeconds = payload.alertOffset.map { Int64($0.rounded()) }
            self.urlString = payload.url?.absoluteString
        }
    }

    private struct UpsertCircuitState {
        let fingerprint: MirrorPayloadFingerprint
        let lastAttemptAt: Date
        let consecutiveAttempts: Int
    }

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
    private let importEnabledSubject: BehaviorSubject<Bool>
    private let importSourceIdsSubject: BehaviorSubject<[String]>
    private let writableCalendarsSubject = BehaviorSubject<[MirrorTargetCalendar]>(value: [])
    private let readableCalendarsSubject = BehaviorSubject<[ExternalCalendarDescriptor]>(value: [])

    private let disposeBag = DisposeBag()
    private var changeDisposeBag = DisposeBag()
    private let syncLock = NSLock()
    private var isSyncing = false
    private var needsResync = false
    private var upsertCircuitByKey: [String: UpsertCircuitState] = [:]

    private let calendarCacheLock = NSLock()
    private var cachedWritableCalendars: [MirrorTargetCalendar] = []
    private var cachedReadableCalendars: [ExternalCalendarDescriptor] = []
    private var hasLoadedCalendarCache = false
    private var isRefreshingCalendarCache = false
    private var needsCalendarCacheRefresh = false

    var status: Observable<CalendarMirrorStatus> { statusSubject.asObservable().distinctUntilChanged() }
    var isEnabled: Observable<Bool> { enabledSubject.asObservable().distinctUntilChanged() }
    var targetCalendarId: Observable<String?> { targetIdSubject.asObservable().distinctUntilChanged() }
    var includeLocalEvents: Observable<Bool> { includeEventsSubject.asObservable().distinctUntilChanged() }
    var isImportEnabled: Observable<Bool> { importEnabledSubject.asObservable().distinctUntilChanged() }
    var importSourceIds: Observable<[String]> { importSourceIdsSubject.asObservable().distinctUntilChanged() }
    var writableCalendars: Observable<[MirrorTargetCalendar]> { writableCalendarsSubject.asObservable().distinctUntilChanged() }
    var readableCalendarsStream: Observable<[ExternalCalendarDescriptor]> { readableCalendarsSubject.asObservable().distinctUntilChanged() }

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

        let initialMirrorEnabled = localStorage.calendarMirrorEnabled
        let initialTarget = localStorage.calendarMirrorTargetId
        let initialInclude = localStorage.calendarMirrorIncludeEvents
        let initialImportEnabled = localStorage.calendarImportEnabled
        let initialImportIds = localStorage.calendarImportSourceIds

        self.enabledSubject = BehaviorSubject(value: initialMirrorEnabled)
        self.targetIdSubject = BehaviorSubject(value: initialTarget)
        self.includeEventsSubject = BehaviorSubject(value: initialInclude)
        self.importEnabledSubject = BehaviorSubject(value: initialImportEnabled)
        self.importSourceIdsSubject = BehaviorSubject(value: initialImportIds)

        let initialStatus: CalendarMirrorStatus
        if !initialMirrorEnabled && !initialImportEnabled {
            initialStatus = .disabled
        } else if initialMirrorEnabled && initialTarget == nil && !initialImportEnabled {
            initialStatus = .needsCalendar
        } else {
            initialStatus = .needsPermission
        }
        self.statusSubject = BehaviorSubject(value: initialStatus)

        if initialMirrorEnabled || initialImportEnabled {
            startObservingChanges()
            if let ekStore = mirrorStore as? EventKitCalendarMirrorStore,
               ekStore.authorizationStatus() == .authorized {
                Task.detached(priority: .utility) { [weak self] in
                    ekStore.prepareObserverIfAuthorized()
                    self?.refreshCalendarCacheNow()
                    _ = self?.performSync()
                }
            }
        }
    }

    func availableCalendars() -> [MirrorTargetCalendar] {
        let (cached, needsLoad): ([MirrorTargetCalendar], Bool) = calendarCacheLock.withLock {
            (cachedWritableCalendars, !hasLoadedCalendarCache)
        }
        if needsLoad {
            refreshCalendarList()
        }
        return cached
    }

    func readableCalendars() -> [ExternalCalendarDescriptor] {
        let (cached, needsLoad): ([ExternalCalendarDescriptor], Bool) = calendarCacheLock.withLock {
            (cachedReadableCalendars, !hasLoadedCalendarCache)
        }
        if needsLoad {
            refreshCalendarList()
        }
        return cached
    }

    func refreshCalendarList() {
        let shouldStart: Bool = calendarCacheLock.withLock {
            if isRefreshingCalendarCache {
                needsCalendarCacheRefresh = true
                return false
            }
            isRefreshingCalendarCache = true
            needsCalendarCacheRefresh = false
            return true
        }
        guard shouldStart else { return }

        Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            while true {
                self.refreshCalendarCacheNow()
                let repeatRefresh: Bool = self.calendarCacheLock.withLock {
                    if self.needsCalendarCacheRefresh {
                        self.needsCalendarCacheRefresh = false
                        return true
                    }
                    self.isRefreshingCalendarCache = false
                    return false
                }
                if !repeatRefresh { return }
            }
        }
    }

    private func refreshCalendarCacheNow() {
        guard mirrorStore.authorizationStatus() == .authorized else {
            updateCalendarCaches(writable: [], readable: [])
            return
        }
        let writable = mirrorStore.writableCalendars()
        let readable = mirrorStore.readableCalendars()
        updateCalendarCaches(writable: writable, readable: readable)
    }

    private func updateCalendarCaches(
        writable: [MirrorTargetCalendar],
        readable: [ExternalCalendarDescriptor]
    ) {
        calendarCacheLock.withLock {
            cachedWritableCalendars = writable
            cachedReadableCalendars = readable
            hasLoadedCalendarCache = true
        }
        writableCalendarsSubject.onNext(writable)
        readableCalendarsSubject.onNext(readable)
    }

    private func updateReadableCalendarCache(_ readable: [ExternalCalendarDescriptor]) {
        calendarCacheLock.withLock {
            cachedReadableCalendars = readable
        }
        readableCalendarsSubject.onNext(readable)
    }

    @MainActor
    func setEnabled(_ enabled: Bool) async {
        guard enabled else {
            localStorage.calendarMirrorEnabled = false
            enabledSubject.onNext(false)
            updateObserversForActiveState()
            if !localStorage.calendarImportEnabled {
                statusSubject.onNext(.disabled)
            } else {
                syncNow()
            }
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
        refreshCalendarList()
        startObservingChanges()
        if localStorage.calendarMirrorTargetId == nil && !localStorage.calendarImportEnabled {
            statusSubject.onNext(.needsCalendar)
        } else {
            syncNow()
        }
    }

    @MainActor
    func setImportEnabled(_ enabled: Bool) async {
        guard enabled else {
            localStorage.calendarImportEnabled = false
            importEnabledSubject.onNext(false)
            updateObserversForActiveState()
            // Clean up previously imported external events & empty external calendars.
            Task.detached(priority: .utility) { [weak self] in
                _ = self?.performSync()
            }
            return
        }

        let granted = await mirrorStore.requestAccess()
        guard granted else {
            localStorage.calendarImportEnabled = false
            importEnabledSubject.onNext(false)
            statusSubject.onNext(.permissionDenied)
            return
        }

        localStorage.calendarImportEnabled = true
        importEnabledSubject.onNext(true)

        // First-time convenience: pre-select readable Apple Calendars except the outbound Margin target.
        if localStorage.calendarImportSourceIds.isEmpty {
            let outboundTarget = localStorage.calendarMirrorTargetId
            let mirrorStore = self.mirrorStore
            let (writable, readable) = await Task.detached(priority: .userInitiated) {
                (mirrorStore.writableCalendars(), mirrorStore.readableCalendars())
            }.value
            updateCalendarCaches(writable: writable, readable: readable)
            let defaults = readable
                .map(\.id)
                .filter { $0 != outboundTarget }
            localStorage.calendarImportSourceIds = defaults
            importSourceIdsSubject.onNext(defaults)
        } else {
            refreshCalendarList()
        }

        startObservingChanges()
        syncNow()
    }

    @MainActor
    func setImportSourceIds(_ ids: [String]) {
        let deduped = Array(NSOrderedSet(array: ids).compactMap { $0 as? String })
        localStorage.calendarImportSourceIds = deduped
        importSourceIdsSubject.onNext(deduped)
        if localStorage.calendarImportEnabled {
            syncNow()
        }
    }

    @MainActor
    func toggleImportSourceCalendar(_ id: String) {
        var current = localStorage.calendarImportSourceIds
        if let idx = current.firstIndex(of: id) {
            current.remove(at: idx)
        } else {
            current.append(id)
        }
        setImportSourceIds(current)
    }

    @MainActor
    func selectTargetCalendar(_ id: String?) {
        let previous = localStorage.calendarMirrorTargetId
        if previous != id {
            localStorage.calendarMirrorEventMap = [:]
            syncLock.withLock { upsertCircuitByKey.removeAll() }
        }
        localStorage.calendarMirrorTargetId = id
        targetIdSubject.onNext(id)
        if localStorage.calendarMirrorEnabled {
            if id == nil && !localStorage.calendarImportEnabled {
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
    func createDedicatedMarginCalendar() async throws -> MirrorTargetCalendar {
        let mirrorStore = self.mirrorStore
        let title = BuildConfig.appName
        let (created, writable, readable) = try await Task.detached(priority: .userInitiated) {
            let created = try mirrorStore.createDedicatedCalendar(title: title)
            let writable = mirrorStore.writableCalendars()
            let readable = mirrorStore.readableCalendars()
            return (created, writable, readable)
        }.value
        updateCalendarCaches(writable: writable, readable: readable)
        selectTargetCalendar(created.id)
        return created
    }

    @MainActor
    func syncNow() {
        Task.detached(priority: .utility) { [weak self] in
            _ = self?.performSync()
        }
    }

    private func updateObserversForActiveState() {
        if localStorage.calendarMirrorEnabled || localStorage.calendarImportEnabled {
            startObservingChanges()
        } else {
            changeDisposeBag = DisposeBag()
        }
    }

    /// Deterministic synchronous reconciliation for both inbound & outbound sync.
    @discardableResult
    func performSync() -> CalendarMirrorSyncSummary? {
        let shouldStart: Bool = syncLock.withLock {
            if isSyncing {
                needsResync = true
                return false
            }
            isSyncing = true
            needsResync = false
            return true
        }
        guard shouldStart else { return nil }

        var lastSummary: CalendarMirrorSyncSummary?
        while true {
            lastSummary = performSingleSyncPass()
            let shouldRepeat: Bool = syncLock.withLock {
                if needsResync {
                    needsResync = false
                    return true
                }
                isSyncing = false
                return false
            }
            if !shouldRepeat {
                return lastSummary
            }
        }
    }

    private func performSingleSyncPass() -> CalendarMirrorSyncSummary? {
        let mirrorEnabled = localStorage.calendarMirrorEnabled
        let importEnabled = localStorage.calendarImportEnabled

        // Even when import was just turned off, purge any leftover external rows cleanly.
        if !mirrorEnabled && !importEnabled {
            _ = try? cleanupImportedEvents()
            statusSubject.onNext(.disabled)
            return nil
        }

        let auth = mirrorStore.authorizationStatus()
        guard auth == .authorized else {
            statusSubject.onNext(auth == .denied ? .permissionDenied : .needsPermission)
            return nil
        }

        let targetCalendarId = localStorage.calendarMirrorTargetId
        let hasValidOutboundTarget = mirrorEnabled && targetCalendarId?.isEmpty == false
        if !importEnabled && !hasValidOutboundTarget {
            statusSubject.onNext(.needsCalendar)
            return nil
        }

        statusSubject.onNext(.syncing)

        let calendar = dateProvider.calendar
        let now = dateProvider.now
        let windowStart = calendar.date(byAdding: .day, value: -Self.pastWindowDays, to: calendar.startOfDay(for: now)) ?? now
        let windowEnd = calendar.date(byAdding: .day, value: Self.futureWindowDays, to: calendar.startOfDay(for: now)) ?? now

        do {
            // 1. Inbound: Apple Calendar -> Margin
            let inboundResult: (created: Int, updated: Int, deleted: Int, total: Int)
            if importEnabled {
                inboundResult = try reconcileInbound(
                    sourceIds: localStorage.calendarImportSourceIds,
                    from: windowStart,
                    to: windowEnd
                )
            } else {
                let removed = try cleanupImportedEvents()
                inboundResult = (0, 0, removed, 0)
            }

            // 2. Outbound: Margin -> Apple Calendar
            let outboundResult: (created: Int, updated: Int, deleted: Int, total: Int)
            if hasValidOutboundTarget, let targetCalendarId {
                outboundResult = try reconcileOutbound(
                    targetCalendarId: targetCalendarId,
                    from: windowStart,
                    to: windowEnd
                )
            } else {
                outboundResult = (0, 0, 0, 0)
            }

            let summary = CalendarMirrorSyncSummary(
                created: outboundResult.created,
                updated: outboundResult.updated,
                deleted: outboundResult.deleted,
                totalMirrored: outboundResult.total,
                importedCreated: inboundResult.created,
                importedUpdated: inboundResult.updated,
                importedDeleted: inboundResult.deleted,
                totalImported: inboundResult.total
            )
            statusSubject.onNext(.synced(
                imported: inboundResult.total,
                mirrored: outboundResult.total,
                at: dateProvider.now
            ))
            return summary
        } catch {
            statusSubject.onNext(.failed(error.localizedDescription))
            return nil
        }
    }

    // MARK: - Inbound Sync (Apple Calendar -> Margin)

    private func reconcileInbound(
        sourceIds: [String],
        from windowStart: Date,
        to windowEnd: Date
    ) throws -> (created: Int, updated: Int, deleted: Int, total: Int) {
        let readableCalendars = mirrorStore.readableCalendars()
        updateReadableCalendarCache(readableCalendars)
        let readableMap = Dictionary(
            uniqueKeysWithValues: readableCalendars.map { ($0.id, $0) }
        )
        let activeCalendars = sourceIds.compactMap { readableMap[$0] }
        let activeSourceIds = activeCalendars.map(\.id)
        let fetchedEvents = activeSourceIds.isEmpty
            ? []
            : mirrorStore.fetchExternalEvents(inCalendarIds: activeSourceIds, from: windowStart, to: windowEnd)

        return try store.reconcileImportedAppleEvents(
            calendars: activeCalendars,
            events: fetchedEvents,
            windowStart: windowStart,
            windowEnd: windowEnd,
            at: dateProvider.now
        )
    }

    @discardableResult
    private func cleanupImportedEvents() throws -> Int {
        try store.removeAllImportedAppleEvents()
    }

    // MARK: - Outbound Sync (Margin -> Apple Calendar)

    private func shouldSkipUpsert(
        for key: String,
        fingerprint: MirrorPayloadFingerprint,
        now: Date
    ) -> Bool {
        syncLock.withLock {
            guard let state = upsertCircuitByKey[key], state.fingerprint == fingerprint else {
                return false
            }
            if state.consecutiveAttempts >= Self.maxConsecutiveNonConvergingAttempts {
                return true
            }
            let elapsed = now.timeIntervalSince(state.lastAttemptAt)
            return elapsed >= 0 && elapsed < Self.identicalPayloadCooldownSeconds
        }
    }

    private func recordUpsertAttempt(
        for key: String,
        fingerprint: MirrorPayloadFingerprint,
        now: Date
    ) {
        syncLock.withLock {
            let previousAttempts: Int
            if let existing = upsertCircuitByKey[key], existing.fingerprint == fingerprint {
                previousAttempts = existing.consecutiveAttempts
            } else {
                previousAttempts = 0
            }
            upsertCircuitByKey[key] = UpsertCircuitState(
                fingerprint: fingerprint,
                lastAttemptAt: now,
                consecutiveAttempts: previousAttempts + 1
            )
        }
    }

    private func clearUpsertCircuit(for key: String) {
        syncLock.withLock {
            upsertCircuitByKey.removeValue(forKey: key)
        }
    }

    private func reconcileOutbound(
        targetCalendarId: String,
        from windowStart: Date,
        to windowEnd: Date
    ) throws -> (created: Int, updated: Int, deleted: Int, total: Int) {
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

        for dupId in duplicateIdentifiers {
            try? mirrorStore.deleteEvent(identifier: dupId, inCalendarId: targetCalendarId)
            deletedCount += 1
        }

        let desiredKeys = Set(desiredPayloads.map(\.mirrorKey))
        let syncNow = dateProvider.now

        for payload in desiredPayloads {
            let fingerprint = MirrorPayloadFingerprint(
                payload: payload,
                targetCalendarId: targetCalendarId,
                calendar: dateProvider.calendar
            )
            if let existing = existingByKey[payload.mirrorKey] {
                storedMap[payload.mirrorKey] = existing.eventIdentifier
                if existing.matches(payload, calendar: dateProvider.calendar) {
                    clearUpsertCircuit(for: payload.mirrorKey)
                } else if !shouldSkipUpsert(for: payload.mirrorKey, fingerprint: fingerprint, now: syncNow) {
                    let updatedId = try mirrorStore.upsertEvent(
                        payload,
                        existingIdentifier: existing.eventIdentifier,
                        inCalendarId: targetCalendarId
                    )
                    storedMap[payload.mirrorKey] = updatedId
                    recordUpsertAttempt(for: payload.mirrorKey, fingerprint: fingerprint, now: syncNow)
                    updatedCount += 1
                }
            } else if !shouldSkipUpsert(for: payload.mirrorKey, fingerprint: fingerprint, now: syncNow) {
                let mappedId = storedMap[payload.mirrorKey]
                let savedId = try mirrorStore.upsertEvent(
                    payload,
                    existingIdentifier: mappedId,
                    inCalendarId: targetCalendarId
                )
                storedMap[payload.mirrorKey] = savedId
                recordUpsertAttempt(for: payload.mirrorKey, fingerprint: fingerprint, now: syncNow)
                createdCount += 1
            }
        }

        for (key, existing) in existingByKey where !desiredKeys.contains(key) {
            try mirrorStore.deleteEvent(identifier: existing.eventIdentifier, inCalendarId: targetCalendarId)
            storedMap.removeValue(forKey: key)
            clearUpsertCircuit(for: key)
            deletedCount += 1
        }

        // For mapped keys outside [windowStart, windowEnd], preserve historical mirrored events
        // whose local Margin record still exists; only delete from Apple Calendar when the local
        // record was genuinely deleted (or when native local event mirroring was turned off).
        let includeEvents = localStorage.calendarMirrorIncludeEvents
        let staleKeys = storedMap.keys.filter { !desiredKeys.contains($0) && existingByKey[$0] == nil }
        if !staleKeys.isEmpty {
            let disposition = (try? classifyOutOfWindowKeys(
                staleKeys,
                windowStart: windowStart,
                includeEvents: includeEvents
            )) ?? [:]

            for key in staleKeys {
                switch disposition[key] ?? .keepInMap {
                case .deleteFromAppleCalendar:
                    if let id = storedMap[key] {
                        try? mirrorStore.deleteEvent(identifier: id, inCalendarId: targetCalendarId)
                    }
                    storedMap.removeValue(forKey: key)
                    clearUpsertCircuit(for: key)
                    deletedCount += 1
                case .pruneFromMapOnly:
                    // Historical event aged past windowStart: keep in Apple Calendar, stop tracking.
                    storedMap.removeValue(forKey: key)
                    clearUpsertCircuit(for: key)
                case .keepInMap:
                    // Future event beyond windowEnd (or transient lookup failure): preserve both.
                    break
                }
            }
        }

        localStorage.calendarMirrorEventMap = storedMap
        return (createdCount, updatedCount, deletedCount, desiredPayloads.count)
    }

    private enum OutOfWindowDisposition {
        case deleteFromAppleCalendar
        case pruneFromMapOnly
        case keepInMap
    }

    private func classifyOutOfWindowKeys(
        _ keys: [String],
        windowStart: Date,
        includeEvents: Bool
    ) throws -> [String: OutOfWindowDisposition] {
        try store.database.readTransaction { _ in
            var result: [String: OutOfWindowDisposition] = [:]
            for key in keys {
                if key.hasPrefix("tb:"), let id = UUID(uuidString: String(key.dropFirst(3))) {
                    if let block = try? store.record(LocalTimeBlock.self, id) {
                        result[key] = block.endDate <= windowStart ? .pruneFromMapOnly : .keepInMap
                    } else {
                        result[key] = .deleteFromAppleCalendar
                    }
                } else if key.hasPrefix("ev:"), let id = UUID(uuidString: String(key.dropFirst(3))) {
                    if !includeEvents {
                        result[key] = .deleteFromAppleCalendar
                    } else if let event = try? store.record(LocalEvent.self, id), event.externalEventKey == nil {
                        result[key] = event.endDate <= windowStart ? .pruneFromMapOnly : .keepInMap
                    } else {
                        result[key] = .deleteFromAppleCalendar
                    }
                } else {
                    result[key] = .pruneFromMapOnly
                }
            }
            return result
        }
    }

    private func startObservingChanges() {
        changeDisposeBag = DisposeBag()

        let localChanges = store.updates
            .filter { update in
                guard !update.isMirrorInbound else { return false }
                return !update.changes.isDisjoint(with: [.tasks, .timeBlocks, .events, .collections])
            }
            .map { _ in () }

        let externalChanges = mirrorStore.storeChanged

        let merged = Observable.merge(localChanges, externalChanges)
        let scheduled: Observable<Void> = debounceMilliseconds > 0
            ? merged.debounce(.milliseconds(debounceMilliseconds), scheduler: syncScheduler)
            : merged.observe(on: syncScheduler)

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
                    // Never mirror events back to Apple Calendar that were imported from Apple Calendar.
                    guard event.externalEventKey == nil else { continue }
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
