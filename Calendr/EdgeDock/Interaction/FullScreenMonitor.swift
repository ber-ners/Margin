import AppKit

/// Samples the window list only while the display mode needs the full-screen heuristic.
final class FullScreenMonitor {
    struct Window {
        let bounds: CGRect
        let layer: Int
        let ownerPID: pid_t
    }

    var screen: (() -> NSScreen?)?
    var onSample: ((Bool) -> Void)?

    private var timer: Timer?
    private var mode: EdgeDockMode = .autoHide
    private var interval: TimeInterval = 1
    private var isActive = true
    private var detectedFullScreen = false

    /// Menu bar, notch and an auto-hide Dock can all subtract from `visibleFrame`
    /// even while a full-screen app covers the whole display.
    private static let systemUIAllowance: CGFloat = 100

    var isPolling: Bool { timer?.isValid == true }

    deinit { timer?.invalidate() }

    func setMode(_ mode: EdgeDockMode) {
        self.mode = mode
        guard mode == .alwaysExceptFullScreen, isActive else {
            stop()
            return
        }
        scheduleTimer()
    }

    /// Pauses polling when the dock is stopped, without losing the configured mode.
    func setActive(_ active: Bool) {
        guard isActive != active else { return }
        isActive = active
        setMode(mode)
    }

    private func scheduleTimer() {
        let desired: TimeInterval = detectedFullScreen ? 0.5 : 1
        if timer?.isValid == true, abs(interval - desired) < 0.01 { return }
        timer?.invalidate()
        let timer = Timer(timeInterval: desired, repeats: true) { [weak self] _ in
            self?.refresh()
        }
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        interval = desired
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        guard isPolling else { return }
        let isFullScreen = screen?().map(probe) ?? false
        if isFullScreen != detectedFullScreen {
            detectedFullScreen = isFullScreen
            scheduleTimer()
        }
        onSample?(isFullScreen)
    }

    /// Frames and window bounds must share the same coordinate space.
    static func isDisplayFullScreen(screenFrame: CGRect, visibleFrame: CGRect, windows: [Window], ownPID: pid_t) -> Bool {
        guard !screenFrame.isEmpty else { return false }
        let tolerance: CGFloat = 2
        let windowTolerance: CGFloat = 1
        // `visibleFrame` must still live inside the display; only its insets are tolerant.
        guard visibleFrame.minX >= screenFrame.minX - tolerance,
              visibleFrame.maxX <= screenFrame.maxX + tolerance,
              visibleFrame.minY >= screenFrame.minY - tolerance,
              visibleFrame.maxY <= screenFrame.maxY + tolerance else { return false }
        let horizontalInset = max(0, screenFrame.minX - visibleFrame.minX)
            + max(0, visibleFrame.maxX - screenFrame.maxX)
        let verticalInset = max(0, screenFrame.minY - visibleFrame.minY)
            + max(0, visibleFrame.maxY - screenFrame.maxY)
        guard horizontalInset <= tolerance, verticalInset <= systemUIAllowance else { return false }
        return windows.contains { window in
            window.ownerPID != ownPID && window.layer == 0
                && abs(window.bounds.minX - screenFrame.minX) <= windowTolerance
                && abs(window.bounds.minY - screenFrame.minY) <= windowTolerance
                && abs(window.bounds.maxX - screenFrame.maxX) <= windowTolerance
                && abs(window.bounds.maxY - screenFrame.maxY) <= windowTolerance
        }
    }
}

private func probe(_ screen: NSScreen) -> Bool {
    let frame = screen.frame
    let visibleFrame = screen.visibleFrame
    guard !frame.isEmpty, let primary = NSScreen.screens.first else { return false }
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]] ?? []
    let candidates = windows.compactMap { window -> FullScreenMonitor.Window? in
        guard let owner = window[kCGWindowOwnerPID as String] as? pid_t,
              let layer = window[kCGWindowLayer as String] as? Int,
              let dictionary = window[kCGWindowBounds as String] as? [String: Any],
              let bounds = CGRect(dictionaryRepresentation: dictionary as CFDictionary) else { return nil }
        return FullScreenMonitor.Window(bounds: bounds, layer: layer, ownerPID: owner)
    }
    // Window-list bounds are in global top-left coordinates, including displays above or left of the primary.
    return FullScreenMonitor.isDisplayFullScreen(
        screenFrame: ScreenPlacement.convertToTopLeft(frame, relativeTo: primary.frame),
        visibleFrame: ScreenPlacement.convertToTopLeft(visibleFrame, relativeTo: primary.frame),
        windows: candidates,
        ownPID: ProcessInfo.processInfo.processIdentifier
    )
}
