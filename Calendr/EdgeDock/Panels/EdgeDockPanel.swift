//
//  EdgeDockPanel.swift
//  Calendr
//
//  Created for Margin Edge Dock (Phase 1).
//  Public macOS APIs only.
//

import AppKit
import QuartzCore

extension EdgeDockStyle {
    var localizedTitle: String {
        switch self {
        case .liquidGlass: return Strings.Settings.EdgeDock.styleLiquidGlass
        case .frosted: return Strings.Settings.EdgeDock.styleFrosted
        }
    }
}

/// Shared Token Monitor-aligned surface, border, and text palette for Edge Dock panels.
enum EdgeDockTheme {

    static func isDark(_ appearance: NSAppearance) -> Bool {
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    static func glassFillColor(isDark: Bool, opacity: Int = 78) -> NSColor {
        let clamped = CGFloat(max(0, min(100, opacity))) / 100.0
        return isDark
            ? NSColor(srgbRed: 48 / 255, green: 52 / 255, blue: 56 / 255, alpha: clamped)
            : NSColor(srgbRed: 1, green: 1, blue: 1, alpha: opacity == 78 ? 0.76 : clamped)
    }

    static func strokeColor(isDark: Bool, floatBoost: CGFloat = 0) -> NSColor {
        let clampedBoost = max(0, min(1, floatBoost))
        return isDark
            ? NSColor(srgbRed: 232 / 255, green: 238 / 255, blue: 244 / 255, alpha: 0.15 + 0.06 * clampedBoost)
            : NSColor(srgbRed: 24 / 255, green: 28 / 255, blue: 36 / 255, alpha: 0.14 + 0.06 * clampedBoost)
    }

    /// Vertical gradient rim for Edge Dock glass panels: sharp, delicate top-edge
    /// highlight tapering cleanly downward in dark mode, restrained in light mode.
    static func rimGradientColors(isDark: Bool, floatBoost: CGFloat = 0) -> (top: NSColor, mid: NSColor, bottom: NSColor) {
        let clampedBoost = max(0, min(1, floatBoost))
        if isDark {
            return (
                top: NSColor(srgbRed: 240 / 255, green: 246 / 255, blue: 252 / 255, alpha: 0.28 + 0.08 * clampedBoost),
                mid: NSColor(srgbRed: 232 / 255, green: 238 / 255, blue: 244 / 255, alpha: 0.14 + 0.05 * clampedBoost),
                bottom: NSColor(srgbRed: 232 / 255, green: 238 / 255, blue: 244 / 255, alpha: 0.08 + 0.04 * clampedBoost)
            )
        } else {
            return (
                top: NSColor(srgbRed: 24 / 255, green: 28 / 255, blue: 36 / 255, alpha: 0.10 + 0.04 * clampedBoost),
                mid: NSColor(srgbRed: 24 / 255, green: 28 / 255, blue: 36 / 255, alpha: 0.14 + 0.05 * clampedBoost),
                bottom: NSColor(srgbRed: 24 / 255, green: 28 / 255, blue: 36 / 255, alpha: 0.17 + 0.06 * clampedBoost)
            )
        }
    }

    static func primaryTextColor(isDark: Bool) -> NSColor {
        isDark
            ? NSColor(srgbRed: 238 / 255, green: 245 / 255, blue: 251 / 255, alpha: 1)
            : NSColor(srgbRed: 31 / 255, green: 30 / 255, blue: 28 / 255, alpha: 1)
    }

    static func mutedTextColor(isDark: Bool) -> NSColor {
        isDark
            ? NSColor(srgbRed: 186 / 255, green: 196 / 255, blue: 208 / 255, alpha: 1)
            : NSColor(srgbRed: 84 / 255, green: 82 / 255, blue: 78 / 255, alpha: 1)
    }

    static func subtleTextColor(isDark: Bool) -> NSColor {
        isDark
            ? NSColor(srgbRed: 152 / 255, green: 162 / 255, blue: 176 / 255, alpha: 1)
            : NSColor(srgbRed: 112 / 255, green: 110 / 255, blue: 106 / 255, alpha: 1)
    }

    static func separatorColor(isDark: Bool) -> NSColor {
        isDark
            ? NSColor(srgbRed: 232 / 255, green: 238 / 255, blue: 244 / 255, alpha: 0.10)
            : NSColor(srgbRed: 31 / 255, green: 30 / 255, blue: 28 / 255, alpha: 0.10)
    }

    static func elevatedOverlayColor(isDark: Bool, alpha: CGFloat = 0.06) -> NSColor {
        isDark
            ? NSColor.white.withAlphaComponent(alpha)
            : NSColor(srgbRed: 15 / 255, green: 18 / 255, blue: 24 / 255, alpha: alpha)
    }

    static func panelMaterial(isDark: Bool) -> NSVisualEffectView.Material {
        isDark ? .hudWindow : .popover
    }

    /// Adaptive tint glaze passed to `NSGlassEffectView.tintColor` in Liquid Glass mode.
    /// Returns `nil` at `0%` for pure optical refraction and scales smoothly so the default
    /// `78%` stays crystal-clear (~20% glaze) while keeping bubble/capture text legible.
    static func liquidGlassTintColor(isDark: Bool, opacity: Int = 78) -> NSColor? {
        let t = CGFloat(max(0, min(100, opacity))) / 100.0
        guard t > 0.005 else { return nil }
        let alpha = pow(t, 2.4) * (isDark ? 0.36 : 0.40)
        return isDark
            ? NSColor(srgbRed: 26 / 255, green: 30 / 255, blue: 36 / 255, alpha: alpha)
            : NSColor(srgbRed: 248 / 255, green: 250 / 255, blue: 254 / 255, alpha: alpha)
    }
}

/// Base `NSPanel` subclass for Margin's three-layer Edge Dock windows (`Peek`, `Rail`, `Bubble`).
///
/// Configured as a borderless, non-activating floating panel with transparent background,
/// Retina-sharp `CGPath` masking directly on `NSVisualEffectView` (keeping macOS 26 behind-window
/// vibrancy intact without layer-backed washout), a Token Monitor-aligned glass tint fill,
/// and an appearance-adaptive silhouette outline stroke.
class EdgeDockPanel: NSPanel {

