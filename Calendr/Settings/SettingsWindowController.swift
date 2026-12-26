//
//  SettingsWindowController.swift
//  Calendr
//
//  Standalone non-modal window controller for Settings.
//

import AppKit

final class SettingsWindowController: NSWindowController, NSWindowDelegate {

    let settingsViewController: SettingsViewController
    var onClose: (() -> Void)?

    var visibleWindow: NSWindow? {
        window?.isVisible == true ? window : nil
    }

    init(
        contentViewController: SettingsViewController,
        autosaveName: String? = "MarginSettingsWindow"
    ) {
        self.settingsViewController = contentViewController

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: contentViewController.preferredContentSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = contentViewController.title ?? Strings.Settings.title
        window.contentMinSize = NSSize(width: 660, height: 410)
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace]
        window.contentViewController = contentViewController

        if let autosaveName {
            if !window.setFrameUsingName(autosaveName) {
                window.setContentSize(contentViewController.preferredContentSize)
                window.center()
            }
            window.setFrameAutosaveName(autosaveName)
        } else {
            window.setContentSize(contentViewController.preferredContentSize)
            window.center()
        }

        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(tab: SettingsTab) {
        settingsViewController.select(tab)
        showOrFocus()
    }

    func showOrFocus() {
        guard let window else { return }
        if settingsViewController.displayedPage == nil {
            settingsViewController.select(settingsViewController.selectedTab)
        }
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        settingsViewController.setPresented(true)
    }

    /// Navigation, not a simulated click on the close control. Hide the exact
    /// window owned by this controller before giving the Workspace the key.
    func dismissForWorkspaceGuide() {
        window?.orderOut(nil)
        settingsViewController.setPresented(false)
        settingsViewController.releaseDisplayedPage()
        onClose?()
    }

    func windowWillClose(_ notification: Notification) {
        settingsViewController.setPresented(false)
        settingsViewController.releaseDisplayedPage()
        onClose?()
    }
}
