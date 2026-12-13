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

    var onVisibilityChanged: ((Bool) -> Void)?
    var onOpenSettings: (() -> Void)?

    let viewModel: WorkspaceViewModel
    private let splitViewController: WorkspaceSplitViewController
    private var localKeyMonitor: Any?
    private weak var commandPopover: NSPopover?

    init(viewModel: WorkspaceViewModel, analyticsProvider: TimeAnalyticsProviding) {
        self.viewModel = viewModel
        self.splitViewController = WorkspaceSplitViewController(
            viewModel: viewModel,
            analyticsProvider: analyticsProvider
        )

        let window = WorkspaceWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1120, height: 720),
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
        window.collectionBehavior = [.moveToActiveSpace]
        window.contentViewController = splitViewController

        if !window.setFrameUsingName("MarginWorkspaceWindow") {
            window.setContentSize(NSSize(width: 1120, height: 720))
            window.center()
        }
        window.setFrameAutosaveName("MarginWorkspaceWindow")

        super.init(window: window)
        window.delegate = self

        splitViewController.calendarViewController.onOpenSettings = { [weak self] in
            self?.onOpenSettings?()
        }
        splitViewController.calendarViewController.onSearch = { [weak self] in
            self?.presentQuickCommand()
        }
        installKeyMonitor()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
        }
    }

    var isVisible: Bool {
        window?.isVisible == true || window?.isMiniaturized == true
    }

    func showOrFocus() {
        guard let window else { return }
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        onVisibilityChanged?(true)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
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
        commandPopover?.close()
        onVisibilityChanged?(false)
    }

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        viewModel.undoManager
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
                      splitViewController.calendarViewController.view.alphaValue > 0.5,
                      let selectedId = try? viewModel.selectedCalendarItemId.value(),
                      let selected = viewModel.calendarItemForSelection(id: selectedId) else { return event }
                if case .focusSession(let focus) = selected {
                    guard !focus.isActive else { return event }
                }
                viewModel.deleteCalendarItem(selected)
                viewModel.selectedCalendarItemId.onNext(nil)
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
