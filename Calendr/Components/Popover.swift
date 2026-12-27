//
//  Popover.swift
//  Calendr
//
//  Created by Paker on 14/04/24.
//

import AppKit

private var popovers: [Popover] = []
private var pendingPopovers: [Popover] = []

extension NSApplication {
    var popovers: [Popover] {
        self == NSApp ? Calendr.popovers : []
    }
}

@objc protocol PopoverDelegate {
    @objc optional func popoverWillShow()
    @objc optional func popoverDidShow()
    @objc optional func popoverWillClose()
    @objc optional func popoverDidClose()
}

class Popover: NSObject, PopoverWindowDelegate {

    enum Behavior {
        case transient
        case permanent
    }

    private static let cornerMask12 = NSImage.mask(withCornerRadius: 12)

    private var window: PopoverWindow?
    private var isClosing = false
    private var isRepositioning = false
    private var frameObserver: Any?
    private var pendingShowWorkItem: DispatchWorkItem?

    var contentViewController: NSViewController?
    weak var delegate: PopoverDelegate?
    var behavior: Behavior = .transient

    func resignKey() {
        window?.resignKey()
    }

    func show(from view: NSView, spacing: CGFloat = 0) {
        cancelPendingShow()
        present(from: view, edge: .maxY, spacing: spacing, single: true)
    }

    func show(from view: NSView, spacing: CGFloat = 0, delay: DispatchTimeInterval) {
        schedulePresent(after: delay) { [weak self, weak view] in
            guard let self, let view else { return }
            self.show(from: view, spacing: spacing)
        }
    }

    func push(from view: NSView, spacing: CGFloat = 0) {
        cancelPendingShow()
        present(from: view, edge: .minX, spacing: spacing, single: false)
    }

    func push(from view: NSView, spacing: CGFloat = 0, delay: DispatchTimeInterval) {
        schedulePresent(after: delay) { [weak self, weak view] in
            guard let self, let view else { return }
            self.push(from: view, spacing: spacing)
        }
    }

    private func schedulePresent(after delay: DispatchTimeInterval, _ action: @escaping () -> Void) {
        cancelPendingShow()
        let work = DispatchWorkItem { [weak self] in
            // Keep `self` strongly retained until `action()` hands ownership to `popovers`.
            guard let self else { return }
            self.pendingShowWorkItem = nil
            pendingPopovers.removeAll { $0 == self }
            action()
        }
        pendingShowWorkItem = work
        pendingPopovers.append(self)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func cancelPendingShow() {
        pendingShowWorkItem?.cancel()
        pendingShowWorkItem = nil
        pendingPopovers.removeAll { $0 == self }
    }

    func present(from view: NSView, edge: NSRectEdge, spacing: CGFloat, single: Bool) {

        guard view.window != nil else { return }

        if let window {
            return window.move(to: view, edge: edge, spacing: spacing)
        }

        if single {
            Popover.closeAll()
        }

        guard let contentViewController else { return }

        delegate?.popoverWillShow?()

        let contentView = contentViewController.view.forAutoLayout()

        let container = NSVisualEffectView()
        container.state = .active
        container.maskImage = Self.cornerMask12
        container.addSubview(contentView)
        container.edges(equalTo: contentView)

        let window = PopoverWindow(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.contentView = container
        window.isOpaque = false
        window.backgroundColor = .clear
        window.collectionBehavior = .moveToActiveSpace
        window.level = .popUpMenu
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = false
        window.animationBehavior = .none
        window._delegate = self

        // Layout and anchor before revealing so the panel never flashes at (0, 0).
        window.layoutIfNeeded()
        window.move(to: view, edge: edge, spacing: spacing)

        frameObserver = window.observe(\.frame) { [weak self, weak view] window, _ in
            guard let self, !self.isRepositioning, let view, view.window != nil else { return }
            self.isRepositioning = true
            defer { self.isRepositioning = false }
            window.move(to: view, edge: edge, spacing: spacing)
        }

        let animate = !MarginMotion.reduceMotionEnabled
        if animate {
            window.alphaValue = 0
        }
        window.activate()
        if animate {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = MarginMotion.hover.duration
                context.timingFunction = MarginMotion.hover.mediaTiming
                window.animator().alphaValue = 1
            }
        }

        delegate?.popoverDidShow?()

        self.window = window

        popovers.append(self)
    }

    private var isMouseInside: Bool {
        guard let window else { return false }
        return NSMouseInRect(NSEvent.mouseLocation, window.frame, false)
    }

    static func closeAll(force: Bool = false) {
        guard !BuildConfig.isTesting else {
            return
        }
        guard Thread.isMainThread else {
            DispatchQueue.main.sync { closeAll(force: force) }
            return
        }
        let pending = pendingPopovers
        pendingPopovers.removeAll()
        for popover in pending {
            popover.cancelPendingShow()
        }
        for popover in popovers {
            if force {
                popover.window?.close()
            } else {
                popover.window?.performClose(nil)
            }
        }
    }

    func windowDidResignKey(_ notification: Notification) {

        guard !isClosing else {
            return
        }

        guard !isMouseInside else {
            return
        }

        window?.performClose(nil)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        behavior == .transient
    }

    func windowWillClose(_ notification: Notification) {
        isClosing = true
        let wasTop = popovers.last == self

        delegate?.popoverWillClose?()
        popovers.removeAll { $0 == self }
        delegate?.popoverDidClose?()

        guard wasTop, let newTop = popovers.last?.window else {
            return
        }

        DispatchQueue.main.async {
            if !newTop.isKeyWindow {
                newTop.performClose(nil)
            }
        }
    }
}

@objc protocol PopoverWindowDelegate: NSWindowDelegate {
    @objc optional func windowDidClose()
}

private class PopoverWindow: NSPanel {

