//
//  OnboardingOverlayWindow.swift
//  Calendr
//
//  Borderless, click-through panel + layer-backed view that dims everything except a
//  cut-out rect (the real highlighted control), with an accent ring and subtle glow.
//  Public AppKit/CoreAnimation APIs only. Never becomes key/main, never intercepts input.
//

import AppKit
import QuartzCore

/// Panel that never accepts key/main status and stays out of the way of input.
final class OnboardingOverlayPanel: NSPanel {

    /// Above the popover (`.popUpMenu`, 101) so the guide's dim and coach mark stay
    /// visible and clickable over every Margin surface. System alerts live on much
    /// lower levels (`NSAlert` is `.modalPanel`, 8), so `OnboardingOverlayController`
    /// hides the overlay while an app-modal dialog or sheet is on screen.
    static let overlayLevel = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 1)

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(frame: NSRect) {
        super.init(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = Self.overlayLevel
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        isMovable = false
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        acceptsMouseMovedEvents = false
    }
}

/// Layer-backed view that draws the dim mask (even-odd), accent ring and glow.
final class OnboardingOverlayView: NSView {

    private let dimLayer = CAShapeLayer()
    private let glowLayer = CAShapeLayer()
    private let ringLayer = CAShapeLayer()
    private let cutOutLayer = CAShapeLayer()

    /// Cut-out in view (overlay-local) coordinates. Nil means full dim.
    var cutOutRect: NSRect? {
        didSet {
            guard oldValue != cutOutRect else { return }
            applyGeometry()
        }
    }

    private var isDark: Bool = MarginTheme.isDark()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        setupLayers()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { false }
    override var acceptsFirstResponder: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func makeBackingLayer() -> CALayer {
        let l = CALayer()
        l.masksToBounds = true
        l.isGeometryFlipped = false
        return l
    }

    private func setupLayers() {
        let overlay = CALayer()
        overlay.frame = bounds
        overlay.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        layer = overlay

        dimLayer.fillRule = .evenOdd
        dimLayer.strokeColor = nil
        dimLayer.actions = Self.noActions

        glowLayer.fillColor = nil
        glowLayer.shadowPath = nil
        glowLayer.actions = Self.noActions

        ringLayer.fillColor = nil
        ringLayer.actions = Self.noActions

        cutOutLayer.actions = Self.noActions
        cutOutLayer.fillColor = nil

        overlay.addSublayer(dimLayer)
        overlay.addSublayer(glowLayer)
        overlay.addSublayer(cutOutLayer)
        overlay.addSublayer(ringLayer)

        applyAppearance()
        applyGeometry()
    }

    private static let noActions: [String: CAAction] = [
        "path": NSNull(),
        "fillColor": NSNull(),
        "strokeColor": NSNull(),
        "shadowColor": NSNull(),
        "shadowPath": NSNull(),
        "shadowOpacity": NSNull(),
        "lineWidth": NSNull(),
        "frame": NSNull(),
        "bounds": NSNull(),
        "position": NSNull(),
        "opacity": NSNull(),
    ]

    override func layout() {
        super.layout()
        layer?.sublayers?.forEach { $0.frame = bounds }
        applyGeometry()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    /// Updates appearance-dependent colors from the given NSAppearance (or self's).
    func applyAppearance(appearance: NSAppearance? = nil) {
        let appearance = appearance ?? effectiveAppearance
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        isDark = dark
        dimLayer.fillColor = OnboardingOverlayStyle.dimColor(isDark: dark).cgColor
        ringLayer.strokeColor = OnboardingOverlayStyle.ringColor(isDark: dark).cgColor
        ringLayer.lineWidth = OnboardingOverlayStyle.ringWidth
        glowLayer.shadowColor = OnboardingOverlayStyle.glowColor(isDark: dark).cgColor
        glowLayer.shadowOpacity = 1
        glowLayer.shadowRadius = OnboardingOverlayStyle.glowBlurRadius
        glowLayer.shadowOffset = .zero
        applyGeometry()
    }

    /// Rebuilds the even-odd mask path + ring/glow around the cut-out. Cheap enough to call on change only.
    private func applyGeometry() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let full = layer?.bounds ?? bounds

        dimLayer.frame = full
        glowLayer.frame = full
        ringLayer.frame = full
        cutOutLayer.frame = full

        let path = CGMutablePath()
        path.addRect(full)

        let cut: NSRect?
        if let r = cutOutRect {
            cut = OnboardingOverlayGeometry.clampedCutOut(r, to: full)
        } else {
            cut = nil
        }

        if let cut {
            let radius = min(OnboardingOverlayStyle.ringCornerRadius, min(cut.width, cut.height) / 2)
            let cutPath = CGPath(roundedRect: cut, cornerWidth: radius, cornerHeight: radius, transform: nil)
            path.addPath(cutPath)
            ringLayer.path = cutPath
            ringLayer.isHidden = false
            cutOutLayer.isHidden = true
            glowLayer.isHidden = false
            glowLayer.shadowPath = cutPath
        } else {
            ringLayer.path = nil
            ringLayer.isHidden = true
            cutOutLayer.isHidden = true
            glowLayer.shadowPath = nil
            glowLayer.isHidden = true
        }

        dimLayer.path = path
    }

    /// Test/debug hooks.
    var debug_dimPathBounds: CGPath? { dimLayer.path }
    var debug_ringHidden: Bool { ringLayer.isHidden }
    var debug_glowHidden: Bool { glowLayer.isHidden }

    /// Fade the dim in/out. Respects Reduce Motion (no animation at all).
    func setVisible(_ visible: Bool, reduceMotion: Bool) {
        if reduceMotion || !visible {
            layer?.opacity = visible ? 1 : 0
            return
        }
        if layer?.opacity == 1 { return }
        let anim = CABasicAnimation(keyPath: "opacity")
        anim.fromValue = 0
        anim.toValue = 1
        anim.duration = OnboardingOverlayStyle.fadeDuration(reduceMotion: false)
        anim.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer?.opacity = 1
        layer?.add(anim, forKey: "onboarding.fadeIn")
    }

    /// Smoothly tween the cut-out from its current position to the new frame. Never animates under Reduce Motion.
    func setCutOut(_ rect: NSRect?, reduceMotion: Bool) {
        guard !reduceMotion else {
            cutOutRect = rect
            return
        }
        let old = cutOutRect ?? rect ?? .zero
        let fromCut = old
        cutOutRect = rect
        guard rect != nil, old != .zero else { return }
        let spring = CASpringAnimation(keyPath: "path")
        spring.duration = spring.settlingDuration
        spring.damping = 20
        spring.stiffness = 220
        spring.mass = 1
        spring.fromValue = dimPathExcluding(old: fromCut)
        spring.toValue = dimLayer.path
        dimLayer.add(spring, forKey: "onboarding.path")
        ringLayer.add(spring, forKey: "onboarding.path")
        glowLayer.add(spring, forKey: "onboarding.path")
    }

    private func dimPathExcluding(old cut: NSRect) -> CGPath {
        let full = layer?.bounds ?? bounds
        let p = CGMutablePath()
        p.addRect(full)
        if cut.width > 0, cut.height > 0,
           let clamped = OnboardingOverlayGeometry.clampedCutOut(cut, to: full) {
            let radius = min(OnboardingOverlayStyle.ringCornerRadius, min(clamped.width, clamped.height) / 2)
            p.addPath(CGPath(roundedRect: clamped, cornerWidth: radius, cornerHeight: radius, transform: nil))
        }
        return p
    }
}
