//
//  UpdateProgressView.swift
//  Calendr
//
//  Native AppKit + Core Animation update progress surfaces aligned with
//  MarginTheme, MarginMotion, and EdgeDockRingIndicatorView.
//  Public macOS APIs only. Zero idle timers; honors Reduce Motion.
//

import AppKit
import QuartzCore

enum UpdatePresentationState: Equatable {
    case idle
    case checking
    case available(version: String)
    case downloading(version: String, progress: UpdateDownloadProgress)

    static func make(
        status: UpdateStatus,
        progress: UpdateDownloadProgress?
    ) -> UpdatePresentationState {
        switch status {
        case .initial:
            return .idle
        case .fetching:
            return .checking
        case .newVersion(let version):
            return .available(version: version)
        case .downloading(let version):
            return .downloading(
                version: version,
                progress: progress ?? UpdateDownloadProgress(phase: .connecting)
            )
        }
    }

    var isVisible: Bool {
        self != .idle
    }
}

enum UpdateByteFormatter {

    static func detailText(for progress: UpdateDownloadProgress) -> String {
        switch progress.phase {
        case .connecting:
            return Strings.AutoUpdate.connecting
        case .downloading:
            guard progress.bytesWritten > 0 else {
                return Strings.AutoUpdate.connecting
            }
            let written = format(bytes: progress.bytesWritten)
            if let total = progress.totalBytesExpected, total > 0 {
                return "\(written) / \(format(bytes: total))"
            }
            return written
        case .verifying:
            return Strings.AutoUpdate.verifyingDetail
        case .installing:
            return Strings.AutoUpdate.installingDetail
        }
    }

    static func format(bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.includesUnit = true
        formatter.isAdaptive = true
        return formatter.string(fromByteCount: max(0, bytes))
    }
}

// MARK: - Update Progress Banner

/// Nested status card displayed inside the About Updates card while checking,
/// advertising a ready release, downloading, verifying, or installing.
final class UpdateProgressBannerView: AppearanceObservingView {

    private let reduceMotionProvider: () -> Bool
    private let rimGradient = CAGradientLayer()
    private let rimMask = CAShapeLayer()
    private let emblemView: UpdateStatusEmblemView
    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private let percentLabel = NSTextField(labelWithString: "")
    private let trackView: UpdateProgressTrackView
    private let contentStack = NSStackView(.vertical)

    private let runner: MotionRunner
    private var displayedFraction: Double = 0
    private var targetFraction: Double = 0
    private var accessibilityObserver: NSObjectProtocol?

    private(set) var presentationState: UpdatePresentationState = .idle

