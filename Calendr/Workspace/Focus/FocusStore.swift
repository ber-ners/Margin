//
//  FocusStore.swift
//  Calendr
//
//  Real focus persistence. Pause/resume/stop produce one contiguous SQLite row
//  per focus interval, sharing a `groupId` so break time is never persisted.
//  Public macOS APIs only.
//

import Foundation
import RxSwift

final class FocusStore: FocusStoring, FocusRecording {

    private let store: LocalWorkspaceStore
    private let writeErrorsSubject = PublishSubject<Error>()

    let sessions: Observable<[FocusSession]>
    let writeErrors: Observable<Error>
    private(set) var recoveredInterruptedSessionCount = 0

    init(
        store: LocalWorkspaceStore,
        recoverInterruptedOnLaunch: Bool = true,
        scheduler: ImmediateSchedulerType = MainScheduler.instance
    ) {
        self.store = store
        writeErrors = writeErrorsSubject.asObservable()

        let observableStore = store
        let errors = writeErrorsSubject
        // The first subscription reads the post-recovery snapshot.
        let lastGood = BehaviorSubject<[FocusSession]>(value: [])
        // The typed notification arrives after the transaction commits.
        // Follow only focus edits rather than waiting for the generic async
        // UI refresh: a paused card and its saved row can then hand off together.
        self.sessions = observableStore.typedChanges
            .filter { $0.contains(.focusSessions) }
            .map { _ in () }
            .startWith(())
            .map { _ -> [FocusSession] in
                do {
                    let snapshot = try observableStore.database.readTransaction { _ in
                        try observableStore.allFocusSessions().map(\.asFocusSession)
                    }
                    lastGood.onNext(snapshot)
                    return snapshot
                } catch {
                    NSLog("Margin focus session read failed: %@", error.localizedDescription)
                    errors.onNext(error)
                    return (try? lastGood.value()) ?? []
                }
            }
            .distinctUntilChanged()
            .observe(on: scheduler)
            .share(replay: 1)

        if recoverInterruptedOnLaunch {
            do {
                recoveredInterruptedSessionCount = try recoverInterruptedSessions()
            } catch {
                // recoverInterruptedSessions already reported the failure.
            }
        }
    }

    func allSessions() throws -> [FocusSession] {
        try store.database.readTransaction { _ in
            try store.allFocusSessions().map(\.asFocusSession)
        }
    }

    func sessions(from start: Date, to end: Date) throws -> [FocusSession] {
        try store.database.readTransaction { _ in
            try store.focusSessions(from: start, to: end).map(\.asFocusSession)
        }
    }

    func session(id: UUID) throws -> FocusSession? {
        do {
            return try store.database.readTransaction { _ in
                try store.record(LocalFocusSession.self, id).asFocusSession
            }
        } catch LocalStoreError.missingRecord {
            return nil
        }
    }

    @discardableResult
    func create(_ session: FocusSession) throws -> FocusSession {
        let local = LocalFocusSession(
            id: session.id,
            groupId: session.groupId ?? session.id,
            taskId: session.taskId,
            listId: session.listId,
            taskTitle: session.taskTitle,
            startDate: session.startDate,
            endDate: session.endDate,
            source: session.source,
            createdAt: session.createdAt,
            updatedAt: session.updatedAt
        )
        return try performWrite { try store.createFocusSession(local).asFocusSession }
    }

    func update(_ session: FocusSession) throws {
        try performWrite {
            try store.mutate(changes: .focusSessions) {
                let existing = try store.record(LocalFocusSession.self, session.id)
                var local = existing
                local.taskId = session.taskId
                local.listId = session.listId
                local.taskTitle = session.taskTitle
                local.startDate = session.startDate
                local.endDate = session.endDate
                local.source = session.source
                local.updatedAt = session.updatedAt
                try store.updateFocusSession(local)
            }
        }
    }

    func delete(id: UUID) throws {
        try performWrite { try store.deleteFocusSession(id: id) }
    }

