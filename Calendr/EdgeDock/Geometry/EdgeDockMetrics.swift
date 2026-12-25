import CoreGraphics

// Portions of the Edge Dock geometry, shapes, and intent logic are adapted from Token Monitor.
// Copyright (c) 2026 Javis
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in all
// copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
// SOFTWARE.

public enum EdgeDockSide: String {
    case right, left
}

public enum EdgeDockMode: String {
    case autoHide, always, alwaysExceptFullScreen
}

public enum EdgeDockSize: String {
    case small, medium, large, custom
}

public enum EdgeDockStyle: String, CaseIterable, Equatable, Sendable {
    case liquidGlass
    case frosted
}

public enum EdgeDockBubbleSize: String {
    case inherit, small, medium, large, custom
}

public enum EdgeDockCellKind: String {
    case module, stat
}

/// Layout dimensions in logical points.
public struct EdgeDockMetrics: Equatable {
    public private(set) var railWidth: CGFloat = 64
    public private(set) var shoulder: CGFloat = 28
    public private(set) var railRadius: CGFloat = 20
    public private(set) var padding: CGFloat = 4
    public private(set) var cellHeight: CGFloat = 70
    public private(set) var minCellHeight: CGFloat = 54
    public private(set) var statHeight: CGFloat = 56
    public private(set) var minStatHeight: CGFloat = 48
    public private(set) var cellGap: CGFloat = 2
    public private(set) var hitRadius: CGFloat = 28
    public let edgeInset: CGFloat = 0
    public private(set) var peekWidth: CGFloat = 10
    public private(set) var peekLength: CGFloat = 88
    public private(set) var handleWidth: CGFloat = 6
    public private(set) var handleLength: CGFloat = 72
    public private(set) var handleNearWidth: CGFloat = 8
    public private(set) var handleNearLength: CGFloat = 80
    public let wakeDepth: CGFloat = 24
    public let approachDepth: CGFloat = 48
    public let approachSlack: CGFloat = 24
    public private(set) var refreshSize: CGFloat = 32
    public private(set) var refreshGap: CGFloat = 4
    public private(set) var bubbleWidth: CGFloat = 280
    public private(set) var bubbleTail: CGFloat = 12
    public private(set) var bubbleNeck: CGFloat = 18
    public private(set) var bubbleRadius: CGFloat = 18
    public private(set) var bubbleGap: CGFloat = 4
    public let triggerDepth: CGFloat = 2
    public let overshootDepth: CGFloat = 24
    public let screenMargin: CGFloat = 8

    public init() {}

    public func scaled(by factor: Double) -> EdgeDockMetrics {
        guard factor.isFinite, factor > 0, factor != 1 else { return self }

        func scale(_ value: CGFloat) -> CGFloat {
            (value * CGFloat(factor)).rounded()
        }

        var scaled = self
        scaled.railWidth = scale(railWidth)
        scaled.shoulder = scale(shoulder)
        scaled.railRadius = scale(railRadius)
        scaled.padding = scale(padding)
        scaled.cellHeight = scale(cellHeight)
        scaled.minCellHeight = scale(minCellHeight)
        scaled.statHeight = scale(statHeight)
        scaled.minStatHeight = scale(minStatHeight)
        scaled.cellGap = scale(cellGap)
        scaled.hitRadius = scale(hitRadius)
        scaled.peekWidth = max(10, scale(peekWidth))
        scaled.peekLength = scale(peekLength)
        scaled.handleWidth = max(5, scale(handleWidth))
        scaled.handleLength = scale(handleLength)
        scaled.handleNearWidth = max(scaled.handleWidth + 1, scale(handleNearWidth))
        scaled.handleNearLength = scale(handleNearLength)
        scaled.refreshSize = scale(refreshSize)
        scaled.refreshGap = scale(refreshGap)
        scaled.bubbleWidth = scale(bubbleWidth)
        scaled.bubbleTail = scale(bubbleTail)
        scaled.bubbleNeck = scale(bubbleNeck)
        scaled.bubbleRadius = scale(bubbleRadius)
        scaled.bubbleGap = scale(bubbleGap)
        return scaled
    }
}

public struct EdgeDockTiming: Equatable {
    public let revealDelayMs: Int
    public let peekRevealDelayMs: Int
    public let hideDelayMs: Int
    public let bubbleDelayMs: Int

    public init(revealDelayMs: Int = 140, peekRevealDelayMs: Int = 60, hideDelayMs: Int = 320, bubbleDelayMs: Int = 70) {
        self.revealDelayMs = revealDelayMs
        self.peekRevealDelayMs = peekRevealDelayMs
        self.hideDelayMs = hideDelayMs
        self.bubbleDelayMs = bubbleDelayMs
    }
}