    init(reduceMotionProvider: @escaping () -> Bool = { MarginMotion.reduceMotionEnabled }) {
        self.reduceMotionProvider = reduceMotionProvider
        self.emblemView = UpdateStatusEmblemView(reduceMotionProvider: reduceMotionProvider)
        self.trackView = UpdateProgressTrackView(reduceMotionProvider: reduceMotionProvider)
        self.runner = MotionRunner(reduceMotionProvider: reduceMotionProvider)
        super.init(frame: .zero)

        setUpView()
        observeReduceMotion()
        onAppearanceChanged = { [weak self] in
            self?.applyAppearance()
        }
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let accessibilityObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(accessibilityObserver)
        }
        runner.cancelAll()
    }

    private func setUpView() {
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.borderWidth = 1
        setAccessibilityElement(false)
        setAccessibilityIdentifier("about.updateProgressBanner")

        rimGradient.locations = [0.0, 0.35, 1.0]
        rimGradient.zPosition = 5
        rimMask.fillColor = nil
        rimMask.strokeColor = NSColor.white.cgColor
        rimMask.lineWidth = 1
        rimGradient.mask = rimMask
        layer?.addSublayer(rimGradient)

        titleLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.setAccessibilityIdentifier("about.updateProgress.title")

        detailLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        detailLabel.lineBreakMode = .byTruncatingTail
        detailLabel.maximumNumberOfLines = 1
        detailLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detailLabel.setAccessibilityIdentifier("about.updateProgress.detail")

        percentLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        percentLabel.alignment = .right
        percentLabel.setContentHuggingPriority(.required, for: .horizontal)
        percentLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        percentLabel.isHidden = true
        percentLabel.setAccessibilityIdentifier("about.updateProgress.percent")

        let textStack = NSStackView(views: [titleLabel, detailLabel])
            .with(orientation: .vertical)
            .with(alignment: .leading)
            .with(spacing: 2)
        textStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let headerRow = NSStackView(views: [emblemView, textStack, .spacer, percentLabel])
            .with(orientation: .horizontal)
            .with(alignment: .centerY)
            .with(spacing: 12)

        trackView.height(equalTo: 5)
        trackView.isHidden = true
        trackView.setAccessibilityIdentifier("about.updateProgress.track")

        contentStack.alignment = .leading
        contentStack.spacing = 10
        contentStack.addArrangedSubview(headerRow)
        contentStack.addArrangedSubview(trackView)
        headerRow.width(equalTo: contentStack)
        trackView.width(equalTo: contentStack)

        addSubview(contentStack)
        contentStack.edges(equalTo: self, margins: .init(horizontal: 14, vertical: 12))
    }

    private func observeReduceMotion() {
        accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshForMotionPolicy()
        }
    }

    override func layout() {
        super.layout()
        guard !bounds.isEmpty else { return }
        let insetRect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = CGPath(
            roundedRect: insetRect,
            cornerWidth: 9.5,
            cornerHeight: 9.5,
            transform: nil
        )
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rimGradient.frame = bounds
        rimMask.frame = bounds
        rimMask.path = path
        CATransaction.commit()
    }

    override func viewDidHide() {
        super.viewDidHide()
        runner.finishAll()
        emblemView.setAnimationsActive(false)
        trackView.setAnimationsActive(false)
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        refreshAnimationActivity()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refreshAnimationActivity()
    }

    func update(state: UpdatePresentationState, animated: Bool = true) {
        let previousState = presentationState
        presentationState = state

        switch state {
        case .idle:
            runner.cancel("percent")
            displayedFraction = 0
            targetFraction = 0
            percentLabel.stringValue = ""
            percentLabel.isHidden = true
            trackView.isHidden = true
            trackView.update(mode: .idle, animated: false)
            emblemView.update(state: .idle, animated: false)

        case .checking:
            runner.cancel("percent")
            displayedFraction = 0
            targetFraction = 0
            titleLabel.stringValue = Strings.AutoUpdate.fetchingReleases
            detailLabel.stringValue = Strings.AutoUpdate.checkingChannel
            percentLabel.isHidden = true
            trackView.isHidden = false
            trackView.update(mode: .indeterminate, animated: animated)
            emblemView.update(state: .checking, animated: animated)

        case .available(let version):
            runner.cancel("percent")
            displayedFraction = 0
            targetFraction = 0
            titleLabel.stringValue = Strings.AutoUpdate.newVersion(version)
            detailLabel.stringValue = Strings.AutoUpdate.readyToInstall
            percentLabel.isHidden = true
            trackView.isHidden = true
            trackView.update(mode: .idle, animated: false)
            emblemView.update(state: .available(version: version), animated: animated && previousState != state)

        case .downloading(let version, let progress):
            switch progress.phase {
            case .connecting, .downloading:
                titleLabel.stringValue = Strings.AutoUpdate.downloading(version)
            case .verifying:
                titleLabel.stringValue = Strings.AutoUpdate.verifying
            case .installing:
                titleLabel.stringValue = Strings.AutoUpdate.installing
            }
            detailLabel.stringValue = UpdateByteFormatter.detailText(for: progress)
            trackView.isHidden = false

            if let fraction = progress.fractionCompleted {
                let isCompletePhase = progress.phase == .verifying || progress.phase == .installing
                percentLabel.isHidden = false
                animatePercent(to: fraction, animated: animated && canAnimateLocally)
                trackView.update(
                    mode: isCompletePhase ? .completing : .determinate(fraction),
                    animated: animated
                )
            } else {
                runner.cancel("percent")
                displayedFraction = 0
                targetFraction = 0
                percentLabel.isHidden = true
                trackView.update(mode: .indeterminate, animated: animated)
            }

            emblemView.update(state: state, animated: animated)
        }

        applyAppearance()
        refreshAnimationActivity()
    }

    var hasActiveLoopAnimations: Bool {
        emblemView.hasActiveLoopAnimations || trackView.hasActiveLoopAnimations
    }

    var renderedTitleText: String { titleLabel.stringValue }
    var renderedDetailText: String { detailLabel.stringValue }
    var renderedPercentText: String { percentLabel.isHidden ? "" : percentLabel.stringValue }
    var isTrackHidden: Bool { trackView.isHidden }

    private var canAnimateLocally: Bool {
        guard let window, window.isVisible, window.alphaValue > 0.01 else { return false }
        return !isHiddenOrHasHiddenAncestor && !reduceMotionProvider()
    }

    private func animatePercent(to fraction: Double, animated: Bool) {
        let clamped = min(max(fraction, 0), 1)
        let previousTarget = targetFraction
        targetFraction = clamped

        if !animated || abs(clamped - displayedFraction) < 0.005 || clamped < previousTarget {
            runner.cancel("percent")
            displayedFraction = clamped
            percentLabel.stringValue = "\(Int((clamped * 100).rounded()))%"
            return
        }

        let start = displayedFraction
        runner.run("percent", timing: MarginMotion.progress, update: { [weak self] t in
            guard let self else { return }
            let value = MarginMotion.lerp(CGFloat(start), CGFloat(clamped), t)
            self.displayedFraction = Double(value)
            self.percentLabel.stringValue = "\(Int((value * 100).rounded()))%"
        })
    }

    private func refreshForMotionPolicy() {
        if reduceMotionProvider() {
            runner.finishAll()
        }
        refreshAnimationActivity()
    }

    private func refreshAnimationActivity() {
        let active = canAnimateLocally && presentationState.isVisible
        emblemView.setAnimationsActive(active)
        trackView.setAnimationsActive(active)
    }

    private func applyAppearance() {
        let isDark = MarginTheme.isDark(effectiveAppearance)
        let rim = MarginTheme.cardRimColors(isDark: isDark)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.backgroundColor = MarginTheme.nestedOverlay(isDark: isDark, alpha: isDark ? 0.045 : 0.03).cgColor
        layer?.borderColor = MarginTheme.hairlineColor(isDark: isDark).cgColor
        rimGradient.startPoint = isFlipped ? CGPoint(x: 0.5, y: 0.0) : CGPoint(x: 0.5, y: 1.0)
        rimGradient.endPoint = isFlipped ? CGPoint(x: 0.5, y: 1.0) : CGPoint(x: 0.5, y: 0.0)
        rimGradient.colors = [rim.top.cgColor, rim.mid.cgColor, rim.bottom.cgColor]
        CATransaction.commit()

        titleLabel.textColor = MarginTheme.primaryText(isDark: isDark)
        detailLabel.textColor = MarginTheme.secondaryText(isDark: isDark)

        effectiveAppearance.performAsCurrentDrawingAppearance {
            if case .downloading(_, let progress) = presentationState,
               progress.phase == .verifying || progress.phase == .installing {
                percentLabel.textColor = MarginTheme.pomodoroGreen
            } else {
                percentLabel.textColor = resolvedAccentColor(isDark: isDark)
            }
        }

        emblemView.refreshAppearance()
        trackView.refreshAppearance()
    }
}

// MARK: - Circular Ring Emblem

/// 36x36 Token Monitor-aligned ring emblem with orbital sweep, determinate
/// progress arc, and subtle SF Symbol micro-motion.
final class UpdateStatusEmblemView: AppearanceObservingView {

    private static let diameter: CGFloat = 36
    private static let lineWidth: CGFloat = 2.5

    private let reduceMotionProvider: () -> Bool
    private let haloLayer = CAShapeLayer()
    private let trackLayer = CAShapeLayer()
    private let orbitContainerLayer = CALayer()
    private let orbitArcLayer = CAShapeLayer()
    private let progressLayer = CAShapeLayer()
    private let symbolContainer = NSView()
    private let symbolView = NSImageView()

