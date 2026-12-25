import AppKit

/// Samples local and global pointer events and keeps transparent portions of the dock click-through.
final class PointerTracker {
    typealias Sample = (globalPoint: CGPoint, localTopLeftPoint: CGPoint, isPrimaryMouseDown: Bool)

    struct Layout {
        let rail: EdgeDockRailBounds
        var railPath: CGPath
        let peek: CGRect
        var peekPath: CGPath
        let wake: CGRect
        let approach: CGRect
        let trigger: CGRect
        let overshoot: CGRect
    }

    struct Bubble {
        let frame: CGRect
        let path: CGPath
        let corridor: CGRect
    }

    private struct RailPress {
        let point: CGPoint
        var dragged = false
    }

    var screenFrame: ((CGPoint, Bool) -> CGRect?)?
    var onSample: ((Sample) -> Void)?
    var onPeekClick: (() -> Void)?
    var onRailClick: ((CGPoint) -> Void)?
    var onRailDrag: ((_ start: CGPoint, _ point: CGPoint, _ ended: Bool) -> Void)?

    private let peekPanel: PeekPanel
    private let railPanel: RailPanel
    private let bubblePanel: BubblePanel
    private let eventMask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged]

    private var isRunning = false
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var intentTimer: Timer?
    private var intentDeadline: TimeInterval?
    private var railPress: RailPress?
    private var pendingMoveSample = false

    init(peekPanel: PeekPanel, railPanel: RailPanel, bubblePanel: BubblePanel) {
        self.peekPanel = peekPanel
        self.railPanel = railPanel
        self.bubblePanel = bubblePanel
    }

    deinit { stop() }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: eventMask) { [weak self] event in
            _ = self?.handle(event, local: false)
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: eventMask) { [weak self] event in
            self?.handle(event, local: true) == true ? nil : event
        }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        pendingMoveSample = false
        scheduleSample(at: nil)
        cancelRailPress()
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = nil
        localMonitor = nil
        peekPanel.setMousePassthrough(true)
        railPanel.setMousePassthrough(true)
        bubblePanel.setMousePassthrough(true)
    }

    func cancelRailPress() {
        railPress = nil
    }

    func sample() {
        guard isRunning else { return }
        sample(point: NSEvent.mouseLocation, isPrimaryMouseDown: NSEvent.pressedMouseButtons & 1 != 0)
    }

    private func sample(point: CGPoint, isPrimaryMouseDown: Bool) {
        guard isRunning else { return }
        guard let frame = screenFrame?(point, isPrimaryMouseDown) else { return }
        onSample?((point, ScreenPlacement.convertToTopLeft(point, relativeTo: frame), isPrimaryMouseDown))
    }

    private func scheduleCoalescedMoveSample() {
        guard !pendingMoveSample else { return }
        pendingMoveSample = true
        DispatchQueue.main.async { [weak self] in
            guard let self, self.pendingMoveSample else { return }
            self.pendingMoveSample = false
            self.sample()
        }
    }

    func scheduleSample(at deadline: TimeInterval?) {
        guard deadline != intentDeadline else { return }
        intentTimer?.invalidate()
        intentTimer = nil
        intentDeadline = nil
        guard isRunning, let deadline else { return }

        let delay = max(0, deadline - ProcessInfo.processInfo.systemUptime)
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            self?.intentTimer = nil
            self?.intentDeadline = nil
            self?.sample()
        }
        RunLoop.main.add(timer, forMode: .common)
        intentTimer = timer
        intentDeadline = deadline
    }

    func evaluate(
        _ sample: Sample, layout: Layout, bubble: Bubble?, revealed: Bool, metrics: EdgeDockMetrics
    ) -> EdgeDockState.Input {
        let point = sample.localTopLeftPoint
        let (inPeek, inRail) = updateHitTesting(at: point, layout: layout, bubble: bubble, revealed: revealed)
        return EdgeDockState.Input(
            dragging: sample.isPrimaryMouseDown,
            inTrigger: EdgeDockGeometry.containsInclusive(revealed ? layout.overshoot : layout.trigger, point),
            inPeek: inPeek,
            inWake: EdgeDockGeometry.containsInclusive(layout.wake, point),
            inRail: inRail,
            inBubble: bubble.map { EdgeDockGeometry.containsInclusive($0.frame, point) } ?? false,
            inCorridor: bubble.map { EdgeDockGeometry.containsInclusive($0.corridor, point) } ?? false,
            cellIndex: inRail ? EdgeDockGeometry.cellAt(
                point: point, railBounds: layout.rail, cellCount: layout.rail.cells.kinds.count, metrics: metrics
            ) : nil
        )
    }

    @discardableResult
    func updateHitTesting(at point: CGPoint, layout: Layout, bubble: Bubble?, revealed: Bool) -> (inPeek: Bool, inRail: Bool) {
        let peekPoint = pointInWindow(point, frame: layout.peek)
        // Reject far-away points with a cheap rect test before asking CGPath.
        let inPeek = !revealed
            && EdgeDockGeometry.containsInclusive(layout.peek, point)
            && peekPanel.handleRectInWindow.contains(peekPoint)
            && layout.peekPath.contains(peekPoint)
        let railFrame = layout.rail.frame
        let inRail = revealed
            && EdgeDockGeometry.containsInclusive(railFrame, point)
            && layout.railPath.contains(pointInWindow(point, frame: railFrame))
        let hitsBubble = bubble.map { bubble in
            EdgeDockGeometry.containsInclusive(bubble.frame, point)
                && bubble.path.contains(pointInWindow(point, frame: bubble.frame))
        } ?? false

        updatePassthrough(of: peekPanel, to: !inPeek || !peekPanel.isVisible)
        updatePassthrough(of: railPanel, to: railPress == nil && (!inRail || !railPanel.isVisible))
        updatePassthrough(of: bubblePanel, to: !hitsBubble || !bubblePanel.isVisible)
        return (inPeek, inRail)
    }

    private func handle(_ event: NSEvent, local: Bool) -> Bool {
        guard isRunning else { return false }
        let point = NSEvent.mouseLocation
        let isPrimaryMouseDown = NSEvent.pressedMouseButtons & 1 != 0
        var handled = false
        switch event.type {
        case .leftMouseDown where local:
            if event.window === peekPanel, !peekPanel.ignoresMouseEvents {
                onPeekClick?()
                handled = true
            } else if event.window === railPanel, !railPanel.ignoresMouseEvents {
                railPress = RailPress(point: point)
                handled = true
            }
        case .leftMouseDragged:
            if var press = railPress {
                if press.dragged || hypot(point.x - press.point.x, point.y - press.point.y) >= 4 {
                    press.dragged = true
                    railPress = press
                    onRailDrag?(press.point, point, false)
                }
                handled = true
            }
        case .leftMouseUp, .mouseMoved:
            if let press = railPress, event.type == .leftMouseUp || !isPrimaryMouseDown {
                railPress = nil
                if press.dragged {
                    onRailDrag?(press.point, point, true)
                } else if event.type == .leftMouseUp {
                    onRailClick?(point)
                }
                handled = event.type == .leftMouseUp
            }
        default:
            break
        }
        if event.type == .mouseMoved && !handled && railPress == nil {
            scheduleCoalescedMoveSample()
        } else {
            pendingMoveSample = false
            sample(point: point, isPrimaryMouseDown: isPrimaryMouseDown)
        }
        return handled
    }
}

private func pointInWindow(_ point: CGPoint, frame: CGRect) -> CGPoint {
    CGPoint(x: point.x - frame.minX, y: point.y - frame.minY)
}

private func updatePassthrough(of panel: EdgeDockPanel, to passthrough: Bool) {
    if panel.ignoresMouseEvents != passthrough {
        panel.setMousePassthrough(passthrough)
    }
}
