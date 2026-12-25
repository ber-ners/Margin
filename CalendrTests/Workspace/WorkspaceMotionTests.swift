//
//  WorkspaceMotionTests.swift
//  CalendrTests
//
//  Focused tests for Margin's shared workspace motion primitives.
//

import AppKit
import Testing
@testable import Calendr

@MainActor
struct WorkspaceMotionTests {

    @Test func softSpringHasExactEndpoints() {
        #expect(MarginMotion.softSpring(0) == 0)
        #expect(MarginMotion.softSpring(1) == 1)
        #expect(MarginMotion.softSpring(-1) == 0)
        #expect(MarginMotion.softSpring(2) == 1)
        // Continuous near t=0 (no negative jump) with restrained overshoot.
        let nearStart = MarginMotion.softSpring(0.001)
        #expect(nearStart > 0 && nearStart < 0.02)
        let peak = stride(from: 0.0, through: 1.0, by: 0.02).map { MarginMotion.softSpring($0) }.max() ?? 0
        #expect(peak > 1.0 && peak < 1.1)
    }

    @Test func digitFlipIntrinsicHeightUsesFullAscenderDescenderSpan() {
        let view = DigitFlipView()
        let font = NSFont.systemFont(ofSize: 30, weight: .bold)
        view.font = font
        let expected = ceil(font.ascender - font.descender + 4)
        #expect(view.intrinsicContentSize.height == expected)
        #expect(view.intrinsicContentSize.height > font.ascender + font.descender + 4)
    }

    @Test func motionRunnerCancellationStopsUpdates() {
        let runner = MotionRunner(reduceMotionProvider: { false })
        var updates: [CGFloat] = []
        runner.run("test", timing: .init(duration: 10, curve: .linear)) { updates.append($0) }
        runner.cancel("test")
        #expect(!runner.isAnimating("test"))
        #expect(updates.isEmpty)
    }

    @Test func motionRunnerFinishAllCommitsTarget() {
        let runner = MotionRunner(reduceMotionProvider: { false })
        var finalValue: CGFloat = 0
        var completions = 0
        runner.run("test", timing: .init(duration: 10, curve: .linear), update: { finalValue = $0 }, completion: { completions += 1 })
        runner.finishAll()
        #expect(finalValue == 1)
        #expect(completions == 1)
        #expect(!runner.isAnimating("test"))
    }

    @Test func motionRunnerReduceMotionCommitsImmediately() {
        let runner = MotionRunner(reduceMotionProvider: { true })
        var finalValue: CGFloat = 0
        var completions = 0
        runner.run("test", timing: .init(duration: 10, curve: .linear), update: { finalValue = $0 }, completion: { completions += 1 })
        #expect(finalValue == 1)
        #expect(completions == 1)
        #expect(!runner.isAnimating("test"))
    }

    @Test func circularRevealMaxRadiusCoversAllCorners() {
        let bounds = CGRect(x: 0, y: 0, width: 300, height: 400)
        #expect(CircularRevealGeometry.maxRadius(from: .zero, in: bounds) == 500)
        #expect(CircularRevealGeometry.maxRadius(from: CGPoint(x: 150, y: 200), in: bounds) == 250)
    }

    @Test func circularRevealEvenOddMaskContainsOuterBoundsAndCutsCenter() {
        let bounds = CGRect(x: 0, y: 0, width: 200, height: 200)
        let center = CGPoint(x: 100, y: 100)
        let startPath = CircularRevealGeometry.evenOddMaskPath(bounds: bounds, center: center, radius: 0)
        let endPath = CircularRevealGeometry.evenOddMaskPath(bounds: bounds, center: center, radius: 50)
        #expect(!endPath.contains(center, using: .evenOdd))
        #expect(endPath.contains(CGPoint(x: 10, y: 10), using: .evenOdd))

        // Start and end paths must have identical CGPath element counts so Core Animation
        // interpolates the circular cutout cleanly instead of snapping.
        func elementCount(_ path: CGPath) -> Int {
            var count = 0
            path.applyWithBlock { _ in count += 1 }
            return count
        }
        #expect(elementCount(startPath) == elementCount(endPath))
        #expect(startPath.contains(CGPoint(x: 10, y: 10), using: .evenOdd))
    }

