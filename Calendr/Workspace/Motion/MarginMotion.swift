//
//  MarginMotion.swift
//  Calendr
//
//  Unified motion tokens for the Workspace window. Durations only — visual
//  values (colors, fonts, sizes) stay in MarginTheme and at their call sites.
//

import AppKit

enum MarginMotion {

    struct Timing {
        let duration: TimeInterval
        let easing: (CGFloat) -> CGFloat
    }

    // MARK: - Tokens

    static let press = Timing(duration: 0.08, easing: easeOutCubic)
    static let hover = Timing(duration: 0.12, easing: easeOutCubic)
    static let focus = Timing(duration: 0.18, easing: easeOutCubic)
    static let selection = Timing(duration: 0.20, easing: easeInOutCubic)
    static let disclosure = Timing(duration: 0.22, easing: easeOutCubic)
    static let reveal = Timing(duration: 0.24, easing: easeOutCubic)
    static let navigation = Timing(duration: 0.26, easing: easeInOutCubic)
    static let reflow = Timing(duration: 0.28, easing: easeInOutCubic)
    static let drop = Timing(duration: 0.30, easing: easeOutCubic)
    static let morph = Timing(duration: 0.32, easing: easeInOutCubic)
    static let digitFlip = Timing(duration: 0.32, easing: linear)

    /// The two phases of a digit flip. Their sum is `digitFlip.duration`.
    static let digitFlipFirstPhase: TimeInterval = 0.14
    static let digitFlipSecondPhase: TimeInterval = 0.18

    // MARK: - Reduce Motion

    static var reduceMotionEnabled: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    static func move(_ layer: CALayer, to rect: CGRect, animated: Bool) {
        guard layer.frame != rect else { return }
        let from = layer.presentation()?.position ?? layer.position
        let hasPosition = !layer.bounds.isEmpty
        layer.removeAnimation(forKey: "position")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.frame = rect
        CATransaction.commit()
        guard hasPosition, animated, !reduceMotionEnabled else { return }
        let slide = CABasicAnimation(keyPath: "position")
        slide.fromValue = NSValue(point: from)
        slide.toValue = NSValue(point: layer.position)
        slide.duration = selection.duration
        slide.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(slide, forKey: "position")
    }

    static func fill(_ layer: CALayer?, with color: NSColor, timing: Timing) {
        guard let layer, layer.backgroundColor != color.cgColor else { return }
        let from = layer.presentation()?.backgroundColor ?? layer.backgroundColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.backgroundColor = color.cgColor
        CATransaction.commit()
        guard let from, !reduceMotionEnabled else { return }
        let fade = CABasicAnimation(keyPath: "backgroundColor")
        fade.fromValue = from
        fade.toValue = color.cgColor
        fade.duration = timing.duration
        layer.add(fade, forKey: "fill")
    }

    // MARK: - Easing (low rebound, low visual noise)

    static func linear(_ t: CGFloat) -> CGFloat { t }

    static func easeInCubic(_ t: CGFloat) -> CGFloat {
        t * t * t
    }

    static func easeOutCubic(_ t: CGFloat) -> CGFloat {
        1 - pow(1 - t, 3)
    }

    static func easeInQuad(_ t: CGFloat) -> CGFloat {
        t * t
    }

    static func easeOutQuad(_ t: CGFloat) -> CGFloat {
        1 - (1 - t) * (1 - t)
    }

    static func easeInOutCubic(_ t: CGFloat) -> CGFloat {
        t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
    }

    /// A restrained spring: slight overshoot, settling quickly.
    static func softSpring(_ t: CGFloat) -> CGFloat {
        let overshoot: CGFloat = 1.12
        let p = min(1, max(0, t))
        return 1 - pow(1 - p, 3) * cos(p * .pi * 2) * overshoot
    }

    // MARK: - Interpolation

    static func lerp(_ from: CGFloat, _ to: CGFloat, _ progress: CGFloat) -> CGFloat {
        from + (to - from) * progress
    }

    static func lerp(_ from: CGPoint, _ to: CGPoint, _ progress: CGFloat) -> CGPoint {
        CGPoint(x: lerp(from.x, to.x, progress), y: lerp(from.y, to.y, progress))
    }

    static func lerp(_ from: CGRect, _ to: CGRect, _ progress: CGFloat) -> CGRect {
        CGRect(
            x: lerp(from.origin.x, to.origin.x, progress),
            y: lerp(from.origin.y, to.origin.y, progress),
            width: lerp(from.width, to.width, progress),
            height: lerp(from.height, to.height, progress)
        )
    }

    static func lerp(_ from: [CGFloat], _ to: [CGFloat], _ progress: CGFloat) -> [CGFloat] {
        guard from.count == to.count else { return to }
        return zip(from, to).map { lerp($0, $1, progress) }
    }
}
