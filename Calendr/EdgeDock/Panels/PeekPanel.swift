//
//  PeekPanel.swift
//  Calendr
//
//  Created for Margin Edge Dock (Phase 1).
//  Public macOS APIs only.
//

import AppKit

/// Edge handle panel (`~10pt` wide) that sits at the screen edge in Auto-Hide mode
/// and wakes the Rail when the pointer enters the handle zone.
final class PeekPanel: EdgeDockPanel {

    /// Active handle bounds in the panel's Top-Left window coordinate space,
    /// used to keep transparent margins from visually leaking or intercepting events.
    private(set) var handleRectInWindow: CGRect = .zero

    /// Peek stays flush against the monitor bezel with a narrow half-pill handle.
    override var supportsLiquidGlassSurface: Bool { false }

    init(contentRect: CGRect = .zero, hasShadow: Bool = false) {
        super.init(
            contentRect: contentRect,
            material: .hudWindow,
            hasShadow: hasShadow,
            allowsKeyFocus: false
        )
    }

    /// Updates the peek handle shape and its active hit/visual bounds inside the panel.
    func updateHandleShape(
        path: CGPath,
        strokePath: CGPath? = nil,
        handleRectInWindow: CGRect,
        size: CGSize,
        scale: CGFloat,
        maskImage: NSImage? = nil
    ) {
        let panelBounds = CGRect(origin: .zero, size: size)
        let clampedHandleRect = panelBounds.isEmpty
            ? handleRectInWindow
            : panelBounds.intersection(handleRectInWindow)
        self.handleRectInWindow = clampedHandleRect.isNull ? .zero : clampedHandleRect
        applyShape(path: path, strokePath: strokePath, size: size, scale: scale, maskImage: maskImage)
    }

    /// Dynamically updates the handle dimensions (e.g. `6x72 <-> 8x80`) within the panel bounds (e.g. `10x88`)
    /// without clipping the `maskImage` or `CAShapeLayer` stroke.
    func updateHandleSize(
        side: EdgeDockSide,
        handleWidth: CGFloat,
        handleLength: CGFloat,
        panelSize: CGSize,
        scale: CGFloat
    ) {
        let clampedWidth = max(0, min(panelSize.width, handleWidth))
        let clampedLength = max(0, min(panelSize.height, handleLength))
        let originX = side == .left ? 0 : panelSize.width - clampedWidth
        let originY = (panelSize.height - clampedLength) / 2
        let handleRect = CGRect(x: originX, y: originY, width: clampedWidth, height: clampedLength)

        let path = EdgeDockShapes.peekPath(
            width: panelSize.width,
            height: panelSize.height,
            side: side,
            handleWidth: clampedWidth,
            handleLength: clampedLength
        )
        let strokePath = EdgeDockShapes.peekPath(
            width: panelSize.width,
            height: panelSize.height,
            side: side,
            open: true,
            handleWidth: clampedWidth,
            handleLength: clampedLength
        )

        updateHandleShape(
            path: path,
            strokePath: strokePath,
            handleRectInWindow: handleRect,
            size: panelSize,
            scale: scale
        )
    }
}
