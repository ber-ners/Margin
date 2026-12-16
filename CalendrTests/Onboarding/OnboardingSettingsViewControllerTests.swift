//
//  OnboardingSettingsViewControllerTests.swift
//  Calendr
//
//  Owner D — tests for the first-launch decision table and the pure host-wiring
//  helpers (target key mapping, event adapter stream mapping, target resolver).
//

import AppKit
import Foundation
import Testing
import RxSwift
@testable import Calendr

@Suite("Onboarding first launch")
struct OnboardingFirstLaunchTests {

    @Test("No invite while running tests, UI tests or previews")
    func noInviteInNonInteractiveEnvironments() {
        let store = InMemoryOnboardingStore()
        #expect(!OnboardingFirstLaunch.shouldInvite(store: store, isUITesting: true, isTesting: false, isPreview: false))
        #expect(!OnboardingFirstLaunch.shouldInvite(store: store, isUITesting: false, isTesting: true, isPreview: false))
        #expect(!OnboardingFirstLaunch.shouldInvite(store: store, isUITesting: false, isTesting: false, isPreview: true))
    }

    @Test("Invites a fresh user")
    func invitesFreshUser() {
        let store = InMemoryOnboardingStore()
        #expect(OnboardingFirstLaunch.shouldInvite(store: store, isUITesting: false, isTesting: false, isPreview: false))
    }

    @Test("Does not invite an existing workspace even without guide flags")
    func noInviteInAnExistingWorkspace() {
        let store = InMemoryOnboardingStore()
        #expect(!OnboardingFirstLaunch.shouldInvite(
            store: store, isUITesting: false, isTesting: false, isPreview: false, isFreshWorkspace: false
        ))
    }

    @Test("Does not invite after the user finished the full guide")
    func noInviteWhenCompleted() {
        let store = InMemoryOnboardingStore(completed: true)
        #expect(!OnboardingFirstLaunch.shouldInvite(store: store, isUITesting: false, isTesting: false, isPreview: false))
    }

    @Test("Does not invite after the user postponed the guide")
    func noInviteWhenPostponed() {
        let store = InMemoryOnboardingStore(postponed: true)
        #expect(!OnboardingFirstLaunch.shouldInvite(store: store, isUITesting: false, isTesting: false, isPreview: false))
    }

    @Test("Does not invite once completed, even if postponed was cleared")
    func noInviteWhenCompletedAndNotPostponed() {
        let store = InMemoryOnboardingStore(completed: true, postponed: false)
        #expect(!OnboardingFirstLaunch.shouldInvite(store: store, isUITesting: false, isTesting: false, isPreview: false))
    }

    @Test("Starts the full guide from the invite")
    func inviteFlowIsFull() {
        #expect(OnboardingFirstLaunch.inviteFlow().id == OnboardingFlow.full.id)
        #expect(OnboardingFlow.invite == OnboardingFlow.full)
    }
}

@MainActor
@Suite("Onboarding settings navigation")
struct OnboardingSettingsNavigationTests {

    @Test("Settings shows all five steps and recording entry points unconditionally")
    func opensCompleteGuideAndResume() throws {
        var workspaceOpens = 0
        let scheduler = HistoricalScheduler(initialClock: Date(timeIntervalSince1970: 0))
        let active = BehaviorSubject(value: false)
        let controller = OnboardingSettingsViewController(
            onOpenWorkspaceGuide: { workspaceOpens += 1 },
            isWorkspaceStarterRunning: active, textScaling: .just(1), stateScheduler: scheduler
        )
        let root = controller.view
        scheduler.start()
        let guide = try #require(button("settings.onboarding.workspaceStarter", in: root))

        for key in [
            "onboarding.guide.capture", "onboarding.guide.schedule", "onboarding.guide.adjust",
            "onboarding.guide.focus", "onboarding.guide.statistics",
            "onboarding.guide.entry.workspace", "onboarding.guide.entry.edge",
            "onboarding.guide.entry.quick", "onboarding.guide.entry.menubar"
        ] {
            let copy = try #require(element(key + ".detail", in: root) as? NSTextField)
            #expect(!copy.isHiddenOrHasHiddenAncestor)
            #expect(!copy.stringValue.isEmpty && copy.stringValue != key + ".detail")
        }
        #expect(button("settings.onboarding.features", in: root) == nil)
        #expect(guide.isEnabled)
        #expect(guide.title == OnboardingL10n.string("onboarding.starter.open"))
        guide.performClick(nil)
        active.onNext(true)
        // Drain only this controller's Rx work before checking its actual button.
        scheduler.start()
        #expect(guide.isEnabled)
        #expect(guide.title == OnboardingL10n.string("onboarding.starter.continue"))
        guide.performClick(nil)
        #expect(workspaceOpens == 2)
    }

