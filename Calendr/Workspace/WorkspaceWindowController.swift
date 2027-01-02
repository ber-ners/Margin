//
//  WorkspaceWindowController.swift
//  Calendr
//
//  Standalone 2-column Workspace window controller with transparent unified titlebar,
//  ⌘Z undo/redo, ⌘K quick command palette, ⌘W close, and visibility callbacks for Dock policy.
//

import AppKit
import RxSwift

final class WorkspaceWindowController: NSWindowController, NSWindowDelegate {

    private let unifiedBackgroundView = NSVisualEffectView()
    private var unifiedLiquidGlassView: NSView?
    private let unifiedTintView = NSView()
    private var workspaceAppearance: WorkspaceAppearance = .glass
    private var workspaceGlassBlur: Int = 80
    private var workspaceGlassOpacity: Int = 35
    private var themeDisposeBag = DisposeBag()
    private var persistenceAlertPending = false
    private var activeWorkspaceStarterTarget: OnboardingWorkspaceStarter.Step?
    private var hasOrderedWindowFront = false
    private var occlusionObserver: NSObjectProtocol?

    private final class UnifiedBackgroundHost: AppearanceObservingView {
        var onThemeNeeded: (() -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onThemeNeeded?()
        }
        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            onThemeNeeded?()
        }
    }

    var onVisibilityChanged: ((Bool) -> Void)?
    var onWorkspaceStarterHidden: (() -> Void)?
    var onOpenSettings: (() -> Void)?

    let viewModel: WorkspaceViewModel
    private let splitViewController: WorkspaceSplitViewController
    private var localKeyMonitor: Any?
    private weak var commandPopover: NSPopover?

    init(viewModel: WorkspaceViewModel, analyticsProvider: TimeAnalyticsProviding,
         agentChatCoordinator: AgentChatCoordinator? = nil,
         frameAutosaveName: NSWindow.FrameAutosaveName? = "MarginWorkspaceWindow") {
        self.viewModel = viewModel
        self.splitViewController = WorkspaceSplitViewController(
            viewModel: viewModel,
            analyticsProvider: analyticsProvider,
            agentChatCoordinator: agentChatCoordinator
        )

        let window = WorkspaceWindow(
            contentRect: NSRect(origin: .zero, size: WorkspaceSplitViewController.initialSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Margin"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        let toolbar = NSToolbar(identifier: "WorkspaceToolbar")
        toolbar.allowsUserCustomization = false
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        window.isOpaque = false
        window.backgroundColor = .clear
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 920, height: 600)
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenPrimary]
        let rootViewController = NSViewController()
        rootViewController.view = NSView(frame: NSRect(origin: .zero, size: WorkspaceSplitViewController.initialSize))
        rootViewController.view.autoresizingMask = [.width, .height]
        rootViewController.addChild(splitViewController)
        splitViewController.view.translatesAutoresizingMaskIntoConstraints = false
        rootViewController.view.addSubview(splitViewController.view)
        NSLayoutConstraint.activate([
            splitViewController.view.leadingAnchor.constraint(equalTo: rootViewController.view.leadingAnchor),
            splitViewController.view.trailingAnchor.constraint(equalTo: rootViewController.view.trailingAnchor),
            splitViewController.view.topAnchor.constraint(equalTo: rootViewController.view.topAnchor),
            splitViewController.view.bottomAnchor.constraint(equalTo: rootViewController.view.bottomAnchor)
        ])
        window.contentViewController = rootViewController

        if frameAutosaveName.map({ window.setFrameUsingName($0) }) != true {
            window.setContentSize(WorkspaceSplitViewController.initialSize)
            window.center()
        }
        if let frameAutosaveName { window.setFrameAutosaveName(frameAutosaveName) }

        super.init(window: window)
        window.delegate = self
        installUnifiedBackground()
        installPersistenceErrorAlert()

        splitViewController.calendarViewController.onOpenSettings = { [weak self] in
            self?.onOpenSettings?()
        }
        splitViewController.calendarViewController.onSearch = { [weak self] in
            self?.presentQuickCommand()
        }
        installKeyMonitor()
        occlusionObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            self?.syncWindowOcclusionVisibility()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let occlusionObserver {
            NotificationCenter.default.removeObserver(occlusionObserver)
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
        }
    }

    var isVisible: Bool {
        window?.isVisible == true || window?.isMiniaturized == true
    }

    var isUsingNativeLiquidGlass: Bool {
        guard workspaceAppearance == .liquidGlass, let glass = unifiedLiquidGlassView else {
            return false
        }
        return !glass.isHidden
    }

    /// Real onboarding targets exposed by the Workspace window.
    var onboardingSidebarViewController: WorkspaceLeftSidebarViewController { splitViewController.sidebarViewController }
    var onboardingTaskInputView: NSView? { splitViewController.onboardingTaskInputView }
    var onboardingTimelineView: NSView? { splitViewController.onboardingTimelineView }
    var onboardingAnalyticsView: NSView? { splitViewController.onboardingAnalyticsView }
    var onAnalyticsVisibilityChanged: ((Bool) -> Void)? {
        get { splitViewController.onAnalyticsVisibilityChanged }
        set { splitViewController.onAnalyticsVisibilityChanged = newValue }
    }

    func setUpdateBadge(style: WorkspaceCalendarViewController.UpdateBadgeStyle, tooltip: String? = nil) {
        splitViewController.calendarViewController.setUpdateBadge(style: style, tooltip: tooltip)
    }

    func showOrFocus() {
        guard let window else { return }
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        hasOrderedWindowFront = true
        splitViewController.setHostWindowVisible(true)
        onVisibilityChanged?(true)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// Navigate the existing workspace, never writing to persisted content.
    func showWorkspaceStarter(_ step: OnboardingWorkspaceStarter.Step, reviewing: Bool) {
        splitViewController.splitViewItems.first?.isCollapsed = false
        splitViewController.showCalendar()
        if (try? viewModel.calendarMode.value()) == .month { viewModel.navigate(mode: .week) }
        if isSchedulingGuide(step) || (step == .capture && !reviewing) {
            let bucket: WorkspaceBucket = reviewing ? .scheduled : .inbox
            if (try? viewModel.selectedBucket.value()) != bucket { viewModel.navigate(bucket: bucket) }
        }
        showOrFocus()
        let sidebar = splitViewController.sidebarViewController
        switch step {
        case .capture:
            if !reviewing { sidebar.focusQuickCapture() }
        case .schedule(let taskID, _):
            // The user may have looked at another list before opening Settings.
            // Clear a potentially incompatible display filter, not task data.
            if (try? viewModel.selectedListFilterId.value()) != nil {
                viewModel.selectedListFilterId.onNext(nil)
            }
            sidebar.revealWorkspaceStarterTask(taskID)
        case .adjust(let blockID):
            if let block = viewModel.dataProvider.timeBlock(id: blockID) {
                if (try? viewModel.selectedListFilterId.value()) != nil {
                    viewModel.selectedListFilterId.onNext(nil)
                }
                splitViewController.calendarViewController.revealSession(block)
            }
        case .focus, .statistics:
            break
        }
    }

    private func isSchedulingGuide(_ step: OnboardingWorkspaceStarter.Step) -> Bool {
        if case .schedule = step { return true }
        return false
    }

    func showWorkspaceStarterTarget(_ step: OnboardingWorkspaceStarter.Step?, reviewing: Bool) {
        if case .schedule(let id, _) = step, !reviewing, window?.isVisible == true,
           (try? viewModel.selectedBucket.value()) != .inbox {
            // Recovery after Return to Inbox keeps the original task in view
            // without activating the Workspace or modifying the record.
            viewModel.navigate(bucket: .inbox)
            splitViewController.sidebarViewController.revealWorkspaceStarterTask(id)
        }
        guard step != activeWorkspaceStarterTarget else { return }
        activeWorkspaceStarterTarget = step
        splitViewController.calendarViewController.showWorkspaceStarterTarget(step)
        guard case .adjust(let blockID) = step else { return }
        // Let the AppKit drop/row editor finish, then reveal this persisted block
        // once without activating a window or starting a recurring observer.
        DispatchQueue.main.async { [weak self] in
            guard let self, activeWorkspaceStarterTarget == step,
                  let block = viewModel.dataProvider.timeBlock(id: blockID) else { return }
            splitViewController.showCalendar()
            splitViewController.calendarViewController.revealSession(block)
        }
    }

    func toggleWindow() {
        guard let window else { return }
        if window.isVisible && window.isKeyWindow && NSApp.isActive {
            window.performClose(nil)
        } else {
            showOrFocus()
        }
    }

    func navigate(bucket: WorkspaceBucket? = nil, date: Date? = nil, mode: WorkspaceCalendarMode? = nil, itemId: String? = nil) {
        splitViewController.showCalendar()
        viewModel.navigate(bucket: bucket, date: date, mode: mode, itemId: itemId)
        showOrFocus()
    }

    func showAnalytics(period: AnalyticsPeriod) {
        splitViewController.showAnalytics(period: period)
        showOrFocus()
    }

    func windowWillClose(_ notification: Notification) {
        hasOrderedWindowFront = false
        commandPopover?.close()
        splitViewController.setHostWindowVisible(false)
        onWorkspaceStarterHidden?()
        onVisibilityChanged?(false)
    }

    func windowDidMiniaturize(_ notification: Notification) {
        splitViewController.setHostWindowVisible(false)
        onWorkspaceStarterHidden?()
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        guard let window else { return }
        let visible = window.isVisible && !window.isMiniaturized
        splitViewController.setHostWindowVisible(visible)
    }

    private func syncWindowOcclusionVisibility() {
        guard let window, hasOrderedWindowFront else { return }
        let effectiveVisible = window.isVisible && !window.isMiniaturized && window.occlusionState.contains(.visible)
        splitViewController.setHostWindowVisible(effectiveVisible)
    }

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        viewModel.undoManager
    }

    /// One modal at a time: repeated write failures collapse into a single
    /// alert, and a window-less view model never puts up a sheet.
    private func installPersistenceErrorAlert() {
        viewModel.persistenceErrors
            .observe(on: MainScheduler.instance)
            .subscribe(onNext: { [weak self] error in
                guard let self, let window = self.window, window.isVisible else { return }
                guard !self.persistenceAlertPending else { return }
                self.persistenceAlertPending = true
                let alert = NSAlert(error: error)
                alert.beginSheetModal(for: window) { [weak self] _ in
                    self?.persistenceAlertPending = false
                }
            })
            .disposed(by: themeDisposeBag)
    }

    private func installUnifiedBackground() {
        guard let contentView = window?.contentView else { return }

        let host = UnifiedBackgroundHost()
        host.frame = contentView.bounds
        host.autoresizingMask = [.width, .height]
        host.onThemeNeeded = { [weak self] in
            self?.applyUnifiedBackground()
        }
        contentView.addSubview(host, positioned: .below, relativeTo: splitViewController.view)

        unifiedBackgroundView.blendingMode = .behindWindow
        unifiedBackgroundView.state = .active
        unifiedBackgroundView.autoresizingMask = [.width, .height]
        unifiedBackgroundView.frame = contentView.bounds
        contentView.addSubview(unifiedBackgroundView, positioned: .above, relativeTo: host)

        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: contentView.bounds)
            glass.style = .clear
            // Fill the titled window edge-to-edge so the system window chrome owns the corner mask.
            glass.cornerRadius = 0
            glass.tintColor = nil
            glass.autoresizingMask = [.width, .height]
            glass.isHidden = true
            contentView.addSubview(glass, positioned: .above, relativeTo: unifiedBackgroundView)
            unifiedLiquidGlassView = glass
        }
        #endif

        unifiedTintView.wantsLayer = true
        unifiedTintView.autoresizingMask = [.width, .height]
        unifiedTintView.frame = contentView.bounds
        let tintAnchor = unifiedLiquidGlassView ?? unifiedBackgroundView
        contentView.addSubview(unifiedTintView, positioned: .above, relativeTo: tintAnchor)

        viewModel.workspaceAppearance
            .distinctUntilChanged()
            .subscribe(onNext: { [weak self] mode in
                self?.workspaceAppearance = mode
                self?.applyUnifiedBackground()
            })
            .disposed(by: themeDisposeBag)
        viewModel.workspaceGlassBlur
            .distinctUntilChanged()
            .subscribe(onNext: { [weak self] blur in
                self?.workspaceGlassBlur = blur
                self?.applyUnifiedBackground()
            })
            .disposed(by: themeDisposeBag)
        viewModel.workspaceGlassOpacity
            .distinctUntilChanged()
            .subscribe(onNext: { [weak self] opacity in
                self?.workspaceGlassOpacity = opacity
                self?.applyUnifiedBackground()
            })
            .disposed(by: themeDisposeBag)
        applyUnifiedBackground()
    }

    private func applyUnifiedBackground() {
        guard let window else { return }
        let isDark = MarginTheme.isDark(window.effectiveAppearance)
        let blur = workspaceGlassBlur
        let opacity = workspaceGlassOpacity
        let blurAlpha = MarginTheme.glassBlurAlpha(blur)

        let tint: NSColor
        switch workspaceAppearance {
        case .liquidGlass:
            #if compiler(>=6.2)
            if #available(macOS 26.0, *), let glass = unifiedLiquidGlassView as? NSGlassEffectView {
                glass.isHidden = false
                glass.style = .clear
                glass.tintColor = MarginTheme.workspaceLiquidGlassTint(isDark: isDark, opacity: opacity)
                unifiedBackgroundView.isHidden = true
                unifiedBackgroundView.alphaValue = 0
                tint = .clear
            } else {
                unifiedLiquidGlassView?.isHidden = true
                unifiedBackgroundView.isHidden = false
                unifiedBackgroundView.alphaValue = 0.85
                unifiedBackgroundView.material = .underWindowBackground
                tint = MarginTheme.workspaceLiquidGlassTint(isDark: isDark, opacity: opacity) ?? .clear
            }
            #else
            unifiedLiquidGlassView?.isHidden = true
            unifiedBackgroundView.isHidden = false
            unifiedBackgroundView.alphaValue = 0.85
            unifiedBackgroundView.material = .underWindowBackground
            tint = MarginTheme.workspaceLiquidGlassTint(isDark: isDark, opacity: opacity) ?? .clear
            #endif

        case .glass:
            unifiedLiquidGlassView?.isHidden = true
            unifiedBackgroundView.isHidden = blurAlpha <= 0 || opacity >= 100
            unifiedBackgroundView.alphaValue = blurAlpha
            unifiedBackgroundView.material = MarginTheme.workspaceMaterial(isDark: isDark)
            tint = MarginTheme.canvasGlassTint(isDark: isDark, opacity: opacity)

        case .opaque:
            unifiedLiquidGlassView?.isHidden = true
            unifiedBackgroundView.isHidden = true
            unifiedBackgroundView.alphaValue = 0
            tint = MarginTheme.canvasBackground(isDark: isDark)
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        unifiedTintView.layer?.backgroundColor = tint.cgColor
        CATransaction.commit()
    }

    private func presentQuickCommand() {
        guard let contentView = window?.contentView else { return }
        if let commandPopover, commandPopover.isShown {
            commandPopover.close()
            return
        }
        let popover = NSPopover()
        popover.behavior = .transient
        let vc = WorkspaceQuickCommandController(viewModel: viewModel)
        vc.onDismiss = { [weak popover] in
            popover?.close()
        }
        popover.contentViewController = vc
        let anchor = NSRect(x: contentView.bounds.midX - 1, y: contentView.bounds.maxY - 60, width: 2, height: 2)
        popover.show(relativeTo: anchor, of: contentView, preferredEdge: .minY)
        commandPopover = popover
    }

    private func installKeyMonitor() {
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let window, event.window === window else { return event }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let chars = event.charactersIgnoringModifiers?.lowercased()

            if flags == .command, chars == "w" {
                window.performClose(nil)
                return nil
            }
            if flags == .command, chars == "," {
                onOpenSettings?()
                return nil
            }
            if flags == .command, chars == "k" {
                presentQuickCommand()
                return nil
            }
            if flags == .command, chars == "n" {
                splitViewController.sidebarViewController.focusQuickCapture()
                return nil
            }
            if flags == [.command, .shift], chars == "a" {
                splitViewController.toggleAgentChat()
                return nil
            }
            if flags == [.command, .shift], chars == "l", splitViewController.isAgentChatVisible {
                splitViewController.toggleAgentChatHistorySidebar()
                return nil
            }
            let isEditingText = window.firstResponder is NSTextView
            if flags == .command, chars == "z", !isEditingText {
                if viewModel.undoManager.canUndo {
                    viewModel.undoManager.undo()
                    return nil
                }
            }
            if flags == [.command, .shift], chars == "z", !isEditingText {
                if viewModel.undoManager.canRedo {
                    viewModel.undoManager.redo()
                    return nil
                }
            }
            if flags.isEmpty, event.keyCode == 51 || event.keyCode == 117 { // Backspace/Delete when not editing text
                guard !isEditingText,
                      let selectedId = try? viewModel.selectedCalendarItemId.value(),
                      splitViewController.calendarViewController.canDeleteSelection(id: selectedId),
                      let selected = viewModel.calendarItemForSelection(id: selectedId) else { return event }
                if case .focusSession(let focus) = selected {
                    guard !focus.isActive else { return event }
                }
                if viewModel.deleteCalendarItem(selected) {
                    viewModel.selectedCalendarItemId.onNext(nil)
                }
                return nil
            }
            return event
        }
    }
}

private final class WorkspaceWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}
