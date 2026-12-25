import AppKit
import QuartzCore

/// Drives all dock motion from the shared VSync-aligned `MotionDisplayClock`
/// (`CADisplayLink` up to 120 Hz ProMotion), active only while a transition runs.
final class EdgeDockAnimator {
    private enum Channel: Hashable {
        case fade, geometry, slide
    }

    private struct Key: Hashable {
        let panel: ObjectIdentifier
        let channel: Channel

        init(_ panel: EdgeDockPanel, _ channel: Channel) {
            self.panel = ObjectIdentifier(panel)
            self.channel = channel
        }
    }

    private struct Animation {
        let id = UUID()
        let startedAt: CFTimeInterval
        let slideTarget: CGRect?
        let update: (TimeInterval, Bool) -> Bool
    }

    private struct BubbleMotion {
        let spring: EdgeDockSpring
        let startedAt: CFTimeInterval
    }

    private let needsParking = !ProcessInfo.processInfo.isOperatingSystemAtLeast(
        OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)
    )
    private var visiblePanels: Set<ObjectIdentifier> = []
    private var animations: [Key: Animation] = [:]
    private var isClockRegistered = false
    private var bubbleTarget: EdgeDockSpring.Frame?
    private var bubbleMotion: BubbleMotion?
    private(set) var peekProgress: CGFloat = 0
    private var peekTarget: CGFloat = 0
    private var reduceMotion = MarginMotion.reduceMotionEnabled
    private var cachedLeftmostScreenX: CGFloat?
    private var screenObserver: NSObjectProtocol?

    var isAnimating: Bool { !animations.isEmpty }

    init() {
        refreshLeftmostScreenX()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshLeftmostScreenX()
        }
    }

    deinit {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
        unregisterClockIfNeeded()
    }

    func setReduceMotion(_ enabled: Bool) {
        reduceMotion = enabled
        if enabled { step(at: CACurrentMediaTime()) }
    }

    func show(_ panel: EdgeDockPanel, at frame: CGRect, animated: Bool = true, slideFromOffset: CGFloat = 0) {
        let entering = visiblePanels.insert(ObjectIdentifier(panel)).inserted
        // A parked panel keeps `isVisible == true` on macOS 15 but sits offscreen.
        // Treat it as hidden so it is brought front and faded back in.
        let wasVisible = panel.isVisible && !isParked(panel)
        panel.setVibrancyActive(true)
        let slide = Key(panel, .slide)
        if animated, !entering, wasVisible, animations[slide]?.slideTarget == frame { return }
        let shouldSlide = animated && !reduceMotion && slideFromOffset != 0 && (entering || !wasVisible)
        // A re-entry during fade-out starts where the rail is, not at the edge again.
        let offset = wasVisible && panel.alphaValue > 0 ? panel.frame.minX - frame.minX : slideFromOffset
        let initialFrame = shouldSlide && abs(offset) <= abs(slideFromOffset) ? frame.offsetBy(dx: offset, dy: 0) : frame
        animations.removeValue(forKey: slide)
        if panel.frame != initialFrame {
            panel.setFrame(initialFrame, display: false)
        }
        if !wasVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
        }
        if entering || !wasVisible || !animated {
            let fadeTiming = MarginMotion.focus.remaining(from: panel.alphaValue, to: 1, animated: animated)
            fadeIn(panel, timing: fadeTiming)
            if initialFrame != frame {
                let slideFraction = slideFromOffset != 0
                    ? min(1, abs(initialFrame.minX - frame.minX) / abs(slideFromOffset))
                    : 1
                let slideTiming = MarginMotion.focus.remaining(from: 0, to: slideFraction, animated: animated)
                start(slide, slideTarget: frame) { [weak panel] elapsed, reduceMotion in
                    guard let panel else { return true }
                    let progress = easedProgress(elapsed, timing: slideTiming, reduceMotion: reduceMotion)
                    let currentX = initialFrame.minX + (frame.minX - initialFrame.minX) * progress
                    panel.setFrameOrigin(CGPoint(x: currentX, y: frame.minY))
                    return progress == 1
                }
            }
        }
        unregisterClockIfIdle()
    }

    func hide(_ panel: EdgeDockPanel, animated: Bool = false) {
        cancelGeometry(panel)
        panel.setMousePassthrough(true)
        panel.setVibrancyActive(false)
        let fade = Key(panel, .fade)
        // A second dismissal must not cancel the only callback that orders the panel out.
        if visiblePanels.remove(ObjectIdentifier(panel)) == nil {
            guard !animated, animations[fade] != nil else { return }
        }
        animations.removeValue(forKey: fade)
        if animated && !reduceMotion && panel.isVisible && panel.alphaValue > 0.01 {
            let from = panel.alphaValue
            let timing = MarginMotion.hover.remaining(from: from, to: 0)
            let id = ObjectIdentifier(panel)
            start(Key(panel, .fade)) { [weak self, weak panel] elapsed, reduceMotion in
                guard let self, let panel else { return true }
                if self.visiblePanels.contains(id) { return true }
                let progress = easedProgress(elapsed, timing: timing, reduceMotion: reduceMotion)
                panel.alphaValue = from * (1 - progress)
                if progress == 1 {
                    self.parkOrOrderOut(panel)
                }
                return progress == 1
            }
        } else {
            unregisterClockIfIdle()
            panel.alphaValue = 0
            parkOrOrderOut(panel)
        }
    }

    func reset(_ panel: EdgeDockPanel) {
        cancelGeometry(panel)
        animations.removeValue(forKey: Key(panel, .fade))
        visiblePanels.remove(ObjectIdentifier(panel))
        panel.setMousePassthrough(true)
        panel.setVibrancyActive(false)
        panel.alphaValue = 0
        panel.orderOut(nil)
        unregisterClockIfIdle()
    }

    func animateBubble(
        _ panel: BubblePanel, to target: EdgeDockSpring.Frame,
        render: @escaping (EdgeDockSpring.Sample) -> Void
    ) {
        guard target != bubbleTarget else { return }
        let previous = bubbleTarget
        bubbleTarget = target
        guard let previous, !reduceMotion else {
            bubbleMotion = nil
            render(.init(frame: target, velocity: .init(), settled: true))
            return
        }

        let now = CACurrentMediaTime()
        let sample = bubbleMotion.map { $0.spring.sample(elapsed: max(0, now - $0.startedAt)) }
        let spring = EdgeDockSpring(from: sample?.frame ?? previous, target: target, initialVelocity: sample?.velocity ?? .init())
        bubbleMotion = BubbleMotion(spring: spring, startedAt: now)
        start(Key(panel, .geometry), at: now) { [weak self] elapsed, reduceMotion in
            let sample = spring.sample(elapsed: elapsed, reduceMotion: reduceMotion)
            if sample.settled { self?.bubbleMotion = nil }
            render(sample)
            return sample.settled
        }
    }

    func invalidateBubbleGeometry(_ panel: BubblePanel) {
        cancelGeometry(panel)
    }

    func animatePeek(_ panel: PeekPanel, near: Bool, render: @escaping (CGFloat) -> Void) {
        let target: CGFloat = near ? 1 : 0
        guard target != peekTarget else { return }
        let from = peekProgress
        peekTarget = target
        let timing = MarginMotion.hover.remaining(from: from, to: target)
        start(Key(panel, .geometry)) { [weak self] elapsed, reduceMotion in
            let progress = easedProgress(elapsed, timing: timing, reduceMotion: reduceMotion)
            let value = from + (target - from) * progress
            self?.peekProgress = value
            render(value)
            return progress == 1
        }
    }

    func unfurl(_ panel: RailPanel, at frame: CGRect, render: @escaping (CGFloat) -> Void) {
        // Position the panel before rendering frame 0 so layout/scale match the target screen.
        show(panel, at: frame, animated: false)
        start(Key(panel, .geometry)) { elapsed, reduceMotion in
            let progress = easedProgress(elapsed, timing: MarginMotion.dockUnfurl, reduceMotion: reduceMotion)
            render(progress)
            return progress == 1
        }
    }

    func finishUnfurl(_ panel: RailPanel) {
        if let slide = animations.removeValue(forKey: Key(panel, .slide)) { _ = slide.update(0, true) }
        if let animation = animations.removeValue(forKey: Key(panel, .geometry)) {
            _ = animation.update(0, true)
        }
        unregisterClockIfIdle()
    }

    private func cancelGeometry(_ panel: EdgeDockPanel) {
        animations.removeValue(forKey: Key(panel, .slide))
        animations.removeValue(forKey: Key(panel, .geometry))
        if panel is BubblePanel {
            bubbleTarget = nil
            bubbleMotion = nil
        }
        if panel is PeekPanel {
            peekProgress = 0
            peekTarget = 0
        }
        unregisterClockIfIdle()
    }

    private func fadeIn(_ panel: EdgeDockPanel, timing: MarginMotion.Timing) {
        let from = panel.alphaValue
        start(Key(panel, .fade)) { [weak panel] elapsed, reduceMotion in
            guard let panel else { return true }
            let progress = easedProgress(elapsed, timing: timing, reduceMotion: reduceMotion)
            panel.alphaValue = from + (1 - from) * progress
            return progress == 1
        }
    }

    private func start(
        _ key: Key, at now: CFTimeInterval = CACurrentMediaTime(),
        slideTarget: CGRect? = nil, update: @escaping (TimeInterval, Bool) -> Bool
    ) {
        animations.removeValue(forKey: key)
        if update(0, reduceMotion) {
            unregisterClockIfIdle()
            return
        }
        animations[key] = Animation(startedAt: now, slideTarget: slideTarget, update: update)
        registerClockIfNeeded()
    }

    private func registerClockIfNeeded() {
        guard !isClockRegistered else { return }
        isClockRegistered = true
        MotionDisplayClock.shared.register(id: ObjectIdentifier(self)) { [weak self] now in
            self?.step(at: now)
        }
    }

    private func unregisterClockIfIdle() {
        guard animations.isEmpty else { return }
        unregisterClockIfNeeded()
    }

    private func unregisterClockIfNeeded() {
        guard isClockRegistered else { return }
        isClockRegistered = false
        MotionDisplayClock.shared.unregister(id: ObjectIdentifier(self))
    }

    private func step(at now: CFTimeInterval) {
        let keys = Array(animations.keys)
        for key in keys {
            guard let animation = animations[key] else { continue }
            if animation.update(max(0, now - animation.startedAt), reduceMotion), animations[key]?.id == animation.id {
                animations.removeValue(forKey: key)
            }
        }
        unregisterClockIfIdle()
    }

    private func refreshLeftmostScreenX() {
        cachedLeftmostScreenX = NSScreen.screens.map(\.frame.minX).min()
    }

    private func leftmostScreenX() -> CGFloat? {
        if let cached = cachedLeftmostScreenX {
            return cached
        }
        refreshLeftmostScreenX()
        return cachedLeftmostScreenX
    }

    private func parkOrOrderOut(_ panel: EdgeDockPanel) {
        panel.setVibrancyActive(false)
        if needsParking, let leftmost = leftmostScreenX() {
            panel.setFrameOrigin(CGPoint(x: leftmost - panel.frame.width - 1, y: panel.frame.minY))
        } else {
            panel.orderOut(nil)
        }
    }

    /// A parked panel keeps `isVisible == true` on macOS 15. Only the exact offscreen
    /// position used by `parkOrOrderOut` counts as parked; arbitrary offscreen test
    /// frames must still behave like visible panels.
    private func isParked(_ panel: EdgeDockPanel) -> Bool {
        guard panel.isVisible, let leftmost = leftmostScreenX() else { return false }
        return abs(panel.frame.minX - (leftmost - panel.frame.width - 1)) <= 1
    }
}

private func easedProgress(_ elapsed: TimeInterval, timing: MarginMotion.Timing, reduceMotion: Bool) -> CGFloat {
    guard !reduceMotion, timing.duration > 0, elapsed < timing.duration else { return 1 }
    return timing.easing(CGFloat(max(0, elapsed) / timing.duration))
}