    /// Controls whether this panel can become the key window (e.g., for text input in `BubblePanel`).
    var allowsKeyFocus: Bool

    /// Visual effect material applied to the panel's blurred backdrop.
    var effectMaterial: NSVisualEffectView.Material {
        get { visualEffectView.material }
        set { visualEffectView.material = newValue }
    }

    /// Frosted glass blur intensity (`0...100`) applied to `NSVisualEffectView`.
    var glassBlur: Int {
        get { _glassBlur }
        set {
            let clamped = max(0, min(100, newValue))
            guard _glassBlur != clamped else { return }
            _glassBlur = clamped
            syncSurfaceAppearance()
        }
    }

    /// Background tint fill opacity (`0...100`) layered above `NSVisualEffectView`.
    var glassOpacity: Int {
        get { surfaceFillView.glassOpacity }
        set {
            let clamped = max(0, min(100, newValue))
            guard surfaceFillView.glassOpacity != clamped else { return }
            surfaceFillView.glassOpacity = clamped
            syncSurfaceAppearance()
        }
    }

    /// Visual surface style: `.liquidGlass` uses macOS 26 `NSGlassEffectView` (with a
    /// clear vibrancy fallback on macOS 15); `.frosted` uses the classic `NSVisualEffectView`
    /// + `CGPath` mask + specular gradient rim.
    var surfaceStyle: EdgeDockStyle = .frosted {
        didSet {
            guard oldValue != surfaceStyle else { return }
            syncSurfaceAppearance()
        }
    }

