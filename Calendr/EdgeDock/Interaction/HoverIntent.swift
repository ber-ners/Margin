import Foundation

/// Keeps one state machine for wake, cell intent, corridor protection, and retraction.
struct HoverIntent {
    private let timing: EdgeDockTiming
    private var state: EdgeDockState

    init(timing: EdgeDockTiming = .init()) {
        self.timing = timing
        state = EdgeDockState(timing: timing)
    }

    var snapshot: EdgeDockState.Snapshot { state.snapshot }

    mutating func update(_ input: EdgeDockState.Input, now: TimeInterval) -> [EdgeDockState.Effect] {
        state.tick(input: input, now: now)
    }

    /// A stationary pointer only needs another sample while a dwell or leave deadline is pending.
    func nextDeadline(for input: EdgeDockState.Input) -> TimeInterval? {
        if let since = snapshot.dwellSince {
            let delay = input.inPeek ? min(timing.peekRevealDelayMs, timing.revealDelayMs) : timing.revealDelayMs
            return since + TimeInterval(delay) / 1_000
        }
        if let since = snapshot.candidateSince {
            return since + TimeInterval(timing.bubbleDelayMs) / 1_000
        }
        if let since = snapshot.leaveSince, !(snapshot.always || snapshot.pinned) || snapshot.cell != nil {
            return since + TimeInterval(timing.hideDelayMs) / 1_000
        }
        return nil
    }

    mutating func reveal(pinned: Bool = false) -> [EdgeDockState.Effect] { state.reveal(pinned: pinned) }
    mutating func retract() -> [EdgeDockState.Effect] { state.retract() }
    mutating func setAlways(_ always: Bool) -> [EdgeDockState.Effect] { state.setAlways(always) }
    mutating func focusCell(_ index: Int?) { state.focusCell(index) }
    mutating func holdCurrentBubbleForGuide() { state.holdCurrentBubbleForGuide() }

    mutating func reset() {
        state = EdgeDockState(timing: timing)
    }
}