    private var state: UpdatePresentationState = .idle
    private var previousProgress: Double?
    private var currentSymbolName: String?
    private var animationsActive = false

    override var isFlipped: Bool { true }

    init(reduceMotionProvider: @escaping () -> Bool = { MarginMotion.reduceMotionEnabled }) {
        self.reduceMotionProvider = reduceMotionProvider
        super.init(frame: .zero)

        wantsLayer = true
        size(equalTo: Self.diameter)
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)

        let null = NSNull()
        haloLayer.actions = ["fillColor": null, "path": null, "bounds": null, "position": null]
        haloLayer.strokeColor = nil
        layer?.addSublayer(haloLayer)

        trackLayer.actions = ["strokeColor": null, "path": null, "opacity": null]
        trackLayer.fillColor = nil
        trackLayer.lineWidth = Self.lineWidth
        layer?.addSublayer(trackLayer)

        orbitContainerLayer.actions = ["bounds": null, "position": null, "opacity": null]
        orbitArcLayer.actions = ["strokeColor": null, "path": null, "opacity": null]
        orbitArcLayer.fillColor = nil
        orbitArcLayer.lineWidth = Self.lineWidth
        orbitArcLayer.lineCap = .round
        orbitArcLayer.strokeStart = 0
        orbitArcLayer.strokeEnd = 0.30
        orbitContainerLayer.opacity = 0
        orbitContainerLayer.addSublayer(orbitArcLayer)
        layer?.addSublayer(orbitContainerLayer)

        progressLayer.actions = ["strokeColor": null, "path": null, "opacity": null, "strokeEnd": null]
        progressLayer.fillColor = nil
        progressLayer.lineWidth = Self.lineWidth
        progressLayer.lineCap = .round
        progressLayer.strokeStart = 0
        progressLayer.strokeEnd = 0
        progressLayer.opacity = 0
        layer?.addSublayer(progressLayer)

        symbolContainer.wantsLayer = true
        symbolContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(symbolContainer)
        NSLayoutConstraint.activate([
            symbolContainer.centerXAnchor.constraint(equalTo: centerXAnchor),
            symbolContainer.centerYAnchor.constraint(equalTo: centerYAnchor),
            symbolContainer.widthAnchor.constraint(equalToConstant: 20),
            symbolContainer.heightAnchor.constraint(equalToConstant: 20)
        ])

        symbolView.imageScaling = .scaleNone
        symbolView.translatesAutoresizingMaskIntoConstraints = false
        symbolContainer.addSubview(symbolView)
        NSLayoutConstraint.activate([
            symbolView.centerXAnchor.constraint(equalTo: symbolContainer.centerXAnchor),
            symbolView.centerYAnchor.constraint(equalTo: symbolContainer.centerYAnchor)
        ])

