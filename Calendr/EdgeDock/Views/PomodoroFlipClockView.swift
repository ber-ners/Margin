//
//  PomodoroFlipClockView.swift
//  Calendr
//
//  Physical split-flap flip-clock widget for the Edge Dock Pomodoro bubble.
//  Displays MM and SS in two rounded cards with a center hinge and supports
//  5-minute scroll adjustment on the minutes card while idle.
//

import AppKit
import QuartzCore

final class PomodoroFlipClockView: EdgeDockFlippedView {

    var onStepMinutes: ((Int) -> Void)?
    var isAdjustable: Bool = true {
        didSet {
            minutesCard.toolTip = isAdjustable ? "滚动调整时长（5–60 分钟）" : nil
        }
    }

    private let minutesCard = FlipCardView()
    private let secondsCard = FlipCardView()

    private let cardSize = NSSize(width: 78, height: 70)
    private let cardSpacing: CGFloat = 10

    private var lastMinutes: Int?
    private var lastSeconds: Int?
    private var scrollAccum: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        addSubview(minutesCard)
        addSubview(secondsCard)
        minutesCard.setAccessibilityIdentifier("edgeDock.pomodoro.minutesCard")
        secondsCard.setAccessibilityIdentifier("edgeDock.pomodoro.secondsCard")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: cardSize.width * 2 + cardSpacing, height: cardSize.height)
    }

    override func layout() {
        super.layout()
        minutesCard.frame = NSRect(x: 0, y: 0, width: cardSize.width, height: cardSize.height)
        secondsCard.frame = NSRect(x: cardSize.width + cardSpacing, y: 0, width: cardSize.width, height: cardSize.height)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    func refreshAppearance() {
        minutesCard.refreshAppearance()
        secondsCard.refreshAppearance()
    }

    func display(minutes: Int, seconds: Int, animated: Bool) {
        let clampedMinutes = max(0, min(99, minutes))
        let clampedSeconds = max(0, min(59, seconds))

        let minuteForward: Bool
        if let prev = lastMinutes {
            // Countdown ticks down (forward flip); duration step-up flips forward, step-down reverses.
            minuteForward = clampedMinutes < prev || (clampedMinutes - prev) >= 5
        } else {
            minuteForward = true
        }
        let secondForward = lastSeconds.map { clampedSeconds <= $0 || (clampedSeconds == 59 && $0 == 0) } ?? true

        minutesCard.display(String(format: "%02d", clampedMinutes), forward: minuteForward, animated: animated)
        secondsCard.display(String(format: "%02d", clampedSeconds), forward: secondForward, animated: animated)

        lastMinutes = clampedMinutes
        lastSeconds = clampedSeconds

        let clockText = String(format: "%02d:%02d", clampedMinutes, clampedSeconds)
        setAccessibilityValue(clockText)
        setAccessibilityLabel(clockText)
    }

    override func scrollWheel(with event: NSEvent) {
        guard isAdjustable else {
            super.scrollWheel(with: event)
            return
        }
        let p = convert(event.locationInWindow, from: nil)
        guard minutesCard.frame.contains(p) else {
            super.scrollWheel(with: event)
            return
        }
        let dy = event.scrollingDeltaY
        guard abs(dy) > 0.2 else { return }
        if event.phase == .began { scrollAccum = 0 }
        scrollAccum += dy
        let threshold: CGFloat = event.hasPreciseScrollingDeltas ? 14 : 1
        if scrollAccum >= threshold {
            scrollAccum = 0
            onStepMinutes?(5)
        } else if scrollAccum <= -threshold {
            scrollAccum = 0
            onStepMinutes?(-5)
        }
        if event.phase == .ended || event.phase == .cancelled {
            scrollAccum = 0
        }
    }
}

// MARK: - Split-Flap Card

private final class FlipCardView: EdgeDockFlippedView {

    private let runner = MotionRunner()
    private let animKey = "flip.card"

