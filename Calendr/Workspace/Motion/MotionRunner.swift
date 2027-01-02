//
//  MotionRunner.swift
//  Calendr
//
//  A single, interruptible animation driver backed by a shared VSync-aligned
//  CADisplayLink (supporting up to 120 Hz ProMotion displays) with an automatic
//  Timer fallback for headless environments. Keyed by string so any view can
//  retarget an animation by calling run(_:timing:...) again with the same key.
//

import AppKit
import QuartzCore

/// Shared main-thread display-refresh pump. Runs a single `CADisplayLink` only
/// while at least one client is active, coalescing all active view/panel motion
/// into one VSync-aligned frame commit and idling at zero CPU when empty.
final class MotionDisplayClock: NSObject {

    static let shared = MotionDisplayClock()

    private struct Client {
        let token: UInt64
        let tick: (CFTimeInterval) -> Bool
    }

    private var clients: [ObjectIdentifier: Client] = [:]
    private var nextToken: UInt64 = 0
    private var displayLink: CADisplayLink?
    private var fallbackTimer: Timer?
    private var screenObserver: NSObjectProtocol?

    var isRunning: Bool {
        displayLink != nil || fallbackTimer?.isValid == true
    }

    var activeClientCount: Int {
        clients.count
    }

    override init() {
        super.init()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.rebuildDisplayLinkIfActive()
        }
    }

    deinit {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
        stopDriver()
    }

    @discardableResult
    func register(id: ObjectIdentifier, tick: @escaping (CFTimeInterval) -> Bool) -> UInt64 {
        nextToken &+= 1
        let token = nextToken
        clients[id] = Client(token: token, tick: tick)
        startDriverIfNeeded()
        return token
    }

    @discardableResult
    func register(id: ObjectIdentifier, tick: @escaping (CFTimeInterval) -> Void) -> UInt64 {
        register(id: id) { timestamp in
            tick(timestamp)
            return true
        }
    }

    func unregister(id: ObjectIdentifier, token: UInt64? = nil) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.unregister(id: id, token: token)
            }
            return
        }
        if let token, let existing = clients[id], existing.token != token {
            return
        }
        clients.removeValue(forKey: id)
        if clients.isEmpty {
            stopDriver()
        }
    }

    private func startDriverIfNeeded() {
        guard !isRunning else { return }
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let link = screen.displayLink(target: self, selector: #selector(displayLinkDidFire(_:)))
            if #available(macOS 14.0, *) {
                link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            }
            link.add(to: .main, forMode: .common)
            displayLink = link
        } else {
            let timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
                self?.fire(timestamp: CACurrentMediaTime())
            }
            timer.tolerance = 0.001
            RunLoop.main.add(timer, forMode: .common)
            fallbackTimer = timer
        }
    }

    private func rebuildDisplayLinkIfActive() {
        guard !clients.isEmpty else { return }
        stopDriver()
        startDriverIfNeeded()
    }

    private func stopDriver() {
        displayLink?.invalidate()
        displayLink = nil
        fallbackTimer?.invalidate()
        fallbackTimer = nil
    }

    @objc private func displayLinkDidFire(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        let target = link.targetTimestamp
        // Sample at the upcoming presentation timestamp when sane so custom-drawn
        // motion lands in phase with Core Animation commits.
        let sampleTime: CFTimeInterval
        if target.isFinite, target >= now, (target - now) <= 0.05 {
            sampleTime = target
        } else {
            sampleTime = now
        }
        fire(timestamp: sampleTime)
    }

    private func fire(timestamp: CFTimeInterval) {
        guard !clients.isEmpty else {
            stopDriver()
            return
        }
        let activeIDs = Array(clients.keys)
        for id in activeIDs {
            guard let client = clients[id] else { continue }
            if !client.tick(timestamp) {
                clients.removeValue(forKey: id)
            }
        }
        if clients.isEmpty {
            stopDriver()
        }
    }

    func tickOnceForTesting(timestamp: CFTimeInterval = CACurrentMediaTime()) {
        fire(timestamp: timestamp)
    }
}

