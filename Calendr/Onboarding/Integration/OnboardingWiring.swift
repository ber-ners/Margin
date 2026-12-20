//
//  OnboardingWiring.swift
//  Calendr
//
//  Single host-side entry point for Margin's real-action Workspace onboarding.
//  Never creates, deletes or mutates user data, never asks for permissions, and
//  never starts a timer automatically.
//

import AppKit
import RxSwift

@MainActor
final class OnboardingWiring {

    private let store: OnboardingStore
    private let workspaceStarterRunning = BehaviorSubject(value: false)
    private var workspaceStarter = OnboardingWorkspaceStarter()
    private var focusGuidePresentation: UUID?

    var showWorkspaceStarter: ((OnboardingWorkspaceStarter.Step) -> Void)?
    var renderWorkspaceStarter: ((OnboardingWorkspaceStarter.Step?) -> Void)?
    var openPomodoroGuideTarget: ((@escaping () -> Void) -> Bool)?
    var closePomodoroGuideTarget: (() -> Void)?
    var pomodoroGuideHasSession: (() -> Bool)?
    var workspaceStarterTaskExists: ((UUID) -> Bool)?
    var workspaceStarterBlockExists: ((UUID) -> Bool)?

    var workspaceStarterCanContinue: Bool { workspaceStarter.nextRecordedStep != nil }
    var isWorkspaceStarterRunning: Observable<Bool> { workspaceStarterRunning.asObservable() }
    var isRunning: Observable<Bool> { isWorkspaceStarterRunning }

    init(store: OnboardingStore = UserDefaultsOnboardingStore()) {
        self.store = store
    }

    // MARK: - Host hooks

    func workspaceDidShow() {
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

    func taskWasCreated(_ task: WorkspaceTaskItem) {
        if workspaceStarter.didCapture(id: task.id, title: task.title) {
            publishWorkspaceStarter()
        }
    }

    func timeBlocksWereSaved(_ blocks: [WorkspaceTimeBlockItem]) {
        guard !blocks.isEmpty else { return }
        if workspaceStarter.didSchedule(blocks) { publishWorkspaceStarter() }
    }

    func timeBlockDurationDidChange(_ blockID: UUID) {
        if workspaceStarter.didResize(blockID: blockID) { publishWorkspaceStarter() }
    }

    func pomodoroDidStart() {
        // An unrelated start only refreshes the guidance copy, never progress.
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

    func timeAnalyticsDidOpen() {
        if workspaceStarter.didOpenStatistics() {
            store.markCompleted()
            publishWorkspaceStarter()
        }
    }

    // MARK: - Navigation

    func start() {
        guard let showWorkspaceStarter else { return }
        _ = workspaceStarter.begin()
        publishWorkspaceStarter()
        // A Settings re-entry resumes the current step; it never resets or
        // replaces the ID of a task already captured.
        if let step = workspaceStarter.step { showWorkspaceStarter(step) }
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

    /// Nothing opens for an existing store on application launch.
    func inviteIfFirstLaunch(isUITesting: Bool, isTesting: Bool, isPreview: Bool, isFreshWorkspace: Bool) {
        guard OnboardingFirstLaunch.shouldInvite(
            store: store,
            isUITesting: isUITesting,
            isTesting: isTesting,
            isPreview: isPreview,
            isFreshWorkspace: isFreshWorkspace
        ) else { return }
        start()
    }

    // MARK: - Helpers

    private func reconcileTargets() -> Bool {
        workspaceStarter.recoverUnavailableTarget(
            taskExists: { workspaceStarterTaskExists?($0) ?? true },
            blockExists: { workspaceStarterBlockExists?($0) ?? true }
        )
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
}