    /// Unclosed zero-duration rows are left behind when the process exits
    /// before the open segment is confirmed. They are not real focus time and
    /// would otherwise block the next resume, so clean them on launch.
    @discardableResult
    func recoverInterruptedSessions() throws -> Int {
        try performWrite {
            try store.removeInterruptedPomodoroSessions()
        }
    }

    // MARK: - FocusRecording

    @discardableResult
    func start(taskId: UUID?, listId: UUID?, taskTitle: String?, at date: Date) throws -> UUID {
        let groupId = UUID()
        let segment = LocalFocusSession(
            groupId: groupId,
            taskId: taskId,
            listId: listId,
            taskTitle: taskTitle,
            startDate: date,
            endDate: date,
            source: .pomodoro,
            createdAt: date,
            updatedAt: date
        )
        // The timer presents command errors so one failure does not open two alerts.
        try store.createFocusSession(segment)
        return groupId
    }

    func pause(sessionId: UUID, at date: Date) throws {
        try closeOpenSegment(groupId: sessionId, at: date)
    }

    func resume(sessionId: UUID, at date: Date, target: FocusRecordingTarget? = nil) throws {
        try store.mutate(changes: .focusSessions) {
            let existing = try store.focusSessions(groupId: sessionId)
            guard !existing.contains(where: { $0.endDate == $0.startDate }) else {
                throw FocusRecordingError.unsavedSegment
            }
            let previous = existing.last
            guard target != nil || previous != nil else { throw LocalStoreError.missingRecord }
            // Keep the running timer's starting target, including intentional nils.
            let identity = target ?? FocusRecordingTarget(
                taskId: previous?.taskId, listId: previous?.listId, taskTitle: previous?.taskTitle
            )
            let segment = LocalFocusSession(
                groupId: sessionId, taskId: identity.taskId, listId: identity.listId,
                taskTitle: identity.taskTitle, startDate: date, endDate: date,
                source: previous?.source ?? .pomodoro, createdAt: date, updatedAt: date
            )
            try store.createFocusSession(segment)
        }
    }

    func stop(sessionId: UUID, at date: Date) throws {
        try closeOpenSegment(groupId: sessionId, at: date)
    }

    @discardableResult
    func recordManual(
        taskId: UUID?,
        listId: UUID?,
        taskTitle: String?,
        from start: Date,
        to end: Date
    ) throws -> UUID {
        let groupId = UUID()
        let segment = LocalFocusSession(
            groupId: groupId,
            taskId: taskId,
            listId: listId,
            taskTitle: taskTitle,
            startDate: min(start, end),
            endDate: max(start, end),
            source: .manual,
            createdAt: max(start, end),
            updatedAt: max(start, end)
        )
        _ = try performWrite { try store.createFocusSession(segment) }
        return groupId
    }

    // MARK: - Segment helpers

    private func closeOpenSegment(groupId: UUID, at date: Date) throws {
        try store.mutate(changes: .focusSessions) {
            guard let open = try store.focusSessions(groupId: groupId)
                .last(where: { $0.endDate == $0.startDate }) else { throw LocalStoreError.missingRecord }
            let end = max(open.startDate, date)
            let elapsed = end.timeIntervalSince(open.startDate)
            let shouldKeep = open.source == .pomodoro
                ? FocusTimeAccounting.retainsNewPomodoroSegment(elapsed) : elapsed > 0
            // Only the zero-length open placeholder can be discarded here.
            // Earlier closed fragments and legacy history are never re-tested.
            if shouldKeep {
                var updated = open
                updated.endDate = end
                updated.updatedAt = date
                try store.updateFocusSession(updated)
            } else {
                try store.deleteFocusSession(id: open.id)
            }
        }
    }

    private func performWrite<T>(_ operation: () throws -> T) throws -> T {
        do { return try operation() }
        catch {
            reportWriteFailure(error)
            throw error
        }
    }

    private func reportWriteFailure(_ error: Error) {
        NSLog("Margin focus session write failed: %@", error.localizedDescription)
        writeErrorsSubject.onNext(error)
    }
}