    /// Corner radius applied to `NSGlassEffectView` when `surfaceStyle == .liquidGlass`.
    var liquidGlassCornerRadius: CGFloat = 22 {
        didSet {
            guard abs(oldValue - liquidGlassCornerRadius) > 0.01 else { return }
            syncSurfaceAppearance()
        }
    }

    /// Optional edge insets for `NSGlassEffectView` inside the panel (e.g. inset by
    /// `metrics.shoulder` on `RailPanel` so the stadium capsule frames cells tightly).
    var liquidGlassInsets: NSEdgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0) {
        didSet {
            guard abs(oldValue.top - liquidGlassInsets.top) > 0.01
                    || abs(oldValue.left - liquidGlassInsets.left) > 0.01
                    || abs(oldValue.bottom - liquidGlassInsets.bottom) > 0.01
                    || abs(oldValue.right - liquidGlassInsets.right) > 0.01 else { return }
            updateNativeGlassInsets()
        }
    }

    /// Subclasses with flush bezel-edge geometry (such as `PeekPanel`) opt out of full-panel Liquid Glass.
    var supportsLiquidGlassSurface: Bool { true }

    /// Whether the panel is currently displaying a live macOS 26 `NSGlassEffectView`.
    var isUsingNativeLiquidGlass: Bool {
        guard surfaceStyle == .liquidGlass, supportsLiquidGlassSurface, let glass = nativeGlassView else {
            return false
        }
        return !glass.isHidden
    }

    let visualEffectView: NSVisualEffectView
    let contentContainerView: NSView

    private static let grayColorSpace = CGColorSpaceCreateDeviceGray()
    private var _glassBlur: Int = 100
    private var pendingMaskShape: (path: CGPath, size: CGSize, scale: CGFloat)?
    private let rootContainerView = EdgeDockAppearanceRootView()
    private let surfaceFillView = EdgeDockShapeDrawView(role: .fill)
    private let surfaceStrokeView = EdgeDockShapeDrawView(role: .stroke)
    private var nativeGlassView: NSView?
    private var nativeGlassTopConstraint: NSLayoutConstraint?
    private var nativeGlassBottomConstraint: NSLayoutConstraint?
    private var nativeGlassLeadingConstraint: NSLayoutConstraint?
    private var nativeGlassTrailingConstraint: NSLayoutConstraint?

    override var canBecomeKey: Bool {
        allowsKeyFocus
    }

    override var canBecomeMain: Bool {
        false
    }

    init(
        contentRect: CGRect = .zero,
        material: NSVisualEffectView.Material = .hudWindow,
        hasShadow: Bool = false,
        allowsKeyFocus: Bool = false
    ) {
        self.allowsKeyFocus = allowsKeyFocus

        let effectView = NSVisualEffectView()
        effectView.state = .active
        effectView.material = material
        effectView.blendingMode = .behindWindow
        self.visualEffectView = effectView

        let container = EdgeDockFlippedView()
        self.contentContainerView = container

        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isOpaque = false
        backgroundColor = .clear
        self.hasShadow = hasShadow
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isReleasedWhenClosed = false
        animationBehavior = .none
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        worksWhenModal = true

        rootContainerView.addSubview(effectView)
        effectView.edges(equalTo: rootContainerView)

        rootContainerView.addSubview(surfaceFillView)
        surfaceFillView.edges(equalTo: rootContainerView)

        rootContainerView.addSubview(container)
        container.edges(equalTo: rootContainerView)

        rootContainerView.addSubview(surfaceStrokeView)
        surfaceStrokeView.edges(equalTo: rootContainerView)

        rootContainerView.onAppearanceChanged = { [weak self] in
            self?.syncSurfaceAppearance()
        }

        contentView = rootContainerView
        syncSurfaceAppearance()
    }