        onAppearanceChanged = { [weak self] in
            self?.refreshAppearance()
        }
        refreshAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateBackingScale()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateBackingScale()
    }

    override func layout() {
        super.layout()
        guard !bounds.isEmpty else { return }

        let insetBounds = bounds.insetBy(dx: Self.lineWidth / 2 + 1, dy: Self.lineWidth / 2 + 1)
        let center = CGPoint(x: insetBounds.midX, y: insetBounds.midY)
        let radius = max(1, min(insetBounds.width, insetBounds.height) / 2)

        let ringPath = CGMutablePath()
        ringPath.addArc(
            center: center,
            radius: radius,
            startAngle: -.pi / 2,
            endAngle: .pi * 1.5,
            clockwise: false
        )

        let haloRect = bounds.insetBy(dx: 2.5, dy: 2.5)
        let haloPath = CGPath(ellipseIn: haloRect, transform: nil)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        haloLayer.frame = bounds
        haloLayer.path = haloPath
        trackLayer.frame = bounds
        trackLayer.path = ringPath
        progressLayer.frame = bounds
        progressLayer.path = ringPath
        orbitContainerLayer.bounds = bounds
        orbitContainerLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        orbitArcLayer.frame = bounds
        orbitArcLayer.path = ringPath
        CATransaction.commit()
    }

    var hasActiveLoopAnimations: Bool {
        orbitContainerLayer.animation(forKey: "orbitRotation") != nil
            || symbolContainer.layer?.animation(forKey: "symbolFloat") != nil
            || symbolContainer.layer?.animation(forKey: "symbolPulse") != nil
            || symbolContainer.layer?.animation(forKey: "symbolSpin") != nil
    }

    func update(state: UpdatePresentationState, animated: Bool) {
        let previousState = self.state
        self.state = state

        let canAnimate = animated && animationsActive && !reduceMotionProvider()

        switch state {
        case .idle:
            previousProgress = nil
            setSymbol(nil)
            setRingMode(orbitVisible: false, progressValue: 0, animated: false)

        case .checking:
            previousProgress = nil
            setSymbol("sparkles")
            setRingMode(orbitVisible: true, progressValue: 0, animated: false)

        case .available:
            previousProgress = nil
            setSymbol("arrow.down")
            setRingMode(orbitVisible: false, progressValue: 1, animated: false)
            if canAnimate, previousState != state {
                playAvailableNudge()
            }

        case .downloading(_, let progress):
            switch progress.phase {
            case .connecting:
                previousProgress = nil
                setSymbol("arrow.down")
                setRingMode(orbitVisible: true, progressValue: 0, animated: false)

            case .downloading:
                setSymbol("arrow.down")
                if let fraction = progress.fractionCompleted {
                    setRingMode(orbitVisible: false, progressValue: fraction, animated: canAnimate)
                } else {
                    previousProgress = nil
                    setRingMode(orbitVisible: true, progressValue: 0, animated: false)
                }

            case .verifying:
                let changedSymbol = currentSymbolName != "checkmark.shield"
                setSymbol("checkmark.shield")
                setRingMode(orbitVisible: false, progressValue: 1, animated: canAnimate)
                if canAnimate, changedSymbol {
                    playSymbolPop()
                }

            case .installing:
                setSymbol("arrow.triangle.2.circlepath")
                setRingMode(orbitVisible: false, progressValue: 1, animated: canAnimate)
            }
        }

        refreshAppearance()
        syncLoopAnimations()
    }

    func setAnimationsActive(_ active: Bool) {
        animationsActive = active
        syncLoopAnimations()
    }

    func refreshAppearance() {
        let isDark = MarginTheme.isDark(effectiveAppearance)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let accent = activeAccentColor(isDark: isDark)
            let isAvailable: Bool
            if case .available = state { isAvailable = true } else { isAvailable = false }

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            haloLayer.fillColor = accent.withAlphaComponent(isDark ? 0.14 : 0.10).cgColor
            trackLayer.strokeColor = accent.withAlphaComponent(isAvailable ? 0.32 : 0.20).cgColor
            orbitArcLayer.strokeColor = accent.cgColor
            progressLayer.strokeColor = accent.withAlphaComponent(isAvailable ? 0.42 : 1.0).cgColor
            symbolView.contentTintColor = accent
            CATransaction.commit()
        }
    }

    private func activeAccentColor(isDark: Bool) -> NSColor {
        if case .downloading(_, let progress) = state,
           progress.phase == .verifying || progress.phase == .installing {
            return MarginTheme.pomodoroGreen
        }
        return resolvedAccentColor(isDark: isDark)
    }

    private func setSymbol(_ name: String?) {
        guard currentSymbolName != name else { return }
        currentSymbolName = name
        guard let name else {
            symbolView.image = nil
            return
        }
        let config = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
        symbolView.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
    }

    private func setRingMode(orbitVisible: Bool, progressValue: Double, animated: Bool) {
        let clamped = min(max(progressValue, 0), 1)
        let shouldAnimateStroke = animated
            && !orbitVisible
            && previousProgress != nil
            && previousProgress != clamped

        let strokeAnim: CABasicAnimation? = shouldAnimateStroke ? {
            let anim = CABasicAnimation(keyPath: "strokeEnd")
            anim.fromValue = progressLayer.presentation()?.strokeEnd ?? progressLayer.strokeEnd
            anim.toValue = CGFloat(clamped)
            anim.duration = MarginMotion.progress.duration
            anim.timingFunction = MarginMotion.progress.mediaTiming
            return anim
        }() : nil

        previousProgress = orbitVisible ? nil : clamped

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        orbitContainerLayer.opacity = orbitVisible ? 1 : 0
        progressLayer.opacity = (!orbitVisible && clamped > 0) ? 1 : 0
        progressLayer.strokeEnd = CGFloat(clamped)
        if !animated {
            progressLayer.removeAnimation(forKey: "strokeEnd")
        }
        if let strokeAnim {
            progressLayer.add(strokeAnim, forKey: "strokeEnd")
        }
        CATransaction.commit()
    }

    private func syncLoopAnimations() {
        let reduceMotion = reduceMotionProvider()
        guard animationsActive, !reduceMotion else {
            removeAllLoopAnimations()
            return
        }

        let needsOrbit: Bool
        let symbolLoop: SymbolLoopMode

        switch state {
        case .idle, .available:
            needsOrbit = false
            symbolLoop = .none
        case .checking:
            needsOrbit = true
            symbolLoop = .pulse
        case .downloading(_, let progress):
            switch progress.phase {
            case .connecting:
                needsOrbit = true
                symbolLoop = .floatDown
            case .downloading:
                needsOrbit = progress.fractionCompleted == nil
                symbolLoop = .floatDown
            case .verifying:
                needsOrbit = false
                symbolLoop = .pulse
            case .installing:
                needsOrbit = false
                symbolLoop = .spin
            }
        }

        if needsOrbit {
            if orbitContainerLayer.animation(forKey: "orbitRotation") == nil {
                let spin = CABasicAnimation(keyPath: "transform.rotation.z")
                spin.fromValue = 0
                spin.toValue = CGFloat.pi * 2
                spin.duration = 1.15
                spin.repeatCount = .infinity
                spin.timingFunction = CAMediaTimingFunction(name: .linear)
                orbitContainerLayer.add(spin, forKey: "orbitRotation")
            }
        } else {
            orbitContainerLayer.removeAnimation(forKey: "orbitRotation")
        }

        applySymbolLoop(symbolLoop)
    }

    private enum SymbolLoopMode {
        case none
        case floatDown
        case pulse
        case spin
    }

    private func applySymbolLoop(_ mode: SymbolLoopMode) {
        guard let layer = symbolContainer.layer else { return }

        if mode != .floatDown { layer.removeAnimation(forKey: "symbolFloat") }
        if mode != .pulse { layer.removeAnimation(forKey: "symbolPulse") }
        if mode != .spin { layer.removeAnimation(forKey: "symbolSpin") }

        switch mode {
        case .none:
            break
        case .floatDown:
            guard layer.animation(forKey: "symbolFloat") == nil else { return }
            let float = CABasicAnimation(keyPath: "transform.translation.y")
            float.fromValue = -1.2
            float.toValue = 1.5
            float.duration = 0.78
            float.autoreverses = true
            float.repeatCount = .infinity
            float.timingFunction = MarginMotion.morph.mediaTiming
            layer.add(float, forKey: "symbolFloat")

        case .pulse:
            guard layer.animation(forKey: "symbolPulse") == nil else { return }
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 0.62
            pulse.toValue = 1.0
            pulse.duration = 0.95
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            pulse.timingFunction = MarginMotion.morph.mediaTiming
            layer.add(pulse, forKey: "symbolPulse")

        case .spin:
            guard layer.animation(forKey: "symbolSpin") == nil else { return }
            let size = symbolContainer.bounds.isEmpty ? CGSize(width: 20, height: 20) : symbolContainer.bounds.size
            let anchor = layer.anchorPoint
            let spin = CAKeyframeAnimation(keyPath: "transform")
            spin.values = [0, 0.5, 1.0, 1.5, 2.0].map { turns in
                NSValue(caTransform3D: centeredRotationTransform(
                    angle: CGFloat(turns) * .pi,
                    size: size,
                    anchorPoint: anchor
                ))
            }
            spin.keyTimes = [0, 0.25, 0.5, 0.75, 1]
            spin.duration = 1.5
            spin.repeatCount = .infinity
            spin.calculationMode = .linear
            layer.add(spin, forKey: "symbolSpin")
        }
    }

    private func playAvailableNudge() {
        guard let layer = symbolContainer.layer else { return }
        let nudge = CAKeyframeAnimation(keyPath: "transform.translation.y")
        nudge.values = [-2.5, 1.5, 0]
        nudge.keyTimes = [0, 0.55, 1]
        nudge.duration = MarginMotion.drop.duration
        nudge.timingFunction = MarginMotion.drop.mediaTiming
        layer.add(nudge, forKey: "availableNudge")
    }

    private func playSymbolPop() {
        guard let layer = symbolContainer.layer else { return }
        let size = symbolContainer.bounds.size
        let anchor = layer.anchorPoint
        let pop = CAKeyframeAnimation(keyPath: "transform")
        pop.values = [0.84, 1.06, 1.0].map { scale in
            NSValue(caTransform3D: centeredScaleTransform(
                scale: CGFloat(scale),
                size: size,
                anchorPoint: anchor
            ))
        }
        pop.keyTimes = [0, 0.6, 1]
        pop.duration = MarginMotion.reveal.duration
        pop.timingFunction = MarginMotion.reveal.mediaTiming
        layer.add(pop, forKey: "symbolPop")
    }

    private func centeredRotationTransform(angle: CGFloat, size: CGSize, anchorPoint: CGPoint) -> CATransform3D {
        let dx = size.width * (0.5 - anchorPoint.x)
        let dy = size.height * (0.5 - anchorPoint.y)
        var t = CATransform3DMakeTranslation(dx, dy, 0)
        t = CATransform3DRotate(t, angle, 0, 0, 1)
        t = CATransform3DTranslate(t, -dx, -dy, 0)
        return t
    }

    private func centeredScaleTransform(scale: CGFloat, size: CGSize, anchorPoint: CGPoint) -> CATransform3D {
        let dx = size.width * (0.5 - anchorPoint.x)
        let dy = size.height * (0.5 - anchorPoint.y)
        var t = CATransform3DMakeTranslation(dx, dy, 0)
        t = CATransform3DScale(t, scale, scale, 1)
        t = CATransform3DTranslate(t, -dx, -dy, 0)
        return t
    }

    private func removeAllLoopAnimations() {
        orbitContainerLayer.removeAnimation(forKey: "orbitRotation")
        symbolContainer.layer?.removeAnimation(forKey: "symbolFloat")
        symbolContainer.layer?.removeAnimation(forKey: "symbolPulse")
        symbolContainer.layer?.removeAnimation(forKey: "symbolSpin")
    }

    private func updateBackingScale() {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        haloLayer.contentsScale = scale
        trackLayer.contentsScale = scale
        orbitArcLayer.contentsScale = scale
        progressLayer.contentsScale = scale
    }
}

