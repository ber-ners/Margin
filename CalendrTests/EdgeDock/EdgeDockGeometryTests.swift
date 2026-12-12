//
//  EdgeDockGeometryTests.swift
//  Calendr
//

import CoreGraphics
import Testing
@testable import Calendr

private let testWorkArea = CGRect(x: 0, y: 0, width: 1440, height: 900)
private let testCellKinds: [EdgeDockCellKind] = [.module, .stat, .module]

private func testRail(
    side: EdgeDockSide = .right,
    offset: Double = EdgeDockGeometry.defaultOffset
) -> EdgeDockRailBounds {
    EdgeDockGeometry.railBounds(workArea: testWorkArea, side: side, offset: offset, cellKinds: testCellKinds)
}

class EdgeDockGeometryTests {

    // MARK: - EdgeDockMetrics.scaled(by:)

    @Test func testScaledMetrics_scalesAllDepthDimensions() {
        let base = EdgeDockMetrics()
        let doubled = base.scaled(by: 2)

        #expect(doubled.railWidth == 128)
        #expect(doubled.shoulder == 56)
        #expect(doubled.railRadius == 40)
        #expect(doubled.padding == 8)
        #expect(doubled.cellHeight == 140)
        #expect(doubled.minCellHeight == 108)
        #expect(doubled.statHeight == 112)
        #expect(doubled.minStatHeight == 96)
        #expect(doubled.cellGap == 4)
        #expect(doubled.hitRadius == 56)
        #expect(doubled.peekWidth == 20)
        #expect(doubled.peekLength == 176)
        #expect(doubled.handleWidth == 12)
        #expect(doubled.handleLength == 144)
        #expect(doubled.handleNearWidth == 16)
        #expect(doubled.handleNearLength == 160)
        #expect(doubled.refreshSize == 64)
        #expect(doubled.refreshGap == 8)
        #expect(doubled.bubbleWidth == 560)
        #expect(doubled.bubbleTail == 24)
        #expect(doubled.bubbleNeck == 36)
        #expect(doubled.bubbleRadius == 36)
        #expect(doubled.bubbleGap == 8)
    }

    @Test func testScaledMetrics_keepsInsetDepthAndMarginConstantsUnscaled() {
        let base = EdgeDockMetrics()

        for factor in [0.25, 0.5, 1.5, 2.0, 3.0] {
            let scaled = base.scaled(by: factor)
            #expect(scaled.edgeInset == 0)
            #expect(scaled.wakeDepth == 24)
            #expect(scaled.approachDepth == 48)
            #expect(scaled.approachSlack == 24)
            #expect(scaled.triggerDepth == 2)
            #expect(scaled.overshootDepth == 24)
            #expect(scaled.screenMargin == 8)
        }
    }

    @Test func testScaledMetrics_returnsSelfForIdentityAndInvalidFactors() {
        let base = EdgeDockMetrics()

        #expect(base.scaled(by: 1) == base)
        #expect(base.scaled(by: 0) == base)
        #expect(base.scaled(by: -2) == base)
        #expect(base.scaled(by: .nan) == base)
        #expect(base.scaled(by: .infinity) == base)
        #expect(base.scaled(by: -.infinity) == base)
    }

    @Test func testScaledMetrics_enforcesThinHandleMinimumsAtEveryScale() {
        let base = EdgeDockMetrics()

        for factor in [0.05, 0.1, 0.25, 0.5, 1.0, 1.5, 2.0] {
            let scaled = base.scaled(by: factor)
            #expect(scaled.peekWidth >= 10)
            #expect(scaled.handleWidth >= 5)
            #expect(scaled.handleNearWidth >= scaled.handleWidth + 1)
        }

        let tiny = base.scaled(by: 0.05)
        #expect(tiny.peekWidth == 10)
        #expect(tiny.handleWidth == 5)
        #expect(tiny.handleNearWidth == 6)
    }

    // MARK: - cellLayout / fittingScale