    /// Applies a Top-Left coordinate `CGPath` mask and optional open/closed outline stroke at the given scale.
    func applyShape(path: CGPath, strokePath: CGPath? = nil, size: CGSize, scale: CGFloat, maskImage: NSImage? = nil) {
        let resolvedScale = scale > 0 ? scale : (screen?.backingScaleFactor ?? backingScaleFactor)
        if let maskImage {
            pendingMaskShape = nil
            visualEffectView.maskImage = maskImage
        } else if visualEffectView.isHidden {
            pendingMaskShape = (path, size, resolvedScale)
        } else {
            pendingMaskShape = nil
            visualEffectView.maskImage = flippedMaskImage(from: path, size: size, scale: resolvedScale)
        }
        surfaceFillView.path = path
        surfaceStrokeView.path = strokePath ?? path
        if hasShadow {
            invalidateShadow()
        }
    }

    /// Re-applies appearance-dependent material, tint fill, stroke, and shadow state.
    func refreshAppearance() {
        syncSurfaceAppearance()
        visualEffectView.needsDisplay = true
        if hasShadow {
            invalidateShadow()
        }
    }

    /// Adjusts border contrast as the panel detaches into a floating capsule.
    func setFloatingAppearance(_ isFloating: Bool, floatingProgress: CGFloat) {
        let clampedProgress = max(0, min(1, floatingProgress.isFinite ? floatingProgress : 0))
        surfaceStrokeView.isFloatingAppearance = isFloating
        surfaceStrokeView.floatingProgress = clampedProgress
        if hasShadow {
            invalidateShadow()
        }
    }

    /// Toggles mouse event passthrough for transparent margins and hidden/peek regions.
    func setMousePassthrough(_ passthrough: Bool) {
        ignoresMouseEvents = passthrough
    }

    /// Pauses live backdrop sampling while a panel is hidden or parked offscreen.
    func setVibrancyActive(_ active: Bool) {
        let state: NSVisualEffectView.State = active ? .active : .inactive
        if visualEffectView.state != state { visualEffectView.state = state }
    }

    /// Rasterizes a Top-Left coordinate `CGPath` into a Retina-sharp `NSImage` mask for `NSVisualEffectView`.
    func flippedMaskImage(from path: CGPath, size: CGSize, scale: CGFloat) -> NSImage {
        guard size.width > 0, size.height > 0 else {
            return NSImage(size: .zero)
        }

        let effectiveScale = max(scale, 1)
        let pixelWidth = max(1, Int(ceil(size.width * effectiveScale)))
        let pixelHeight = max(1, Int(ceil(size.height * effectiveScale)))

        // The mask only carries coverage. A device-gray alpha-only surface uses
        // one byte per pixel instead of four, cutting allocation churn on Retina panels.
        // Passing `data: nil` allocates a zero-initialized buffer, so no extra clear pass is needed.
        guard let context = CGContext(
            data: nil,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: Self.grayColorSpace,
            bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue
        ) else {
            return NSImage(size: size)
        }

        context.translateBy(x: 0, y: CGFloat(pixelHeight))
        context.scaleBy(x: effectiveScale, y: -effectiveScale)
        context.addPath(path)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fillPath()

        guard let cgImage = context.makeImage() else {
            return NSImage(size: size)
        }

        return NSImage(cgImage: cgImage, size: size)
    }

