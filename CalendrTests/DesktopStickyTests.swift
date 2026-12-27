//
//  DesktopStickyTests.swift
//  CalendrTests
//

import AppKit
import Foundation
import RxSwift
import Testing
@testable import Calendr

@Suite(.serialized)
struct DesktopStickyTests {
    private let utcCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        cal.locale = Locale(identifier: "zh_CN")
        return cal
    }()

    private let now = Date.make(year: 2026, month: 12, day: 25, hour: 10, minute: 30, timeZone: .utc)

    @Test func placementClamping_keepsStickyInsideVisibleScreenBounds() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = DesktopStickySize.medium.frameSize

        let defaultOrigin = DesktopStickyPlacement.defaultOrigin(for: size, in: screen)
        #expect(defaultOrigin.x >= screen.minX + 8)
        #expect(defaultOrigin.x + size.width <= screen.maxX - 8)
        #expect(defaultOrigin.y >= screen.minY + 8)
        #expect(defaultOrigin.y + size.height <= screen.maxY - 8)

        let farOffscreen = DesktopStickyPlacement.clampedOrigin(CGPoint(x: 5000, y: -400), size: size, in: screen)
        #expect(farOffscreen.x == screen.maxX - size.width - 8)
        #expect(farOffscreen.y == screen.minY + 8)
    }

    @Test func stylesAndSizes_supportClearLiquidGlassAndHorizontalRings() {
        #expect(DesktopStickyStyle.allCases == [.liquidGlass, .frosted])
        #expect(DesktopStickySize.allCases == [.rings, .compact, .medium])
        #expect(DesktopStickySize.rings.nextSize == .compact)
        #expect(DesktopStickySize.compact.nextSize == .medium)
        #expect(DesktopStickySize.medium.nextSize == .rings)
        #expect(DesktopStickySize.rings.frameSize.width > DesktopStickySize.rings.frameSize.height)
    }

    @Test @MainActor func contentView_keepsSubviewsMountedAcrossRepeatedLiquidGlassAndFrostedSwitches() {
        let view = DesktopStickyContentView(frame: NSRect(origin: .zero, size: DesktopStickySize.medium.frameSize))
        view.applySettings(style: .liquidGlass, size: .medium, layerMode: .desktop, locked: false, opacityPercent: 84)
        view.applySettings(style: .liquidGlass, size: .rings, layerMode: .desktop, locked: false, opacityPercent: 84)
        view.applySettings(style: .frosted, size: .compact, layerMode: .floating, locked: true, opacityPercent: 75)
        view.applySettings(style: .liquidGlass, size: .medium, layerMode: .desktop, locked: false, opacityPercent: 84)
        view.layoutSubtreeIfNeeded()

        func allDescendants(of root: NSView) -> [NSView] {
            root.subviews + root.subviews.flatMap(allDescendants(of:))
        }
        let descendants = allDescendants(of: view)
        // Verify labels/controls remain mounted inside the view hierarchy after repeated style flips.
        #expect(descendants.contains { $0 is NSTextField })
        #expect(descendants.contains { $0 is NSButton })
    }

    @Test @MainActor func panel_shrinksToExactHorizontalRingsProportionAfterMediumCard() {
        let panel = DesktopStickyPanel(size: DesktopStickySize.medium.frameSize)
        let content = DesktopStickyContentView(frame: NSRect(origin: .zero, size: DesktopStickySize.medium.frameSize))
        panel.contentView = content

        content.applySettings(style: .liquidGlass, size: .medium, layerMode: .desktop, locked: false, opacityPercent: 84)
        panel.layoutIfNeeded()

        content.applySettings(style: .liquidGlass, size: .rings, layerMode: .desktop, locked: false, opacityPercent: 84)
        let ringsSize = DesktopStickySize.rings.frameSize
        panel.setFrame(NSRect(origin: .zero, size: ringsSize), display: false)
        panel.layoutIfNeeded()

        // Hidden cardStack must never lock the horizontal rings strip taller than 346 × 166.
        #expect(abs(panel.frame.size.width - ringsSize.width) < 0.5)
        #expect(abs(panel.frame.size.height - ringsSize.height) < 0.5)
        #expect(panel.frame.size.width / panel.frame.size.height > 2.0)

        // Every gauge ring CAShapeLayer must draw a full circular arc (~60pt), never collapse to a 1pt dot.
        func allViews(of root: NSView) -> [NSView] {
            [root] + root.subviews.flatMap(allViews(of:))
        }
        func allShapeLayers(of layer: CALayer?) -> [CAShapeLayer] {
            guard let layer else { return [] }
            let selfMatch = (layer as? CAShapeLayer).map { [$0] } ?? []
            return selfMatch + (layer.sublayers ?? []).flatMap(allShapeLayers(of:))
        }
        let ringShapes = allViews(of: content)
            .flatMap { allShapeLayers(of: $0.layer) }
            .filter { ($0.path?.boundingBox.width ?? 0) > 50 && ($0.path?.boundingBox.height ?? 0) > 50 }
        // 4 gauges × (track + progress) = 8 full ring shape layers
        #expect(ringShapes.count >= 8)
    }

    @Test func layerModes_useDesktopWallpaperLevelBelowRegularWindows() {
        let desktopLevel = DesktopStickyLayerMode.desktop.windowLevel
        let normalLevel = NSWindow.Level.normal
        #expect(desktopLevel.rawValue < normalLevel.rawValue)
        #expect(DesktopStickyLayerMode.desktop.collectionBehavior.contains(.canJoinAllSpaces))
        #expect(DesktopStickyLayerMode.desktop.collectionBehavior.contains(.ignoresCycle))
        #expect(DesktopStickyLayerMode.floating.windowLevel == .floating)
    }

    @Test @MainActor func desktopStickyViewModel_projectsFocusRingTimelineTasksAndTogglesCompletion() throws {
        let dateProvider = MockDateProvider(calendar: utcCalendar, now: now)
        let database = try LocalDatabase(path: ":memory:")
        let store = try LocalWorkspaceStore(database: database, now: { dateProvider.now })
        let focusStore = FocusStore(store: store, scheduler: ConcurrentMainScheduler.instance)
        let suite = "DesktopStickyTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let timer = PomodoroTimer(
            recorder: focusStore,
            focusDuration: 1500,
            now: { dateProvider.now },
            defaults: defaults
        )

        // Record 60m of focus already completed today (goal = 120m -> 50% ring)
        _ = try focusStore.recordManual(
            taskId: nil,
            listId: nil,
            taskTitle: "Morning Deep Work",
            from: Date.make(year: 2026, month: 12, day: 25, hour: 8, minute: 30, timeZone: .utc),
            to: Date.make(year: 2026, month: 12, day: 25, hour: 9, minute: 30, timeZone: .utc)
        )

        // Create an ongoing time block (10:00–11:00) and an unscheduled due-today task
        let provider = InMemoryWorkspaceDataProvider()
        let ongoingTask = try provider.tryCreateTask(title: "Ship Desktop Sticky", listId: nil, dueDate: nil)
        let ongoingBlock = try provider.tryCreateTimeBlock(
            taskId: ongoingTask.id,
            startDate: Date.make(year: 2026, month: 12, day: 25, hour: 10, minute: 0, timeZone: .utc),
            endDate: Date.make(year: 2026, month: 12, day: 25, hour: 11, minute: 0, timeZone: .utc),
            alertOffset: nil
        )
        let dueTask = try provider.tryCreateTask(
            title: "Review PR",
            listId: nil,
            dueDate: Date.make(year: 2026, month: 12, day: 25, hour: 0, minute: 0, timeZone: .utc)
        )

        let vm = DesktopStickyViewModel(
            dataProvider: provider,
            focusStore: focusStore,
            pomodoroTimer: timer,
            dateProvider: dateProvider,
            dailyGoalMinutes: .just(120),
            showLunar: .just(true),
            isEnabled: .just(true),
            scheduler: ConcurrentMainScheduler.instance
        )

        var latest: DesktopStickySnapshot?
        let bag = DisposeBag()
        vm.snapshot.subscribe(onNext: { latest = $0 }).disposed(by: bag)

        let snap = try #require(latest)
        #expect(abs(snap.focusRingProgress - 0.5) < 0.01)
        #expect(snap.timelineRows.count == 1)
        #expect(snap.timelineRows[0].title == "Ship Desktop Sticky")
        #expect(snap.timelineRows[0].isOngoing)
        #expect(snap.taskRows.count == 1)
        #expect(snap.taskRows[0].title == "Review PR")
        #expect(snap.completedTodayCount == 0)
        #expect(snap.totalTodayCount == 2)

        // Toggle both directly via DesktopStickyViewModel and verify synchronous reactive refresh
        vm.toggleTimeBlockCompleted(id: ongoingBlock.id, isCompleted: true)
        vm.toggleTaskCompleted(id: dueTask.id, isCompleted: true)

        let updated = try #require(latest)
        #expect(updated.completedTodayCount == 2)
        #expect(updated.timelineRows[0].isCompleted)
        #expect(updated.taskRows[0].isCompleted)
    }
}