    @Test func testCellLayout_normalDensityUsesFullCellHeights() {
        let layout = EdgeDockGeometry.cellLayout(workArea: testWorkArea, cellKinds: [.module, .stat])

        #expect(layout.kinds == [.module, .stat])
        #expect(layout.heights == [70, 56])
        #expect(layout.tops == [32, 104])
        #expect(layout.compact == false)
        #expect(layout.length == 192)
    }

    @Test func testRailLayoutIncludesFocusStatsButOnlyModulesHaveHitTargets() {
        let kinds: [EdgeDockCellKind] = [.module, .module, .module, .module, .stat, .stat, .stat]
        let rail = EdgeDockGeometry.railBounds(workArea: testWorkArea, side: .right, cellKinds: kinds)
        let peek = EdgeDockGeometry.peekBounds(workArea: testWorkArea, side: .right, railBounds: rail)

        #expect(rail.cells.kinds == kinds)
        #expect(rail.cells.heights == [70, 70, 70, 70, 56, 56, 56])
        #expect(rail.cells.tops == [32, 104, 176, 248, 320, 378, 436])
        #expect(rail.frame.height == 524)
        #expect(peek.midY == rail.frame.midY)
        #expect(EdgeDockGeometry.fittingScale(workArea: testWorkArea, cellKinds: kinds, requestedScale: 2) == 1.69)

        func hit(at y: CGFloat) -> Int? {
            EdgeDockGeometry.cellAt(
                point: CGPoint(x: rail.frame.midX, y: rail.frame.minY + y), railBounds: rail, cellCount: 4
            )
        }

        #expect(hit(at: 67) == 0)
        #expect(hit(at: 139) == 1)
        #expect(hit(at: 211) == 2)
        #expect(hit(at: 283) == 3)
        #expect(hit(at: 319) == 3)
        #expect(hit(at: 320) == nil)
        #expect(hit(at: 348) == nil)
        #expect(hit(at: 406) == nil)
        #expect(hit(at: 464) == nil)
    }

    @Test func testCellLayout_compactDensityWhenWorkAreaHeightConstrained() {
        let constrained = CGRect(x: 0, y: 0, width: 1440, height: 200)
        let layout = EdgeDockGeometry.cellLayout(workArea: constrained, cellKinds: [.module, .stat])

        #expect(layout.heights == [54, 48])
        #expect(layout.tops == [32, 88])
        #expect(layout.compact == true)
        #expect(layout.length == 168)
    }

    @Test func testCellLayout_nilWorkAreaNeverCompacts() {
        let layout = EdgeDockGeometry.cellLayout(workArea: nil, cellKinds: [.module, .module, .stat])

        #expect(layout.compact == false)
        #expect(layout.heights == [70, 70, 56])
        #expect(layout.tops == [32, 104, 176])
        #expect(layout.length == 264)
    }

    @Test func testFittingScale_passthroughAtOrBelowOneAndInvalidInputs() {
        func scale(_ requested: Double) -> Double {
            EdgeDockGeometry.fittingScale(workArea: testWorkArea, cellKinds: [.module], requestedScale: requested)
        }

        #expect(scale(0.5) == 0.5)
        #expect(scale(1) == 1)
        #expect(scale(0) == 1)
        #expect(scale(-1) == 1)
        #expect(scale(.nan) == 1)
        #expect(scale(.infinity) == 1)
    }

    @Test func testFittingScale_returnsRequestedScaleWhenFullDensityFits() {
        let tall = CGRect(x: 0, y: 0, width: 1440, height: 4000)
        let scale = EdgeDockGeometry.fittingScale(workArea: tall, cellKinds: [.module, .stat], requestedScale: 4)

        #expect(scale == 4)
    }

