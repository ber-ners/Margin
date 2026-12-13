import CoreGraphics

// Adapted from Token Monitor. See the MIT notice in EdgeDockMetrics.swift.

public struct EdgeDockCellLayout: Equatable {
    public let kinds: [EdgeDockCellKind]
    public let heights: [CGFloat]
    public let tops: [CGFloat]
    public let compact: Bool
    public let length: CGFloat
}

/// The frame and the layout used to draw and hit-test the same rail.
public struct EdgeDockRailBounds: Equatable {
    public let frame: CGRect
    public let cells: EdgeDockCellLayout
}

/// Placement in top-left logical points. All inputs must share a coordinate space.
public enum EdgeDockGeometry {
    public static let defaultOffset = 0.3

    public static func cellLayout(
        workArea: CGRect?, cellKinds: [EdgeDockCellKind], metrics: EdgeDockMetrics = .init()
    ) -> EdgeDockCellLayout {
        let chrome = (metrics.shoulder + metrics.padding) * 2
        let gaps = CGFloat(max(0, cellKinds.count - 1)) * metrics.cellGap

        func heights(compact: Bool) -> [CGFloat] {
            cellKinds.map { kind in
                switch kind {
                case .module: return compact ? metrics.minCellHeight : metrics.cellHeight
                case .stat: return compact ? metrics.minStatHeight : metrics.statHeight
                }
            }
        }

        let naturalHeights = heights(compact: false)
        let available = (workArea?.height ?? .infinity) - metrics.screenMargin * 2 - chrome - gaps
        let compact = naturalHeights.reduce(0, +) > available
        let cellHeights = compact ? heights(compact: true) : naturalHeights

        var top = metrics.shoulder + metrics.padding
        let tops = cellHeights.map { height in
            let cellTop = top
            top += height + metrics.cellGap
            return cellTop
        }
        return EdgeDockCellLayout(
            kinds: cellKinds, heights: cellHeights, tops: tops, compact: compact,
            length: chrome + cellHeights.reduce(0, +) + gaps
        )
    }

    public static func fittingScale(workArea: CGRect, cellKinds: [EdgeDockCellKind], requestedScale: Double) -> Double {
        guard requestedScale.isFinite, requestedScale > 0 else { return 1 }
        guard requestedScale > 1 else { return requestedScale }

        let metrics = EdgeDockMetrics()
        func fits(_ scale: Double) -> Bool {
            !cellLayout(workArea: workArea, cellKinds: cellKinds, metrics: metrics.scaled(by: scale)).compact
        }

        if fits(requestedScale) { return requestedScale }
        if !fits(1) { return 1 }

        // Search in hundredths for the largest scale that keeps full-density cells.
        var low = 100.0
        var high = (requestedScale * 100).rounded(.down)
        while low < high {
            let middle = (low + (high - low) / 2).rounded(.up)
            guard middle > low, middle.isFinite else { break }
            if fits(middle / 100) {
                low = middle
            } else {
                high = middle - 1
            }
        }
        return low / 100
    }

    public static func railBounds(
        workArea: CGRect, side: EdgeDockSide, offset: Double = defaultOffset, floatingX: Double? = nil,
        cellKinds: [EdgeDockCellKind], metrics: EdgeDockMetrics = .init()
    ) -> EdgeDockRailBounds {
        let cells = cellLayout(workArea: workArea, cellKinds: cellKinds, metrics: metrics)
        let availableHeight = max(0, workArea.height - metrics.screenMargin * 2)
        let length = min(cells.length, availableHeight)
        let x: CGFloat
        if let floatingX, floatingX.isFinite {
            let travel = max(0, workArea.width - metrics.railWidth - metrics.screenMargin * 2)
            x = workArea.minX + metrics.screenMargin + travel * CGFloat(unitFraction(floatingX))
        } else {
            x = side == .left ? workArea.minX + metrics.edgeInset : workArea.maxX - metrics.railWidth - metrics.edgeInset
        }
        let y = workArea.minY + metrics.screenMargin + (availableHeight - length) * CGFloat(normalizedOffset(offset))
        let frame = CGRect(x: roundPoint(x), y: roundPoint(y), width: metrics.railWidth, height: length)
        return EdgeDockRailBounds(frame: frame, cells: cells)
    }

