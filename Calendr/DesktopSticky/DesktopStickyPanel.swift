//
//  DesktopStickyPanel.swift
//  Calendr
//
//  Borderless, non-activating AppKit NSPanel supporting two public macOS layers:
//  - `.desktop`: pinned directly above desktop icons, beneath all regular windows
//  - `.floating`: lightweight always-on-top corner widget
//  Supports drag-to-reposition with optional position lock.
//  Public macOS APIs only.
//

import AppKit

final class DesktopStickyPanel: NSPanel {

    var isPositionLocked = false
    var onOriginCommitted: ((CGPoint) -> Void)?

    private var dragStartScreenPoint: CGPoint?
    private var dragStartOrigin: CGPoint?

    init(size: CGSize) {
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        minSize = NSSize(width: 120, height: 120)
        maxSize = NSSize(width: 600, height: 800)
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovable = false
        isMovableByWindowBackground = false
        acceptsMouseMovedEvents = true
        applyLayerMode(.desktop)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func applyLayerMode(_ mode: DesktopStickyLayerMode) {
        level = mode.windowLevel
        collectionBehavior = mode.collectionBehavior
    }

    func beginDrag(with event: NSEvent) {
        guard !isPositionLocked else { return }
        dragStartScreenPoint = NSEvent.mouseLocation
        dragStartOrigin = frame.origin
    }

    func continueDrag(with event: NSEvent) {
        guard !isPositionLocked,
              let startMouse = dragStartScreenPoint,
              let startOrigin = dragStartOrigin
        else { return }
        let current = NSEvent.mouseLocation
        let proposed = CGPoint(
            x: startOrigin.x + (current.x - startMouse.x),
            y: startOrigin.y + (current.y - startMouse.y)
        )
        let targetScreen = NSScreen.screens.first(where: { $0.frame.contains(current) }) ?? screen ?? NSScreen.main
        let clamped = targetScreen.map {
            DesktopStickyPlacement.clampedOrigin(proposed, size: frame.size, in: $0.visibleFrame)
        } ?? proposed
        setFrameOrigin(clamped)
    }

    func endDrag() {
        guard dragStartScreenPoint != nil else { return }
        dragStartScreenPoint = nil
        dragStartOrigin = nil
        onOriginCommitted?(frame.origin)
    }
}