    @Test("The enabled Continue button receives a native hit and invokes the Workspace handoff")
    func activeButtonHitDispatchesWorkspaceHandoff() throws {
        var workspaceOpens = 0
        let scheduler = HistoricalScheduler(initialClock: Date(timeIntervalSince1970: 0))
        let controller = OnboardingSettingsViewController(
            onOpenWorkspaceGuide: { workspaceOpens += 1 },
            isWorkspaceStarterRunning: .just(true), textScaling: .just(1), stateScheduler: scheduler
        )
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 550, height: 480))
        let scroll = NSScrollView(frame: host.bounds)
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        host.addSubview(scroll)
        let document = OffscreenSettingsDocument(frame: scroll.bounds)
        scroll.documentView = document
        let page = controller.view
        scheduler.start()
        page.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(page)
        NSLayoutConstraint.activate([
            page.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            page.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -12),
            page.topAnchor.constraint(equalTo: document.topAnchor)
        ])
        let primary = try #require(button("settings.onboarding.workspaceStarter", in: page))
        host.layoutSubtreeIfNeeded()
        controller.viewDidLayout()
        host.layoutSubtreeIfNeeded()
        let click = primary.convert(NSPoint(x: primary.bounds.midX, y: primary.bounds.midY), to: host)
        let hit = try #require(host.hitTest(click))
        #expect(hit === primary || hit.isDescendant(of: primary))
        #expect(primary.isEnabled && primary.keyEquivalent == "\r")
        #expect(primary.title == OnboardingL10n.string("onboarding.starter.continue"))
        primary.performClick(nil)
        #expect(workspaceOpens == 1)
    }

    private final class OffscreenSettingsDocument: NSView {
        override var isFlipped: Bool { true }
    }

    enum CardSize: CaseIterable {
        case regular, narrow, regularLargeText, narrowLargeText

        var width: CGFloat { self == .narrow || self == .narrowLargeText ? 422 : 550 }
        var textScale: Double { self == .regularLargeText || self == .narrowLargeText ? 1.5 : 1 }
    }

    @Test("Guide card wraps and aligns at real settings widths in English and Chinese",
          arguments: ["en", "zh-Hans"], CardSize.allCases)
    func cardLayout(locale: String, card: CardSize) throws {
        let localizerURL = try #require(Bundle.main.url(forResource: locale, withExtension: "lproj"))
        let localizer = try #require(Bundle(url: localizerURL))
        let scheduler = HistoricalScheduler(initialClock: Date(timeIntervalSince1970: 0))
        let active = BehaviorSubject(value: false)
        let controller = OnboardingSettingsViewController(
            onOpenWorkspaceGuide: {}, isWorkspaceStarterRunning: active,
            textScaling: .just(card.textScale),
            localize: { localizer.localizedString(forKey: $0, value: nil, table: nil) },
            stateScheduler: scheduler
        )

        let root = controller.view
        scheduler.start()
        root.translatesAutoresizingMaskIntoConstraints = false
        let host = NSView(frame: NSRect(x: 0, y: 0, width: card.width, height: 330))
        host.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            root.topAnchor.constraint(equalTo: host.topAnchor)
        ])
        let title = try #require(element("settings.onboarding.title", in: root) as? NSTextField)
        let subtitle = try #require(element("settings.onboarding.subtitle", in: root) as? NSTextField)
        let action = try #require(button("settings.onboarding.workspaceStarter", in: root))

        for ongoing in [false, true] {
            active.onNext(ongoing)
            scheduler.start()
            host.layoutSubtreeIfNeeded()
            // Run the wrapping pass even though this hierarchy is deliberately
            // not in a shown NSWindow, then check the actual Auto Layout frames.
            controller.viewDidLayout()
            host.layoutSubtreeIfNeeded()
            let titleFrame = title.convert(title.bounds, to: root)
            let textFrame = subtitle.convert(subtitle.bounds, to: root)
            let actionFrame = action.convert(action.bounds, to: root)
            let font = try #require(subtitle.font)
            let cell = try #require(subtitle.cell)
            let actualCopyHeight = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: textFrame.width, height: 1_000)).height
            let textLineHeight = ceil(font.ascender - font.descender + font.leading)

            #expect(titleFrame.width >= card.width - 33)
            #expect(textFrame.width >= card.width - 33)
            // The native rounded bezel's frame has a 2 pt alignment inset.
            #expect(abs(actionFrame.minX - textFrame.minX) <= 3)
            #expect(titleFrame.minY >= textFrame.maxY + 3)
            #expect(textFrame.minY >= actionFrame.maxY + 9)
            #expect(textFrame.height + 1 >= actualCopyHeight)
            #expect(textFrame.height <= 2 * textLineHeight + 8)
            #expect(actionFrame.width + 1 >= action.intrinsicContentSize.width)
            #expect(actionFrame.height >= 27)
            #expect(action.isEnabled && action.bezelColor != nil)
            let actionKey = ongoing ? "onboarding.starter.continue" : "onboarding.starter.open"
            #expect(action.title == localizer.localizedString(forKey: actionKey, value: nil, table: nil))
        }
    }

    private func element(_ id: String, in view: NSView) -> NSView? {
        if view.accessibilityIdentifier() == id { return view }
        return view.subviews.lazy.compactMap { element(id, in: $0) }.first
    }

    private func button(_ id: String, in view: NSView) -> NSButton? {
        element(id, in: view) as? NSButton
    }
}