    public static func peekBounds(
        workArea: CGRect, side: EdgeDockSide, railBounds: EdgeDockRailBounds, metrics: EdgeDockMetrics = .init()
    ) -> CGRect {
        let rail = railBounds.frame
        let x = side == .left ? workArea.minX : workArea.maxX - metrics.peekWidth
        let y = rail.minY + roundPoint((rail.height - metrics.peekLength) / 2)
        return CGRect(x: roundPoint(x), y: y, width: metrics.peekWidth, height: metrics.peekLength)
    }

    public static func handleBounds(
        side: EdgeDockSide, peekBounds: CGRect, handleSize: CGSize? = nil, metrics: EdgeDockMetrics = .init()
    ) -> CGRect {
        let size = handleSize ?? CGSize(width: metrics.handleWidth, height: metrics.handleLength)
        let x = side == .left ? peekBounds.minX : peekBounds.maxX - size.width
        return CGRect(x: x, y: peekBounds.midY - size.height / 2, width: size.width, height: size.height)
    }

    public static func handleZones(
        side: EdgeDockSide, peekBounds: CGRect, metrics: EdgeDockMetrics = .init()
    ) -> (wake: CGRect, approach: CGRect) {
        func zone(depth: CGFloat, slack: CGFloat) -> CGRect {
            let x = side == .left ? peekBounds.minX : peekBounds.maxX - depth
            return CGRect(x: x, y: peekBounds.minY - slack, width: depth, height: peekBounds.height + slack * 2)
        }
        return (zone(depth: metrics.wakeDepth, slack: 0), zone(depth: metrics.approachDepth, slack: metrics.approachSlack))
    }

    /// The trigger extends through any side inset to the physical display edge.
    public static func triggerBounds(
        workArea: CGRect, displayBounds: CGRect? = nil, side: EdgeDockSide, railBounds: EdgeDockRailBounds,
        metrics: EdgeDockMetrics = .init()
    ) -> CGRect {
        let display = displayBounds ?? workArea
        let x = side == .left ? display.minX : workArea.maxX - metrics.triggerDepth
        let right = side == .left ? workArea.minX + metrics.triggerDepth : display.maxX
        return CGRect(x: x, y: railBounds.frame.minY, width: max(metrics.triggerDepth, right - x), height: railBounds.frame.height)
    }

    /// The outward extension is only for keeping an already open rail visible.
    public static func overshootBounds(
        side: EdgeDockSide, triggerBounds: CGRect, metrics: EdgeDockMetrics = .init()
    ) -> CGRect {
        let depth = metrics.overshootDepth
        let x = side == .left ? triggerBounds.minX - depth : triggerBounds.minX
        return CGRect(x: x, y: triggerBounds.minY, width: triggerBounds.width + depth, height: triggerBounds.height)
    }

    /// `CGRect.contains` uses a half-open interval, which excludes the exact right
    /// and top display edges the rail must still respond to.
    public static func containsInclusive(_ rect: CGRect, _ point: CGPoint) -> Bool {
        point.x >= rect.minX && point.x <= rect.maxX && point.y >= rect.minY && point.y <= rect.maxY
    }

    public static func cellAt(
        point: CGPoint, railBounds: EdgeDockRailBounds, cellCount: Int, metrics: EdgeDockMetrics = .init()
    ) -> Int? {
        let rail = railBounds.frame
        guard point.x >= rail.minX, point.x < rail.maxX, point.y >= rail.minY, point.y < rail.maxY,
              abs(point.x - rail.midX) <= metrics.hitRadius else { return nil }

        let layout = railBounds.cells
        let localY = point.y - rail.minY
        let count = min(max(0, cellCount), layout.tops.count)
        // The gap below a cell belongs to it so the hover target stays continuous.
        return (0..<count).first { index in
            let top = layout.tops[index]
            return localY >= top && localY < top + layout.heights[index] + metrics.cellGap
        }
    }

