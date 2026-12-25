import AppKit
import RxSwift
import Testing
@testable import Calendr

struct EdgeDockAccessibilityAndPerfTests {
    @Test func disabledDashboardDisposesQueriesAndCountdownUntilReenabled() {
        let fixture = DashboardPerformanceFixture(enabled: false)
        fixture.subscribe()
        fixture.service.changeObserver.onNext(())
        fixture.viewModel.refresh()
        fixture.advance(by: 60)
        #expect(fixture.service.queries.isEmpty)
        #expect(fixture.refreshScheduler.activeCountdowns == 0)
        #expect(fixture.latest == nil)

        fixture.settings.enabled.onNext(true)
        fixture.sync()
        #expect(fixture.refreshScheduler.activeCountdowns == 1)
        #expect(fixture.service.queries == [.calendarEvents, .dueReminders, .undatedReminders])
        #expect(fixture.latest?.events.todayEvents.map(\.id) == ["meeting"])

        fixture.service.changeObserver.onNext(())
        fixture.settings.enabled.onNext(false)
        fixture.sync()
        #expect(fixture.service.queries == [.calendarEvents, .dueReminders, .undatedReminders])
        fixture.service.queries.removeAll()
        fixture.viewModel.refresh()
        fixture.advance(by: 60)
        #expect(fixture.service.queries.isEmpty)
        #expect(fixture.refreshScheduler.activeCountdowns == 0)

        // A new consumer while disabled must receive neither a query nor stale dashboard data.
        var lateSnapshot: EdgeDockDashboardSnapshot?
        fixture.viewModel.snapshot.subscribe(onNext: { lateSnapshot = $0 }).disposed(by: fixture.bag)
        fixture.sync()
        #expect(lateSnapshot == nil)

        fixture.settings.enabled.onNext(true)
        fixture.sync()
        #expect(fixture.refreshScheduler.activeCountdowns == 1)
        #expect(fixture.service.queries == [.calendarEvents, .dueReminders, .undatedReminders])
        #expect(lateSnapshot?.tasks.todayReminders.map(\.id) == ["due"])
    }

    @Test func calendarChangeBurstsCoalesceAndManualRefreshRunsImmediately() {
        let fixture = DashboardPerformanceFixture()
        fixture.subscribe()
        fixture.service.queries.removeAll()

        fixture.service.changeObserver.onNext(())
        fixture.advance(by: 0.1)
        fixture.service.changeObserver.onNext(())
        fixture.service.changeObserver.onNext(())
        fixture.advance(by: 0.1)
        #expect(fixture.service.queries.isEmpty)
        fixture.advance(by: 0.06)
        #expect(fixture.service.queries == [.calendarEvents, .dueReminders, .undatedReminders])

        fixture.service.queries.removeAll()
        fixture.service.changeObserver.onNext(())
        fixture.viewModel.refresh()
        fixture.sync()
        #expect(fixture.service.queries == [.calendarEvents, .dueReminders, .undatedReminders])
        fixture.advance(by: 0.2)
        #expect(fixture.service.queries == [.calendarEvents, .dueReminders, .undatedReminders])
    }

    @Test func manualRefreshAcrossMidnightFetchesOnlyTheNewDay() {
        let fixture = DashboardPerformanceFixture()
        fixture.subscribe()
        fixture.service.queries.removeAll()

        fixture.dateProvider.now = .make(year: 2026, month: 12, day: 13, timeZone: .utc)
        fixture.viewModel.refresh()
        fixture.sync()
        #expect(fixture.service.queries == [.calendarEvents, .dueReminders, .undatedReminders])
        #expect(fixture.latest?.date.today == .make(year: 2026, month: 12, day: 13, timeZone: .utc))
        #expect(fixture.latest?.events.todayEvents == [])
    }

    @Test func eventCountdownBecomesCurrentWithoutRequeryingCalendar() {
        let fixture = DashboardPerformanceFixture()
        fixture.subscribe()
        let initialQueries = fixture.service.queries

        #expect(fixture.latest?.events.nextEvent?.id == "meeting")
        #expect(fixture.latest?.events.nextEventCountdownText == "1h")
        #expect(fixture.latest?.events.currentEvent == nil)

        fixture.advance(by: 60)
        #expect(fixture.latest?.events.nextEventCountdownText == "59m")

        fixture.advance(by: 59 * 60)
        #expect(fixture.latest?.events.currentEvent?.id == "meeting")
        #expect(fixture.latest?.events.currentEventProgress == 0)
        #expect(fixture.latest?.events.nextEvent == nil)
        #expect(fixture.service.queries == initialQueries)
    }