@Suite("Onboarding settings keys")
struct OnboardingTargetSettingsKeyTests {

    @Test("Every target has a unique settings key segment matching the string keys")
    func targetKeys() {
        let keys = OnboardingTarget.allCases.map(\.settingsKey)
        #expect(Set(keys).count == OnboardingTarget.allCases.count)
        #expect(keys.allSatisfy { !$0.isEmpty && !$0.contains(".") })
        #expect(OnboardingTarget.statusItem.settingsKey == "status_item")
        #expect(OnboardingTarget.workspaceWindow.settingsKey == "workspace_window")
        #expect(OnboardingTarget.timeAnalytics.settingsKey == "time_analytics")
    }

    @Test("Every target resolves its settings strings")
    func localizedStringsExist() {
        for target in OnboardingTarget.allCases {
            let title = OnboardingL10n.string("onboarding.settings.\(target.settingsKey).title")
            let message = OnboardingL10n.string("onboarding.settings.\(target.settingsKey).message")
            #expect(!title.isEmpty && title != "onboarding.settings.\(target.settingsKey).title")
            #expect(!message.isEmpty && message != "onboarding.settings.\(target.settingsKey).message")
        }
    }
}

@Suite("Onboarding event adapter")
struct OnboardingEventAdapterTests {

    @Test("Boolean sources only emit on a false -> true transition")
    func booleanDeduplication() {
        let popover = BehaviorSubject<Bool>(value: true)
        let workspace = BehaviorSubject<Bool>(value: false)
        let analytics = BehaviorSubject<Bool>(value: false)

        let adapter = OnboardingEventAdapter(
            sources: OnboardingEventSources(
                popoverVisible: popover,
                workspaceVisible: workspace,
                analyticsVisible: analytics
            ),
            clock: { Date(timeIntervalSince1970: 0) }
        )

        var kinds: [OnboardingEvent.Kind] = []
        let disposable = adapter.events.subscribe(onNext: { kinds.append($0.kind) })

        popover.onNext(true)          // already visible -> ignored
        popover.onNext(false)
        popover.onNext(true)          // false -> true -> popoverOpened
        popover.onNext(true)          // repeated -> ignored
        workspace.onNext(false)
        workspace.onNext(true)        // -> workspaceOpened
        analytics.onNext(true)        // -> timeAnalyticsOpened
        analytics.onNext(true)        // ignored

        disposable.dispose()

        #expect(kinds == [.popoverOpened, .workspaceOpened, .timeAnalyticsOpened])
    }