// MARK: - Precision Progress Track

/// 5pt rounded pill track supporting indeterminate comet sweep, determinate
/// GPU-animated fill with internal traveling specular sheen, and calm mint
/// completion state for verification/installation.
final class UpdateProgressTrackView: AppearanceObservingView {

    enum Mode: Equatable {
        case idle
        case indeterminate
        case determinate(Double)
        case completing
    }

    private let reduceMotionProvider: () -> Bool
    private let cometLayer = CAGradientLayer()
    private let staticIndeterminateLayer = CALayer()
    private let fillContainerLayer = CALayer()
    private let fillGradientLayer = CAGradientLayer()
    private let shimmerLayer = CAGradientLayer()

    private var mode: Mode = .idle
    private var previousFraction: Double?
    private var animationsActive = false

    override var isFlipped: Bool { true }

    init(reduceMotionProvider: @escaping () -> Bool = { MarginMotion.reduceMotionEnabled }) {
        self.reduceMotionProvider = reduceMotionProvider
        super.init(frame: .zero)

        wantsLayer = true
        layer?.cornerRadius = 2.5
        layer?.masksToBounds = true
        setAccessibilityRole(.progressIndicator)

        let null = NSNull()
        layer?.actions = ["backgroundColor": null]

        staticIndeterminateLayer.actions = ["bounds": null, "position": null, "backgroundColor": null, "opacity": null]
        staticIndeterminateLayer.cornerRadius = 2.5
        staticIndeterminateLayer.opacity = 0
        layer?.addSublayer(staticIndeterminateLayer)

        cometLayer.actions = ["bounds": null, "position": null, "colors": null, "opacity": null]
        cometLayer.startPoint = CGPoint(x: 0, y: 0.5)
        cometLayer.endPoint = CGPoint(x: 1, y: 0.5)
        cometLayer.locations = [0.0, 0.38, 0.72, 1.0]
        cometLayer.cornerRadius = 2.5
        cometLayer.opacity = 0
        layer?.addSublayer(cometLayer)

        fillContainerLayer.actions = ["bounds": null, "position": null, "opacity": null]
        fillContainerLayer.cornerRadius = 2.5
        fillContainerLayer.masksToBounds = true
        fillContainerLayer.anchorPoint = CGPoint(x: 0, y: 0.5)
        fillContainerLayer.opacity = 0
        layer?.addSublayer(fillContainerLayer)

        fillGradientLayer.actions = ["bounds": null, "position": null, "colors": null]
        fillGradientLayer.startPoint = CGPoint(x: 0, y: 0.5)
        fillGradientLayer.endPoint = CGPoint(x: 1, y: 0.5)
        fillContainerLayer.addSublayer(fillGradientLayer)

        shimmerLayer.actions = ["bounds": null, "position": null, "colors": null, "opacity": null]
        shimmerLayer.startPoint = CGPoint(x: 0, y: 0.5)
        shimmerLayer.endPoint = CGPoint(x: 1, y: 0.5)
        shimmerLayer.locations = [0.0, 0.5, 1.0]
        shimmerLayer.opacity = 0
        fillContainerLayer.addSublayer(shimmerLayer)

        onAppearanceChanged = { [weak self] in
            self?.refreshAppearance()
        }
        refreshAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        guard !bounds.isEmpty else { return }

        let targetFraction = currentTargetFraction
        let targetWidth = bounds.width * CGFloat(targetFraction)
        let animatingWidth = fillContainerLayer.animation(forKey: "progressWidth") != nil

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        staticIndeterminateLayer.frame = bounds
        fillContainerLayer.position = CGPoint(x: 0, y: bounds.midY)
        if !animatingWidth {
            fillContainerLayer.bounds = CGRect(x: 0, y: 0, width: targetWidth, height: bounds.height)
        } else {
            fillContainerLayer.bounds = CGRect(x: 0, y: 0, width: fillContainerLayer.bounds.width, height: bounds.height)
        }
        fillGradientLayer.frame = CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height)
        CATransaction.commit()