    public static func bubbleBounds(
        railBounds: EdgeDockRailBounds, cellIndex: Int, height: CGFloat, anchorHeight: CGFloat? = nil,
        workArea: CGRect, side: EdgeDockSide, metrics: EdgeDockMetrics = .init()
    ) -> (frame: CGRect, tailY: CGFloat) {
        let rail = railBounds.frame
        let layout = railBounds.cells
        let cellCenter: CGFloat
        if layout.tops.isEmpty {
            cellCenter = rail.midY
        } else {
            let index = min(max(0, cellIndex), layout.tops.count - 1)
            cellCenter = rail.minY + layout.tops[index] + layout.heights[index] / 2
        }

        let bubbleHeight = max(40, height.isFinite ? roundPoint(height) : 40)
        let anchor = anchorHeight ?? height
        let centeredHeight = max(40, anchor.isFinite ? roundPoint(anchor) : 40)
        let minY = workArea.minY + metrics.screenMargin
        let maxY = workArea.maxY - bubbleHeight - metrics.screenMargin
        let y = roundPoint(max(minY, min(maxY, cellCenter - centeredHeight / 2)))
        let width = metrics.bubbleWidth + metrics.bubbleTail
        let x = side == .left ? rail.maxX + metrics.bubbleGap : rail.minX - metrics.bubbleGap - width
        return (CGRect(x: roundPoint(x), y: y, width: width, height: bubbleHeight), roundPoint(cellCenter - y))
    }

    public static func corridorBounds(railBounds: EdgeDockRailBounds, bubbleBounds: CGRect, slack: CGFloat = 6) -> CGRect {
        let rail = railBounds.frame
        let bubbleOnLeft = bubbleBounds.maxX <= rail.minX
        let start = bubbleOnLeft ? bubbleBounds.maxX : rail.maxX
        let end = bubbleOnLeft ? rail.minX : bubbleBounds.minX
        return CGRect(x: start - slack, y: bubbleBounds.minY, width: max(0, end - start) + slack * 2, height: bubbleBounds.height)
    }

    public static func placementForDrop(
        workArea: CGRect, pointer: CGPoint, metrics: EdgeDockMetrics = .init(), grabOffsetX: CGFloat? = nil,
        grabOffsetY: CGFloat, cellKinds: [EdgeDockCellKind]
    ) -> (side: EdgeDockSide, offset: Double, floatingX: Double?) {
        let side: EdgeDockSide = pointer.x < workArea.midX ? .left : .right
        let length = cellLayout(workArea: workArea, cellKinds: cellKinds, metrics: metrics).length
        let verticalTravel = max(0, workArea.height - length - metrics.screenMargin * 2)
        let top = pointer.y - grabOffsetY - workArea.minY - metrics.screenMargin
        let offset = verticalTravel > 0 ? normalizedOffset(Double(top / verticalTravel)) : defaultOffset

        let left = pointer.x - (grabOffsetX ?? metrics.railWidth / 2)
        let snapDistance: CGFloat = 24
        if left <= workArea.minX + snapDistance || left >= workArea.maxX - metrics.railWidth - snapDistance {
            return (side, offset, nil)
        }
        let horizontalTravel = max(0, workArea.width - metrics.railWidth - metrics.screenMargin * 2)
        let floatingX = horizontalTravel > 0 ? unitFraction(Double((left - workArea.minX - metrics.screenMargin) / horizontalTravel)) : 0
        return (side, offset, floatingX)
    }
}

private func roundPoint(_ value: CGFloat) -> CGFloat {
    // Match the reference half-point rounding on both sides of the global origin.
    (value + 0.5).rounded(.down)
}

private func unitFraction(_ value: Double) -> Double {
    max(0, min(1, value))
}

private func normalizedOffset(_ offset: Double) -> Double {
    offset.isFinite ? unitFraction(offset) : EdgeDockGeometry.defaultOffset
}
