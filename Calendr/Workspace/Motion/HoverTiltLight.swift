//
//  HoverTiltLight.swift
//  Calendr
//
//  Restrained, event-driven hover spotlight + subtle 3D tilt for focused AppKit
//  card views. Computes pointer offsets in the card's untransformed parent
//  coordinate space to avoid hover boundary jitter. Zero idle timers, zero
//  dynamic shadow animations, disabled when Reduce Motion is enabled.
//

import AppKit
import QuartzCore

enum HoverTiltGeometry {

    static let defaultMaxAngleDegrees: CGFloat = 2.8
    static let defaultPerspective: CGFloat = 650

    /// Returns the peak opacity for the radial hover spotlight.
    static func spotlightAlpha(isDark: Bool, boosted: Bool = false) -> CGFloat {
        if isDark {
            return boosted ? 0.14 : 0.08
        }
        return boosted ? 0.09 : 0.045
    }

    /// Returns pointer coordinates normalized to `[-1, 1]` relative to `bounds` center.
    static func normalizedOffset(for point: CGPoint, in bounds: CGRect) -> CGPoint {
        guard bounds.width > 0, bounds.height > 0 else { return .zero }
        let nx = ((point.x - bounds.midX) / (bounds.width / 2))
        let ny = ((point.y - bounds.midY) / (bounds.height / 2))
        return CGPoint(
            x: max(-1, min(1, nx)),
            y: max(-1, min(1, ny))
        )
    }

    /// Returns `(pitchX, yawY)` rotation angles in radians clamped to `maxAngleDegrees`.
    static func rotationAngles(
        normalized: CGPoint,
        maxAngleDegrees: CGFloat = defaultMaxAngleDegrees,
        isFlipped: Bool = true
    ) -> (pitchX: CGFloat, yawY: CGFloat) {
        let clampedX = max(-1, min(1, normalized.x))
        let clampedY = max(-1, min(1, normalized.y))
        let maxRad = max(0, maxAngleDegrees) * .pi / 180
        // Slight tilt toward the cursor so the card catches the specular light.
        let sign: CGFloat = isFlipped ? -1 : 1
        let pitchX = clampedY * maxRad * sign
        let yawY = clampedX * maxRad
        return (pitchX, yawY)
    }

    /// Builds a perspective 3D rotation transform centered at the visual middle
    /// of the card regardless of the backing layer's `anchorPoint`.
    static func tiltTransform(
        size: CGSize,
        anchorPoint: CGPoint,
        pitchX: CGFloat,
        yawY: CGFloat,
        perspective: CGFloat = defaultPerspective
    ) -> CATransform3D {
        let dx = size.width * (0.5 - anchorPoint.x)
        let dy = size.height * (0.5 - anchorPoint.y)

        var transform = CATransform3DMakeTranslation(dx, dy, 0)
        if perspective > 0 {
            transform.m34 = -1 / perspective
        }
        transform = CATransform3DRotate(transform, pitchX, 1, 0, 0)
        transform = CATransform3DRotate(transform, yawY, 0, 1, 0)
        transform = CATransform3DTranslate(transform, -dx, -dy, 0)
        return transform
    }
}

/// Manages a low-alpha radial spotlight overlay and subtle 3D hover tilt on a
/// single AppKit card view.
final class HoverTiltLightController {

    private weak var targetView: NSView?
    private let spotlightLayer = CAGradientLayer()
    private let maxAngleDegrees: CGFloat
    private let cornerRadius: CGFloat
    private var isDark = false
    private var isActive = false
    private var enterAnimationEnd: CFTimeInterval = 0

    init(
        view: NSView,
        cornerRadius: CGFloat = 10,
        maxAngleDegrees: CGFloat = HoverTiltGeometry.defaultMaxAngleDegrees
    ) {
        self.targetView = view
        self.cornerRadius = cornerRadius
        self.maxAngleDegrees = maxAngleDegrees

        view.wantsLayer = true

        spotlightLayer.type = .radial
        spotlightLayer.cornerRadius = cornerRadius
        spotlightLayer.masksToBounds = true
        spotlightLayer.opacity = 0
        spotlightLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        spotlightLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        spotlightLayer.zPosition = 10
        updateAppearance(isDark: false)
        view.layer?.addSublayer(spotlightLayer)
    }

    func updateLayout() {
        guard let view = targetView else { return }
        let targetFrame = view.bounds
        guard spotlightLayer.frame != targetFrame || spotlightLayer.cornerRadius != cornerRadius else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        spotlightLayer.frame = targetFrame
        spotlightLayer.cornerRadius = cornerRadius
        CATransaction.commit()
    }

