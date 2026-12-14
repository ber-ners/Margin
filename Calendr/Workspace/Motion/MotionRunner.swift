//
//  MotionRunner.swift
//  Calendr
//
//  A single, interruptible animation driver. Mirrors the proven 60 Hz timer
//  design in EdgeDockAnimator, but keyed by string so any view can retarget an
//  animation by calling run(_:timing:...) again with the same key.
//

import AppKit
import QuartzCore

final class MotionRunner {

    private struct Animation {
        let id: UUID
        let start: CFTimeInterval
        let timing: MarginMotion.Timing
        let update: (CGFloat) -> Void
        let completion: (() -> Void)?
    }

    private var animations: [String: Animation] = [:]
    private var timer: Timer?
    private let reduceMotionProvider: () -> Bool
    private var reduceMotion: Bool

    init(reduceMotionProvider: @escaping () -> Bool = { MarginMotion.reduceMotionEnabled }) {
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
        timer?.invalidate()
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

        if reduceMotion || timing.duration <= 0 {
            animations[key] = nil
            update(1)
            completion?()
            stopTimerIfIdle()
            return id
        }

        animations[key] = Animation(
            id: id,
            start: CACurrentMediaTime(),
            timing: timing,
            update: update,
            completion: completion
        )
        startTimerIfNeeded()
        return id
    }

    func isAnimating(_ key: String) -> Bool {
        animations[key] != nil
    }

    func cancel(_ key: String) {
        animations[key] = nil
        stopTimerIfIdle()
    }

    func cancelAll() {
        animations.removeAll()
        stopTimerIfIdle()
    }

    private func startTimerIfNeeded() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in
            self?.step()
        }
        timer.tolerance = 0.001
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stopTimerIfIdle() {
        guard animations.isEmpty else { return }
        timer?.invalidate()
        timer = nil
    }

    @objc private func step() {
        guard !animations.isEmpty else {
            stopTimerIfIdle()
            return
        }

        let now = CACurrentMediaTime()
        for (key, animation) in animations {
            // A stale entry can survive one turn if it was replaced from a
            // callback; the UUID guard makes retargeting safe.
            guard animations[key]?.id == animation.id else { continue }
            let raw = CGFloat((now - animation.start) / animation.timing.duration)
            let progress = min(1, max(0, raw))
            animation.update(animation.timing.easing(progress))
            if progress >= 1, animations[key]?.id == animation.id {
                animations[key] = nil
                animation.completion?()
            }
        }
        stopTimerIfIdle()
    }

    @objc private func accessibilityOptionsChanged(_ notification: Notification) {
        reduceMotion = reduceMotionProvider()
        if reduceMotion { finishAll() }
    }

    /// Commit the latest targets when a view disappears. Removing the keyed
    /// entry after its update lets disclosure delegates read the final height.
    func finishAll() {
        for (key, animation) in animations {
            guard animations[key]?.id == animation.id else { continue }
            animation.update(1)
            guard animations[key]?.id == animation.id else { continue }
            animations[key] = nil
            animation.completion?()
        }
        stopTimerIfIdle()
    }
}
