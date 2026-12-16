//
//  OnboardingWiring.swift
//  Calendr
//
//  Host-side assembly for the interactive onboarding (Phase 6 integration).
//  Owns the coordinator, the target resolver and the overlay, and exposes small
//  host hooks the app calls when real UI appears or real data changes.
//
//  This file never creates, deletes or mutates user data, and never asks for
//  permissions. It only observes the host's existing RxSwift streams.
//

import AppKit
import RxSwift
import RxCocoa

/// Glue between Margin's real windows/controls and the onboarding coordinator.
@MainActor
final class OnboardingWiring {

    let views = OnboardingTargetViews()
    let locator: OnboardingTargetResolver
    let overlay: OnboardingOverlayController
    let coordinator: OnboardingCoordinator

    private let store: OnboardingStore
    private let notificationCenter: NotificationCenter
    private let disposeBag = DisposeBag()
    private let workspaceStarterRunning = BehaviorSubject(value: false)
    private var workspaceStarter = OnboardingWorkspaceStarter()
    private var focusGuidePresentation: UUID?

    var showWorkspaceStarter: ((OnboardingWorkspaceStarter.Step) -> Void)?
    var renderWorkspaceStarter: ((OnboardingWorkspaceStarter.Step?) -> Void)?
    var openWorkspaceGuideTarget: ((OnboardingTarget) -> Void)?
    var openQuickCaptureGuideTarget: (() -> Void)?
    var openPomodoroGuideTarget: ((@escaping () -> Void) -> Bool)?
    var closePomodoroGuideTarget: (() -> Void)?
    var pomodoroGuideHasSession: (() -> Bool)?
    var workspaceStarterTaskExists: ((UUID) -> Bool)?
    var workspaceStarterBlockExists: ((UUID) -> Bool)?
    var workspaceStarterCanContinue: Bool { workspaceStarter.nextRecordedStep != nil }

    /// Real business events, collected from host hooks and forwarded to the coordinator.
    private let events = PublishSubject<OnboardingEvent>()

    init(
        store: OnboardingStore = UserDefaultsOnboardingStore(),
        notificationCenter: NotificationCenter = .default,
        scheduler: SchedulerType = MainScheduler.instance
    ) {
        self.store = store
        self.notificationCenter = notificationCenter
        self.locator = OnboardingTargetResolver(views: views)
        self.overlay = OnboardingOverlayController()
        self.coordinator = OnboardingCoordinator(
            store: store,
            locator: locator,
            overlay: overlay,
            clock: { Date() },
            scheduler: scheduler
        )

        // Card buttons drive the same commands as the keyboard shortcuts.
        overlay.setActionHandler { [weak self] action in
            guard let self else { return }
            switch action {
            case .skip: self.coordinator.skip()
            case .back: self.coordinator.back()
            case .next: self.events.onNext(OnboardingEvent(kind: .userAdvanced))
            }
        }

        events.bind(to: coordinator.events).disposed(by: disposeBag)

        // The overlay needs to know when the highlighted window closes so the
        // coordinator can pause and recover.
        notificationCenter.rx.notification(NSWindow.willCloseNotification)
            .compactMap { $0.object as? NSWindow }
            .subscribe(onNext: { [weak self] window in
                self?.windowDidClose(window)
            })
            .disposed(by: disposeBag)
    }

    // MARK: - Host hooks (called from MainViewController)

    /// The menu bar status button that opens the Margin popover.
    func setStatusItemButton(_ button: NSButton?) {
        views.statusItemButton = button
    }

    /// The popover content view that is currently on screen.
    func popoverDidShow(_ view: NSView) {
        views.popoverView = view
        emit(.popoverOpened)
    }

    func popoverDidHide() {
        let wasShown = views.popoverView != nil
        views.popoverView = nil
        if wasShown {
            emit(.windowClosed(.popover))
        }
    }

    /// The real Workspace window.
    func setWorkspaceWindow(_ window: NSWindow?) {
        views.workspaceWindow = window
    }

    func workspaceDidShow() {
        emit(.workspaceOpened)
        workspaceStarterTargetsDidChange()
    }

    func workspaceDidHide() {
        // Closing or minimizing the window pauses guidance for this app
        // session. Only the user's explicit Exit discards the walkthrough.
        releaseWorkspaceFocusPresentation()
    }

    func workspaceStarterTargetsDidChange() {
        if reconcileTargets() { publishWorkspaceStarter() }
    }

