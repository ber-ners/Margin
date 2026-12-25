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
        let timer = PomodoroTimer(
            recorder: focusStore,
            focusDuration: 1500,
            now: { dateProvider.now },
            defaults: UserDefaults(suiteName: "DesktopStickyTests.\(UUID())")!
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
