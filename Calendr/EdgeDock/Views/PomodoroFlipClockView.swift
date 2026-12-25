//
//  PomodoroFlipClockView.swift
//  Calendr
//
//  Physical split-flap flip-clock widget for the Edge Dock Pomodoro bubble.
//  Displays MM and SS in two rounded cards without a resting seam and uses
//  hardware-composited Core Animation 3D flips, supporting 5-minute scroll
//  adjustment on the minutes card while idle.
//

import AppKit
import QuartzCore

final class PomodoroFlipClockView: EdgeDockFlippedView {

    var onStepMinutes: ((Int) -> Void)?
    var isAdjustable: Bool = true {
        didSet {
            minutesCard.toolTip = isAdjustable ? Strings.edgeDockPomodoroFlipTooltip : nil
        }
    }

    private let minutesCard = FlipCardView()
    private let secondsCard = FlipCardView()

    private let cardSize = NSSize(width: 74, height: 68)
    private let cardSpacing: CGFloat = 10

    private var lastMinutes: Int?
    private var lastSeconds: Int?
    private var scrollAccum: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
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
        let cardW = max(1, floor((bounds.width - cardSpacing) / 2))
        let cardH = max(1, floor(bounds.height))
        minutesCard.frame = NSRect(x: 0, y: 0, width: cardW, height: cardH)
        secondsCard.frame = NSRect(x: cardW + cardSpacing, y: 0, width: cardW, height: cardH)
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
            // Countdown ticks down by 1 (forward flip); duration step-up flips forward, step-down reverses.
            let delta = clampedMinutes - prev
            minuteForward = (delta == -1) ? true : (delta > 0)
        } else {
            minuteForward = true
        }
        let secondForward = lastSeconds.map { clampedSeconds < $0 || (clampedSeconds == 59 && $0 == 0) } ?? true

        minutesCard.display(String(format: "%02d", clampedMinutes), forward: minuteForward, animated: animated)
        secondsCard.display(String(format: "%02d", clampedSeconds), forward: secondForward, animated: animated)

        lastMinutes = clampedMinutes
        lastSeconds = clampedSeconds

        let clockText = String(format: "%02d:%02d", clampedMinutes, clampedSeconds)
        setAccessibilityValue(clockText)
        setAccessibilityLabel(clockText)
    }

    override func scrollWheel(with event: NSEvent) {
        // Trackpad flicks keep delivering momentum events; stepping on those races
        // the duration from 5 to 60 minutes after the gesture ended.
        guard event.momentumPhase == [] else { return }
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

// MARK: - GPU Split-Flap Card

private final class FlipCardView: NSView {

    private struct RenderKey: Hashable {
        let value: String
        let pixelWidth: Int
        let pixelHeight: Int
        let scale: CGFloat
        let isDark: Bool
    }

    private struct GeometryKey: Equatable {
        let width: CGFloat
        let height: CGFloat
        let scale: CGFloat
        let isDark: Bool
    }

    private final class CardImages: NSObject {
        let full: CGImage
        let top: CGImage
        let bottom: CGImage

        init(full: CGImage, top: CGImage, bottom: CGImage) {
            self.full = full
            self.top = top
            self.bottom = bottom
        }
    }

    private final class RenderKeyBox: NSObject {
        let key: RenderKey
        init(_ key: RenderKey) { self.key = key }
        override var hash: Int { key.hashValue }
        override func isEqual(_ object: Any?) -> Bool {
            (object as? RenderKeyBox)?.key == key
        }
    }

    private static let rgbColorSpace = CGColorSpaceCreateDeviceRGB()
    private static let digitFont = NSFont.monospacedDigitSystemFont(ofSize: 40, weight: .bold)
    /// Shared across minutes and seconds cards so `"00".."59"` rasterize at most once
    /// per geometry/appearance instead of wiping every 6 seconds.
    private static let sharedImageCache: NSCache<RenderKeyBox, CardImages> = {
        let cache = NSCache<RenderKeyBox, CardImages>()
        cache.countLimit = 64
        return cache
    }()

    private let stageLayer = CALayer()
    private let restLayer = CALayer()
    private let topStaticLayer = CALayer()
    private let bottomStaticLayer = CALayer()
    private let foldingFlapLayer = CALayer()
    private let foldingShadeLayer = CAShapeLayer()
    private let unfoldingFlapLayer = CALayer()
    private let unfoldingShadeLayer = CAShapeLayer()

    private let cornerRadius: CGFloat = 11
    private var currentValue = "25"
    private var targetValue = "25"
    private var isAnimating = false
    private var animationGeneration: UInt64 = 0
    private var lastGeometry: GeometryKey?
    private var lastRenderedKey: RenderKey?
    private var cachedTopShadePath: CGPath?
    private var cachedBottomShadePath: CGPath?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false

        stageLayer.masksToBounds = false
        var perspective = CATransform3DIdentity
        perspective.m34 = -1.0 / 320.0
        stageLayer.sublayerTransform = perspective

        topStaticLayer.isHidden = true
        topStaticLayer.zPosition = 0
        bottomStaticLayer.isHidden = true
        bottomStaticLayer.zPosition = 0

        foldingFlapLayer.isHidden = true
        foldingFlapLayer.isDoubleSided = false
        foldingFlapLayer.zPosition = 1
        foldingShadeLayer.fillColor = NSColor.black.cgColor
        foldingShadeLayer.opacity = 0
        foldingFlapLayer.addSublayer(foldingShadeLayer)

        unfoldingFlapLayer.isHidden = true
        unfoldingFlapLayer.isDoubleSided = false
        unfoldingFlapLayer.zPosition = 1
        unfoldingShadeLayer.fillColor = NSColor.black.cgColor
        unfoldingShadeLayer.opacity = 0
        unfoldingFlapLayer.addSublayer(unfoldingShadeLayer)

        [stageLayer, restLayer, topStaticLayer, bottomStaticLayer,
         foldingFlapLayer, foldingShadeLayer, unfoldingFlapLayer, unfoldingShadeLayer]
            .forEach(Self.disableImplicitActions(on:))

        stageLayer.addSublayer(restLayer)
        stageLayer.addSublayer(topStaticLayer)
        stageLayer.addSublayer(bottomStaticLayer)
        stageLayer.addSublayer(foldingFlapLayer)
        stageLayer.addSublayer(unfoldingFlapLayer)
        layer?.addSublayer(stageLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        syncGeometryAndAppearance()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        syncGeometryAndAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        syncGeometryAndAppearance()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        syncGeometryAndAppearance()
    }

    override func viewDidHide() {
        super.viewDidHide()
        settle(targetValue)
    }

    func refreshAppearance() {
        syncGeometryAndAppearance()
    }

    func display(_ value: String, forward: Bool, animated: Bool) {
        guard value != targetValue else { return }
        let previousValue = targetValue
        targetValue = value

        guard animated,
              !bounds.isEmpty,
              MarginMotion.canAnimate(in: self),
              let oldImages = renderCardImages(for: previousValue),
              let newImages = renderCardImages(for: value) else {
            settle(value)
            return
        }

        animationGeneration &+= 1
        let generation = animationGeneration
        isAnimating = true

        removeFlipAnimations()

        let w = bounds.width
        let h = bounds.height
        let halfH = floor(h / 2)
        let topH = h - halfH
        let topBounds = CGRect(x: 0, y: 0, width: w, height: topH)
        let bottomBounds = CGRect(x: 0, y: 0, width: w, height: halfH)
        let topShadePath = cachedTopShadePath ?? Self.halfRoundedPath(rect: topBounds, radius: cornerRadius, roundTop: true)
        let bottomShadePath = cachedBottomShadePath ?? Self.halfRoundedPath(rect: bottomBounds, radius: cornerRadius, roundTop: false)
        let scale = resolvedScale()
        let isDark = EdgeDockTheme.isDark(effectiveAppearance)

        let foldEndAngle: CGFloat = forward ? (.pi / 2) : -(.pi / 2)
        let unfoldStartAngle: CGFloat = forward ? -(.pi / 2) : (.pi / 2)

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        restLayer.isHidden = true
        topStaticLayer.isHidden = false
        bottomStaticLayer.isHidden = false
        foldingFlapLayer.isHidden = false
        unfoldingFlapLayer.isHidden = false

        topStaticLayer.frame = CGRect(x: 0, y: halfH, width: w, height: topH)
        bottomStaticLayer.frame = CGRect(x: 0, y: 0, width: w, height: halfH)

        [topStaticLayer, bottomStaticLayer, foldingFlapLayer, unfoldingFlapLayer].forEach {
            $0.contentsScale = scale
        }

        if forward {
            topStaticLayer.contents = newImages.top
            bottomStaticLayer.contents = oldImages.bottom

            foldingFlapLayer.contents = oldImages.top
            foldingFlapLayer.bounds = topBounds
            foldingFlapLayer.anchorPoint = CGPoint(x: 0.5, y: 0.0)
            foldingFlapLayer.position = CGPoint(x: w / 2, y: halfH)
            foldingShadeLayer.frame = topBounds
            foldingShadeLayer.path = topShadePath

            unfoldingFlapLayer.contents = newImages.bottom
            unfoldingFlapLayer.bounds = bottomBounds
            unfoldingFlapLayer.anchorPoint = CGPoint(x: 0.5, y: 1.0)
            unfoldingFlapLayer.position = CGPoint(x: w / 2, y: halfH)
            unfoldingShadeLayer.frame = bottomBounds
            unfoldingShadeLayer.path = bottomShadePath
        } else {
            topStaticLayer.contents = oldImages.top
            bottomStaticLayer.contents = newImages.bottom

            foldingFlapLayer.contents = oldImages.bottom
            foldingFlapLayer.bounds = bottomBounds
            foldingFlapLayer.anchorPoint = CGPoint(x: 0.5, y: 1.0)
            foldingFlapLayer.position = CGPoint(x: w / 2, y: halfH)
            foldingShadeLayer.frame = bottomBounds
            foldingShadeLayer.path = bottomShadePath

            unfoldingFlapLayer.contents = newImages.top
            unfoldingFlapLayer.bounds = topBounds
            unfoldingFlapLayer.anchorPoint = CGPoint(x: 0.5, y: 0.0)
            unfoldingFlapLayer.position = CGPoint(x: w / 2, y: halfH)
            unfoldingShadeLayer.frame = topBounds
            unfoldingShadeLayer.path = topShadePath
        }

        // Model state matches the post-flip state so completion removal is seamless.
        foldingFlapLayer.transform = CATransform3DMakeRotation(foldEndAngle, 1, 0, 0)
        foldingFlapLayer.opacity = 0
        foldingShadeLayer.opacity = 0

        unfoldingFlapLayer.transform = CATransform3DIdentity
        unfoldingFlapLayer.opacity = 1
        unfoldingShadeLayer.opacity = 0

        CATransaction.commit()

        let d1 = MarginMotion.digitFlipFirstPhase
        let d2 = MarginMotion.digitFlipSecondPhase
        let now = stageLayer.convertTime(CACurrentMediaTime(), from: nil)
        let foldTiming = CAMediaTimingFunction(controlPoints: 0.40, 0.0, 1.0, 0.65)
        let unfoldTiming = CAMediaTimingFunction(controlPoints: 0.18, 0.72, 0.28, 1.0)
        let peakShade: Float = isDark ? 0.28 : 0.16
        let unfoldShade: Float = isDark ? 0.22 : 0.12

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.animationGeneration == generation else { return }
                self.settle(value)
            }
        }

        let foldRotate = CABasicAnimation(keyPath: "transform.rotation.x")
        foldRotate.fromValue = 0.0
        foldRotate.toValue = Double(foldEndAngle)
        foldRotate.beginTime = now
        foldRotate.duration = d1
        foldRotate.timingFunction = foldTiming
        foldRotate.fillMode = .backwards
        foldRotate.isRemovedOnCompletion = true
        foldingFlapLayer.add(foldRotate, forKey: "flip.fold.rotate")

        let foldHoldOpacity = CABasicAnimation(keyPath: "opacity")
        foldHoldOpacity.fromValue = Float(1)
        foldHoldOpacity.toValue = Float(1)
        foldHoldOpacity.beginTime = now
        foldHoldOpacity.duration = d1
        foldHoldOpacity.fillMode = .backwards
        foldHoldOpacity.isRemovedOnCompletion = true
        foldingFlapLayer.add(foldHoldOpacity, forKey: "flip.fold.opacity")

        let foldShadeAnim = CABasicAnimation(keyPath: "opacity")
        foldShadeAnim.fromValue = Float(0)
        foldShadeAnim.toValue = peakShade
        foldShadeAnim.beginTime = now
        foldShadeAnim.duration = d1
        foldShadeAnim.timingFunction = foldTiming
        foldShadeAnim.fillMode = .backwards
        foldShadeAnim.isRemovedOnCompletion = true
        foldingShadeLayer.add(foldShadeAnim, forKey: "flip.fold.shade")

        let unfoldHidePhase1 = CABasicAnimation(keyPath: "opacity")
        unfoldHidePhase1.fromValue = Float(0)
        unfoldHidePhase1.toValue = Float(0)
        unfoldHidePhase1.beginTime = now
        unfoldHidePhase1.duration = d1
        unfoldHidePhase1.fillMode = .backwards
        unfoldingFlapLayer.add(unfoldHidePhase1, forKey: "flip.unfold.hide")

        let unfoldRotate = CABasicAnimation(keyPath: "transform.rotation.x")
        unfoldRotate.fromValue = Double(unfoldStartAngle)
        unfoldRotate.toValue = 0.0
        unfoldRotate.beginTime = now + d1
        unfoldRotate.duration = d2
        unfoldRotate.timingFunction = unfoldTiming
        unfoldRotate.fillMode = .backwards
        unfoldRotate.isRemovedOnCompletion = true
        unfoldingFlapLayer.add(unfoldRotate, forKey: "flip.unfold.rotate")

        let unfoldShadeAnim = CABasicAnimation(keyPath: "opacity")
        unfoldShadeAnim.fromValue = unfoldShade
        unfoldShadeAnim.toValue = Float(0)
        unfoldShadeAnim.beginTime = now + d1
        unfoldShadeAnim.duration = d2
        unfoldShadeAnim.timingFunction = unfoldTiming
        unfoldShadeAnim.fillMode = .backwards
        unfoldShadeAnim.isRemovedOnCompletion = true
        unfoldingShadeLayer.add(unfoldShadeAnim, forKey: "flip.unfold.shade")

        CATransaction.commit()
    }

    private func syncGeometryAndAppearance() {
        let w = bounds.width
        let h = bounds.height
        let halfH = floor(h / 2)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stageLayer.frame = bounds
        restLayer.frame = bounds
        topStaticLayer.frame = CGRect(x: 0, y: halfH, width: w, height: h - halfH)
        bottomStaticLayer.frame = CGRect(x: 0, y: 0, width: w, height: halfH)
        CATransaction.commit()

        guard !bounds.isEmpty else { return }

        let scale = resolvedScale()
        let isDark = EdgeDockTheme.isDark(effectiveAppearance)
        let currentGeo = GeometryKey(width: w, height: h, scale: scale, isDark: isDark)

        if lastGeometry != currentGeo {
            lastGeometry = currentGeo
            let topBounds = CGRect(x: 0, y: 0, width: w, height: h - halfH)
            let bottomBounds = CGRect(x: 0, y: 0, width: w, height: halfH)
            cachedTopShadePath = Self.halfRoundedPath(rect: topBounds, radius: cornerRadius, roundTop: true)
            cachedBottomShadePath = Self.halfRoundedPath(rect: bottomBounds, radius: cornerRadius, roundTop: false)
            settle(targetValue)
        } else if !isAnimating && (restLayer.contents == nil || lastRenderedKey?.value != targetValue) {
            settle(targetValue)
        }
    }

    private func settle(_ value: String) {
        animationGeneration &+= 1
        isAnimating = false
        currentValue = value
        targetValue = value

        removeFlipAnimations()

        let scale = resolvedScale()
        let isDark = EdgeDockTheme.isDark(effectiveAppearance)
        let rendered = renderCardImages(for: value)

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        topStaticLayer.isHidden = true
        bottomStaticLayer.isHidden = true
        foldingFlapLayer.isHidden = true
        unfoldingFlapLayer.isHidden = true

        foldingFlapLayer.transform = CATransform3DIdentity
        unfoldingFlapLayer.transform = CATransform3DIdentity
        foldingFlapLayer.opacity = 1
        unfoldingFlapLayer.opacity = 1
        foldingShadeLayer.opacity = 0
        unfoldingShadeLayer.opacity = 0

        restLayer.isHidden = false
        if let rendered {
            restLayer.contents = rendered.full
            restLayer.contentsScale = scale
            lastRenderedKey = RenderKey(
                value: value,
                pixelWidth: rendered.full.width,
                pixelHeight: rendered.full.height,
                scale: scale,
                isDark: isDark
            )
        } else {
            restLayer.contents = nil
            lastRenderedKey = nil
        }

        CATransaction.commit()
    }

    private func removeFlipAnimations() {
        foldingFlapLayer.removeAllAnimations()
        unfoldingFlapLayer.removeAllAnimations()
        foldingShadeLayer.removeAllAnimations()
        unfoldingShadeLayer.removeAllAnimations()
    }

    private func resolvedScale() -> CGFloat {
        max(1, window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2)
    }

    private func renderCardImages(for value: String) -> CardImages? {
        guard !bounds.isEmpty else { return nil }
        let scale = resolvedScale()
        let isDark = EdgeDockTheme.isDark(effectiveAppearance)
        let pw = Int(round(bounds.width * scale))
        let ph = Int(round(bounds.height * scale))
        guard pw > 0, ph > 1 else { return nil }

        let key = RenderKey(value: value, pixelWidth: pw, pixelHeight: ph, scale: scale, isDark: isDark)
        let keyBox = RenderKeyBox(key)
        if let cached = Self.sharedImageCache.object(forKey: keyBox) {
            return cached
        }

        let colorSpace = Self.rgbColorSpace
        guard let ctx = CGContext(
            data: nil,
            width: pw,
            height: ph,
            bitsPerComponent: 8,
            bytesPerRow: pw * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        ctx.translateBy(x: 0, y: CGFloat(ph))
        ctx.scaleBy(x: scale, y: -scale)

        let rect = CGRect(origin: .zero, size: bounds.size)
        let cardPath = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

        effectiveAppearance.performAsCurrentDrawingAppearance {
            ctx.saveGState()
            ctx.addPath(cardPath)
            ctx.clip()

            let topColor: NSColor
            let bottomColor: NSColor
            if isDark {
                topColor = NSColor(srgbRed: 68 / 255, green: 72 / 255, blue: 78 / 255, alpha: 1)
                bottomColor = NSColor(srgbRed: 56 / 255, green: 60 / 255, blue: 66 / 255, alpha: 1)
            } else {
                topColor = NSColor(srgbRed: 252 / 255, green: 253 / 255, blue: 255 / 255, alpha: 1)
                bottomColor = NSColor(srgbRed: 240 / 255, green: 242 / 255, blue: 246 / 255, alpha: 1)
            }

            if let gradient = CGGradient(
                colorsSpace: colorSpace,
                colors: [topColor.cgColor, bottomColor.cgColor] as CFArray,
                locations: [0, 1]
            ) {
                ctx.drawLinearGradient(
                    gradient,
                    start: CGPoint(x: 0, y: rect.minY),
                    end: CGPoint(x: 0, y: rect.maxY),
                    options: []
                )
            }

            let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = nsCtx

            let textColor = EdgeDockTheme.primaryTextColor(isDark: isDark)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: Self.digitFont,
                .foregroundColor: textColor,
                .kern: -0.8
            ]
            let str = value as NSString
            let textSize = str.size(withAttributes: attrs)
            let drawPoint = NSPoint(
                x: (rect.width - textSize.width) / 2,
                y: (rect.height - textSize.height) / 2
            )
            str.draw(at: drawPoint, withAttributes: attrs)

            NSGraphicsContext.restoreGraphicsState()
            ctx.restoreGState()

            let strokeRect = rect.insetBy(dx: 0.5, dy: 0.5)
            let strokeRadius = max(0, cornerRadius - 0.5)
            let strokePath = CGPath(roundedRect: strokeRect, cornerWidth: strokeRadius, cornerHeight: strokeRadius, transform: nil)
            ctx.addPath(strokePath)
            ctx.setStrokeColor(EdgeDockTheme.strokeColor(isDark: isDark, floatBoost: 0.25).cgColor)
            ctx.setLineWidth(1)
            ctx.strokePath()
        }

        guard let full = ctx.makeImage() else { return nil }
        let halfH = floor(bounds.height / 2)
        let bottomPixelH = max(1, min(ph - 1, Int(round(halfH * scale))))
        let topPixelH = ph - bottomPixelH

        guard let top = full.cropping(to: CGRect(x: 0, y: 0, width: pw, height: topPixelH)),
              let bottom = full.cropping(to: CGRect(x: 0, y: topPixelH, width: pw, height: bottomPixelH)) else {
            return nil
        }

        let images = CardImages(full: full, top: top, bottom: bottom)
        Self.sharedImageCache.setObject(images, forKey: keyBox)
        return images
    }

    private static func halfRoundedPath(rect: CGRect, radius: CGFloat, roundTop: Bool) -> CGPath {
        let r = max(0, min(radius, rect.width / 2, rect.height))
        let path = CGMutablePath()
        if roundTop {
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
            path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY),
                        tangent2End: CGPoint(x: rect.maxX - r, y: rect.maxY), radius: r)
            path.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
            path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY),
                        tangent2End: CGPoint(x: rect.minX, y: rect.maxY - r), radius: r)
        } else {
            path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
            path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY),
                        tangent2End: CGPoint(x: rect.minX + r, y: rect.minY), radius: r)
            path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
            path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY),
                        tangent2End: CGPoint(x: rect.maxX, y: rect.minY + r), radius: r)
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        }
        path.closeSubpath()
        return path
    }

    private static func disableImplicitActions(on layer: CALayer) {
        let null = NSNull()
        layer.actions = [
            "bounds": null,
            "position": null,
            "contents": null,
            "hidden": null,
            "opacity": null,
            "transform": null,
            "path": null,
            "sublayerTransform": null
        ]
    }
}