final class MotionRunner {

    private struct Animation {
        let id: UUID
        let start: CFTimeInterval
        let timing: MarginMotion.Timing
        let update: (CGFloat) -> Void
        let completion: (() -> Void)?
    }

    private var animations: [String: Animation] = [:]
    private let clock: MotionDisplayClock
    private let reduceMotionProvider: () -> Bool
    private var reduceMotion: Bool
    private var clockToken: UInt64?

    init(
        clock: MotionDisplayClock = .shared,
        reduceMotionProvider: @escaping () -> Bool = { MarginMotion.reduceMotionEnabled }
    ) {
        self.clock = clock
        self.reduceMotionProvider = reduceMotionProvider
        reduceMotion = reduceMotionProvider()
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(accessibilityOptionsChanged(_:)),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil
        )
    }

    deinit {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        unregisterIfNeeded()
    }

    /// Starts (or retargets) an animation. Reusing a key discards the previous
    /// animation; its completion is never called, so rapid reversal never
    /// queues stale state.
    @discardableResult
    func run(
        _ key: String,
        timing: MarginMotion.Timing,
        update: @escaping (CGFloat) -> Void,
        completion: (() -> Void)? = nil
    ) -> UUID {
        let id = UUID()

        if reduceMotion || !timing.duration.isFinite || timing.duration <= 0 {
            animations[key] = nil
            update(1)
            completion?()
            unregisterIfIdle()
            return id
        }

        animations[key] = Animation(
            id: id,
            start: CACurrentMediaTime(),
            timing: timing,
            update: update,
            completion: completion
        )
        registerIfNeeded()
        return id
    }

    func isAnimating(_ key: String) -> Bool {
        animations[key] != nil
    }

    func cancel(_ key: String) {
        animations[key] = nil
        unregisterIfIdle()
    }

    func cancelAll() {
        animations.removeAll()
        unregisterIfIdle()
    }

    private func registerIfNeeded() {
        guard clockToken == nil else { return }
        clockToken = clock.register(id: ObjectIdentifier(self)) { [weak self] now in
            guard let self else { return false }
            self.step(at: now)
            return true
        }
    }

    private func unregisterIfIdle() {
        guard animations.isEmpty else { return }
        unregisterIfNeeded()
    }

    private func unregisterIfNeeded() {
        guard let token = clockToken else { return }
        clockToken = nil
        clock.unregister(id: ObjectIdentifier(self), token: token)
    }

    private func step(at now: CFTimeInterval) {
        guard !animations.isEmpty else {
            unregisterIfIdle()
            return
        }

        let keys = Array(animations.keys)
        for key in keys {
            // A stale entry can survive one turn if it was replaced from a
            // callback; the UUID guard makes retargeting safe.
            guard let animation = animations[key] else { continue }
            let progress: CGFloat
            if !animation.timing.duration.isFinite || animation.timing.duration <= 0 {
                progress = 1
            } else {
                let raw = CGFloat((now - animation.start) / animation.timing.duration)
                progress = raw.isFinite ? min(1, max(0, raw)) : 1
            }
            animation.update(animation.timing.easing(progress))
            if progress >= 1, animations[key]?.id == animation.id {
                animations[key] = nil
                animation.completion?()
            }
        }
        unregisterIfIdle()
    }

    @objc private func accessibilityOptionsChanged(_ notification: Notification) {
        reduceMotion = reduceMotionProvider()
        if reduceMotion { finishAll() }
    }

    /// Commit the latest targets when a view disappears. Removing the keyed
    /// entry after its update lets disclosure delegates read the final height.
    func finishAll() {
        let keys = Array(animations.keys)
        for key in keys {
            guard let animation = animations[key] else { continue }
            animation.update(1)
            guard animations[key]?.id == animation.id else { continue }
            animations[key] = nil
            animation.completion?()
        }
        unregisterIfIdle()
    }
}