    @Test func testFittingScale_findsLargestFullDensityHundredth() {
        let short = CGRect(x: 0, y: 0, width: 1440, height: 400)
        let kinds: [EdgeDockCellKind] = [.module]
        let scale = EdgeDockGeometry.fittingScale(workArea: short, cellKinds: kinds, requestedScale: 3)

        #expect(scale > 1)
        #expect(scale < 3)
        #expect((scale * 100).rounded() == scale * 100)
        // The chosen scale keeps full density, but one hundredth more would compact.
        #expect(EdgeDockGeometry.cellLayout(workArea: short, cellKinds: kinds, metrics: EdgeDockMetrics().scaled(by: scale)).compact == false)
        #expect(EdgeDockGeometry.cellLayout(workArea: short, cellKinds: kinds, metrics: EdgeDockMetrics().scaled(by: scale + 0.01)).compact == true)
    }

    @Test func testFittingScale_fallsBackToOneWhenBaseDoesNotFit() {
        let tiny = CGRect(x: 0, y: 0, width: 1440, height: 60)
        let scale = EdgeDockGeometry.fittingScale(workArea: tiny, cellKinds: [.module], requestedScale: 2)

        #expect(scale == 1)
    }

    // MARK: - railBounds

    @Test func testRailBounds_anchorsToRightAndLeftEdges() {
        let right = testRail(side: .right)
        #expect(right.frame == CGRect(x: 1376, y: 194, width: 64, height: 264))

        let left = testRail(side: .left)
        #expect(left.frame == CGRect(x: 0, y: 194, width: 64, height: 264))
        #expect(left.cells == right.cells)
    }

    @Test func testRailBounds_clampsOffsetToUnitInterval() {
        func minY(_ offset: Double) -> CGFloat {
            testRail(offset: offset).frame.minY
        }

        #expect(minY(-1) == 8)
        #expect(minY(0.3) == 194)
        #expect(minY(2) == 628)
        #expect(minY(.nan) == 194)
        #expect(minY(.infinity) == 194)
    }

    @Test func testRailBounds_floatingXMapsAndClampsInsideWorkArea() {
        func minX(_ floating: Double?, side: EdgeDockSide = .right) -> CGFloat {
            EdgeDockGeometry.railBounds(
                workArea: testWorkArea, side: side, floatingX: floating, cellKinds: testCellKinds
            ).frame.minX
        }

        // Non-finite or absent floatingX falls back to edge anchoring.
        #expect(minX(nil) == 1376)
        #expect(minX(.nan) == 1376)
        // Travel = 1440 - 64 - 16 = 1360; margin = 8.
        #expect(minX(-1) == 8)
        #expect(minX(0) == 8)
        #expect(minX(0.5) == 688)
        #expect(minX(1) == 1368)
        #expect(minX(2) == 1368)
        #expect(minX(0.5, side: .left) == 688)
    }

    // MARK: - peek / handle / trigger bounds