    @Test("One-shot sources map to their event kinds")
    func oneShotMapping() {
        let statusClick = PublishSubject<Void>()
        let taskCreated = PublishSubject<UUID>()
        let blocksSaved = PublishSubject<Void>()
        let edgeDock = PublishSubject<Void>()
        let quickCapture = PublishSubject<Void>()
        let windowClosed = PublishSubject<OnboardingTarget>()

        let adapter = OnboardingEventAdapter(
            sources: OnboardingEventSources(
                statusItemClick: statusClick,
                taskCreated: taskCreated,
                blocksSaved: blocksSaved,
                edgeDockRevealed: edgeDock,
                quickCaptureSaved: quickCapture,
                windowClosed: windowClosed
            ),
            clock: { Date(timeIntervalSince1970: 0) }
        )

        var kinds: [OnboardingEvent.Kind] = []
        let disposable = adapter.events.subscribe(onNext: { kinds.append($0.kind) })

        let id = UUID()
        statusClick.onNext(())
        taskCreated.onNext(id)
        blocksSaved.onNext(())
        edgeDock.onNext(())
        quickCapture.onNext(())
        windowClosed.onNext(.popover)

        disposable.dispose()

        #expect(kinds == [
            .statusItemClicked,
            .taskCreated(id.uuidString),
            .timeBlockSaved,
            .edgeDockRevealed,
            .quickCaptureSaved,
            .windowClosed(.popover),
        ])
    }

    @Test("Pomodoro only emits when it starts running")
    func pomodoroStarts() {
        let running = PublishSubject<Bool>()
        let adapter = OnboardingEventAdapter(
            sources: OnboardingEventSources(pomodoroRunning: running),
            clock: { Date(timeIntervalSince1970: 0) }
        )

        var kinds: [OnboardingEvent.Kind] = []
        let disposable = adapter.events.subscribe(onNext: { kinds.append($0.kind) })

        running.onNext(false)
        running.onNext(true)
        running.onNext(true)
        running.onNext(false)

        disposable.dispose()

        #expect(kinds == [.pomodoroStarted])
    }
}

@Suite("Onboarding target resolver")
@MainActor
struct OnboardingTargetResolverTests {

    private func makeWindow(contentView: NSView) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 200),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = contentView
        window.orderFrontRegardless()
        return window
    }

    @Test("Absent targets resolve to nil")
    func absentTargetsAreNil() {
        let resolver = OnboardingTargetResolver(views: OnboardingTargetViews())
        for target in OnboardingTarget.allCases {
            #expect(resolver.view(for: target) == nil)
        }
    }

    @Test("A visible, laid-out view resolves and an invisible window does not")
    func visibleViewResolves() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        let content = NSView(frame: NSRect(x: 20, y: 20, width: 100, height: 100))
        container.addSubview(content)
        let window = makeWindow(contentView: container)
        defer { window.close() }

        let views = OnboardingTargetViews()
        views.workspaceWindow = window
        views.statusItemButton = NSButton(frame: NSRect(x: 0, y: 0, width: 40, height: 40))
        let resolver = OnboardingTargetResolver(views: views)

        // A status item button that is not in a window yet must be nil.
        #expect(resolver.view(for: .statusItem) == nil)

        // A visible workspace window resolves to its content view.
        #expect(resolver.view(for: .workspaceWindow) === window.contentView)
    }

    @Test("An invisible window does not resolve")
    func invisibleWindowIsNil() {
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 200),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = content
        // Never ordered on screen.
        let views = OnboardingTargetViews()
        views.workspaceWindow = window
        let resolver = OnboardingTargetResolver(views: views)
        #expect(resolver.view(for: .workspaceWindow) == nil)
    }
}
