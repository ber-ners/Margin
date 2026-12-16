import Foundation
import Testing
@testable import Calendr

struct HoverIntentTests {
    /// Deadlines are caller-supplied wall-clock seconds; compare with tolerance to avoid
    /// binary floating-point drift in literals such as 0.05 or 0.09.
    private static func expectDeadline(_ actual: TimeInterval?, _ expected: TimeInterval) {
        #expect(actual != nil)
        if let actual {
            #expect(abs(actual - expected) < 1e-9)
        }
    }

    @Test func initialBubbleOpenWaitsSeventyMilliseconds() {
        var intent = HoverIntent()
        #expect(intent.reveal() == [.reveal])
        let hover = EdgeDockState.Input(inRail: true, cellIndex: 1)

        #expect(intent.update(hover, now: 0) == [])
        #expect(intent.snapshot.candidate == 1)
        #expect(intent.snapshot.candidateSince == 0)
        #expect(intent.snapshot.cell == nil)
        Self.expectDeadline(intent.nextDeadline(for: hover), 0.07)
        #expect(intent.update(hover, now: 0.069) == [])
        #expect(intent.update(hover, now: 0.07) == [.bubble(1)])
        #expect(intent.snapshot.cell == 1)
        #expect(intent.snapshot.candidate == nil)
        #expect(intent.nextDeadline(for: hover) == nil)
    }

    @Test func switchingCellsIsImmediateOnceTheBubbleIsOpen() {
        var intent = HoverIntent()
        #expect(intent.reveal() == [.reveal])
        let first = EdgeDockState.Input(inRail: true, cellIndex: 1)
        #expect(intent.update(first, now: 5) == [])
        #expect(intent.update(first, now: 5.07) == [.bubble(1)])

        let second = EdgeDockState.Input(inRail: true, cellIndex: 2)
        #expect(intent.update(second, now: 5.071) == [.bubble(2)])
        #expect(intent.snapshot.cell == 2)
        #expect(intent.snapshot.candidate == nil)
        #expect(intent.nextDeadline(for: second) == nil)
        #expect(intent.update(second, now: 5.5) == [])
    }

    @Test func corridorProtectsTheRailDuringRailToBubbleTransitions() {
        var intent = HoverIntent()
        #expect(intent.reveal() == [.reveal])
        let cell = EdgeDockState.Input(inRail: true, cellIndex: 0)
        #expect(intent.update(cell, now: 0) == [])
        #expect(intent.update(cell, now: 0.07) == [.bubble(0)])

        // Dropping the cell index while entering the bubble must not arm a hide timer.
        let bubble = EdgeDockState.Input(inBubble: true)
        #expect(intent.update(bubble, now: 0.1) == [])
        #expect(intent.snapshot.leaveSince == nil)
        #expect(intent.nextDeadline(for: bubble) == nil)

        // Bubble -> corridor -> rail stays revealed well past the hide delay.
        let corridor = EdgeDockState.Input(inCorridor: true)
        #expect(intent.update(corridor, now: 0.6) == [])
        #expect(intent.snapshot.leaveSince == nil)
        #expect(intent.nextDeadline(for: corridor) == nil)
        #expect(intent.snapshot.revealed)

        // Only a genuine leave arms the deadline and closes the open bubble.
        #expect(intent.update(.init(), now: 1) == [])
        #expect(intent.snapshot.leaveSince == 1)
        Self.expectDeadline(intent.nextDeadline(for: .init()), 1.32)
        #expect(intent.update(.init(), now: 1.32) == [.bubble(nil), .retract])
        #expect(!intent.snapshot.revealed)
    }

    @Test func guidedBubbleSurvivesTheCrossWindowTravelWithoutChangingUserPin() {
        var intent = HoverIntent()
        #expect(intent.reveal() == [.reveal])
        intent.focusCell(3)
        intent.holdCurrentBubbleForGuide()
        let workspacePoint = EdgeDockState.Input()
        let otherRailCell = EdgeDockState.Input(inRail: true, cellIndex: 1)
        #expect(intent.update(workspacePoint, now: 0) == [])
        #expect(intent.update(workspacePoint, now: 10) == [])
        #expect(intent.update(otherRailCell, now: 11) == [])
        #expect(intent.snapshot.cell == 3 && !intent.snapshot.pinned)
        #expect(intent.nextDeadline(for: workspacePoint) == nil)
        intent.focusCell(nil) // The guide dismisses on Start, Back, or Exit.
        #expect(intent.update(workspacePoint, now: 12) == [])
        #expect(intent.update(workspacePoint, now: 12.32) == [.retract])
        #expect(!intent.snapshot.revealed)
    }

    @Test func resetRestoresFreshHiddenStateAndDropsPendingIntent() {
        var intent = HoverIntent()
        #expect(intent.reveal() == [.reveal])
        let hover = EdgeDockState.Input(inRail: true, cellIndex: 3)
        #expect(intent.update(hover, now: 2) == [])
        intent.focusCell(2)
        #expect(intent.update(.init(), now: 3) == [])
        #expect(intent.snapshot.cell == 2)
        #expect(intent.snapshot.leaveSince == 3)

        intent.reset()
        #expect(intent.snapshot == EdgeDockState.Snapshot())
        #expect(intent.nextDeadline(for: hover) == nil)
        #expect(intent.update(hover, now: 4) == [])

        let trigger = EdgeDockState.Input(inTrigger: true)
        #expect(intent.update(trigger, now: 4) == [])
        Self.expectDeadline(intent.nextDeadline(for: trigger), 4.14)
        #expect(intent.update(trigger, now: 4.14) == [.reveal])
    }

