import Foundation

// Adapted from Token Monitor. See the MIT notice in EdgeDockMetrics.swift.

/// The caller supplies pointer observations and time, then applies effects in order.
public struct EdgeDockState {
    public struct Input: Equatable {
        public var dragging: Bool
        public var inTrigger: Bool
        public var inPeek: Bool
        public var inWake: Bool
        public var inRail: Bool
        public var inBubble: Bool
        public var inCorridor: Bool
        public var cellIndex: Int?

        public init(
            dragging: Bool = false, inTrigger: Bool = false, inPeek: Bool = false, inWake: Bool = false,
            inRail: Bool = false, inBubble: Bool = false, inCorridor: Bool = false, cellIndex: Int? = nil
        ) {
            self.dragging = dragging
            self.inTrigger = inTrigger
            self.inPeek = inPeek
            self.inWake = inWake
            self.inRail = inRail
            self.inBubble = inBubble
            self.inCorridor = inCorridor
            self.cellIndex = cellIndex
        }
    }

    public enum Effect: Equatable {
        case reveal
        case retract
        case bubble(Int?)
    }

    public struct Snapshot: Equatable {
        public fileprivate(set) var revealed = false
        public fileprivate(set) var pinned = false
        fileprivate var holdsGuideBubble = false
        public fileprivate(set) var always = false
        public fileprivate(set) var dwellSince: TimeInterval?
        public fileprivate(set) var leaveSince: TimeInterval?
        public fileprivate(set) var cell: Int?
        public fileprivate(set) var candidate: Int?
        public fileprivate(set) var candidateSince: TimeInterval?
    }

    public private(set) var snapshot = Snapshot()
    private let timing: EdgeDockTiming

    public init(timing: EdgeDockTiming = .init()) {
        self.timing = timing
    }

    /// `now` is in seconds from a caller-supplied monotonic clock.
    public mutating func tick(input: Input, now: TimeInterval) -> [Effect] {
        if input.dragging {
            snapshot.dwellSince = nil
            snapshot.leaveSince = nil
            clearCandidate()
            return []
        }

        if !snapshot.revealed {
            return tickHidden(input: input, now: now)
        }

        // This holds the actual bubble, not the rail's ordinary user pin.
        if snapshot.holdsGuideBubble { return [] }

        let insideDock = input.inRail || input.inBubble || input.inCorridor
        let holdsRail = snapshot.pinned || snapshot.always
        if insideDock || input.inTrigger {
            snapshot.leaveSince = nil
        } else if !holdsRail {
            let since = snapshot.leaveSince ?? now
            snapshot.leaveSince = since
            if hasElapsed(timing.hideDelayMs, since: since, now: now) {
                return retract()
            }
        }

        if input.inRail, let index = input.cellIndex {
            return hoverCell(index, now: now)
        }

        clearCandidate()
        if !insideDock, !input.inTrigger {
            // Pinned and always-visible rails still dismiss their bubbles after the pointer leaves.
            if holdsRail, snapshot.cell != nil {
                let since = snapshot.leaveSince ?? now
                snapshot.leaveSince = since
                if hasElapsed(timing.hideDelayMs, since: since, now: now) {
                    focusCell(nil)
                    return [.bubble(nil)]
                }
            }
        }
        return []
    }

    public mutating func reveal(pinned: Bool = false) -> [Effect] {
        snapshot.pinned = pinned
        guard !snapshot.revealed else { return [] }
        snapshot.revealed = true
        resetIntent()
        return [.reveal]
    }

    public mutating func retract() -> [Effect] {
        guard snapshot.revealed else { return [] }
        let closeBubble: [Effect] = snapshot.cell == nil ? [] : [.bubble(nil)]
        snapshot.pinned = false
        if snapshot.always {
            focusCell(nil)
            return closeBubble
        }
        snapshot.revealed = false
        resetIntent()
        return closeBubble + [.retract]
    }

    public mutating func togglePin() -> [Effect] {
        guard snapshot.revealed else { return reveal(pinned: true) }
        snapshot.pinned.toggle()
        snapshot.leaveSince = nil
        return []
    }

    public mutating func setAlways(_ always: Bool) -> [Effect] {
        snapshot.always = always
        return always && !snapshot.revealed ? reveal() : []
    }

    /// Updates the cell immediately when the caller opens or closes a bubble directly.
    public mutating func focusCell(_ index: Int?) {
        snapshot.cell = index
        if index == nil { snapshot.holdsGuideBubble = false }
        clearCandidate()
        snapshot.leaveSince = nil
    }

    mutating func holdCurrentBubbleForGuide() {
        guard snapshot.revealed, snapshot.cell != nil else { return }
        snapshot.holdsGuideBubble = true
        snapshot.leaveSince = nil
        clearCandidate()
    }

    public mutating func clampCell(count: Int) -> [Effect] {
        if let candidate = snapshot.candidate, candidate < 0 || candidate >= count {
            clearCandidate()
        }
        guard let index = snapshot.cell, index < 0 || index >= count else { return [] }
        focusCell(nil)
        return [.bubble(nil)]
    }

    private mutating func tickHidden(input: Input, now: TimeInterval) -> [Effect] {
        guard input.inTrigger || input.inPeek || input.inWake else {
            snapshot.dwellSince = nil
            return []
        }
        let since = snapshot.dwellSince ?? now
        snapshot.dwellSince = since
        let delay = input.inPeek ? min(timing.peekRevealDelayMs, timing.revealDelayMs) : timing.revealDelayMs
        return hasElapsed(delay, since: since, now: now) ? reveal() : []
    }

    private mutating func hoverCell(_ index: Int, now: TimeInterval) -> [Effect] {
        if index == snapshot.cell {
            clearCandidate()
            return []
        }
        if snapshot.cell != nil {
            focusCell(index)
            return [.bubble(index)]
        }

        let since = (snapshot.candidate == index ? snapshot.candidateSince : nil) ?? now
        snapshot.candidate = index
        snapshot.candidateSince = since
        guard hasElapsed(timing.bubbleDelayMs, since: since, now: now) else { return [] }
        focusCell(index)
        return [.bubble(index)]
    }

    private mutating func resetIntent() {
        snapshot.dwellSince = nil
        focusCell(nil)
    }

    private mutating func clearCandidate() {
        snapshot.candidate = nil
        snapshot.candidateSince = nil
    }
}

private func hasElapsed(_ delayMs: Int, since: TimeInterval, now: TimeInterval) -> Bool {
    let deadline = since + TimeInterval(delayMs) / 1_000
    // An exact millisecond deadline can round up when represented as seconds.
    return now >= deadline.nextDown
}