        syncLoopAnimations(forceRestartGeometry: true)
    }

    var hasActiveLoopAnimations: Bool {
        cometLayer.animation(forKey: "indeterminateSweep") != nil
            || shimmerLayer.animation(forKey: "fillShimmer") != nil
    }

    func update(mode: Mode, animated: Bool) {
        self.mode = mode

        let targetFraction = currentTargetFraction
        let reduceMotion = reduceMotionProvider()
        let shouldAnimateWidth = animated
            && animationsActive
            && !reduceMotion
            && bounds.width > 0
            && previousFraction != nil
            && previousFraction != targetFraction

        let fromWidth = fillContainerLayer.presentation()?.bounds.width ?? fillContainerLayer.bounds.width
        let targetWidth = bounds.width * CGFloat(targetFraction)

        switch mode {
        case .idle:
            previousFraction = nil
            setAccessibilityValue(nil)
        case .indeterminate:
            previousFraction = nil
            setAccessibilityValue(nil)
        case .determinate(let value):
            let clamped = min(max(value, 0), 1)
            previousFraction = clamped
            setAccessibilityValue(clamped)
        case .completing:
            previousFraction = 1
            setAccessibilityValue(1.0)
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        switch mode {
        case .idle:
            fillContainerLayer.opacity = 0
            fillContainerLayer.bounds = CGRect(x: 0, y: 0, width: 0, height: bounds.height)
            cometLayer.opacity = 0
            staticIndeterminateLayer.opacity = 0
            fillContainerLayer.removeAnimation(forKey: "progressWidth")

        case .indeterminate:
            fillContainerLayer.opacity = 0
            fillContainerLayer.removeAnimation(forKey: "progressWidth")
            if reduceMotion {
                cometLayer.opacity = 0
                staticIndeterminateLayer.opacity = 1
            } else {
                staticIndeterminateLayer.opacity = 0
                cometLayer.opacity = 1
            }

        case .determinate, .completing:
            cometLayer.opacity = 0
            staticIndeterminateLayer.opacity = 0
            fillContainerLayer.opacity = targetFraction > 0 ? 1 : 0
            fillContainerLayer.position = CGPoint(x: 0, y: bounds.midY)
            fillContainerLayer.bounds = CGRect(x: 0, y: 0, width: targetWidth, height: bounds.height)

            if shouldAnimateWidth {
                let anim = CABasicAnimation(keyPath: "bounds.size.width")
                anim.fromValue = fromWidth
                anim.toValue = targetWidth
                anim.duration = MarginMotion.progress.duration
                anim.timingFunction = MarginMotion.progress.mediaTiming
                fillContainerLayer.removeAnimation(forKey: "progressWidth")
                fillContainerLayer.add(anim, forKey: "progressWidth")
            } else {
                fillContainerLayer.removeAnimation(forKey: "progressWidth")
            }
        }
        CATransaction.commit()

        refreshAppearance()
        syncLoopAnimations(forceRestartGeometry: false)
    }

    func setAnimationsActive(_ active: Bool) {
        animationsActive = active
        syncLoopAnimations(forceRestartGeometry: false)
    }

    func refreshAppearance() {
        let isDark = MarginTheme.isDark(effectiveAppearance)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let accent = (mode == .completing)
                ? MarginTheme.pomodoroGreen
                : resolvedAccentColor(isDark: isDark)

            let trackColor = MarginTheme.nestedOverlay(isDark: isDark, alpha: isDark ? 0.12 : 0.09)
            let brightTail = accent.blended(withFraction: isDark ? 0.28 : 0.18, of: .white) ?? accent
            let shimmerAlpha: CGFloat = isDark ? 0.34 : 0.44

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer?.backgroundColor = trackColor.cgColor
            staticIndeterminateLayer.backgroundColor = accent.withAlphaComponent(0.38).cgColor
            cometLayer.colors = [
                accent.withAlphaComponent(0.0).cgColor,
                accent.withAlphaComponent(0.75).cgColor,
                brightTail.cgColor,
                accent.withAlphaComponent(0.0).cgColor
            ]
            fillGradientLayer.colors = [
                accent.withAlphaComponent(0.84).cgColor,
                accent.cgColor
            ]
            shimmerLayer.colors = [
                NSColor.white.withAlphaComponent(0.0).cgColor,
                NSColor.white.withAlphaComponent(shimmerAlpha).cgColor,
                NSColor.white.withAlphaComponent(0.0).cgColor
            ]
            CATransaction.commit()
        }
    }

    private var currentTargetFraction: Double {
        switch mode {
        case .idle, .indeterminate:
            return 0
        case .determinate(let value):
            return min(max(value, 0), 1)
        case .completing:
            return 1
        }
    }

    private func syncLoopAnimations(forceRestartGeometry: Bool) {
        let reduceMotion = reduceMotionProvider()
        guard animationsActive, !reduceMotion, bounds.width > 1 else {
            cometLayer.removeAnimation(forKey: "indeterminateSweep")
            shimmerLayer.removeAnimation(forKey: "fillShimmer")
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            shimmerLayer.opacity = 0
            if mode == .indeterminate {
                cometLayer.opacity = 0
                staticIndeterminateLayer.opacity = 1
            }
            CATransaction.commit()
            return
        }

        switch mode {
        case .idle:
            cometLayer.removeAnimation(forKey: "indeterminateSweep")
            shimmerLayer.removeAnimation(forKey: "fillShimmer")
            shimmerLayer.opacity = 0

        case .indeterminate:
            shimmerLayer.removeAnimation(forKey: "fillShimmer")
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            shimmerLayer.opacity = 0
            staticIndeterminateLayer.opacity = 0
            cometLayer.opacity = 1
            CATransaction.commit()

            if forceRestartGeometry || cometLayer.animation(forKey: "indeterminateSweep") == nil {
                let cometWidth = max(44, bounds.width * 0.36)
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                cometLayer.bounds = CGRect(x: 0, y: 0, width: cometWidth, height: bounds.height)
                cometLayer.position = CGPoint(x: -cometWidth / 2, y: bounds.midY)
                CATransaction.commit()

                let sweep = CABasicAnimation(keyPath: "position.x")
                sweep.fromValue = -cometWidth / 2
                sweep.toValue = bounds.width + cometWidth / 2
                sweep.duration = 1.35
                sweep.repeatCount = .infinity
                sweep.timingFunction = MarginMotion.morph.mediaTiming
                cometLayer.removeAnimation(forKey: "indeterminateSweep")
                cometLayer.add(sweep, forKey: "indeterminateSweep")
            }

        case .determinate, .completing:
            cometLayer.removeAnimation(forKey: "indeterminateSweep")
            let showShimmer = currentTargetFraction > 0.02
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            cometLayer.opacity = 0
            staticIndeterminateLayer.opacity = 0
            shimmerLayer.opacity = showShimmer ? 1 : 0
            CATransaction.commit()

            guard showShimmer else {
                shimmerLayer.removeAnimation(forKey: "fillShimmer")
                return
            }

            if forceRestartGeometry || shimmerLayer.animation(forKey: "fillShimmer") == nil {
                let sheenWidth = max(48, bounds.width * 0.28)
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                shimmerLayer.bounds = CGRect(x: 0, y: 0, width: sheenWidth, height: bounds.height)
                shimmerLayer.position = CGPoint(x: -sheenWidth / 2, y: bounds.midY)
                CATransaction.commit()

                let sweep = CABasicAnimation(keyPath: "position.x")
                sweep.fromValue = -sheenWidth / 2
                sweep.toValue = bounds.width + sheenWidth / 2
                sweep.duration = mode == .completing ? 1.9 : 1.55
                sweep.repeatCount = .infinity
                sweep.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                shimmerLayer.removeAnimation(forKey: "fillShimmer")
                shimmerLayer.add(sweep, forKey: "fillShimmer")
            }
        }
    }
}