    private func ensureNativeGlassViewIfNeeded() -> NSView? {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            if let existing = nativeGlassView {
                return existing
            }
            let glass = NSGlassEffectView()
            glass.style = .clear
            glass.cornerRadius = liquidGlassCornerRadius
            glass.tintColor = nil
            glass.translatesAutoresizingMaskIntoConstraints = false
            // Place as a sibling beneath contentContainerView so existing Auto Layout
            // hierarchies (RailView, BubbleHostView, CaptureView) never reparent or detach.
            rootContainerView.addSubview(glass, positioned: .below, relativeTo: contentContainerView)
            let top = glass.topAnchor.constraint(equalTo: rootContainerView.topAnchor, constant: liquidGlassInsets.top)
            let bottom = glass.bottomAnchor.constraint(equalTo: rootContainerView.bottomAnchor, constant: -liquidGlassInsets.bottom)
            let leading = glass.leadingAnchor.constraint(equalTo: rootContainerView.leadingAnchor, constant: liquidGlassInsets.left)
            let trailing = glass.trailingAnchor.constraint(equalTo: rootContainerView.trailingAnchor, constant: -liquidGlassInsets.right)
            NSLayoutConstraint.activate([top, bottom, leading, trailing])
            nativeGlassTopConstraint = top
            nativeGlassBottomConstraint = bottom
            nativeGlassLeadingConstraint = leading
            nativeGlassTrailingConstraint = trailing
            nativeGlassView = glass
            return glass
        }
        #endif
        return nil
    }

    private func updateNativeGlassInsets() {
        nativeGlassTopConstraint?.constant = liquidGlassInsets.top
        nativeGlassBottomConstraint?.constant = -liquidGlassInsets.bottom
        nativeGlassLeadingConstraint?.constant = liquidGlassInsets.left
        nativeGlassTrailingConstraint?.constant = -liquidGlassInsets.right
    }

    private func syncSurfaceAppearance() {
        let appearance = rootContainerView.effectiveAppearance
        let isDark = EdgeDockTheme.isDark(appearance)

        if surfaceStyle == .liquidGlass, supportsLiquidGlassSurface {
            #if compiler(>=6.2)
            if #available(macOS 26.0, *), let glass = ensureNativeGlassViewIfNeeded() as? NSGlassEffectView {
                glass.isHidden = false
                glass.style = .clear
                glass.cornerRadius = liquidGlassCornerRadius
                glass.tintColor = EdgeDockTheme.liquidGlassTintColor(isDark: isDark, opacity: glassOpacity)
                updateNativeGlassInsets()
                visualEffectView.isHidden = true
                visualEffectView.alphaValue = 0
                surfaceFillView.isHidden = true
                surfaceStrokeView.isHidden = true
                return
            }
            #endif

            // macOS 15 fallback: clear behind-window vibrancy + subtle glaze + crisp rim.
            nativeGlassView?.isHidden = true
            if visualEffectView.material != .underWindowBackground {
                visualEffectView.material = .underWindowBackground
            }
            visualEffectView.isHidden = false
            visualEffectView.alphaValue = 0.85
            if let pending = pendingMaskShape {
                pendingMaskShape = nil
                visualEffectView.maskImage = flippedMaskImage(from: pending.path, size: pending.size, scale: pending.scale)
            }
            surfaceFillView.isHidden = false
            surfaceFillView.isLiquidGlassFallback = true
            surfaceStrokeView.isHidden = false
            surfaceFillView.needsDisplay = true
            surfaceStrokeView.needsDisplay = true
            return
        }

        nativeGlassView?.isHidden = true
        surfaceFillView.isHidden = false
        surfaceFillView.isLiquidGlassFallback = false
        surfaceStrokeView.isHidden = false

        let targetMaterial = EdgeDockTheme.panelMaterial(isDark: isDark)
        if visualEffectView.material != targetMaterial {
            visualEffectView.material = targetMaterial
        }
        let blurAlpha = CGFloat(_glassBlur) / 100.0
        let showBlur = blurAlpha > 0 && glassOpacity < 100
        visualEffectView.isHidden = !showBlur
        visualEffectView.alphaValue = showBlur ? blurAlpha : 0
        if showBlur, let pending = pendingMaskShape {
            pendingMaskShape = nil
            visualEffectView.maskImage = flippedMaskImage(from: pending.path, size: pending.size, scale: pending.scale)
        }
        surfaceFillView.needsDisplay = true
        surfaceStrokeView.needsDisplay = true
    }
}