    private func reconcileTargets() -> Bool {
        workspaceStarter.recoverUnavailableTarget(
            taskExists: { workspaceStarterTaskExists?($0) ?? true },
            blockExists: { workspaceStarterBlockExists?($0) ?? true }
        )
    }

    /// The task capture field inside the Workspace.
    func setTaskInputView(_ view: NSView?) {
        views.taskInputView = view
    }

    /// The timeline canvas where blocks are dropped.
    func setTimelineView(_ view: NSView?) {
        views.timelineView = view
    }

    /// A real task saved by the Workspace capture field (e.g. Return).
    func taskWasCreated(_ task: WorkspaceTaskItem) {
        if workspaceStarter.didCapture(id: task.id, title: task.title) {
            publishWorkspaceStarter()
        }
        emit(.taskCreated(task.id.uuidString))
    }

    /// Workspace reports real successful writes, not merely gestures or totals.
    func timeBlocksWereSaved(_ blocks: [WorkspaceTimeBlockItem]) {
        guard !blocks.isEmpty else { return }
        if workspaceStarter.didSchedule(blocks) { publishWorkspaceStarter() }
        emit(.timeBlockSaved)
    }

    func timeBlockDurationDidChange(_ blockID: UUID) {
        if workspaceStarter.didResize(blockID: blockID) { publishWorkspaceStarter() }
    }

    /// The Edge Dock rail became visible.
    func edgeDockDidReveal(_ view: NSView?) {
        if let view { views.edgeDockView = view }
        emit(.edgeDockRevealed)
    }

    /// Registers the Edge Dock rail view without emitting a reveal event.
    func setEdgeDockView(_ view: NSView?) {
        views.edgeDockView = view
    }

    /// Quick Capture panel is on screen.
    func setQuickCaptureView(_ view: NSView?) {
        let didHide = views.quickCaptureView != nil && view == nil
        views.quickCaptureView = view
        if didHide { emit(.windowClosed(.quickCapture)) }
    }

    func setPomodoroView(_ view: NSView?) {
        let didHide = views.pomodoroView != nil && view == nil
        views.pomodoroView = view
        if didHide { emit(.windowClosed(.pomodoro)) }
    }

    func setTimeAnalyticsView(_ view: NSView?) {
        let didHide = views.timeAnalyticsView != nil && view == nil
        views.timeAnalyticsView = view
        if didHide { emit(.windowClosed(.timeAnalytics)) }
    }

    func pomodoroDidStart() {
        emit(.pomodoroStarted)
        // An unrelated start only changes the guidance message, never progress.
        if workspaceStarter.step == .focus { publishWorkspaceStarter() }
    }

    @discardableResult
    func openFocusForWorkspaceGuide() -> Bool {
        guard workspaceStarter.step == .focus, !workspaceStarterCanContinue,
              let openPomodoroGuideTarget else { return false }
        let presentation = UUID()
        focusGuidePresentation = presentation
        let opened = openPomodoroGuideTarget { [weak self] in
            guard let self, focusGuidePresentation == presentation,
                  workspaceStarter.didStartFocusFromControl() else { return }
            publishWorkspaceStarter()
        }
        if !opened, focusGuidePresentation == presentation { focusGuidePresentation = nil }
        return opened
    }

    func quickCaptureDidSave() {
        emit(.quickCaptureSaved)
    }

    func timeAnalyticsDidOpen() {
        emit(.timeAnalyticsOpened)
        if workspaceStarter.didOpenStatistics() {
            store.markCompleted()
            publishWorkspaceStarter()
        }
    }

    /// User clicked the menu bar icon.
    func statusItemWasClicked() {
        emit(.statusItemClicked)
    }

    // MARK: - Flow control

    /// Show the live Workspace starter or a single feature from Settings.
    func start(_ flow: OnboardingFlow) {
        if flow.id == OnboardingFlow.full.id {
            guard let showWorkspaceStarter else { return }
            if workspaceStarter.begin() {
                coordinator.stop()
                publishWorkspaceStarter()
            }
            // A Settings re-entry resumes the current step; it does not start
            // another run or replace the ID of a task already captured.
            if let step = workspaceStarter.step { showWorkspaceStarter(step) }
            return
        }
        guard let step = flow.steps.first, locator.view(for: step.target) == nil else {
            coordinator.start(flow)
            return
        }
        // Starting invisibly and polling would leave Settings looking like
        // nothing happened. Offer a path to the control before starting.
        coordinator.stop()
        offerToOpen(flow, for: step, canOpen: opener(for: step.target) != nil)
    }

