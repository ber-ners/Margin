//
//  CircularRevealTransition.swift
//  Calendr
//
//  Snapshot-backed circular reveal transition for appearance and window-style
//  switches. Pure AppKit / Core Animation, event-driven, zero idle timers.
//

import AppKit
import QuartzCore

enum CircularRevealGeometry {

    /// Maximum Euclidean distance from `origin` to any corner of `bounds`,
    /// guaranteeing the expanding circle covers the entire view.
    static func maxRadius(from origin: CGPoint, in bounds: CGRect) -> CGFloat {
        let corners = [
            CGPoint(x: bounds.minX, y: bounds.minY),
            CGPoint(x: bounds.maxX, y: bounds.minY),
            CGPoint(x: bounds.minX, y: bounds.maxY),
            CGPoint(x: bounds.maxX, y: bounds.maxY)
        ]
        var maxDistance: CGFloat = 0
        for corner in corners {
            let dx = corner.x - origin.x
            let dy = corner.y - origin.y
            maxDistance = max(maxDistance, hypot(dx, dy))
        }
        return maxDistance
    }

    /// Even-odd mask path covering `bounds` except for a circular cutout centered
    /// at `center` with the given `radius`. Always emits the ellipse subpath (with
    /// a sub-pixel minimum radius) so `CAShapeLayer` `path` animations keep
    /// matching subpath and Bezier element counts from start to end.
    static func evenOddMaskPath(bounds: CGRect, center: CGPoint, radius: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.addRect(bounds)
        let r = max(0.01, radius)
        let ellipseRect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
        path.addEllipse(in: ellipseRect)
        return path
    }
}

/// Non-interactive overlay hosting a pre-switch window snapshot masked by an
/// expanding circular cutout so the newly applied theme reveals outward.
final class CircularRevealOverlayView: NSView {

    private let maskLayer = CAShapeLayer()
    private let revealCenter: CGPoint
    private let timing: MarginMotion.Timing
    private var resizeObserver: NSObjectProtocol?
    private(set) var isCancelled = false

    fileprivate init(
        snapshot: CGImage,
        frame: NSRect,
        center: CGPoint,
        scale: CGFloat,
        isFlippedGeometry: Bool,
        timing: MarginMotion.Timing
    ) {
        self.revealCenter = center
        self.timing = timing
        super.init(frame: frame)

        autoresizingMask = [.width, .height]

        let rootLayer = CALayer()
        rootLayer.frame = bounds
        rootLayer.isGeometryFlipped = isFlippedGeometry
        rootLayer.contents = snapshot
        rootLayer.contentsScale = max(1, scale)
        rootLayer.contentsGravity = .resize

        maskLayer.fillRule = .evenOdd
        maskLayer.frame = bounds
        maskLayer.contentsScale = max(1, scale)
        maskLayer.isGeometryFlipped = isFlippedGeometry
        maskLayer.path = CircularRevealGeometry.evenOddMaskPath(
            bounds: bounds,
            center: center,
            radius: 0
        )
        rootLayer.mask = maskLayer
        layer = rootLayer
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let resizeObserver {
            NotificationCenter.default.removeObserver(resizeObserver)
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let resizeObserver {
            NotificationCenter.default.removeObserver(resizeObserver)
            self.resizeObserver = nil
        }
        guard let window else { return }
        resizeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            self?.cancelAndRemove()
        }
    }

    fileprivate func startReveal(completion: @escaping () -> Void) {
        guard !isCancelled, superview != nil, !bounds.isEmpty else {
            cancelAndRemove()
            completion()
            return
        }

        let startPath = CircularRevealGeometry.evenOddMaskPath(
            bounds: bounds,
            center: revealCenter,
            radius: 0
        )
        let endRadius = CircularRevealGeometry.maxRadius(from: revealCenter, in: bounds)
        let endPath = CircularRevealGeometry.evenOddMaskPath(
            bounds: bounds,
            center: revealCenter,
            radius: endRadius
        )

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        maskLayer.frame = bounds
        maskLayer.path = endPath
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, !self.isCancelled else { return }
            self.cancelAndRemove()
            completion()
        }