    func updateAppearance(isDark: Bool) {
        self.isDark = isDark
        let alpha = HoverTiltGeometry.spotlightAlpha(isDark: isDark)
        let bright = NSColor.white.withAlphaComponent(alpha).cgColor
        let clear = NSColor.white.withAlphaComponent(0).cgColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        spotlightLayer.colors = [bright, clear]
        spotlightLayer.locations = [0.0, 1.0]
        CATransaction.commit()
    }

    func updateHover(locationInWindow: NSPoint) {
        guard let view = targetView,
              let layer = view.layer,
              !view.bounds.isEmpty
        else { return }

        guard !MarginMotion.reduceMotionEnabled else {
            reset(animated: false)
            return
        }

        // Convert inside the untransformed parent coordinate frame so 3D rotation
        // never shifts hit coordinates and causes hover jitter.
        let localPoint: CGPoint
        if let superview = view.superview, superview.isFlipped == view.isFlipped {
            let parentPoint = superview.convert(locationInWindow, from: nil)
            localPoint = CGPoint(
                x: parentPoint.x - view.frame.minX,
                y: parentPoint.y - view.frame.minY
            )
        } else {
            localPoint = view.convert(locationInWindow, from: nil)
        }

        let bounds = view.bounds
        let normalized = HoverTiltGeometry.normalizedOffset(for: localPoint, in: bounds)
        let angles = HoverTiltGeometry.rotationAngles(
            normalized: normalized,
            maxAngleDegrees: maxAngleDegrees,
            isFlipped: view.isFlipped
        )
        let targetTransform = HoverTiltGeometry.tiltTransform(
            size: bounds.size,
            anchorPoint: layer.anchorPoint,
            pitchX: angles.pitchX,
            yawY: angles.yawY
        )

        let unitX = max(0, min(1, localPoint.x / bounds.width))
        let unitY = max(0, min(1, localPoint.y / bounds.height))
        let spotRadius: CGFloat = 0.65
        let endPoint = CGPoint(
            x: unitX + spotRadius,
            y: unitY + spotRadius
        )

        if spotlightLayer.frame != bounds {
            updateLayout()
        }

        let now = CACurrentMediaTime()
        let canAnimate = MarginMotion.canAnimate(in: view)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        spotlightLayer.startPoint = CGPoint(x: unitX, y: unitY)
        spotlightLayer.endPoint = endPoint

        if !isActive {
            isActive = true
            enterAnimationEnd = canAnimate ? now + MarginMotion.hover.duration : 0
            animateOpacity(to: 1, animated: canAnimate)
            animateTransform(to: targetTransform, duration: MarginMotion.hover.duration, animated: canAnimate)
        } else {
            spotlightLayer.opacity = 1
            let remaining = enterAnimationEnd - now
            if canAnimate, remaining > 0.016 {
                // Blend smoothly into live pointer tracking during the brief enter transition.
                animateTransform(to: targetTransform, duration: remaining, animated: true)
            } else {
                // Once settled, lock 3D tilt directly to the specular highlight with zero CA spam.
                layer.removeAnimation(forKey: "hoverTilt")
                layer.transform = targetTransform
            }
        }
        CATransaction.commit()
    }

    func reset(animated: Bool = true) {
        guard let view = targetView, let layer = view.layer else { return }
        let shouldAnimate = animated && MarginMotion.canAnimate(in: view)
        isActive = false
        enterAnimationEnd = 0

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        animateTransform(to: CATransform3DIdentity, duration: MarginMotion.hover.duration, animated: shouldAnimate)
        animateOpacity(to: 0, animated: shouldAnimate)
        if !shouldAnimate {
            layer.removeAnimation(forKey: "hoverTilt")
            spotlightLayer.removeAnimation(forKey: "spotlightOpacity")
        }
        CATransaction.commit()
    }

    private func animateTransform(to target: CATransform3D, duration: TimeInterval, animated: Bool) {
        guard let layer = targetView?.layer else { return }
        let from = layer.presentation()?.transform ?? layer.transform
        layer.transform = target
        guard animated else { return }
        let animation = CABasicAnimation(keyPath: "transform")
        animation.fromValue = from
        animation.toValue = target
        animation.duration = duration
        animation.timingFunction = MarginMotion.hover.mediaTiming
        layer.add(animation, forKey: "hoverTilt")
    }

    private func animateOpacity(to target: Float, animated: Bool) {
        let from = spotlightLayer.presentation()?.opacity ?? spotlightLayer.opacity
        spotlightLayer.opacity = target
        guard animated else { return }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = from
        animation.toValue = target
        animation.duration = MarginMotion.hover.duration
        animation.timingFunction = MarginMotion.hover.mediaTiming
        spotlightLayer.add(animation, forKey: "spotlightOpacity")
    }
}