    @MainActor @Test func repeatedDismissalsFinishAndReopeningCancelsTheOldFade() {
        let animator = EdgeDockAnimator()
        let panel = RailPanel()
        let frame = CGRect(x: -1024, y: 100, width: 64, height: 320)
        defer { animator.reset(panel) }

        animator.setReduceMotion(false)
        animator.show(panel, at: frame, animated: false)
        animator.hide(panel, animated: true)
        animator.hide(panel, animated: true)
        #expect(animator.isAnimating)
        animator.setReduceMotion(true)
        #expect(panel.alphaValue == 0)
        #expect(!animator.isAnimating)

        animator.setReduceMotion(false)
        animator.show(panel, at: frame, animated: false)
        animator.hide(panel, animated: true)
        animator.show(panel, at: frame, slideFromOffset: 14)
        #expect(panel.frame.minX == frame.minX)
        animator.setReduceMotion(true)
        #expect(panel.alphaValue == 1)
        #expect(!animator.isAnimating)

        animator.setReduceMotion(false)
        animator.hide(panel, animated: true)
        animator.hide(panel, animated: false)
        #expect(panel.alphaValue == 0)
        #expect(!animator.isAnimating)
    }

    @MainActor @Test func railSlideCannotOverwriteAnImmediateReposition() {
        let animator = EdgeDockAnimator()
        let panel = RailPanel()
        defer { animator.reset(panel) }
        animator.setReduceMotion(false)
        let frame = CGRect(x: -1024, y: 100, width: 64, height: 320)
        let destination = frame.offsetBy(dx: -100, dy: 80)
        animator.show(panel, at: frame, slideFromOffset: 14)
        #expect(animator.isAnimating)
        let start = panel.frame
        animator.show(panel, at: frame, slideFromOffset: 14)
        #expect(panel.frame == start)
        animator.show(panel, at: destination, animated: false)
        animator.setReduceMotion(true)
        #expect(panel.frame.origin == destination.origin)
        #expect(panel.alphaValue == 1)
        #expect(!animator.isAnimating)
    }

    enum AnimationStop: CaseIterable {
        case hide, reset, reduceMotion
    }

    @MainActor @Test func activeSpringStopsImmediately() {
        _ = NSApplication.shared
        let animator = EdgeDockAnimator()
        let panel = BubblePanel()
        defer { animator.reset(panel) }
        let start = EdgeDockSpring.Frame(y: 100, height: 120, tailY: 40)
        let target = EdgeDockSpring.Frame(y: 200, height: 180, tailY: 60)

        for action in AnimationStop.allCases {
            animator.setReduceMotion(false)
            if action == .hide {
                animator.show(panel, at: CGRect(x: -1024, y: 100, width: 300, height: 120), animated: false)
                #expect(panel.isVisible)
            }
            animator.animateBubble(panel, to: start) { _ in }
            var latest: EdgeDockSpring.Sample?
            animator.animateBubble(panel, to: target) { latest = $0 }
            #expect(animator.isAnimating)
            #expect(latest?.settled == false)

            switch action {
            case .hide:
                animator.hide(panel)
                #expect(panel.alphaValue == 0)
            case .reset:
                animator.reset(panel)
            case .reduceMotion:
                animator.setReduceMotion(true)
                #expect(latest?.frame == target)
                #expect(latest?.settled == true)
                animator.animateBubble(panel, to: start) { latest = $0 }
                #expect(latest?.frame == start)
            }
            #expect(!animator.isAnimating, "Timer kept running after \(action)")
        }
    }

    @MainActor @Test func fullScreenPollingStopsOutsideFullScreenAwareMode() {
        let monitor = FullScreenMonitor()
        for mode in [EdgeDockMode.autoHide, .always] {
            monitor.setMode(mode)
            #expect(!monitor.isPolling)
            monitor.setMode(.alwaysExceptFullScreen)
            #expect(monitor.isPolling)
            monitor.setMode(mode)
            #expect(!monitor.isPolling)
        }
        monitor.setMode(.alwaysExceptFullScreen)
        monitor.stop()
        #expect(!monitor.isPolling)
    }

    @Test(arguments: [false, true], [false, true])
    func permissionsGateOnlyTheAffectedQueries(calendarAccess: Bool, reminderAccess: Bool) throws {
        let fixture = DashboardPerformanceFixture()
        fixture.service.m_hasCalendarAccess = calendarAccess
        fixture.service.m_hasReminderAccess = reminderAccess
        fixture.subscribe()

        let snapshot = try #require(fixture.latest)
        #expect(snapshot.authorization == .init(hasCalendarAccess: calendarAccess, hasReminderAccess: reminderAccess))
        #expect(snapshot.events.todayEvents.map(\.id) == (calendarAccess ? ["meeting"] : []))
        #expect(snapshot.tasks.todayReminders.map(\.id) == (reminderAccess ? ["due"] : []))
        #expect(snapshot.tasks.undatedReminders?.map(\.id) == (reminderAccess ? ["undated"] : nil))
        #expect(fixture.service.queries.contains(.calendarEvents) == calendarAccess)
        #expect(fixture.service.queries.contains(.dueReminders) == reminderAccess)
        #expect(fixture.service.queries.contains(.undatedReminders) == reminderAccess)
        #expect(!fixture.service.queries.contains(.events))
    }