// MARK: - Settings Sidebar Mini Indicator

/// Compact 14x14 live status indicator mounted on the About tab in the Settings
/// sidebar: accent dot when an update is ready, miniature animated progress ring
/// while checking/downloading/verifying.
final class UpdateSidebarIndicatorView: AppearanceObservingView {

    private static let size: CGFloat = 14
    private static let lineWidth: CGFloat = 2

    private let reduceMotionProvider: () -> Bool
    private let dotHaloLayer = CAShapeLayer()
    private let dotLayer = CAShapeLayer()
    private let trackLayer = CAShapeLayer()
    private let orbitContainerLayer = CALayer()
    private let orbitArcLayer = CAShapeLayer()
    private let progressLayer = CAShapeLayer()

    private var state: UpdatePresentationState = .idle
    private var previousProgress: Double?
    private var accessibilityObserver: NSObjectProtocol?

    override var isFlipped: Bool { true }

    init(reduceMotionProvider: @escaping () -> Bool = { MarginMotion.reduceMotionEnabled }) {
        self.reduceMotionProvider = reduceMotionProvider
        super.init(frame: .zero)

        wantsLayer = true
        size(equalTo: Self.size)
        isHidden = true
        setAccessibilityElement(false)
        setAccessibilityIdentifier("settings.about.updateIndicator")

        let null = NSNull()
        dotHaloLayer.actions = ["fillColor": null, "opacity": null]
        dotHaloLayer.opacity = 0
        layer?.addSublayer(dotHaloLayer)

        dotLayer.actions = ["fillColor": null, "opacity": null]
        dotLayer.opacity = 0
        layer?.addSublayer(dotLayer)

        trackLayer.actions = ["strokeColor": null, "opacity": null]
        trackLayer.fillColor = nil
        trackLayer.lineWidth = Self.lineWidth
        trackLayer.opacity = 0
        layer?.addSublayer(trackLayer)

        orbitContainerLayer.actions = ["bounds": null, "position": null, "opacity": null]
        orbitContainerLayer.opacity = 0
        orbitArcLayer.actions = ["strokeColor": null, "opacity": null]
        orbitArcLayer.fillColor = nil
        orbitArcLayer.lineWidth = Self.lineWidth
        orbitArcLayer.lineCap = .round
        orbitArcLayer.strokeStart = 0
        orbitArcLayer.strokeEnd = 0.34
        orbitContainerLayer.addSublayer(orbitArcLayer)
        layer?.addSublayer(orbitContainerLayer)

        progressLayer.actions = ["strokeColor": null, "strokeEnd": null, "opacity": null]
        progressLayer.fillColor = nil
        progressLayer.lineWidth = Self.lineWidth
        progressLayer.lineCap = .round
        progressLayer.strokeStart = 0
        progressLayer.strokeEnd = 0
        progressLayer.opacity = 0
        layer?.addSublayer(progressLayer)

        accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.syncOrbitAnimation()
        }

