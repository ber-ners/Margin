//
//  PopoverTests.swift
//  CalendrTests
//

import AppKit
import Testing
@testable import Calendr

@Suite(.serialized)
struct PopoverTests {

    private final class DelegateSpy: NSObject, PopoverDelegate {
        var didShowCount = 0
        func popoverDidShow() { didShowCount += 1 }
    }

    @Test @MainActor func delayedShow_keepsTransientPopoverAliveUntilPresented() async throws {
        let anchorWindow = NSWindow(
            contentRect: NSRect(x: 200, y: 500, width: 120, height: 24),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        let anchorButton = NSButton(frame: NSRect(x: 0, y: 0, width: 120, height: 24))
        anchorWindow.contentView = anchorButton
        anchorWindow.orderFront(nil)

        let contentVC = NSViewController()
        contentVC.view = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 160))

        let spy = DelegateSpy()
        let initialCount = NSApp.popovers.count

        // Intentionally mirror MainViewController: do NOT retain `popover` externally.
        do {
            let popover = Popover()
            popover.contentViewController = contentVC
            popover.delegate = spy
            popover.show(from: anchorButton, delay: .milliseconds(1))
        }

        // Yield MainActor so DispatchQueue.main.asyncAfter can fire.
        let deadline = Date().addingTimeInterval(1.0)
        while spy.didShowCount == 0, Date() < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(spy.didShowCount == 1)
        #expect(NSApp.popovers.count == initialCount + 1)

        // Clean up the presented popover window so later tests start cleanly.
        if let presented = NSApp.popovers.last, let window = contentVC.view.window {
            presented.behavior = .transient
            window.performClose(nil)
        }
        anchorWindow.orderOut(nil)
    }
}
