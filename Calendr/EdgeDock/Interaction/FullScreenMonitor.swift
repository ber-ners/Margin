import AppKit

/// Samples the window list only while the display mode needs the full-screen heuristic.
/// Runs `CGWindowListCopyWindowInfo` off the main thread after a cheap `visibleFrame`
/// pre-check and listens to workspace activation/space notifications so fallback
/// polling stays low-power.
final class FullScreenMonitor {
    struct Window {
        let bounds: CGRect
        let layer: Int
        let ownerPID: pid_t
    }

    var screen: (() -> NSScreen?)?
    var onSample: ((Bool) -> Void)?

    private static let probeQueue = DispatchQueue(label: "margin.edgedock.fullscreen.probe", qos: .utility)

    private var timer: Timer?
    private var mode: EdgeDockMode = .autoHide
    private var interval: TimeInterval = 2.0
    private var isActive = true
    private var detectedFullScreen = false
    private var isProbeInFlight = false
    private var probeGeneration: UInt64 = 0
    private var workspaceObservers: [NSObjectProtocol] = []

    /// Menu bar, notch and an auto-hide Dock can all subtract from `visibleFrame`
    /// even while a full-screen app covers the whole display.
    private static let systemUIAllowance: CGFloat = 100

    var isPolling: Bool { timer?.isValid == true }

    deinit {
        stop()
    }

    func setMode(_ mode: EdgeDockMode) {
        self.mode = mode
        guard mode == .alwaysExceptFullScreen, isActive else {
            stop()
            return
        }
        installWorkspaceObserversIfNeeded()
        scheduleTimer()
    }

    /// Pauses polling when the dock is stopped, without losing the configured mode.
    func setActive(_ active: Bool) {
        guard isActive != active else { return }
        isActive = active
        setMode(mode)
    }

    private func installWorkspaceObserversIfNeeded() {
        guard workspaceObservers.isEmpty else { return }
        let wsCenter = NSWorkspace.shared.notificationCenter
        let refreshNames: [NSNotification.Name] = [
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.activeSpaceDidChangeNotification
        ]
        var observers = refreshNames.map { name in
            wsCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.refresh()
            }
        }
        observers.append(
            wsCenter.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
                self?.timer?.invalidate()
                self?.timer = nil
            }
        )
        observers.append(
            wsCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self, self.isPolling else { return }
                self.scheduleTimer()
                self.refresh()
            }
        )
        workspaceObservers = observers
    }

    private func removeWorkspaceObservers() {
        guard !workspaceObservers.isEmpty else { return }
        let wsCenter = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach { wsCenter.removeObserver($0) }
        workspaceObservers.removeAll()
    }

    private func scheduleTimer() {
        // Workspace notifications deliver immediate transitions; keep fallback polling light.
        let desired: TimeInterval = detectedFullScreen ? 1.5 : 2.5
        if timer?.isValid == true, abs(interval - desired) < 0.01 { return }
        timer?.invalidate()
        let timer = Timer(timeInterval: desired, repeats: true) { [weak self] _ in
            self?.refresh()
        }
        timer.tolerance = 0.35
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        interval = desired
    }

    func stop() {
        probeGeneration &+= 1
        isProbeInFlight = false
        timer?.invalidate()
        timer = nil
        removeWorkspaceObservers()
    }

    func refresh() {
        guard isPolling else { return }
        guard let targetScreen = screen?() else {
            deliverSample(false)
            return
        }
        let frame = targetScreen.frame
        let visibleFrame = targetScreen.visibleFrame
        guard !frame.isEmpty, let primary = NSScreen.screens.first else {
            deliverSample(false)
            return
        }
        let topLeftScreen = ScreenPlacement.convertToTopLeft(frame, relativeTo: primary.frame)
        let topLeftVisible = ScreenPlacement.convertToTopLeft(visibleFrame, relativeTo: primary.frame)
        // Cheap geometry pre-check avoids WindowServer IPC when a visible side Dock
        // or inset already rules out full-screen mode.
        guard Self.isVisibleFrameEligible(screenFrame: topLeftScreen, visibleFrame: topLeftVisible) else {
            deliverSample(false)
            return
        }
        guard !isProbeInFlight else { return }
        isProbeInFlight = true
        let generation = probeGeneration
        let ownPID = ProcessInfo.processInfo.processIdentifier
        Self.probeQueue.async { [weak self] in
            let isFullScreen = probeWindowsOnBackground(
                screenFrame: topLeftScreen,
                visibleFrame: topLeftVisible,
                ownPID: ownPID
            )
            DispatchQueue.main.async { [weak self] in
                guard let self, self.probeGeneration == generation else { return }
                self.isProbeInFlight = false
                guard self.isPolling else { return }
                self.deliverSample(isFullScreen)
            }
        }
    }

    private func deliverSample(_ isFullScreen: Bool) {
        if isFullScreen != detectedFullScreen {
            detectedFullScreen = isFullScreen
            scheduleTimer()
        }
        onSample?(isFullScreen)
    }

    static func isVisibleFrameEligible(screenFrame: CGRect, visibleFrame: CGRect) -> Bool {
        guard !screenFrame.isEmpty else { return false }
        let tolerance: CGFloat = 2
        // `visibleFrame` must still live inside the display; only its insets are tolerant.
        guard visibleFrame.minX >= screenFrame.minX - tolerance,
              visibleFrame.maxX <= screenFrame.maxX + tolerance,
              visibleFrame.minY >= screenFrame.minY - tolerance,
              visibleFrame.maxY <= screenFrame.maxY + tolerance else { return false }
        let horizontalInset = max(0, screenFrame.width - visibleFrame.width)
        let verticalInset = max(0, screenFrame.height - visibleFrame.height)
        return horizontalInset <= tolerance && verticalInset <= systemUIAllowance
    }

    /// Frames and window bounds must share the same coordinate space.
    static func isDisplayFullScreen(screenFrame: CGRect, visibleFrame: CGRect, windows: [Window], ownPID: pid_t) -> Bool {
        guard isVisibleFrameEligible(screenFrame: screenFrame, visibleFrame: visibleFrame) else { return false }
        let windowTolerance: CGFloat = 1
        return windows.contains { window in
            window.ownerPID != ownPID && window.layer == 0
                && abs(window.bounds.minX - screenFrame.minX) <= windowTolerance
                && abs(window.bounds.minY - screenFrame.minY) <= windowTolerance
                && abs(window.bounds.maxX - screenFrame.maxX) <= windowTolerance
                && abs(window.bounds.maxY - screenFrame.maxY) <= windowTolerance
        }
    }
}

private func probeWindowsOnBackground(screenFrame: CGRect, visibleFrame: CGRect, ownPID: pid_t) -> Bool {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]] ?? []
    let candidates = windows.compactMap { window -> FullScreenMonitor.Window? in
        guard let owner = window[kCGWindowOwnerPID as String] as? pid_t,
              let layer = window[kCGWindowLayer as String] as? Int,
              layer == 0,
              owner != ownPID,
              let dictionary = window[kCGWindowBounds as String] as? [String: Any],
              let bounds = CGRect(dictionaryRepresentation: dictionary as CFDictionary) else { return nil }
        return FullScreenMonitor.Window(bounds: bounds, layer: layer, ownerPID: owner)
    }
    return FullScreenMonitor.isDisplayFullScreen(
        screenFrame: screenFrame,
        visibleFrame: visibleFrame,
        windows: candidates,
        ownPID: ownPID
    )
}
