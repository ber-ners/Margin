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
        document.translatesAutoresizingMaskIntoConstraints = false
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

    @Test("Guide page lays out inside a real window without exceptions")
    func windowLayoutDoesNotThrow() throws {
        let localizerURL = try #require(Bundle.main.url(forResource: "zh-Hans", withExtension: "lproj"))
        let localizer = try #require(Bundle(url: localizerURL))
        let scheduler = HistoricalScheduler(initialClock: Date(timeIntervalSince1970: 0))
        let controller = OnboardingSettingsViewController(
            onOpenWorkspaceGuide: {},
            isWorkspaceStarterRunning: .just(false),
            textScaling: .just(1),
            localize: { localizer.localizedString(forKey: $0, value: nil, table: nil) },
            stateScheduler: scheduler
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 560),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 578, height: 480))
        let document = OffscreenSettingsDocument(frame: scroll.bounds)
        document.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document
        window.contentView = scroll
        let page = controller.view
        scheduler.start()
        page.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(page)
        let docWidthLow = document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor)
        docWidthLow.priority = .defaultLow
        NSLayoutConstraint.activate([
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.widthAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.widthAnchor),
            docWidthLow,
            page.topAnchor.constraint(equalTo: document.topAnchor),
            page.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            page.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -12),
            page.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -16)
        ])
        window.orderFrontRegardless()
        window.layoutIfNeeded()
        window.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        window.close()
    }

    private func element(_ id: String, in view: NSView) -> NSView? {
        if view.accessibilityIdentifier() == id { return view }
        return view.subviews.lazy.compactMap { element(id, in: $0) }.first
    }

    private func button(_ id: String, in view: NSView) -> NSButton? {
        element(id, in: view) as? NSButton
    }
}