    private let staticTop = HalfDigitView(isTop: true)
    private let staticBottom = HalfDigitView(isTop: false)
    private let foldingFlap = HalfDigitView(isTop: true)
    private let unfoldingFlap = HalfDigitView(isTop: false)
    private let hingeLine = EdgeDockFlippedView()

    private var currentValue = "25"
    private var targetValue = "25"
    private let cornerRadius: CGFloat = 11

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.borderWidth = 1

        foldingFlap.isHidden = true
        unfoldingFlap.isHidden = true
        hingeLine.wantsLayer = true

        addSubview(staticTop)
        addSubview(staticBottom)
        addSubview(foldingFlap)
        addSubview(unfoldingFlap)
        addSubview(hingeLine)

        staticTop.value = currentValue
        staticBottom.value = currentValue
        refreshAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidHide() {
        super.viewDidHide()
        runner.finishAll()
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let halfH = bounds.height / 2
        let topRect = NSRect(x: 0, y: 0, width: w, height: halfH)
        let bottomRect = NSRect(x: 0, y: halfH, width: w, height: halfH)

        staticTop.frame = topRect
        staticBottom.frame = bottomRect
        if foldingFlap.isHidden { foldingFlap.frame = topRect }
        if unfoldingFlap.isHidden { unfoldingFlap.frame = bottomRect }
        hingeLine.frame = NSRect(x: 0, y: halfH - 0.6, width: w, height: 1.2)
    }

    func refreshAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = EdgeDockTheme.isDark(effectiveAppearance)
            layer?.borderColor = EdgeDockTheme.strokeColor(isDark: isDark, floatBoost: 0.2).cgColor
            hingeLine.layer?.backgroundColor = (isDark
                ? NSColor.black.withAlphaComponent(0.45)
                : EdgeDockTheme.separatorColor(isDark: isDark)).cgColor
            [staticTop, staticBottom, foldingFlap, unfoldingFlap].forEach { $0.refreshAppearance() }
        }
    }

    func display(_ value: String, forward: Bool, animated: Bool) {
        guard value != targetValue else { return }
        let previousVisible = currentValue
        targetValue = value

        guard animated,
              !bounds.isEmpty,
              window?.isVisible == true,
              !isHiddenOrHasHiddenAncestor,
              !MarginMotion.reduceMotionEnabled else {
            runner.cancel(animKey)
            settle(value)
            return
        }

        let w = bounds.width
        let halfH = bounds.height / 2
        let topRect = NSRect(x: 0, y: 0, width: w, height: halfH)
        let bottomRect = NSRect(x: 0, y: halfH, width: w, height: halfH)
        let split = CGFloat(MarginMotion.digitFlipFirstPhase / MarginMotion.digitFlip.duration)

        if forward {
            staticTop.value = value
            staticBottom.value = previousVisible
            foldingFlap.configure(isTop: true, value: previousVisible, frame: topRect)
            unfoldingFlap.configure(isTop: false, value: value, frame: bottomRect)
        } else {
            staticTop.value = previousVisible
            staticBottom.value = value
            foldingFlap.configure(isTop: false, value: previousVisible, frame: bottomRect)
            unfoldingFlap.configure(isTop: true, value: value, frame: topRect)
        }

        foldingFlap.isHidden = false
        unfoldingFlap.isHidden = true
        applyTransform(to: foldingFlap, angle: 0, isTopPivot: !forward)

        runner.run(animKey, timing: MarginMotion.digitFlip, update: { [weak self] t in
            guard let self else { return }
            if t < split {
                let q = MarginMotion.easeInQuad(t / split)
                self.foldingFlap.isHidden = false
                self.unfoldingFlap.isHidden = true
                let angle: CGFloat = forward ? -(.pi / 2) * q : (.pi / 2) * q
                self.applyTransform(to: self.foldingFlap, angle: angle, isTopPivot: !forward)
                self.foldingFlap.shadeAlpha = 0.24 * q
            } else {
                let q = MarginMotion.easeOutQuad((t - split) / (1 - split))
                self.foldingFlap.isHidden = true
                self.unfoldingFlap.isHidden = false
                let angle: CGFloat = forward ? (.pi / 2) * (1 - q) : -(.pi / 2) * (1 - q)
                self.applyTransform(to: self.unfoldingFlap, angle: angle, isTopPivot: forward)
                self.unfoldingFlap.shadeAlpha = 0.22 * (1 - q)
            }
        }, completion: { [weak self] in
            self?.settle(value)
        })
    }

    private func settle(_ value: String) {
        currentValue = value
        targetValue = value
        staticTop.value = value
        staticBottom.value = value
        foldingFlap.isHidden = true
        unfoldingFlap.isHidden = true
        foldingFlap.shadeAlpha = 0
        unfoldingFlap.shadeAlpha = 0
        resetTransform(on: foldingFlap)
        resetTransform(on: unfoldingFlap)
    }

    private func applyTransform(to view: HalfDigitView, angle: CGFloat, isTopPivot: Bool) {
        guard let layer = view.layer else { return }
        let dx = view.bounds.width * (0.5 - layer.anchorPoint.x)
        let pivotYFactor: CGFloat = isTopPivot ? 0.0 : 1.0
        let dy = view.bounds.height * (pivotYFactor - layer.anchorPoint.y)

        var perspective = CATransform3DIdentity
        perspective.m34 = -1 / max(180, bounds.height * 4)
        var transform = CATransform3DTranslate(CATransform3DIdentity, dx, dy, 0)
        transform = CATransform3DConcat(perspective, transform)
        transform = CATransform3DRotate(transform, angle, 1, 0, 0)
        transform = CATransform3DTranslate(transform, -dx, -dy, 0)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = transform
        CATransaction.commit()
    }

    private func resetTransform(on view: NSView) {
        guard let layer = view.layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = CATransform3DIdentity
        CATransaction.commit()
    }
}

