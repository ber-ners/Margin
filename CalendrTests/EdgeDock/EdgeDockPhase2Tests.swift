import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import Calendr

@MainActor
struct EdgeDockPhase2Tests {
    @Test func springRedirectKeepsPositionAndVelocityThenSettles() {
        let start = EdgeDockSpring.Frame(y: 200, height: 280, tailY: 110)
        let firstTarget = EdgeDockSpring.Frame(y: 350, height: 190, tailY: 65)
        let spring = EdgeDockSpring(from: start, target: firstTarget, initialVelocity: .init())
        let middle = spring.sample(elapsed: 0.12)
        #expect(middle.frame.y > start.y && middle.frame.y < firstTarget.y)
        #expect(middle.velocity.y > 0)
        #expect(middle.velocity.height < 0)
        #expect(middle.velocity.tailY < 0)

        let reverse = EdgeDockSpring(from: middle.frame, target: start, initialVelocity: middle.velocity)
        let redirected = reverse.sample(elapsed: 0)
        #expect(redirected.frame == middle.frame)
        #expect(abs(redirected.velocity.y - middle.velocity.y) < 0.000_001)
        #expect(abs(redirected.velocity.height - middle.velocity.height) < 0.000_001)
        #expect(abs(redirected.velocity.tailY - middle.velocity.tailY) < 0.000_001)
        #expect(reverse.sample(elapsed: 0.001).frame.y > middle.frame.y)

        #expect(!reverse.sample(elapsed: 0.649).settled)
        let settled = reverse.sample(elapsed: 0.65)
        #expect(settled.settled)
        #expect(settled.frame == start)
        #expect(settled.velocity == .init())
        #expect(reverse.sample(elapsed: 0, reduceMotion: true).frame == start)
    }

    @Test func hoverIntentCancelsPendingOpenWhenMovingOffACellOrDragging() {
        var intent = HoverIntent()
        let cell = EdgeDockState.Input(inRail: true, cellIndex: 1)
        let corridor = EdgeDockState.Input(inCorridor: true)
        #expect(intent.reveal() == [.reveal])
        #expect(intent.update(cell, now: 0) == [])
        #expect(intent.nextDeadline(for: cell) == 0.07)
        #expect(intent.update(.init(inRail: true), now: 0.03) == [])
        #expect(intent.nextDeadline(for: .init(inRail: true)) == nil)
        #expect(intent.update(cell, now: 0.05) == [])
        #expect(intent.update(.init(dragging: true, inRail: true, cellIndex: 1), now: 0.1) == [])
        #expect(intent.update(cell, now: 0.12) == [])
        #expect(intent.update(cell, now: 0.19) == [.bubble(1)])
        #expect(intent.update(.init(inRail: true, cellIndex: 2), now: 0.191) == [.bubble(2)])
        #expect(intent.update(corridor, now: 1) == [])
        #expect(intent.nextDeadline(for: corridor) == nil)
        #expect(intent.retract() == [.bubble(nil), .retract])
        #expect(intent.nextDeadline(for: .init()) == nil)
    }

    @Test func fullScreenHeuristicRequiresNormalWindowFromAnotherProcessAndHiddenSystemUI() {
        let frame = CGRect(x: -1440, y: -200, width: 1440, height: 900)
        let fits = frame.insetBy(dx: 1, dy: 1)
        let eligible = FullScreenMonitor.Window(bounds: fits, layer: 0, ownerPID: 123)
        let own = FullScreenMonitor.Window(bounds: frame, layer: 0, ownerPID: 456)
        let overlay = FullScreenMonitor.Window(bounds: frame, layer: 3, ownerPID: 123)
        let narrow = FullScreenMonitor.Window(bounds: frame.insetBy(dx: 2, dy: 0), layer: 0, ownerPID: 123)
        let otherDisplay = FullScreenMonitor.Window(bounds: frame.offsetBy(dx: frame.width, dy: 0), layer: 0, ownerPID: 123)
        #expect(FullScreenMonitor.isDisplayFullScreen(screenFrame: frame, visibleFrame: frame, windows: [eligible], ownPID: 456))
        #expect(!FullScreenMonitor.isDisplayFullScreen(screenFrame: frame, visibleFrame: frame, windows: [own, overlay, narrow, otherDisplay], ownPID: 456))
        // A visible menu bar / Dock shrinks visibleFrame but a full-screen app still covers the display.
        #expect(FullScreenMonitor.isDisplayFullScreen(screenFrame: frame, visibleFrame: frame.insetBy(dx: 0, dy: 24), windows: [eligible], ownPID: 456))
    }

