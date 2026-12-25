//
//  MarginMotion.swift
//  Calendr
//
//  Shared timing for the workspace, Edge Dock and menu bar. Visual
//  values (colors, fonts, sizes) stay in MarginTheme and at their call sites.
//

import AppKit

enum MarginMotion {

    struct Timing {
        enum Curve {
            case easeOut, easeInOut, linear
        }

        let duration: TimeInterval
        let curve: Curve

        func easing(_ progress: CGFloat) -> CGFloat {
            switch curve {
            case .easeOut: return MarginMotion.easeOutCubic(progress)
            case .easeInOut: return MarginMotion.easeInOutCubic(progress)
            case .linear: return progress
            }
        }

        var mediaTiming: CAMediaTimingFunction {
            switch curve {
            case .easeOut: return CAMediaTimingFunction(controlPoints: 1.0 / 3, 1, 2.0 / 3, 1)
            case .easeInOut: return CAMediaTimingFunction(controlPoints: 0.645, 0.045, 0.355, 1)
            case .linear: return CAMediaTimingFunction(name: .linear)
            }
        }

        /// A reversal continues from the displayed fraction, without replaying a full transition.
        func remaining(from: CGFloat, to: CGFloat, animated: Bool = true) -> Timing {
            let fraction = animated ? min(1, abs(to - from)) : 0
            return Timing(duration: duration * fraction, curve: curve)
        }
    }

    // MARK: - Tokens

    static let press = Timing(duration: 0.08, curve: .easeOut)
    static let hover = Timing(duration: 0.12, curve: .easeOut)
    static let focus = Timing(duration: 0.18, curve: .easeOut)
    static let selection = Timing(duration: 0.20, curve: .easeInOut)
    static let disclosure = Timing(duration: 0.22, curve: .easeOut)
    static let reveal = Timing(duration: 0.24, curve: .easeOut)
    static let navigation = Timing(duration: 0.26, curve: .easeInOut)
    static let reflow = Timing(duration: 0.28, curve: .easeInOut)
    static let drop = Timing(duration: 0.30, curve: .easeOut)
    static let morph = Timing(duration: 0.32, curve: .easeInOut)

    /// The two phases of a digit flip. Their sum is `digitFlip.duration`.
    static let digitFlipFirstPhase: TimeInterval = 0.14
    static let digitFlipSecondPhase: TimeInterval = 0.18
    static let digitFlip = Timing(duration: digitFlipFirstPhase + digitFlipSecondPhase, curve: .linear)
    static let progress = Timing(duration: 0.32, curve: .easeOut)
    static let dockUnfurl = Timing(duration: 0.60, curve: .easeOut)

    // MARK: - Reduce Motion

    private final class ReduceMotionCache {
        static let shared = ReduceMotionCache()

        private let lock = NSLock()
        private var cached: Bool

        private init() {
            cached = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            NSWorkspace.shared.notificationCenter.addObserver(
                self,
                selector: #selector(optionsDidChange),
                name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
                object: nil
            )
        }

        var isEnabled: Bool {
            lock.withLock { cached }
        }

        @objc private func optionsDidChange() {
            let value = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            lock.withLock { cached = value }
        }
    }

    static var reduceMotionEnabled: Bool {
        ReduceMotionCache.shared.isEnabled
    }

    static func canAnimate(in view: NSView) -> Bool {
        guard let window = view.window, window.isVisible, window.alphaValue > 0.01 else {
            return false
        }
        return !view.isHiddenOrHasHiddenAncestor && !reduceMotionEnabled
    }

    static func move(_ layer: CALayer, to rect: CGRect, animated: Bool) {
        if !animated || reduceMotionEnabled { layer.removeAnimation(forKey: "position") }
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
        slide.timingFunction = selection.mediaTiming
        layer.add(slide, forKey: "position")
    }

    static func fill(_ layer: CALayer?, with color: NSColor, timing: Timing, animated: Bool = true) {
        guard let layer else { return }
        let animate = animated && !reduceMotionEnabled
        if !animate { layer.removeAnimation(forKey: "fill") }
        guard layer.backgroundColor != color.cgColor else { return }
        let from = layer.presentation()?.backgroundColor ?? layer.backgroundColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.backgroundColor = color.cgColor
        CATransaction.commit()
        guard let from, animate else { return }
        let fade = CABasicAnimation(keyPath: "backgroundColor")
        fade.fromValue = from
        fade.toValue = color.cgColor
        fade.duration = timing.duration
        fade.timingFunction = timing.mediaTiming
        layer.add(fade, forKey: "fill")
    }

    // MARK: - Easing (low rebound, low visual noise)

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

    /// A restrained spring: continuous from 0 with slight overshoot, settling quickly.
    static func softSpring(_ t: CGFloat) -> CGFloat {
        let p = min(1, max(0, t))
        guard p > 0, p < 1 else { return p }
        return 1 - pow(1 - p, 3) * exp(-2.5 * p) * cos(p * .pi * 2)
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

    // MARK: - Staggered Reveal

    static let staggerStepDelay: TimeInterval = 0.03
    static let staggerMaxTotalDelay: TimeInterval = 0.12
    static let staggerMaxOffsetY: CGFloat = 4

    /// Computes a bounded staggered reveal fraction (`0...1`) for item `index`
    /// out of `count`. Adjacent items trail by `stepDelay`, capped so the last
    /// item never starts later than `maxTotalDelay`.
    static func staggeredFraction(
        progress: CGFloat,
        index: Int,
        count: Int,
        totalDuration: TimeInterval = disclosure.duration,
        stepDelay: TimeInterval = staggerStepDelay,
        maxTotalDelay: TimeInterval = staggerMaxTotalDelay,
        reduceMotion: Bool = reduceMotionEnabled
    ) -> CGFloat {
        let clamped = min(1, max(0, progress))
        if reduceMotion || count <= 1 || totalDuration <= 0 {
            return clamped
        }
        let maxIndex = max(1, count - 1)
        let effectiveStep = min(stepDelay, maxTotalDelay / TimeInterval(maxIndex))
        let totalSpread = min(maxTotalDelay, effectiveStep * TimeInterval(maxIndex))
        let startFraction = CGFloat((effectiveStep * TimeInterval(max(0, min(index, maxIndex)))) / totalDuration)
        let span = max(0.001, 1 - CGFloat(totalSpread / totalDuration))
        return min(1, max(0, (clamped - startFraction) / span))
    }

    /// Vertical settle offset in points for a staggered item (`maxOffsetY` -> `0`).
    static func staggeredOffsetY(
        fraction: CGFloat,
        maxOffsetY: CGFloat = staggerMaxOffsetY,
        reduceMotion: Bool = reduceMotionEnabled
    ) -> CGFloat {
        if reduceMotion { return 0 }
        let clamped = min(1, max(0, fraction))
        return maxOffsetY * (1 - clamped)
    }
}