    @Test func privacySettingsLinksOpenTheMatchingPane() {
        let fixture = DashboardPerformanceFixture()
        var opened: [URL] = []
        fixture.workspace.didOpenURL = { opened.append($0) }
        #expect(fixture.viewModel.openPrivacySettings(for: .event))
        #expect(fixture.viewModel.openPrivacySettings(for: .reminder))
        #expect(opened.map(\.absoluteString) == [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders"
        ])
    }

    @MainActor @Test func themeAndPanelsAlignWithTokenMonitorPalette() throws {
        _ = NSApplication.shared

        let darkGlass = try #require(EdgeDockTheme.glassFillColor(isDark: true).usingColorSpace(.sRGB))
        #expect(abs(darkGlass.redComponent - 48.0 / 255.0) < 0.002)
        #expect(abs(darkGlass.greenComponent - 52.0 / 255.0) < 0.002)
        #expect(abs(darkGlass.blueComponent - 56.0 / 255.0) < 0.002)
        #expect(EdgeDockTheme.panelMaterial(isDark: true) == .hudWindow)
        #expect(EdgeDockTheme.panelMaterial(isDark: false) == .popover)

        let rail = RailPanel(railView: RailView(modules: []))
        let bubble = BubblePanel(allowsKeyFocus: false)
        let peek = PeekPanel()
        #expect(rail.railView.shoulderPadding == 32)
        #expect(EdgeDockCellMetrics.standardRingSize == 42)
        #expect(EdgeDockCellMetrics.compactRingSize == 34)
        for panel in [rail, bubble, peek] as [EdgeDockPanel] {
            #expect(panel.visualEffectView.superview === panel.contentView)
            #expect(panel.contentView?.wantsLayer == false)
            #expect(!panel.hasShadow)

            panel.appearance = NSAppearance(named: .darkAqua)
            panel.refreshAppearance()
            #expect(panel.effectMaterial == .hudWindow)

            panel.appearance = NSAppearance(named: .aqua)
            panel.refreshAppearance()
            #expect(panel.effectMaterial == .popover)

            panel.glassBlur = 0
            #expect(panel.visualEffectView.isHidden)
            #expect(panel.visualEffectView.alphaValue == 0)

            panel.glassBlur = 45
            panel.glassOpacity = 20
            #expect(!panel.visualEffectView.isHidden)
            #expect(abs(panel.visualEffectView.alphaValue - 0.45) < 0.001)

            panel.glassOpacity = 100
            #expect(panel.visualEffectView.isHidden)
        }

        let host = EdgeDockBubbleHostView(frame: NSRect(x: 0, y: 0, width: 280, height: 400))
        host.widthAnchor.constraint(equalToConstant: 280).isActive = true
        let fixture = DashboardPerformanceFixture()
        fixture.subscribe()
        let snapshot = try #require(fixture.latest)

        host.configure(kind: .date, snapshot: snapshot)
        let dateHeight = host.preferredContentHeight(maxHeight: 600)
        host.configure(kind: .events, snapshot: snapshot)
        let eventsHeight = host.preferredContentHeight(maxHeight: 600)
        #expect(dateHeight > eventsHeight)
        host.layoutSubtreeIfNeeded()
        #expect(ceil(host.fittingSize.height) <= eventsHeight + 1)
        host.refreshAppearance()
    }

    @MainActor @Test func liquidGlassSurfaceSwitchesCleanlyAcrossPanelsAndWorkspaceTheme() throws {
        _ = NSApplication.shared

        #expect(WorkspaceAppearance.liquidGlass.isTranslucent)
        #expect(WorkspaceAppearance.glass.isTranslucent)
        #expect(!WorkspaceAppearance.opaque.isTranslucent)

        #expect(MarginTheme.workspaceLiquidGlassTint(isDark: true, opacity: 0) == nil)
        #expect(MarginTheme.workspaceLiquidGlassTint(isDark: false, opacity: 0) == nil)
        let workspaceDefaultTint = try #require(MarginTheme.workspaceLiquidGlassTint(isDark: true, opacity: 35))
        #expect(workspaceDefaultTint.alphaComponent > 0.1 && workspaceDefaultTint.alphaComponent < 0.25)

        #expect(EdgeDockTheme.liquidGlassTintColor(isDark: true, opacity: 0) == nil)
        let dockDefaultTint = try #require(EdgeDockTheme.liquidGlassTintColor(isDark: true, opacity: 78))
        #expect(dockDefaultTint.alphaComponent > 0.12 && dockDefaultTint.alphaComponent < 0.30)

        let rail = RailPanel(railView: RailView(modules: []))
        let bubble = BubblePanel(allowsKeyFocus: false)
        let capture = CapturePanel()
        let peek = PeekPanel()

        for panel in [rail, bubble, capture] as [EdgeDockPanel] {
            for style in [EdgeDockStyle.liquidGlass, .frosted, .liquidGlass] {
                panel.surfaceStyle = style
                panel.refreshAppearance()
                // Sibling glass backdrop must never detach contentContainerView.
                #expect(panel.contentContainerView.superview === panel.contentView)
            }
            if #available(macOS 26.0, *) {
                #expect(panel.isUsingNativeLiquidGlass)
                #expect(panel.visualEffectView.isHidden)
            }
            panel.surfaceStyle = .frosted
            #expect(!panel.isUsingNativeLiquidGlass)
        }

        // Peek stays flush against the bezel with its narrow half-pill handle.
        peek.surfaceStyle = .liquidGlass
        peek.refreshAppearance()
        #expect(!peek.isUsingNativeLiquidGlass)
        #expect(peek.contentContainerView.superview === peek.contentView)
    }

    @MainActor @Test func eventsBubbleHoverAndClickWorkWithoutActiveApp() throws {
        _ = NSApplication.shared

        let calendar = Calendar.gregorian.with(timeZone: .utc)
        let list = CalendarModel.make(id: "selected", color: .systemBlue)
        let morning = EventModel.make(
            id: "morning",
            start: .make(year: 2026, month: 12, day: 13, hour: 4, minute: 30, timeZone: .utc),
            title: "Morning",
            calendar: list
        )
        let debugging = EventModel.make(
            id: "debugging",
            start: .make(year: 2026, month: 12, day: 13, hour: 15, timeZone: .utc),
            title: "debugging",
            calendar: list
        )
        let state = EdgeDockEventsState(
            todayEvents: [morning, debugging],
            remainingTodayCount: 1,
            nextEvent: debugging,
            nextEventCountdownText: "6h"
        )

        let panel = BubblePanel(allowsKeyFocus: false)
        defer { panel.orderOut(nil) }

        let eventsView = EventsModuleBubbleView()
        panel.contentContainerView.addSubview(eventsView)
        eventsView.edges(equalTo: panel.contentContainerView)
        eventsView.configure(with: state, hasCalendarAccess: true, calendar: calendar)

        panel.setFrame(CGRect(x: -1024, y: 100, width: 280, height: 340), display: true)
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.orderFrontRegardless()
        panel.displayIfNeeded()

        let upNextView = try #require(findSubview(in: eventsView, identifier: "edgeDock.events.upNext"))
        let rowView = try #require(findSubview(in: eventsView, identifier: "edgeDock.events.item.0"))

        #expect(upNextView.acceptsFirstMouse(for: nil))
        #expect(rowView.acceptsFirstMouse(for: nil))

        for interactiveView in [upNextView, rowView] {
            interactiveView.updateTrackingAreas()
            #expect(interactiveView.trackingAreas.contains { area in
                area.options.contains(.activeAlways) && !area.options.contains(.activeInActiveApp)
            })
        }

        let upNextChild = try #require(upNextView.subviews.first)
        let upNextPoint = upNextChild.convert(
            CGPoint(x: upNextChild.bounds.midX, y: upNextChild.bounds.midY),
            to: upNextView.superview
        )
        #expect(upNextView.hitTest(upNextPoint) === upNextView)

        let rowChild = try #require(rowView.subviews.first)
        let rowPoint = rowChild.convert(
            CGPoint(x: rowChild.bounds.midX, y: rowChild.bounds.midY),
            to: rowView.superview
        )
        #expect(rowView.hitTest(rowPoint) === rowView)

        var revealedIds: [String] = []
        eventsView.onRevealEvent = { revealedIds.append($0.id) }

        for (index, targetView) in [rowView, upNextView].enumerated() {
            let windowPoint = targetView.convert(
                CGPoint(x: targetView.bounds.midX, y: targetView.bounds.midY),
                to: nil
            )
            let down = try #require(NSEvent.mouseEvent(
                with: .leftMouseDown,
                location: windowPoint,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber,
                context: nil,
                eventNumber: index + 1,
                clickCount: 1,
                pressure: 1
            ))
            panel.sendEvent(down)
        }

        #expect(revealedIds == ["morning", "debugging"])
    }

    @MainActor @Test func tasksBubbleQuickAddTriggerSwitchesToInlineInputAndCreatesUnscheduledItem() throws {
        _ = NSApplication.shared

        let calendar = Calendar.gregorian.with(timeZone: .utc)
        let now: Date = .make(year: 2026, month: 12, day: 13, hour: 9, timeZone: .utc)
        let list = CalendarModel.make(id: "selected", color: .systemBlue)
        let todayTask = EventModel.make(
            id: "today",
            start: .make(year: 2026, month: 12, day: 13, hour: 15, timeZone: .utc),
            title: "debugging",
            type: .reminder(completed: false),
            calendar: list
        )
        let initialState = EdgeDockTasksState(
            todayReminders: [todayTask],
            overdueReminders: [],
            undatedReminders: []
        )

        let panel = BubblePanel(allowsKeyFocus: false)
        defer { panel.orderOut(nil) }

        let tasksView = TasksModuleBubbleView()
        panel.contentContainerView.addSubview(tasksView)
        tasksView.edges(equalTo: panel.contentContainerView)
        tasksView.configure(with: initialState, hasReminderAccess: true, referenceDate: now, calendar: calendar)

        panel.setFrame(CGRect(x: -1024, y: 100, width: 280, height: 340), display: true)
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.orderFrontRegardless()
        panel.displayIfNeeded()

        let triggerView = try #require(findSubview(in: tasksView, identifier: "edgeDock.tasks.quickAddButton"))
        let inputField = try #require(findSubview(in: tasksView, identifier: "edgeDock.tasks.quickAddField") as? NSTextField)

        #expect(!tasksView.isQuickAddActive)
        #expect(!triggerView.isHiddenOrHasHiddenAncestor)
        #expect(triggerView.acceptsFirstMouse(for: nil))
        triggerView.updateTrackingAreas()
        #expect(triggerView.trackingAreas.contains { area in
            area.options.contains(.activeAlways) && !area.options.contains(.activeInActiveApp)
        })
        let triggerChild = try #require(triggerView.subviews.first)
        let triggerHitPoint = triggerChild.convert(
            CGPoint(x: triggerChild.bounds.midX, y: triggerChild.bounds.midY),
            to: triggerView.superview
        )
        #expect(triggerView.hitTest(triggerHitPoint) === triggerView)
        #expect(inputField.isHiddenOrHasHiddenAncestor)
        #expect(tasksView.textInputResponder == nil)

        let collapsedHeight = tasksView.preferredContentHeight(maxHeight: 600)

        var focusedResponders: [NSResponder] = []
        tasksView.onFocusRequest = { focusedResponders.append($0) }

        let triggerWindowPoint = triggerView.convert(
            CGPoint(x: triggerView.bounds.midX, y: triggerView.bounds.midY),
            to: nil
        )
        let clickTrigger = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: triggerWindowPoint,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: panel.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1
        ))
        panel.sendEvent(clickTrigger)

        #expect(tasksView.isQuickAddActive)
        #expect(triggerView.isHidden)
        #expect(!inputField.isHiddenOrHasHiddenAncestor)
        #expect(focusedResponders.last === inputField)
        #expect(tasksView.textInputResponder === inputField)
        #expect(inputField.placeholderAttributedString?.string == Strings.EdgeDock.Tasks.quickAddPlaceholder)
        #expect(tasksView.preferredContentHeight(maxHeight: 600) == collapsedHeight)

        var createdTitles: [String] = []
        tasksView.onQuickCreateUnscheduledTask = { createdTitles.append($0) }

        inputField.stringValue = "   \n "
        #expect(tasksView.control(inputField, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:))))
        #expect(createdTitles.isEmpty)

        inputField.stringValue = " 买牛奶 "
        #expect(tasksView.control(inputField, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:))))
        #expect(createdTitles == ["买牛奶"])
        #expect(inputField.stringValue.isEmpty)
        #expect(tasksView.isQuickAddActive)

        #expect(findSubview(in: tasksView, identifier: "edgeDock.tasks.quickAddCancel") != nil)

        inputField.stringValue = "随记内容"
        tasksView.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: inputField))
        let submitButton = try #require(findSubview(in: tasksView, identifier: "edgeDock.tasks.quickAddSubmit") as? NSButton)
        submitButton.performClick(nil)
        #expect(createdTitles == ["买牛奶", "随记内容"])
        #expect(inputField.stringValue.isEmpty)
        #expect(tasksView.isQuickAddActive)

        var endFocusCount = 0
        tasksView.onQuickAddEndFocus = { endFocusCount += 1 }
        let cancelButton = try #require(findSubview(in: tasksView, identifier: "edgeDock.tasks.quickAddCancel") as? NSButton)
        cancelButton.performClick(nil)
        #expect(!tasksView.isQuickAddActive)
        #expect(!triggerView.isHidden)
        #expect(inputField.isHiddenOrHasHiddenAncestor)
        #expect(endFocusCount == 1)

        tasksView.beginQuickAdd(requestFocus: false)
        inputField.stringValue = "未提交草稿"
        var escapeCount = 0
        tasksView.onEscape = { escapeCount += 1 }
        #expect(tasksView.control(inputField, textView: NSTextView(), doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        #expect(!tasksView.isQuickAddActive)
        #expect(inputField.stringValue.isEmpty)
        #expect(escapeCount == 1)

        tasksView.beginQuickAdd(requestFocus: false)
        let unscheduled = EventModel.make(
            id: "new-unscheduled",
            start: now,
            title: "买牛奶",
            type: .reminder(completed: false),
            calendar: list,
            isUndated: true
        )
        tasksView.configure(
            with: EdgeDockTasksState(
                todayReminders: [todayTask],
                overdueReminders: [],
                undatedReminders: [unscheduled]
            ),
            hasReminderAccess: true,
            referenceDate: now,
            calendar: calendar
        )
        #expect(tasksView.isQuickAddActive)
        let unscheduledTitle = try #require(findSubview(in: tasksView, identifier: "edgeDock.tasks.title.1") as? NSTextField)
        #expect(unscheduledTitle.stringValue == "买牛奶")

        let host = EdgeDockBubbleHostView(frame: NSRect(x: 0, y: 0, width: 280, height: 400))
        host.widthAnchor.constraint(equalToConstant: 280).isActive = true
        let fixture = DashboardPerformanceFixture()
        fixture.subscribe()
        let snapshot = try #require(fixture.latest)

        var hostFocusedResponders: [NSResponder] = []
        host.onFocusRequest = { hostFocusedResponders.append($0) }
        host.configure(kind: .tasks, snapshot: snapshot)
        #expect(host.textInputResponder == nil)

        host.beginTasksQuickAdd()
        #expect(host.textInputResponder != nil)
        #expect(hostFocusedResponders.count == 1)

        host.configure(kind: .events, snapshot: snapshot)
        host.configure(kind: .tasks, snapshot: snapshot)
        #expect(host.textInputResponder == nil)
    }

    @MainActor @Test func pomodoroControlsExposeVoiceOverMetadataAndKeyLoop() throws {
        _ = NSApplication.shared
        let view = PomodoroModuleBubbleView()
        let identifiers = [
            "edgeDock.pomodoro.minusDuration",
            "edgeDock.pomodoro.plusDuration",
            "edgeDock.pomodoro.pauseResume",
            "edgeDock.pomodoro.reset"
        ]
        var buttons: [NSButton] = []
        for identifier in identifiers {
            let button = try #require(findSubview(in: view, identifier: identifier) as? NSButton)
            #expect(button.accessibilityRole()?.rawValue == "AXButton")
            let label = try #require(button.accessibilityLabel())
            #expect(!label.isEmpty)
            let toolTip = try #require(button.toolTip)
            #expect(!toolTip.isEmpty)
            #expect(!button.refusesFirstResponder)
            buttons.append(button)
        }
        for index in 0..<(buttons.count - 1) {
            #expect(buttons[index].nextKeyView === buttons[index + 1])
        }
        #expect(buttons.last?.nextKeyView === buttons.first)
        let clock = try #require(findSubview(in: view, identifier: "edgeDock.pomodoro.countdown"))
        #expect((clock.accessibilityValue() as? String) == "25:00")
    }

    @MainActor @Test func pomodoroTargetPickerShowsOnlyForMultipleConcurrentReadyTargets() throws {
        _ = NSApplication.shared
        let view = PomodoroModuleBubbleView()
        let picker = try #require(findSubview(in: view, identifier: "edgeDock.pomodoro.targetPicker") as? NSButton)
        #expect(picker.isHidden)
        #expect(picker.accessibilityRole()?.rawValue == "AXPopUpButton")

        let targets = [
            EdgeDockPomodoroTarget(id: "tb:1", taskId: UUID(), listId: nil, title: "Plan A", subtitle: "21:00–22:00", isFreeFocus: false),
            EdgeDockPomodoroTarget(id: "tb:2", taskId: UUID(), listId: nil, title: "Plan B", subtitle: "21:00–21:30", isFreeFocus: false),
            EdgeDockPomodoroTarget(id: "free", taskId: nil, listId: nil, title: Strings.edgeDockPomodoroFreeFocus, subtitle: nil, isFreeFocus: true)
        ]

        view.configure(hasSession: false, taskTitle: "Plan A", targets: [targets[0]], selectedTargetId: "tb:1")
        #expect(picker.isHidden)

        view.configure(hasSession: false, taskTitle: "Plan B", targets: targets, selectedTargetId: "tb:2")
        #expect(!picker.isHidden)
        #expect((picker.accessibilityValue() as? String) == "Plan B")

        view.configure(hasSession: true, taskTitle: "Plan B", targets: targets, selectedTargetId: "tb:2")
        #expect(picker.isHidden)
    }

    @MainActor @Test func focusStatCellExposesVoiceOverButtonMetadata() {
        let item = EdgeDockStatItem(id: "today", kind: .todayFocus, label: "Today", valueText: "0m")
        let cell = EdgeDockStatCellView(item: item)
        #expect(cell.accessibilityRole()?.rawValue == "AXButton")
        #expect(cell.accessibilityLabel() == "Today, 0m")
        #expect(cell.accessibilityIdentifier() == "edgeDock.stat.todayFocus")
        var presses = 0
        cell.onSelect = { presses += 1 }
        #expect(cell.accessibilityPerformPress())
        #expect(presses == 1)
    }

    @MainActor @Test func focusManagerIgnoresHiddenPanelFocusRequests() {
        let manager = FocusManager()
        let panel = BubblePanel(allowsKeyFocus: true)
        defer { panel.orderOut(nil) }
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 80, height: 20))
        manager.requestBubbleFocus(panel: panel, responder: field)
        #expect(!panel.isKeyWindow)
        manager.resignBubbleFocus(panel: panel, restorePreviousApp: false)
        manager.bubbleDidResignKey(panel: panel)
    }

    @MainActor @Test func railHitTestingUsesFullCellCountForFocusStats() {
        let metrics = EdgeDockMetrics()
        let workArea = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let kinds: [EdgeDockCellKind] = [.module, .module, .stat, .stat, .stat]
        let rail = EdgeDockGeometry.railBounds(workArea: workArea, side: .right, cellKinds: kinds, metrics: metrics)
        let statIndex = 2
        let localY = rail.cells.tops[statIndex] + rail.cells.heights[statIndex] / 2
        let point = CGPoint(x: rail.frame.midX, y: rail.frame.minY + localY)

        #expect(EdgeDockGeometry.cellAt(
            point: point, railBounds: rail, cellCount: kinds.count, metrics: metrics
        ) == statIndex)
        // The old module-only count dropped every stat click.
        #expect(EdgeDockGeometry.cellAt(
            point: point, railBounds: rail, cellCount: 2, metrics: metrics
        ) == nil)
        #expect(EdgeDockStatKind.at(railIndex: statIndex, moduleCount: 2) == .todayFocus)
        #expect(EdgeDockStatKind.at(railIndex: 4, moduleCount: 2) == .monthFocus)
        #expect(EdgeDockStatKind.at(railIndex: 1, moduleCount: 2) == nil)
    }

    @MainActor @Test func pointerTrackerRejectsPointsOutsidePanelBoundsBeforePathTests() {
        let peek = PeekPanel()
        let railPanel = RailPanel()
        let bubblePanel = BubblePanel(allowsKeyFocus: false)
        defer {
            peek.orderOut(nil)
            railPanel.orderOut(nil)
            bubblePanel.orderOut(nil)
        }
        let tracker = PointerTracker(peekPanel: peek, railPanel: railPanel, bubblePanel: bubblePanel)
        let metrics = EdgeDockMetrics()
        let workArea = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let railBounds = EdgeDockGeometry.railBounds(
            workArea: workArea, side: .right, cellKinds: [.module, .stat, .stat, .stat], metrics: metrics
        )
        let peekBounds = EdgeDockGeometry.peekBounds(
            workArea: workArea, side: .right, railBounds: railBounds, metrics: metrics
        )
        let zones = EdgeDockGeometry.handleZones(side: .right, peekBounds: peekBounds, metrics: metrics)
        let trigger = EdgeDockGeometry.triggerBounds(
            workArea: workArea, side: .right, railBounds: railBounds, metrics: metrics
        )
        let layout = PointerTracker.Layout(
            rail: railBounds, railPath: CGMutablePath(), peek: peekBounds, peekPath: CGMutablePath(),
            wake: zones.wake, approach: zones.approach, trigger: trigger,
            overshoot: EdgeDockGeometry.overshootBounds(side: .right, triggerBounds: trigger, metrics: metrics)
        )
        let far = tracker.updateHitTesting(at: CGPoint(x: 5000, y: 5000), layout: layout, bubble: nil, revealed: true)
        #expect(!far.inPeek)
        #expect(!far.inRail)
    }
}

