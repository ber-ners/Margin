import CoreGraphics
import Foundation
import Testing
@testable import Calendr

private let fullScreenTestFrame = CGRect(x: -1440, y: -200, width: 1440, height: 900)

@MainActor
struct FullScreenMonitorTests {
    private func window(
        bounds: CGRect = fullScreenTestFrame,
        layer: Int = 0,
        ownerPID: pid_t = 123
    ) -> FullScreenMonitor.Window {
        FullScreenMonitor.Window(bounds: bounds, layer: layer, ownerPID: ownerPID)
    }

    @Test func visibleFrameMustBeInsideScreenAndScreenMustBeNonEmpty() {
        // A menu bar, notch or auto-hide Dock insets visibleFrame; full-screen detection
        // must still work. An inset wider than the system UI allowance must not.
        #expect(FullScreenMonitor.isDisplayFullScreen(
            screenFrame: fullScreenTestFrame,
            visibleFrame: fullScreenTestFrame.insetBy(dx: 0, dy: 24),
            windows: [window()],
            ownPID: 456
        ))
        #expect(!FullScreenMonitor.isDisplayFullScreen(
            screenFrame: fullScreenTestFrame,
            visibleFrame: fullScreenTestFrame.insetBy(dx: 0, dy: 140),
            windows: [window()],
            ownPID: 456
        ))
        #expect(!FullScreenMonitor.isDisplayFullScreen(
            screenFrame: fullScreenTestFrame,
            visibleFrame: fullScreenTestFrame.offsetBy(dx: 0, dy: -24),
            windows: [window()],
            ownPID: 456
        ))
        #expect(!FullScreenMonitor.isDisplayFullScreen(
            screenFrame: .zero,
            visibleFrame: .zero,
            windows: [window()],
            ownPID: 456
        ))
        #expect(FullScreenMonitor.isDisplayFullScreen(
            screenFrame: fullScreenTestFrame,
            visibleFrame: fullScreenTestFrame,
            windows: [window()],
            ownPID: 456
        ))
    }

    @Test func ownProcessWindowsAndNonZeroLayersAreIgnored() {
        #expect(!FullScreenMonitor.isDisplayFullScreen(
            screenFrame: fullScreenTestFrame,
            visibleFrame: fullScreenTestFrame,
            windows: [window(ownerPID: 456)],
            ownPID: 456
        ))
        for layer in [1, -1, 3] {
            #expect(!FullScreenMonitor.isDisplayFullScreen(
                screenFrame: fullScreenTestFrame,
                visibleFrame: fullScreenTestFrame,
                windows: [window(layer: layer)],
                ownPID: 456
            ))
        }
    }

    @Test func externalNormalLayerWindowWithinOnePointIsFullScreen() {
        let candidates = [
            window(),
            window(bounds: fullScreenTestFrame.insetBy(dx: 1, dy: 1)),
            window(bounds: fullScreenTestFrame.offsetBy(dx: 0.5, dy: -0.5))
        ]
        for candidate in candidates {
            #expect(FullScreenMonitor.isDisplayFullScreen(
                screenFrame: fullScreenTestFrame,
                visibleFrame: fullScreenTestFrame,
                windows: [candidate],
                ownPID: 456
            ))
        }
    }

    @Test func partiallyCoveringOrOutsideWindowsDoNotCount() {
        let partial = window(bounds: CGRect(
            x: fullScreenTestFrame.minX,
            y: fullScreenTestFrame.minY,
            width: fullScreenTestFrame.width - 20,
            height: fullScreenTestFrame.height
        ))
        let otherDisplay = window(bounds: fullScreenTestFrame.offsetBy(dx: fullScreenTestFrame.width, dy: 0))
        let outsideTolerance = window(bounds: fullScreenTestFrame.insetBy(dx: 1.01, dy: 0))

        for candidate in [partial, otherDisplay, outsideTolerance] {
            #expect(!FullScreenMonitor.isDisplayFullScreen(
                screenFrame: fullScreenTestFrame,
                visibleFrame: fullScreenTestFrame,
                windows: [candidate],
                ownPID: 456
            ))
        }

        // Any single eligible window is enough even when ineligible ones are present.
        #expect(FullScreenMonitor.isDisplayFullScreen(
            screenFrame: fullScreenTestFrame,
            visibleFrame: fullScreenTestFrame,
            windows: [window(ownerPID: 456), window(layer: 3), partial, window(bounds: fullScreenTestFrame.insetBy(dx: 1, dy: 1))],
            ownPID: 456
        ))
    }

    @Test func monitorSamplesOnlyInTheFullScreenAwareMode() {
        let monitor = FullScreenMonitor()
        var samples: [Bool] = []
        monitor.onSample = { samples.append($0) }

        monitor.setMode(.autoHide)
        monitor.refresh()
        #expect(samples.isEmpty)

        monitor.setMode(.always)
        monitor.refresh()
        #expect(samples.isEmpty)

        monitor.setMode(.alwaysExceptFullScreen)
        monitor.refresh()
        #expect(samples == [false])

        // Selecting the same mode again must not create a second timer.
        monitor.setMode(.alwaysExceptFullScreen)
        monitor.refresh()
        #expect(samples == [false, false])

        monitor.setMode(.autoHide)
        monitor.refresh()
        #expect(samples == [false, false])

        monitor.setMode(.alwaysExceptFullScreen)
        monitor.refresh()
        #expect(samples == [false, false, false])

        monitor.stop()
        monitor.refresh()
        #expect(samples == [false, false, false])
    }

    @Test func monitorReadsTheScreenOnlyWhileSampling() {
        let monitor = FullScreenMonitor()
        var screenReads = 0
        // The screen closure is evaluated only when a consumer is registered for samples.
        monitor.onSample = { _ in }
        monitor.screen = {
            screenReads += 1
            return nil
        }

        monitor.setMode(.always)
        monitor.refresh()
        #expect(screenReads == 0)

        monitor.setMode(.alwaysExceptFullScreen)
        monitor.refresh()
        #expect(screenReads == 1)

        monitor.setMode(.always)
        monitor.refresh()
        #expect(screenReads == 1)
    }

    @Test func visibleFrameEligibilityPrecheckSkipsWideInsets() {
        #expect(FullScreenMonitor.isVisibleFrameEligible(
            screenFrame: fullScreenTestFrame,
            visibleFrame: fullScreenTestFrame
        ))
        #expect(FullScreenMonitor.isVisibleFrameEligible(
            screenFrame: fullScreenTestFrame,
            visibleFrame: fullScreenTestFrame.insetBy(dx: 0, dy: 24)
        ))
        #expect(!FullScreenMonitor.isVisibleFrameEligible(
            screenFrame: fullScreenTestFrame,
            visibleFrame: fullScreenTestFrame.insetBy(dx: 0, dy: 140)
        ))
        #expect(!FullScreenMonitor.isVisibleFrameEligible(
            screenFrame: .zero,
            visibleFrame: .zero
        ))
    }
}