        onAppearanceChanged = { [weak self] in
            self?.refreshAppearance()
        }
        refreshAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let accessibilityObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(accessibilityObserver)
        }
    }

    override func layout() {
        super.layout()
        guard !bounds.isEmpty else { return }

        let dotRect = CGRect(x: bounds.midX - 3, y: bounds.midY - 3, width: 6, height: 6)
        let haloRect = CGRect(x: bounds.midX - 5.5, y: bounds.midY - 5.5, width: 11, height: 11)
        let inset = bounds.insetBy(dx: Self.lineWidth / 2 + 0.5, dy: Self.lineWidth / 2 + 0.5)
        let radius = max(1, min(inset.width, inset.height) / 2)
        let ringPath = CGMutablePath()
        ringPath.addArc(
            center: CGPoint(x: inset.midX, y: inset.midY),
            radius: radius,
            startAngle: -.pi / 2,
            endAngle: .pi * 1.5,
            clockwise: false
        )

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dotHaloLayer.frame = bounds
        dotHaloLayer.path = CGPath(ellipseIn: haloRect, transform: nil)
        dotLayer.frame = bounds
        dotLayer.path = CGPath(ellipseIn: dotRect, transform: nil)
        trackLayer.frame = bounds
        trackLayer.path = ringPath
        progressLayer.frame = bounds
        progressLayer.path = ringPath
        orbitContainerLayer.bounds = bounds
        orbitContainerLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        orbitArcLayer.frame = bounds
        orbitArcLayer.path = ringPath
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        syncOrbitAnimation()
    }

    override func viewDidHide() {
        super.viewDidHide()
        orbitContainerLayer.removeAnimation(forKey: "orbitRotation")
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        syncOrbitAnimation()
    }

    var hasActiveLoopAnimation: Bool {
        orbitContainerLayer.animation(forKey: "orbitRotation") != nil
    }

    func update(state: UpdatePresentationState, animated: Bool = true) {
        self.state = state
        isHidden = !state.isVisible

        let canAnimate = animated && canAnimateLocally

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        switch state {
        case .idle:
            previousProgress = nil
            dotHaloLayer.opacity = 0
            dotLayer.opacity = 0
            trackLayer.opacity = 0
            orbitContainerLayer.opacity = 0
            progressLayer.opacity = 0
            progressLayer.strokeEnd = 0
            progressLayer.removeAnimation(forKey: "strokeEnd")

        case .available:
            previousProgress = nil
            dotHaloLayer.opacity = 1
            dotLayer.opacity = 1
            trackLayer.opacity = 0
            orbitContainerLayer.opacity = 0
            progressLayer.opacity = 0
            progressLayer.removeAnimation(forKey: "strokeEnd")

        case .checking:
            previousProgress = nil
            dotHaloLayer.opacity = 0
            dotLayer.opacity = 0
            trackLayer.opacity = 1
            orbitContainerLayer.opacity = 1
            progressLayer.opacity = 0
            progressLayer.removeAnimation(forKey: "strokeEnd")

        case .downloading(_, let progress):
            dotHaloLayer.opacity = 0
            dotLayer.opacity = 0
            trackLayer.opacity = 1
            if let fraction = progress.fractionCompleted {
                let clamped = min(max(fraction, 0), 1)
                let shouldAnimate = canAnimate && previousProgress != nil && previousProgress != clamped
                let fromValue = progressLayer.presentation()?.strokeEnd ?? progressLayer.strokeEnd
                previousProgress = clamped
                orbitContainerLayer.opacity = 0
                progressLayer.opacity = clamped > 0 ? 1 : 0
                progressLayer.strokeEnd = CGFloat(clamped)
                if shouldAnimate {
                    let anim = CABasicAnimation(keyPath: "strokeEnd")
                    anim.fromValue = fromValue
                    anim.toValue = CGFloat(clamped)
                    anim.duration = MarginMotion.progress.duration
                    anim.timingFunction = MarginMotion.progress.mediaTiming
                    progressLayer.add(anim, forKey: "strokeEnd")
                } else {
                    progressLayer.removeAnimation(forKey: "strokeEnd")
                }
            } else {
                previousProgress = nil
                orbitContainerLayer.opacity = 1
                progressLayer.opacity = 0
                progressLayer.removeAnimation(forKey: "strokeEnd")
            }
        }
        CATransaction.commit()

        refreshAppearance()
        syncOrbitAnimation()
    }

    func refreshAppearance() {
        let isDark = MarginTheme.isDark(effectiveAppearance)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let accent: NSColor
            if case .downloading(_, let progress) = state,
               progress.phase == .verifying || progress.phase == .installing {
                accent = MarginTheme.pomodoroGreen
            } else {
                accent = resolvedAccentColor(isDark: isDark)
            }

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            dotHaloLayer.fillColor = accent.withAlphaComponent(isDark ? 0.24 : 0.18).cgColor
            dotLayer.fillColor = accent.cgColor
            trackLayer.strokeColor = accent.withAlphaComponent(0.24).cgColor
            orbitArcLayer.strokeColor = accent.cgColor
            progressLayer.strokeColor = accent.cgColor
            CATransaction.commit()
        }
    }

    private var canAnimateLocally: Bool {
        guard let window, window.isVisible, window.alphaValue > 0.01 else { return false }
        return !isHiddenOrHasHiddenAncestor && !reduceMotionProvider()
    }

    private func syncOrbitAnimation() {
        let needsOrbit: Bool
        switch state {
        case .checking:
            needsOrbit = true
        case .downloading(_, let progress):
            needsOrbit = progress.fractionCompleted == nil
        case .idle, .available:
            needsOrbit = false
        }

        if needsOrbit, canAnimateLocally {
            if orbitContainerLayer.animation(forKey: "orbitRotation") == nil {
                let spin = CABasicAnimation(keyPath: "transform.rotation.z")
                spin.fromValue = 0
                spin.toValue = CGFloat.pi * 2
                spin.duration = 1.15
                spin.repeatCount = .infinity
                spin.timingFunction = CAMediaTimingFunction(name: .linear)
                orbitContainerLayer.add(spin, forKey: "orbitRotation")
            }
        } else {
            orbitContainerLayer.removeAnimation(forKey: "orbitRotation")
        }
    }
}

// MARK: - Accent Resolution

private func resolvedAccentColor(isDark: Bool) -> NSColor {
    let base = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? NSColor.controlAccentColor
    if isDark {
        return base.blended(withFraction: 0.14, of: .white) ?? base
    }
    return base
}