    @Test func retractClosesBubbleThenRailAndIsIdempotent() {
        var intent = HoverIntent()
        #expect(intent.retract() == [])
        #expect(intent.reveal() == [.reveal])
        #expect(intent.retract() == [.retract])
        #expect(intent.retract() == [])

        #expect(intent.reveal() == [.reveal])
        intent.focusCell(4)
        #expect(intent.retract() == [.bubble(nil), .retract])
        #expect(intent.snapshot == EdgeDockState.Snapshot())
    }

    @Test func setAlwaysRevealsOnceAndRetractKeepsTheRailOpen() {
        var intent = HoverIntent()
        #expect(intent.setAlways(false) == [])
        #expect(intent.setAlways(true) == [.reveal])
        #expect(intent.snapshot.always)
        #expect(intent.snapshot.revealed)

        intent.focusCell(1)
        #expect(intent.retract() == [.bubble(nil)])
        #expect(intent.snapshot.revealed)
        #expect(intent.snapshot.always)

        #expect(intent.setAlways(false) == [])
        #expect(intent.retract() == [.retract])
        #expect(!intent.snapshot.revealed)
    }

    @Test func togglePinOnWrappedStateKeepsRailOpenUntilUnpinned() {
        // HoverIntent exposes reveal/retract/setAlways; pinning stays on the wrapped
        // EdgeDockState, whose snapshot is the state HoverIntent reads each sample.
        var state = EdgeDockState()
        #expect(state.togglePin() == [.reveal])
        #expect(state.snapshot.pinned)
        #expect(state.snapshot.revealed)

        // A pinned rail neither arms nor fires the hide deadline.
        #expect(state.tick(input: .init(), now: 0) == [])
        #expect(state.tick(input: .init(), now: 3) == [])
        #expect(state.snapshot.revealed)
        #expect(state.snapshot.leaveSince == nil)

        #expect(state.togglePin() == [])
        #expect(!state.snapshot.pinned)
        #expect(state.snapshot.leaveSince == nil)
        #expect(state.tick(input: .init(), now: 4) == [])
        #expect(state.tick(input: .init(), now: 4.32) == [.retract])
        #expect(!state.snapshot.revealed)

        #expect(state.togglePin() == [.reveal])
        #expect(state.snapshot.pinned)
        #expect(state.retract() == [.retract])
        #expect(!state.snapshot.pinned)
    }

    @Test func nextDeadlineTracksDwellAndPeekDelays() {
        let timing = EdgeDockTiming(revealDelayMs: 200, peekRevealDelayMs: 50, hideDelayMs: 400, bubbleDelayMs: 90)
        var intent = HoverIntent(timing: timing)

        let trigger = EdgeDockState.Input(inTrigger: true)
        #expect(intent.nextDeadline(for: trigger) == nil)
        #expect(intent.update(trigger, now: 1) == [])
        #expect(intent.snapshot.dwellSince == 1)
        Self.expectDeadline(intent.nextDeadline(for: trigger), 1.2)
        #expect(intent.update(trigger, now: 1.199) == [])
        #expect(intent.update(trigger, now: 1.2) == [.reveal])
        #expect(intent.nextDeadline(for: trigger) == nil)

        intent.reset()
        let peek = EdgeDockState.Input(inPeek: true)
        #expect(intent.update(peek, now: 3) == [])
        Self.expectDeadline(intent.nextDeadline(for: peek), 3.05)
        #expect(intent.update(peek, now: 3.05) == [.reveal])

        intent.reset()
        let both = EdgeDockState.Input(inTrigger: true, inPeek: true)
        #expect(intent.update(both, now: 5) == [])
        Self.expectDeadline(intent.nextDeadline(for: both), 5.05)
    }

    @Test func nextDeadlineTracksCandidateAndLeaveDelays() {
        let timing = EdgeDockTiming(revealDelayMs: 200, peekRevealDelayMs: 50, hideDelayMs: 400, bubbleDelayMs: 90)
        var intent = HoverIntent(timing: timing)
        #expect(intent.reveal() == [.reveal])

        let cell = EdgeDockState.Input(inRail: true, cellIndex: 2)
        #expect(intent.nextDeadline(for: cell) == nil)
        #expect(intent.update(cell, now: 10) == [])
        Self.expectDeadline(intent.nextDeadline(for: cell), 10.09)
        #expect(intent.update(cell, now: 10.09) == [.bubble(2)])
        #expect(intent.nextDeadline(for: cell) == nil)

        #expect(intent.update(.init(), now: 20) == [])
        #expect(intent.snapshot.leaveSince == 20)
        Self.expectDeadline(intent.nextDeadline(for: .init()), 20.4)
        #expect(intent.update(.init(), now: 20.4) == [.bubble(nil), .retract])
    }

    @Test func nextDeadlineKeepsAlwaysModeOpenUnlessABubbleIsShowing() {
        let timing = EdgeDockTiming(hideDelayMs: 400)
        var intent = HoverIntent(timing: timing)
        #expect(intent.setAlways(true) == [.reveal])

        #expect(intent.update(.init(), now: 30) == [])
        #expect(intent.nextDeadline(for: .init()) == nil)

        intent.focusCell(1)
        #expect(intent.update(.init(), now: 31) == [])
        Self.expectDeadline(intent.nextDeadline(for: .init()), 31.4)
        #expect(intent.update(.init(), now: 31.4) == [.bubble(nil)])
        #expect(intent.snapshot.revealed)
        #expect(intent.nextDeadline(for: .init()) == nil)
    }
}
