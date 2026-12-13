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
    private let disposeBag = DisposeBag()
    private let sessionsSubject = BehaviorSubject<[FocusSession]>(value: [])

    init(store: LocalWorkspaceStore) {
        self.store = store
        bindSessions()
    }

    private func bindSessions() {
        store.focusSessions
            .map { $0.map(\.asFocusSession) }
            .distinctUntilChanged()
            .catch { error in
                NSLog("Margin focus session stream failed: %@", error.localizedDescription)
                return .just([])
            }
            .observe(on: MainScheduler.instance)
            .share(replay: 1)
            .subscribe(onNext: { [weak self] in self?.sessionsSubject.onNext($0) })
            .disposed(by: disposeBag)
    }

    // MARK: - FocusStoring

    var sessions: Observable<[FocusSession]> { sessionsSubject.asObservable() }

    func allSessions() throws -> [FocusSession] {
        try store.allFocusSessions().map(\.asFocusSession)
    }

    func sessions(from start: Date, to end: Date) throws -> [FocusSession] {
        try store.focusSessions(from: start, to: end).map(\.asFocusSession)
    }

    @discardableResult
    func create(_ session: FocusSession) throws -> FocusSession {
        let local = LocalFocusSession(
            id: session.id,
            groupId: session.id,
            taskId: session.taskId,
            listId: session.listId,
            taskTitle: session.taskTitle,
            startDate: session.startDate,
            endDate: session.endDate,
            source: session.source,
            createdAt: session.createdAt,
            updatedAt: session.updatedAt
        )
        return try store.createFocusSession(local).asFocusSession
    }

    func update(_ session: FocusSession) throws {
        try store.mutate {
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

    func delete(id: UUID) throws {
        try store.deleteFocusSession(id: id)
    }

    // MARK: - FocusRecording

    @discardableResult
    func start(taskId: UUID?, listId: UUID?, taskTitle: String?, at date: Date) -> UUID {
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
        do { try store.createFocusSession(segment) }
        catch { logWriteFailure(error) }
        return groupId
    }

    func pause(sessionId: UUID, at date: Date) {
        closeOpenSegment(groupId: sessionId, at: date)
    }

    func resume(sessionId: UUID, at date: Date) {
        guard let template = lastSegment(groupId: sessionId) else { return }
        let segment = LocalFocusSession(
            groupId: sessionId,
            taskId: template.taskId,
            listId: template.listId,
            taskTitle: template.taskTitle,
            startDate: date,
            endDate: date,
            source: template.source,
            createdAt: date,
            updatedAt: date
        )
        do {
            try store.mutate {
                let existing = try store.focusSessions(groupId: sessionId)
                guard existing.contains(where: { $0.id == template.id }),
                      !existing.contains(where: { $0.endDate == $0.startDate }) else { return }
                try store.createFocusSession(segment)
            }
        } catch { logWriteFailure(error) }
    }

    func stop(sessionId: UUID, at date: Date) {
        closeOpenSegment(groupId: sessionId, at: date)
    }

    @discardableResult
    func recordManual(
        taskId: UUID?,
        listId: UUID?,
        taskTitle: String?,
        from start: Date,
        to end: Date
    ) -> UUID {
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
        do { try store.createFocusSession(segment) }
        catch { logWriteFailure(error) }
        return groupId
    }

    // MARK: - Segment helpers

    private func segments(groupId: UUID) -> [LocalFocusSession] {
        do { return try store.focusSessions(groupId: groupId) }
        catch {
            logWriteFailure(error)
            return []
        }
    }

    private func closeOpenSegment(groupId: UUID, at date: Date) {
        do {
            try store.mutate {
                guard let open = try store.focusSessions(groupId: groupId)
                    .filter({ $0.endDate == $0.startDate })
                    .max(by: { $0.startDate < $1.startDate }) else { return }
                let end = max(open.startDate, date)
                if end > open.startDate {
                    var updated = open
                    updated.endDate = end
                    updated.updatedAt = date
                    try store.updateFocusSession(updated)
                } else {
                    try store.deleteFocusSession(id: open.id)
                }
            }
        } catch { logWriteFailure(error) }
    }

    private func lastSegment(groupId: UUID) -> LocalFocusSession? {
        segments(groupId: groupId).max { $0.startDate < $1.startDate }
    }

    private func logWriteFailure(_ error: Error) {
        NSLog("Margin focus session write failed: %@", error.localizedDescription)
    }
}