    override weak var delegate: NSWindowDelegate? {
        set {
            assert(newValue == nil)
            _delegate = nil
        }
        get { _delegate }
    }

    weak var _delegate: PopoverWindowDelegate? {
        didSet {
            super.delegate = _delegate
        }
    }

    override var canBecomeKey: Bool {
        return true
    }

    override var canBecomeMain: Bool {
        return false
    }

    override var acceptsFirstResponder: Bool {
        return true
    }

    override func cancelOperation(_ sender: Any?) {
        performClose(nil)
    }

    override func performClose(_ sender: Any?) {
        guard delegate?.windowShouldClose?(self) != false else {
            return
        }
        close()
    }

    override func close() {
        super.close()
        _delegate?.windowDidClose?()
    }

    func activate() {
        makeKeyAndOrderFront(nil)
        makeFirstResponder(nil)
    }

    func move(to anchor: NSView, edge: NSRectEdge, spacing: CGFloat) {

        if let origin = relativePosition(to: anchor, edge: edge, spacing: spacing) {
            setFrameOrigin(origin)
        }
    }

    private func relativePosition(to view: NSView, edge: NSRectEdge, spacing: CGFloat) -> NSPoint? {

        guard let viewWindow = view.window, let screen = viewWindow.screen else {
            return nil
        }

        struct Limits {
            let minX: CGFloat
            let maxX: CGFloat
            let minY: CGFloat
            let maxY: CGFloat
        }

        let limit = Limits(
            minX: screen.visibleFrame.minX,
            maxX: screen.visibleFrame.maxX - frame.width,
            minY: screen.visibleFrame.minY,
            maxY: screen.visibleFrame.maxY - frame.height
        )

        // screen coordinates are inverted
        let viewFrame = viewWindow.convertToScreen(view.convert(view.bounds, to: nil))

        var position: NSPoint?

        let centerX = min(limit.maxX, max(limit.minX, viewFrame.midX - frame.width / 2))
        let centerY = min(limit.maxY, max(limit.minY, viewFrame.midY - frame.height / 2))

        switch edge {
        case .minX:
            position = NSPoint(x: max(limit.minX, viewFrame.minX - frame.width - spacing), y: centerY)
        case .maxX:
            position = NSPoint(x: min(limit.maxX, viewFrame.maxX + spacing), y: centerY)
        case .minY:
            position = NSPoint(x: centerX, y: max(limit.minY, min(limit.maxY, viewFrame.maxY + spacing)))
        case .maxY:
            position = NSPoint(x: centerX, y: min(limit.maxY, max(limit.minY, viewFrame.minY - frame.height - spacing)))
        default:
            break
        }

        return position
    }
}

private extension NSImage {

    static func mask(withCornerRadius radius: CGFloat) -> NSImage {

        let image = NSImage(size: NSSize(width: radius * 2, height: radius * 2), flipped: false) {
            NSBezierPath(roundedRect: $0, xRadius: radius, yRadius: radius).fill()
            NSColor.black.set()
            return true
        }

        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch

        return image
    }
}