@MainActor
private func findSubview(in root: NSView, identifier: String) -> NSView? {
    if root.accessibilityIdentifier() == identifier {
        return root
    }
    for subview in root.subviews {
        if let match = findSubview(in: subview, identifier: identifier) {
            return match
        }
    }
    return nil
}

private struct PerformanceSettings: EdgeDockSettings {
    let enabled: BehaviorSubject<Bool>
    var edgeDockEnabled: Observable<Bool> { enabled.asObservable() }
    let edgeDockShowLunar = Observable.just(false)
    let edgeDockShowUndatedReminders = Observable.just(true)
    let edgeDockStyle = Observable.just(EdgeDockStyle.liquidGlass)
    let edgeDockGlassBlur = Observable.just(100)
    let edgeDockGlassOpacity = Observable.just(78)
}

private final class DashboardPerformanceFixture {
    let service: QueryCountingCalendarService
    let dateProvider: MockDateProvider
    let settings: PerformanceSettings
    let workspace: MockWorkspaceServiceProvider
    let refreshScheduler: CountdownCountingScheduler
    let viewModel: EdgeDockViewModel
    let bag = DisposeBag()

    private let scheduler: HistoricalScheduler
    private(set) var latest: EdgeDockDashboardSnapshot?

    init(enabled: Bool = true) {
        let now: Date = .make(year: 2026, month: 12, day: 12, hour: 9, timeZone: .utc)
        let calendar = Calendar.gregorian.with(locale: Locale(identifier: "en_US")).with(timeZone: .utc)
        dateProvider = MockDateProvider(calendar: calendar, now: now)
        let list = CalendarModel.make(id: "selected")
        service = QueryCountingCalendarService(calendars: [list], dateProvider: dateProvider)
        service.m_events = [
            .make(id: "meeting", start: .make(year: 2026, month: 12, day: 12, hour: 10, timeZone: .utc), calendar: list),
            .make(id: "due", start: now, type: .reminder(completed: false), calendar: list)
        ]
        service.m_undatedReminders = [
            .make(id: "undated", start: now, type: .reminder(completed: false), calendar: list, isUndated: true)
        ]
        settings = PerformanceSettings(enabled: BehaviorSubject(value: enabled))
        workspace = MockWorkspaceServiceProvider(dateProvider: dateProvider)
        refreshScheduler = CountdownCountingScheduler(now: now)
        scheduler = HistoricalScheduler(initialClock: now)
        viewModel = EdgeDockViewModel(
            calendarService: service, dateProvider: dateProvider, settings: settings,
            enabledCalendarIDs: .just([list.id]), workspace: workspace, scheduler: scheduler, refreshScheduler: refreshScheduler
        )
    }

