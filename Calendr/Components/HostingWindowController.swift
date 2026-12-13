//
//  HostingWindowController.swift
//  Calendr
//
//  Created by Paker on 23/10/2025.
//

import SwiftUI

protocol HostingWindowControllerDelegate: AnyObject {

    func requestWindowClose() -> Bool
}

class HostingWindowController<RootView: View>: NSHostingController<RootView>, NSWindowDelegate {

    weak var delegate: HostingWindowControllerDelegate?

    var isResizable = true

    private var isFirstLayout = true
    private var retainedWindow: NSWindow?
    private var localKeyMonitor: Any?

    override init(rootView: RootView) {
        super.init(rootView: rootView)

        title = ""
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        removeKeyMonitor()
    }

    // IMPORTANT: loadView and viewDidLoad are never called here

    func presentWindow() {
        if let window = retainedWindow ?? view.window {
            if window.isMiniaturized {
                window.deminiaturize(nil)
            }
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }

        let window = NSWindow(contentViewController: self)
        window.styleMask = isResizable ? [.titled, .closable, .resizable] : [.titled, .closable]
        window.title = title ?? ""
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace]
        window.delegate = self
        window.center()
        retainedWindow = window
        installKeyMonitor(for: window)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func closeWindow() {
        if let window = retainedWindow ?? view.window {
            window.close()
        } else {
            dismiss(nil)
        }
    }

    override func viewWillAppear() {
        super.viewWillAppear()

        NSApp.activate(ignoringOtherApps: true)
    }

    func windowDidResize(_ notification: Notification) {
        guard isFirstLayout else {
            return
        }
        isFirstLayout = false

        guard let window = view.window else {
            return assertionFailure()
        }
        window.center()
        if window.isVisible {
            window.makeKey()
        }

        if !isResizable {
            window.styleMask.remove(.resizable)
        }
    }

    override func cancelOperation(_ sender: Any?) {
        view.window?.performClose(sender)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        delegate?.requestWindowClose() != false
    }

    func windowWillClose(_ notification: Notification) {
        removeKeyMonitor()
        retainedWindow = nil
    }

    private func installKeyMonitor(for window: NSWindow) {
        removeKeyMonitor()
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak window] event in
            guard let window, event.window === window, window.attachedSheet == nil else {
                return event
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let chars = event.charactersIgnoringModifiers?.lowercased()
            if flags == .command, chars == "w" {
                window.performClose(nil)
                return nil
            }
            return event
        }
    }

    private func removeKeyMonitor() {
        guard let localKeyMonitor else { return }
        NSEvent.removeMonitor(localKeyMonitor)
        self.localKeyMonitor = nil
    }
}