    @Test func testPeekBounds_sitsAtPhysicalEdgeCenteredOnRail() {
        #expect(EdgeDockGeometry.peekBounds(workArea: testWorkArea, side: .right, railBounds: testRail(side: .right))
                == CGRect(x: 1430, y: 282, width: 10, height: 88))
        #expect(EdgeDockGeometry.peekBounds(workArea: testWorkArea, side: .left, railBounds: testRail(side: .left))
                == CGRect(x: 0, y: 282, width: 10, height: 88))
    }

    @Test func testHandleBounds_centersDefaultAndCustomSizeInsidePeek() {
        let rightPeek = EdgeDockGeometry.peekBounds(workArea: testWorkArea, side: .right, railBounds: testRail())
        let leftPeek = EdgeDockGeometry.peekBounds(workArea: testWorkArea, side: .left, railBounds: testRail(side: .left))

        let right = EdgeDockGeometry.handleBounds(side: .right, peekBounds: rightPeek)
        #expect(right == CGRect(x: 1434, y: 290, width: 6, height: 72))

        let left = EdgeDockGeometry.handleBounds(side: .left, peekBounds: leftPeek)
        #expect(left == CGRect(x: 0, y: 290, width: 6, height: 72))

        let custom = EdgeDockGeometry.handleBounds(
            side: .right, peekBounds: rightPeek, handleSize: CGSize(width: 8, height: 40)
        )
        #expect(custom == CGRect(x: 1432, y: 306, width: 8, height: 40))
    }

    @Test func testHandleZones_wakeAndApproachDepths() {
        let rightPeek = EdgeDockGeometry.peekBounds(workArea: testWorkArea, side: .right, railBounds: testRail())
        let leftPeek = EdgeDockGeometry.peekBounds(workArea: testWorkArea, side: .left, railBounds: testRail(side: .left))

        let right = EdgeDockGeometry.handleZones(side: .right, peekBounds: rightPeek)
        #expect(right.wake == CGRect(x: 1416, y: 282, width: 24, height: 88))
        #expect(right.approach == CGRect(x: 1392, y: 258, width: 48, height: 136))

        let left = EdgeDockGeometry.handleZones(side: .left, peekBounds: leftPeek)
        #expect(left.wake == CGRect(x: 0, y: 282, width: 24, height: 88))
        #expect(left.approach == CGRect(x: 0, y: 258, width: 48, height: 136))
    }

    @Test func testTriggerBounds_reachesThroughDockAndMenuBarInsets() {
        let rail = testRail(side: .right)
        let base = EdgeDockGeometry.triggerBounds(workArea: testWorkArea, side: .right, railBounds: rail)
        #expect(base == CGRect(x: 1438, y: 194, width: 2, height: 264))

        // Display extends past the work area on the right (dock on the right edge).
        let wideDisplay = CGRect(x: 0, y: 0, width: 1460, height: 900)
        let rightInset = EdgeDockGeometry.triggerBounds(
            workArea: testWorkArea, displayBounds: wideDisplay, side: .right, railBounds: rail
        )
        #expect(rightInset == CGRect(x: 1438, y: 194, width: 22, height: 264))

        // Work area is inset from the display on the left (dock on the left, menu bar on top).
        let insetWorkArea = CGRect(x: 20, y: 25, width: 1420, height: 848)
        let leftRail = EdgeDockGeometry.railBounds(workArea: insetWorkArea, side: .left, cellKinds: testCellKinds)
        let leftInset = EdgeDockGeometry.triggerBounds(
            workArea: insetWorkArea, displayBounds: testWorkArea, side: .left, railBounds: leftRail
        )
        #expect(leftInset.minX == 0)
        #expect(leftInset.width == 22)
        #expect(leftInset.minY == leftRail.frame.minY)
        #expect(leftInset.height == leftRail.frame.height)
    }

    @Test func testOvershootBounds_extendsOutwardOnly() {
        let trigger = CGRect(x: 1438, y: 194, width: 2, height: 264)

        #expect(EdgeDockGeometry.overshootBounds(side: .right, triggerBounds: trigger)
                == CGRect(x: 1438, y: 194, width: 26, height: 264))
        #expect(EdgeDockGeometry.overshootBounds(side: .left, triggerBounds: trigger)
                == CGRect(x: 1414, y: 194, width: 26, height: 264))
    }

    // MARK: - cellAt

    @Test func testCellAt_respectsHitRadiusAndRailEdges() {
        let rail = testRail()
        let midX = rail.frame.midX

        #expect(EdgeDockGeometry.cellAt(point: CGPoint(x: midX, y: 244), railBounds: rail, cellCount: 3) == 0)
        #expect(EdgeDockGeometry.cellAt(point: CGPoint(x: midX, y: 314), railBounds: rail, cellCount: 3) == 1)
        #expect(EdgeDockGeometry.cellAt(point: CGPoint(x: midX, y: 394), railBounds: rail, cellCount: 3) == 2)

        // hitRadius = 28 around midX = 1408 → x in [1380, 1436].
        #expect(EdgeDockGeometry.cellAt(point: CGPoint(x: 1380, y: 244), railBounds: rail, cellCount: 3) == 0)
        #expect(EdgeDockGeometry.cellAt(point: CGPoint(x: 1379, y: 244), railBounds: rail, cellCount: 3) == nil)
        #expect(EdgeDockGeometry.cellAt(point: CGPoint(x: 1436, y: 244), railBounds: rail, cellCount: 3) == 0)
        #expect(EdgeDockGeometry.cellAt(point: CGPoint(x: 1437, y: 244), railBounds: rail, cellCount: 3) == nil)

        #expect(EdgeDockGeometry.cellAt(point: CGPoint(x: midX, y: 193), railBounds: rail, cellCount: 3) == nil)
        #expect(EdgeDockGeometry.cellAt(point: CGPoint(x: midX, y: 458), railBounds: rail, cellCount: 3) == nil)
    }

    @Test func testCellAt_handlesShouldersAndContinuousCellGaps() {
        let rail = testRail()
        let x = rail.frame.midX
        func cell(_ localY: CGFloat) -> Int? {
            EdgeDockGeometry.cellAt(point: CGPoint(x: x, y: rail.frame.minY + localY), railBounds: rail, cellCount: 3)
        }

        #expect(cell(31.9) == nil)
        #expect(cell(32) == 0)
        // The gap below a cell stays with that cell so hover targeting is continuous.
        #expect(cell(102) == 0)
        #expect(cell(103.9) == 0)
        #expect(cell(104) == 1)
        #expect(cell(233.9) == 2)
        #expect(cell(234) == nil)
    }

    @Test func testCellAt_clampsCellCountToAvailableCells() {
        let rail = testRail()
        let x = rail.frame.midX

        #expect(EdgeDockGeometry.cellAt(point: CGPoint(x: x, y: 394), railBounds: rail, cellCount: 2) == nil)
        #expect(EdgeDockGeometry.cellAt(point: CGPoint(x: x, y: 394), railBounds: rail, cellCount: 0) == nil)
        #expect(EdgeDockGeometry.cellAt(point: CGPoint(x: x, y: 244), railBounds: rail, cellCount: 99) == 0)
    }

    // MARK: - bubbleBounds / corridorBounds / placementForDrop

    @Test func testBubbleBounds_placesRightAndLeftWithTailOffset() {
        let right = EdgeDockGeometry.bubbleBounds(
            railBounds: testRail(side: .right), cellIndex: 0, height: 200, workArea: testWorkArea, side: .right
        )
        #expect(right.frame == CGRect(x: 1080, y: 161, width: 292, height: 200))
        #expect(right.tailY == 100)

        let left = EdgeDockGeometry.bubbleBounds(
            railBounds: testRail(side: .left), cellIndex: 0, height: 200, workArea: testWorkArea, side: .left
        )
        #expect(left.frame == CGRect(x: 68, y: 161, width: 292, height: 200))
        #expect(left.tailY == 100)
    }

    @Test func testBubbleBounds_clampsTailNearTopAndBottomScreenEdges() {
        let cells = testRail().cells

        let topRail = EdgeDockRailBounds(frame: CGRect(x: 1376, y: -50, width: 64, height: 264), cells: cells)
        let top = EdgeDockGeometry.bubbleBounds(
            railBounds: topRail, cellIndex: 0, height: 200, workArea: testWorkArea, side: .right
        )
        #expect(top.frame.minY == 8)
        #expect(top.tailY == 9)

        let bottomRail = EdgeDockRailBounds(frame: CGRect(x: 1376, y: 850, width: 64, height: 264), cells: cells)
        let bottom = EdgeDockGeometry.bubbleBounds(
            railBounds: bottomRail, cellIndex: 0, height: 200, workArea: testWorkArea, side: .right
        )
        #expect(bottom.frame.minY == 692)
        #expect(bottom.tailY == 225)
    }

    @Test func testBubbleBounds_anchorHeightCentersBubbleAndInvalidHeightFallsBack() {
        let rail = testRail()

        let anchored = EdgeDockGeometry.bubbleBounds(
            railBounds: rail, cellIndex: 0, height: 200, anchorHeight: 100, workArea: testWorkArea, side: .right
        )
        #expect(anchored.frame == CGRect(x: 1080, y: 211, width: 292, height: 200))
        #expect(anchored.tailY == 50)

        let invalid = EdgeDockGeometry.bubbleBounds(
            railBounds: rail, cellIndex: 0, height: .nan, workArea: testWorkArea, side: .right
        )
        #expect(invalid.frame.height == 40)
        #expect(invalid.frame.width == 292)
    }

    @Test func testCorridorBounds_bridgesBubbleAndRailWithSlack() {
        let right = EdgeDockGeometry.corridorBounds(
            railBounds: testRail(side: .right), bubbleBounds: CGRect(x: 1080, y: 161, width: 292, height: 200)
        )
        #expect(right == CGRect(x: 1366, y: 161, width: 16, height: 200))

        let left = EdgeDockGeometry.corridorBounds(
            railBounds: testRail(side: .left), bubbleBounds: CGRect(x: 68, y: 161, width: 292, height: 200)
        )
        #expect(left == CGRect(x: 58, y: 161, width: 16, height: 200))

        let wide = EdgeDockGeometry.corridorBounds(
            railBounds: testRail(side: .right), bubbleBounds: CGRect(x: 1080, y: 161, width: 292, height: 200), slack: 10
        )
        #expect(wide == CGRect(x: 1362, y: 161, width: 24, height: 200))
    }

    @Test func testPlacementForDrop_snapsNearEdgesAndFloatsInMiddle() {
        let rightSnap = EdgeDockGeometry.placementForDrop(
            workArea: testWorkArea, pointer: CGPoint(x: 1400, y: 226), grabOffsetY: 32, cellKinds: testCellKinds
        )
        #expect(rightSnap.side == .right)
        #expect(abs(rightSnap.offset - 0.3) < 0.001)
        #expect(rightSnap.floatingX == nil)

        let leftSnap = EdgeDockGeometry.placementForDrop(
            workArea: testWorkArea, pointer: CGPoint(x: 50, y: 226), grabOffsetY: 32, cellKinds: testCellKinds
        )
        #expect(leftSnap.side == .left)
        #expect(leftSnap.floatingX == nil)

        let floating = EdgeDockGeometry.placementForDrop(
            workArea: testWorkArea, pointer: CGPoint(x: 720, y: 226), grabOffsetY: 32, cellKinds: testCellKinds
        )
        #expect(floating.side == .right)
        #expect(abs(floating.floatingX! - 0.5) < 0.001)
    }

    @Test func testPlacementForDrop_appliesGrabOffsetAndClampsOffset() {
        let shifted = EdgeDockGeometry.placementForDrop(
            workArea: testWorkArea, pointer: CGPoint(x: 720, y: 226),
            grabOffsetX: 100, grabOffsetY: 32, cellKinds: testCellKinds
        )
        #expect(abs(shifted.floatingX! - 612.0 / 1360.0) < 0.001)

        let above = EdgeDockGeometry.placementForDrop(
            workArea: testWorkArea, pointer: CGPoint(x: 720, y: 0), grabOffsetY: 0, cellKinds: testCellKinds
        )
        #expect(above.offset == 0)

        let below = EdgeDockGeometry.placementForDrop(
            workArea: testWorkArea, pointer: CGPoint(x: 720, y: 5000), grabOffsetY: 0, cellKinds: testCellKinds
        )
        #expect(below.offset == 1)
    }

    @Test func testPlacementForDrop_usesDefaultOffsetWhenNoVerticalTravel() {
        let short = CGRect(x: 0, y: 0, width: 1440, height: 100)
        let result = EdgeDockGeometry.placementForDrop(
            workArea: short, pointer: CGPoint(x: 720, y: 50), grabOffsetY: 0, cellKinds: testCellKinds
        )

        #expect(result.offset == EdgeDockGeometry.defaultOffset)
    }
}
