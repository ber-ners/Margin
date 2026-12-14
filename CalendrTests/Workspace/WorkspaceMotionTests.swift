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
}