    func subscribe() {
        viewModel.snapshot.subscribe(onNext: { [weak self] in self?.latest = $0 }).disposed(by: bag)
        sync()
    }

    func sync() {
        scheduler.advanceTo(scheduler.clock)
    }

    func advance(by seconds: TimeInterval) {
        let time = refreshScheduler.now.addingTimeInterval(seconds)
        dateProvider.now = time
        refreshScheduler.clock.advanceTo(time)
        scheduler.advanceTo(time)
    }
}

private final class QueryCountingCalendarService: MockCalendarServiceProvider {
    enum Query {
        case events, calendarEvents, dueReminders, undatedReminders
    }

    var queries: [Query] = []

    override func events(from start: Date, to end: Date, calendars: [String]) -> Single<[EventModel]> {
        queries.append(.events)
        return super.events(from: start, to: end, calendars: calendars)
    }

    override func calendarEvents(from start: Date, to end: Date, calendars: [String]) -> Single<[EventModel]> {
        queries.append(.calendarEvents)
        return super.calendarEvents(from: start, to: end, calendars: calendars)
    }

    override func dueAndOverdueReminders(on date: Date, calendars: [String]) -> Single<[EventModel]> {
        queries.append(.dueReminders)
        return super.dueAndOverdueReminders(on: date, calendars: calendars)
    }

    override func undatedIncompleteReminders(calendars: [String]) -> Single<[EventModel]> {
        queries.append(.undatedReminders)
        return super.undatedIncompleteReminders(calendars: calendars)
    }
}

private final class CountdownCountingScheduler: SchedulerType {
    let clock: HistoricalScheduler
    private(set) var activeCountdowns = 0
    var now: Date { clock.now }

    init(now: Date) {
        clock = HistoricalScheduler(initialClock: now)
    }

    func schedule<State>(_ state: State, action: @escaping (State) -> Disposable) -> Disposable {
        clock.schedule(state, action: action)
    }

    func scheduleRelative<State>(_ state: State, dueTime: RxTimeInterval, action: @escaping (State) -> Disposable) -> Disposable {
        clock.scheduleRelative(state, dueTime: dueTime, action: action)
    }

    func schedulePeriodic<State>(
        _ state: State, startAfter: RxTimeInterval, period: RxTimeInterval, action: @escaping (State) -> State
    ) -> Disposable {
        activeCountdowns += 1
        let timer = clock.schedulePeriodic(state, startAfter: startAfter, period: period, action: action)
        return Disposables.create { [weak self] in
            timer.dispose()
            self?.activeCountdowns -= 1
        }
    }
}