    private func opener(for target: OnboardingTarget) -> (() -> Void)? {
        switch target {
        case .workspaceWindow, .taskInput, .timeline, .timeAnalytics:
            return openWorkspaceGuideTarget.map { open in { open(target) } }
        case .quickCapture:
            return openQuickCaptureGuideTarget
        default:
            return nil
        }
    }

    private func offerToOpen(_ flow: OnboardingFlow, for step: OnboardingStep, canOpen: Bool) {
        let alert = NSAlert()
        alert.messageText = OnboardingL10n.string(
            canOpen ? "onboarding.guide.open_title" : "onboarding.guide.unavailable"
        )
        alert.informativeText = OnboardingL10n.string(step.messageKey)
        if canOpen { alert.addButton(withTitle: OnboardingL10n.string("onboarding.guide.open")) }
        alert.addButton(withTitle: OnboardingL10n.string("onboarding.action.skip"))
        let handle: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self, canOpen, response == .alertFirstButtonReturn,
                  let open = self.opener(for: step.target) else { return }
            open()
            self.startWhenVisible(flow, for: step, checksRemaining: 5)
        }
        if let window = NSApp.keyWindow {
            alert.beginSheetModal(for: window, completionHandler: handle)
        } else {
            handle(alert.runModal())
        }
    }

    private func startWhenVisible(_ flow: OnboardingFlow, for step: OnboardingStep, checksRemaining: Int) {
        if locator.view(for: step.target) != nil {
            coordinator.start(flow)
        } else if checksRemaining > 0 {
            // Give AppKit's window/analytics transition time to lay out. This
            // check is bounded and always ends with visible feedback.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                self?.startWhenVisible(flow, for: step, checksRemaining: checksRemaining - 1)
            }
        } else {
            offerToOpen(flow, for: step, canOpen: false)
        }
    }

    func goBackInWorkspaceStarter() {
        guard workspaceStarter.goBack() else { return }
        _ = reconcileTargets()
        publishWorkspaceStarter()
        if let step = workspaceStarter.step { showWorkspaceStarter?(step) }
    }

    func continueWorkspaceStarterReview() {
        if !reconcileTargets() {
            guard workspaceStarter.continueReview() else { return }
        }
        publishWorkspaceStarter()
        if let step = workspaceStarter.step { showWorkspaceStarter?(step) }
    }

    func skipWorkspaceStarter() {
        guard workspaceStarter.stop() else { return }
        store.postponed = true
        publishWorkspaceStarter()
    }

    private func publishWorkspaceStarter() {
        if workspaceStarter.step != .focus { releaseWorkspaceFocusPresentation() }
        renderWorkspaceStarter?(workspaceStarter.step)
        workspaceStarterRunning.onNext(workspaceStarter.step != nil)
    }

    private func releaseWorkspaceFocusPresentation() {
        guard focusGuidePresentation != nil else { return }
        focusGuidePresentation = nil
        closePomodoroGuideTarget?()
    }

    /// Nothing opens for an existing store on application launch.
    func inviteIfFirstLaunch(isUITesting: Bool, isTesting: Bool, isPreview: Bool, isFreshWorkspace: Bool) {
        guard OnboardingFirstLaunch.shouldInvite(
            store: store,
            isUITesting: isUITesting,
            isTesting: isTesting,
            isPreview: isPreview,
            isFreshWorkspace: isFreshWorkspace
        ) else { return }
        start(OnboardingFirstLaunch.inviteFlow())
    }

    var isWorkspaceStarterRunning: Observable<Bool> { workspaceStarterRunning.asObservable() }

    var isRunning: Observable<Bool> {
        Observable.combineLatest(coordinator.isRunning, isWorkspaceStarterRunning) { $0 || $1 }
    }

    // MARK: - Events

    private func emit(_ kind: OnboardingEvent.Kind) {
        events.onNext(OnboardingEvent(kind: kind))
    }

    private func windowDidClose(_ window: NSWindow) {
        guard let target = target(for: window) else { return }
        events.onNext(OnboardingEvent(kind: .windowClosed(target)))
    }

    private func target(for window: NSWindow) -> OnboardingTarget? {
        if window === views.workspaceWindow { return .workspaceWindow }
        if let popover = views.popoverView, popover.window === window { return .popover }
        if let quickCapture = views.quickCaptureView, quickCapture.window === window { return .quickCapture }
        if let dock = views.edgeDockView, dock.window === window { return .edgeDock }
        return nil
    }
}