    @Test func monitorSamplesOnlyInTheFullScreenAwareMode() {
        let monitor = FullScreenMonitor()
        var samples: [Bool] = []
        monitor.onSample = { samples.append($0) }
        monitor.setMode(.autoHide)
        monitor.refresh()
        #expect(samples.isEmpty)
        monitor.setMode(.alwaysExceptFullScreen)
        monitor.refresh()
        #expect(samples == [false])
        monitor.setMode(.always)
        monitor.refresh()
        #expect(samples == [false])
    }

    @Test func placementPersistsNormalizedDefaultsAndIndependentDisplayOverrides() throws {
        let suite = "Margin.EdgeDockTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = EdgeDockPlacementStore(defaults: defaults)
        store.settings = .init(mode: .alwaysExceptFullScreen, placement: .init(offset: .infinity, floatingX: 2), size: .custom, customScale: 1.28)
        store.savePlacement(.init(side: .left, offset: -0.1, floatingX: .nan), for: 12)
        store.savePlacement(.init(side: .right, offset: 0.9, floatingX: 0.42), for: 34)

        let reopened = EdgeDockPlacementStore(defaults: defaults)
        #expect(reopened.settings.mode == .alwaysExceptFullScreen)
        #expect(reopened.settings.size == .custom)
        #expect(reopened.settings.scale == 1.3)
        #expect(reopened.placement(for: 99) == .init(side: .right, offset: 0.3, floatingX: 1))
        #expect(reopened.placement(for: 12) == .init(side: .left, offset: 0, floatingX: nil))
        #expect(reopened.placement(for: 34) == .init(side: .right, offset: 0.9, floatingX: 0.42))
        #expect(reopened.preferredDisplayID == 34)
    }

    @Test func dashboardPrefsMigrateGlobalPlacementAndPreserveDisplayOverrides() throws {
        let suite = "Margin.EdgeDockPrefsTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set([
            "mode": "always", "side": "left", "size": "large", "offset": 0.7,
            "displays": ["12": ["side": "right", "offset": 0.1]]
        ], forKey: EdgeDockPlacementStore.storageKey)
        let storage = LocalStorageProvider(storage: defaults)
        storage.edgeDockMode = "autoHide"

        // Set only the keys this test asserts. Calling registerDefaultPrefs here
        // registers process-wide defaults and leaks into unrelated test cases.
        storage.edgeDockEnabled = true
        storage.edgeDockSide = "left"
        storage.edgeDockSize = "large"
        storage.edgeDockShowLunar = true
        storage.edgeDockShowUndatedReminders = false
        storage.edgeDockEnabledModules = ["date", "tasks", "events", "pomodoro"]

        #expect(storage.edgeDockEnabled)
        #expect(storage.edgeDockMode == "autoHide")
        #expect(storage.edgeDockSide == "left")
        #expect(storage.edgeDockSize == "large")
        #expect(storage.edgeDockShowLunar)
        #expect(!storage.edgeDockShowUndatedReminders)
        #expect(storage.edgeDockEnabledModules == ["date", "tasks", "events", "pomodoro"])

        let placementStore = EdgeDockPlacementStore(defaults: defaults)
        #expect(placementStore.settings.mode == .autoHide)
        #expect(placementStore.placement(for: nil) == .init(side: .left, offset: 0.7))
        #expect(placementStore.placement(for: 12) == .init(side: .right, offset: 0.1))
        storage.edgeDockSize = "small"
        #expect(placementStore.settings.size == .small)
    }

    @Test func railPanelPreservesFullRailWidthWithDateAndStatCells() {
        _ = NSApplication.shared
        let panel = RailPanel(railView: RailView(modules: []))
        let dateState = EdgeDockDateState(
            today: .make(year: 2026, month: 12, day: 12),
            weekdayText: "星期六",
            monthText: "十二月",
            shortMonthText: "DEC",
            shortWeekdayText: "周六",
            lunarDate: nil,
            solarTerm: nil,
            selectedDate: .make(year: 2026, month: 12, day: 12)
        )
        let snapshot = EdgeDockDashboardSnapshot(
            date: dateState,
            tasks: .init(todayReminders: [], overdueReminders: [], undatedReminders: []),
            events: .init(todayEvents: [], remainingTodayCount: 0, nextEvent: nil, nextEventCountdownText: nil),
            authorization: .init(hasCalendarAccess: true, hasReminderAccess: true)
        )
        panel.railView.apply(snapshot: snapshot, enabledModules: EdgeDockModuleKind.activeDockCases)
        let target = CGRect(x: 100, y: 100, width: 64, height: 524)
        panel.setFrame(target, display: false)
        panel.orderFrontRegardless()
        panel.contentView?.layoutSubtreeIfNeeded()
        #expect(panel.frame.width == 64)
        #expect(panel.railView.frame.width == 64)
        panel.orderOut(nil)
    }
}