    @Test func circularRevealReduceMotionSkipsOverlayAndAppliesChange() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 150),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        var applied = false
        CircularRevealTransition.perform(
            targets: [.init(window: window, origin: CGPoint(x: 50, y: 50))],
            reduceMotion: true
        ) {
            applied = true
        }
        #expect(applied)
        #expect(window.contentView?.subviews.contains(where: { $0 is CircularRevealOverlayView }) == false)
    }

    @Test func hoverTiltClampsNormalizedOffsetAndAngles() {
        let bounds = CGRect(x: 0, y: 0, width: 200, height: 100)
        let clamped = HoverTiltGeometry.normalizedOffset(for: CGPoint(x: 400, y: -100), in: bounds)
        #expect(clamped == CGPoint(x: 1, y: -1))

        let centered = HoverTiltGeometry.normalizedOffset(for: CGPoint(x: 100, y: 50), in: bounds)
        #expect(centered == .zero)

        let maxDeg = HoverTiltGeometry.defaultMaxAngleDegrees
        #expect(maxDeg >= 2.0 && maxDeg <= 3.5)
        let angles = HoverTiltGeometry.rotationAngles(normalized: clamped, maxAngleDegrees: maxDeg, isFlipped: true)
        let maxRad = maxDeg * .pi / 180
        #expect(abs(angles.pitchX - maxRad) < 0.0001)
        #expect(abs(angles.yawY - maxRad) < 0.0001)

        #expect(HoverTiltGeometry.spotlightAlpha(isDark: true, boosted: true) > HoverTiltGeometry.spotlightAlpha(isDark: true, boosted: false))
        #expect(HoverTiltGeometry.spotlightAlpha(isDark: true, boosted: true) > HoverTiltGeometry.spotlightAlpha(isDark: false, boosted: true))
    }

    @Test func darkGlassCardRimHasCrispTopHighlightAndSoftBottom() {
        let darkIdle = MarginTheme.cardRimColors(isDark: true, isHovered: false)
        let darkHover = MarginTheme.cardRimColors(isDark: true, isHovered: true)
        #expect(darkIdle.top.alphaComponent > darkIdle.mid.alphaComponent)
        #expect(darkIdle.mid.alphaComponent > darkIdle.bottom.alphaComponent)
        #expect(darkHover.top.alphaComponent > darkIdle.top.alphaComponent)

        let lightIdle = MarginTheme.cardRimColors(isDark: false, isHovered: false)
        #expect(lightIdle.top.alphaComponent > lightIdle.bottom.alphaComponent)

        let dockDark = EdgeDockTheme.rimGradientColors(isDark: true, floatBoost: 0)
        let dockDarkFloat = EdgeDockTheme.rimGradientColors(isDark: true, floatBoost: 1)
        #expect(dockDark.top.alphaComponent > dockDark.bottom.alphaComponent)
        #expect(dockDarkFloat.top.alphaComponent > dockDark.top.alphaComponent)
    }

    @Test func staggeredDisclosureCapsDelayAndRespectsReduceMotion() {
        #expect(MarginMotion.staggeredFraction(progress: 0, index: 0, count: 5, reduceMotion: false) == 0)
        #expect(MarginMotion.staggeredFraction(progress: 1, index: 4, count: 5, reduceMotion: false) == 1)

        // Adjacent items stagger in order during reveal.
        let first = MarginMotion.staggeredFraction(progress: 0.35, index: 0, count: 4, reduceMotion: false)
        let last = MarginMotion.staggeredFraction(progress: 0.35, index: 3, count: 4, reduceMotion: false)
        #expect(first > last)

        // Large item counts still cap total spread at staggerMaxTotalDelay (120ms).
        let capStart = CGFloat(MarginMotion.staggerMaxTotalDelay / MarginMotion.disclosure.duration)
        let lateItemStart = MarginMotion.staggeredFraction(progress: capStart + 0.05, index: 20, count: 21, reduceMotion: false)
        #expect(lateItemStart > 0)

        // Vertical offset stays subtle (<= 6pt) and hits 0 at completion.
        #expect(MarginMotion.staggerMaxOffsetY <= 6)
        #expect(MarginMotion.staggeredOffsetY(fraction: 1, reduceMotion: false) == 0)
        #expect(MarginMotion.staggeredOffsetY(fraction: 0, reduceMotion: false) == MarginMotion.staggerMaxOffsetY)

        // Reduce motion disables stagger delay and vertical offset.
        #expect(MarginMotion.staggeredFraction(progress: 0.4, index: 3, count: 4, reduceMotion: true) == 0.4)
        #expect(MarginMotion.staggeredOffsetY(fraction: 0.2, reduceMotion: true) == 0)
    }
}