        let animation = CABasicAnimation(keyPath: "path")
        animation.fromValue = startPath
        animation.toValue = endPath
        animation.duration = timing.duration
        animation.timingFunction = timing.mediaTiming
        maskLayer.add(animation, forKey: "circularReveal")
        CATransaction.commit()
    }

    func cancelAndRemove() {
        guard !isCancelled else { return }
        isCancelled = true
        maskLayer.removeAllAnimations()
        if let resizeObserver {
            NotificationCenter.default.removeObserver(resizeObserver)
            self.resizeObserver = nil
        }
        removeFromSuperview()
    }
}

enum CircularRevealTransition {

    struct Target {
        let window: NSWindow
        /// Center in `window.contentView` coordinates; defaults to the content view's center.
        let origin: CGPoint?

        init(window: NSWindow, origin: CGPoint? = nil) {
            self.window = window
            self.origin = origin
        }
    }

    private static let activeOverlays = NSMapTable<NSWindow, CircularRevealOverlayView>.weakToWeakObjects()

    /// Snapshots each visible target window, runs `applyChange` immediately so the
    /// new theme takes effect underneath, then expands a circular cutout from each
    /// target's origin. Skips snapshots entirely when Reduce Motion is enabled.
    static func perform(
        targets: [Target],
        timing: MarginMotion.Timing = MarginMotion.reflow,
        reduceMotion: Bool = MarginMotion.reduceMotionEnabled,
        applyChange: () -> Void
    ) {
        if reduceMotion {
            cancelAll(in: targets.map(\.window))
            applyChange()
            return
        }

        var overlays: [(window: NSWindow, overlay: CircularRevealOverlayView)] = []
        overlays.reserveCapacity(targets.count)

        for target in targets {
            let window = target.window
            cancel(on: window)

            guard window.isVisible,
                  let contentView = window.contentView,
                  !contentView.bounds.isEmpty,
                  let snapshot = captureSnapshot(of: contentView)
            else { continue }

            let bounds = contentView.bounds
            let center = target.origin ?? CGPoint(x: bounds.midX, y: bounds.midY)
            let overlay = CircularRevealOverlayView(
                snapshot: snapshot,
                frame: bounds,
                center: center,
                scale: window.backingScaleFactor,
                isFlippedGeometry: contentView.isFlipped,
                timing: timing
            )
            contentView.addSubview(overlay, positioned: .above, relativeTo: nil)
            activeOverlays.setObject(overlay, forKey: window)
            overlays.append((window, overlay))
        }

        applyChange()

        guard !overlays.isEmpty else { return }

        // Allow the newly applied appearance / layer colors to commit one frame
        // underneath the snapshot before the expanding cutout begins.
        DispatchQueue.main.async {
            for (window, overlay) in overlays {
                guard !overlay.isCancelled else { continue }
                overlay.startReveal { [weak window, weak overlay] in
                    guard let window, let overlay, activeOverlays.object(forKey: window) === overlay else { return }
                    activeOverlays.removeObject(forKey: window)
                }
            }
        }
    }

    static func cancel(on window: NSWindow) {
        if let existing = activeOverlays.object(forKey: window) {
            activeOverlays.removeObject(forKey: window)
            existing.cancelAndRemove()
        }
    }

    private static func cancelAll(in windows: [NSWindow]) {
        windows.forEach(cancel(on:))
    }

    private static func captureSnapshot(of view: NSView) -> CGImage? {
        let bounds = view.bounds
        guard !bounds.isEmpty,
              let rep = view.bitmapImageRepForCachingDisplay(in: bounds)
        else { return nil }
        view.cacheDisplay(in: bounds, to: rep)
        return rep.cgImage
    }
}
