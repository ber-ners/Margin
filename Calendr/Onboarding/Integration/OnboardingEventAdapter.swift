//
//  OnboardingEventAdapter.swift
//  Calendr
//
//  Owner D — host wiring for interactive onboarding.
//  Translates the host's existing RxSwift observables (popover visibility, workspace
//  visibility, data saves, timers…) into the single `OnboardingEvent` stream the
//  coordinator consumes. Pure RxSwift: no AppKit, no singletons, fully testable.
//
//  Public macOS APIs only.
//

import Foundation
import RxSwift

/// Host observables the adapter listens to. Every stream is optional so the host can
/// wire only what it has today; anything omitted simply never produces an event.
struct OnboardingEventSources {

    var statusItemClick: Observable<Void> = .never()
    /// `false -> true` emits `.popoverOpened`.
    var popoverVisible: Observable<Bool> = .never()
    /// `false -> true` emits `.workspaceOpened`.
    var workspaceVisible: Observable<Bool> = .never()
    /// Any emission emits `.taskCreated(id.uuidString)`.
    var taskCreated: Observable<UUID> = .never()
    var blocksSaved: Observable<Void> = .never()
    var edgeDockRevealed: Observable<Void> = .never()
    var quickCaptureSaved: Observable<Void> = .never()
    /// `false -> true` emits `.pomodoroStarted`.
    var pomodoroRunning: Observable<Bool> = .never()
    /// `false -> true` emits `.timeAnalyticsOpened`.
    var analyticsVisible: Observable<Bool> = .never()
    /// Forwarded verbatim as `.windowClosed(target)`.
    var windowClosed: Observable<OnboardingTarget> = .never()

    init(
        statusItemClick: Observable<Void> = .never(),
        popoverVisible: Observable<Bool> = .never(),
        workspaceVisible: Observable<Bool> = .never(),
        taskCreated: Observable<UUID> = .never(),
        blocksSaved: Observable<Void> = .never(),
        edgeDockRevealed: Observable<Void> = .never(),
        quickCaptureSaved: Observable<Void> = .never(),
        pomodoroRunning: Observable<Bool> = .never(),
        analyticsVisible: Observable<Bool> = .never(),
        windowClosed: Observable<OnboardingTarget> = .never()
    ) {
        self.statusItemClick = statusItemClick
        self.popoverVisible = popoverVisible
        self.workspaceVisible = workspaceVisible
        self.taskCreated = taskCreated
        self.blocksSaved = blocksSaved
        self.edgeDockRevealed = edgeDockRevealed
        self.quickCaptureSaved = quickCaptureSaved
        self.pomodoroRunning = pomodoroRunning
        self.analyticsVisible = analyticsVisible
        self.windowClosed = windowClosed
    }
}

/// Fans the real host activity into `OnboardingEvent`s.
///
/// Boolean sources are deduplicated with `distinctUntilChanged()` and only emit on a
/// `false -> true` transition, so a repeated "already visible" snapshot never advances
/// a step twice. Subscribe once in `AppDelegate` (or `MainViewController`) when the
/// host is ready; keep the adapter alive for the lifetime of the app.
final class OnboardingEventAdapter {

    private let relay = PublishSubject<OnboardingEvent>()
    private let clock: () -> Date
    private let disposeBag = DisposeBag()

    /// Real business events for `OnboardingCoordinator.events`.
    var events: Observable<OnboardingEvent> { relay.asObservable() }

    init(sources: OnboardingEventSources, clock: @escaping () -> Date = Date.init) {
        self.clock = clock

        sources.statusItemClick
            .map { [clock] in OnboardingEvent(kind: .statusItemClicked, date: clock()) }
            .subscribe(onNext: { [relay] event in relay.onNext(event) })
            .disposed(by: disposeBag)

        sources.popoverVisible
            .distinctUntilChanged()
            .filter { $0 }
            .map { [clock] _ in OnboardingEvent(kind: .popoverOpened, date: clock()) }
            .subscribe(onNext: { [relay] event in relay.onNext(event) })
            .disposed(by: disposeBag)

        sources.workspaceVisible
            .distinctUntilChanged()
            .filter { $0 }
            .map { [clock] _ in OnboardingEvent(kind: .workspaceOpened, date: clock()) }
            .subscribe(onNext: { [relay] event in relay.onNext(event) })
            .disposed(by: disposeBag)

        sources.taskCreated
            .map { [clock] id in OnboardingEvent(kind: .taskCreated(id.uuidString), date: clock()) }
            .subscribe(onNext: { [relay] event in relay.onNext(event) })
            .disposed(by: disposeBag)

        sources.blocksSaved
            .map { [clock] in OnboardingEvent(kind: .timeBlockSaved, date: clock()) }
            .subscribe(onNext: { [relay] event in relay.onNext(event) })
            .disposed(by: disposeBag)

        sources.edgeDockRevealed
            .map { [clock] in OnboardingEvent(kind: .edgeDockRevealed, date: clock()) }
            .subscribe(onNext: { [relay] event in relay.onNext(event) })
            .disposed(by: disposeBag)

        sources.quickCaptureSaved
            .map { [clock] in OnboardingEvent(kind: .quickCaptureSaved, date: clock()) }
            .subscribe(onNext: { [relay] event in relay.onNext(event) })
            .disposed(by: disposeBag)

        sources.pomodoroRunning
            .distinctUntilChanged()
            .filter { $0 }
            .map { [clock] _ in OnboardingEvent(kind: .pomodoroStarted, date: clock()) }
            .subscribe(onNext: { [relay] event in relay.onNext(event) })
            .disposed(by: disposeBag)

        sources.analyticsVisible
            .distinctUntilChanged()
            .filter { $0 }
            .map { [clock] _ in OnboardingEvent(kind: .timeAnalyticsOpened, date: clock()) }
            .subscribe(onNext: { [relay] event in relay.onNext(event) })
            .disposed(by: disposeBag)

        sources.windowClosed
            .map { [clock] target in OnboardingEvent(kind: .windowClosed(target), date: clock()) }
            .subscribe(onNext: { [relay] event in relay.onNext(event) })
            .disposed(by: disposeBag)
    }
}