// MARK: - Half-Card Digit Surface

private final class HalfDigitView: EdgeDockFlippedView {

    var isTop: Bool
    var value: String = "25" { didSet { if oldValue != value { needsDisplay = true } } }
    var shadeAlpha: CGFloat = 0 { didSet { if oldValue != shadeAlpha { needsDisplay = true } } }

    private let cornerRadius: CGFloat = 11

    init(isTop: Bool) {
        self.isTop = isTop
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(isTop: Bool, value: String, frame: NSRect) {
        self.isTop = isTop
        self.value = value
        self.shadeAlpha = 0
        self.frame = frame
        needsDisplay = true
    }

    func refreshAppearance() {
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = EdgeDockTheme.isDark(effectiveAppearance)
            let path = isTop
                ? AnalyticsDrawing.topRoundedRect(bounds, radius: cornerRadius)
                : AnalyticsDrawing.bottomRoundedRect(bounds, radius: cornerRadius)

            let bg: NSColor
            if isDark {
                bg = EdgeDockTheme.elevatedOverlayColor(isDark: true, alpha: isTop ? 0.11 : 0.08)
            } else {
                bg = EdgeDockTheme.elevatedOverlayColor(isDark: false, alpha: isTop ? 0.06 : 0.09)
            }
            bg.setFill()
            NSBezierPath(cgPath: path).fill()

            let digitFont = Self.flipFont()
            let textColor = EdgeDockTheme.primaryTextColor(isDark: isDark)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: digitFont,
                .foregroundColor: textColor,
                .kern: -1.0
            ]
            AnalyticsDrawing.drawText(
                value,
                at: NSPoint(x: bounds.midX, y: isTop ? bounds.height : 0),
                attributes: attrs,
                align: .center
            )

            if shadeAlpha > 0.001 {
                NSColor.black.withAlphaComponent(shadeAlpha).setFill()
                NSBezierPath(cgPath: path).fill()
            }
        }
    }

    private static func flipFont() -> NSFont {
        let base = NSFont.monospacedDigitSystemFont(ofSize: 42, weight: .bold)
        return base
    }
}