/// Flipped `NSView` so subviews and `CAShapeLayer` paths share Top-Left coordinates.
class EdgeDockFlippedView: NSView {
    override var isFlipped: Bool { true }
}

private final class EdgeDockAppearanceRootView: NSView {
    var onAppearanceChanged: (() -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onAppearanceChanged?()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChanged?()
    }
}

private final class EdgeDockShapeDrawView: EdgeDockFlippedView {
    enum Role {
        case fill, stroke
    }

    private struct GradientKey: Hashable {
        let isDark: Bool
        let boostStep: Int
    }

    private static let rgbColorSpace = CGColorSpaceCreateDeviceRGB()
    private static var gradientCache: [GradientKey: CGGradient] = [:]

    private let role: Role

    var path: CGPath? {
        didSet {
            guard path != oldValue else { return }
            needsDisplay = true
        }
    }

    var isFloatingAppearance = false {
        didSet {
            guard isFloatingAppearance != oldValue else { return }
            needsDisplay = true
        }
    }

    var floatingProgress: CGFloat = 0 {
        didSet {
            guard abs(floatingProgress - oldValue) > 0.001 else { return }
            needsDisplay = true
        }
    }

    var glassOpacity: Int = 78 {
        didSet {
            if oldValue != glassOpacity {
                needsDisplay = true
            }
        }
    }

    var isLiquidGlassFallback: Bool = false {
        didSet {
            if oldValue != isLiquidGlassFallback {
                needsDisplay = true
            }
        }
    }

    init(role: Role) {
        self.role = role
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    private static func strokeGradient(isDark: Bool, floatBoost: CGFloat) -> CGGradient? {
        let step = Int((max(0, min(1, floatBoost)) * 40).rounded())
        let key = GradientKey(isDark: isDark, boostStep: step)
        if let cached = gradientCache[key] {
            return cached
        }
        let quantizedBoost = CGFloat(step) / 40.0
        let rim = EdgeDockTheme.rimGradientColors(isDark: isDark, floatBoost: quantizedBoost)
        let colors = [rim.top.cgColor, rim.mid.cgColor, rim.bottom.cgColor] as CFArray
        let locations: [CGFloat] = [0.0, 0.35, 1.0]
        guard let gradient = CGGradient(
            colorsSpace: rgbColorSpace,
            colors: colors,
            locations: locations
        ) else {
            return nil
        }
        if gradientCache.count > 64 {
            gradientCache.removeAll(keepingCapacity: true)
        }
        gradientCache[key] = gradient
        return gradient
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let path, let context = NSGraphicsContext.current?.cgContext else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = EdgeDockTheme.isDark(effectiveAppearance)
            switch role {
            case .fill:
                context.addPath(path)
                let fillColor: NSColor
                if isLiquidGlassFallback {
                    fillColor = EdgeDockTheme.liquidGlassTintColor(isDark: isDark, opacity: glassOpacity) ?? .clear
                } else {
                    fillColor = EdgeDockTheme.glassFillColor(isDark: isDark, opacity: glassOpacity)
                }
                context.setFillColor(fillColor.cgColor)
                context.fillPath()
            case .stroke:
                let floatBoost = isFloatingAppearance ? max(0.25, floatingProgress) : floatingProgress
                context.saveGState()
                context.addPath(path)
                context.setLineWidth(1.0)
                context.setLineCap(.round)
                context.setLineJoin(.round)
                context.replacePathWithStrokedPath()
                context.clip()
                if let gradient = Self.strokeGradient(isDark: isDark, floatBoost: floatBoost) {
                    let pathBounds = path.boundingBoxOfPath
                    context.drawLinearGradient(
                        gradient,
                        start: CGPoint(x: pathBounds.midX, y: pathBounds.minY),
                        end: CGPoint(x: pathBounds.midX, y: pathBounds.maxY),
                        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
                    )
                }
                context.restoreGState()
            }
        }
    }
}
