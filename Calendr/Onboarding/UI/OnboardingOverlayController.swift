//
//  OnboardingOverlayController.swift
//  Calendr
//
//  Concrete `OnboardingOverlaying` implementation. Owns:
//   - one click-through overlay panel per screen (dim + cut-out + ring/glow), and
//   - one interactive coach-mark panel on the active screen.
//  Tracks the highlighted window weakly on a 1/60s tick only while a highlight exists,
//  compares against the last rendered frame and only writes on change.
//

import AppKit
import QuartzCore

@MainActor
final class OnboardingOverlayController: NSObject, OnboardingOverlaying {

    // MARK: - State

    private var overlayPanels: [OnboardingOverlayPanel] = []
    private var overlayViews: [OnboardingOverlayView] = []
    private let coachPanel = OnboardingCoachMarkPanel()
    private let coachView = OnboardingCoachMarkView(frame: NSRect(x: 0, y: 0, width: OnboardingOverlayGeometry.cardSize.width + OnboardingCoachMarkView.pointerLength, height: OnboardingOverlayGeometry.cardSize.height + OnboardingCoachMarkView.pointerLength))

    private weak var highlightedWindow: NSWindow?
    /// Rect in the highlighted window's base coordinates (bottom-left origin).
    private var rectInWindow: NSRect = .zero
    private var hasHighlight = false

    private var currentStep: OnboardingStep?
    private var currentProgress: (Int, Int) = (1, 1)
    private var currentScreenIndex: Int = 0

    private var actionHandler: ((OnboardingUserAction) -> Void)?

    private var isPresented = false
    private var tickTimer: Timer?
    private var lastLayoutSignature: LayoutSignature?

    /// App-modal dialogs (NSAlert, panels) live below the overlay level, so the
    /// overlay steps out of their way while one is on screen.
    private var systemDialogTimer: Timer?
    private var isHiddenForSystemDialog = false
    /// Real AppKit check, replaceable in tests.
    private var isSystemDialogOnScreen: () -> Bool = {
        if NSApp.modalWindow != nil { return true }
        return NSApp.windows.contains { $0.isVisible && $0.isSheet }
    }

    private var reduceMotion: Bool = OnboardingOverlayStyle.systemReduceMotion
    private var appearanceObservers: [NSObjectProtocol] = []

    // MARK: - Types

    private struct LayoutSignature: Equatable {
        let windowFrame: NSRect
        let rectInWindow: NSRect
        let screenFrame: NSRect
        let visibleFrame: NSRect
        let isDark: Bool
        let hasHighlight: Bool
    }

    // MARK: - Init / deinit

    override init() {
        super.init()
        coachView.onAction = { [weak self] action in
            self?.actionHandler?(action)
        }
        coachPanel.contentView = coachView
        let nc = NotificationCenter.default
        appearanceObservers.append(nc.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.reduceMotion = OnboardingOverlayStyle.systemReduceMotion
            }
        })
        appearanceObservers.append(nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.rebuildOverlayPanels()
                self?.lastLayoutSignature = nil
                self?.refreshNow(animated: false)
            }
        })
        appearanceObservers.append(nc.addObserver(forName: NSWindow.willBeginSheetNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncWithSystemDialog() }
        })
        appearanceObservers.append(nc.addObserver(forName: NSWindow.didEndSheetNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncWithSystemDialog() }
        })
    }

    deinit {
        MainActor.assumeIsolated {
            tickTimer?.invalidate()
            tickTimer = nil
            systemDialogTimer?.invalidate()
            systemDialogTimer = nil
            appearanceObservers.forEach { NotificationCenter.default.removeObserver($0) }
            overlayPanels.forEach { $0.orderOut(nil) }
            coachPanel.orderOut(nil)
        }
    }

    // MARK: - Coordinator-facing additions (beyond the contract protocol)

    /// Coordinator wires the card buttons through this closure. Not part of `OnboardingOverlaying`.
    func setActionHandler(_ handler: @escaping (OnboardingUserAction) -> Void) {
        actionHandler = handler
    }

    // MARK: - OnboardingOverlaying

    func present(highlight: OnboardingHighlight?, step: OnboardingStep, progress: (Int, Int), on screen: NSScreen) {
        currentStep = step
        currentProgress = progress
        apply(highlight: highlight)
        isPresented = true

        let targetScreen = screenForHighlight(highlight) ?? screen
        let screens = NSScreen.screens
        if let idx = screens.firstIndex(where: { $0 == targetScreen }) {
            currentScreenIndex = idx
        } else {
            currentScreenIndex = OnboardingOverlayGeometry.screenIndex(forWindowFrame: targetScreen.frame, in: screens)
        }

        ensureOverlayPanels()
        updateCoachContent(step: step, progress: progress)
        lastLayoutSignature = nil
        startSystemDialogMonitoring()
        syncWithSystemDialog()
        refreshNow(animated: !reduceMotion)
        startTracking()
    }

    func dismiss() {
        isPresented = false
        stopTracking()
        stopSystemDialogMonitoring()
        isHiddenForSystemDialog = false
        currentStep = nil
        hasHighlight = false
        highlightedWindow = nil
        lastLayoutSignature = nil
        overlayPanels.forEach { panel in
            panel.orderOut(nil)
        }
        coachPanel.orderOut(nil)
    }

    func updateHighlight(_ highlight: OnboardingHighlight?) {
        apply(highlight: highlight)
        guard isPresented else { return }
        if let highlight, highlightedWindow !== highlight.window,
           let around = screenForHighlight(highlight),
           let idx = NSScreen.screens.firstIndex(where: { $0 == around }) {
            currentScreenIndex = idx
        }
        lastLayoutSignature = nil
        refreshNow(animated: !reduceMotion)
    }

    // MARK: - Highlight state

    private func apply(highlight: OnboardingHighlight?) {
        guard let highlight = highlight,
              let sanitized = OnboardingOverlayGeometry.sanitizedRect(highlight.rectInWindow) else {
            hasHighlight = false
            highlightedWindow = nil
            rectInWindow = .zero
            return
        }
        hasHighlight = true
        highlightedWindow = highlight.window
        rectInWindow = sanitized
    }

    private func screenForHighlight(_ highlight: OnboardingHighlight?) -> NSScreen? {
        guard let window = highlight?.window else { return nil }
        let screens = NSScreen.screens
        let idx = OnboardingOverlayGeometry.screenIndex(forWindowFrame: window.frame, in: screens)
        return screens.indices.contains(idx) ? screens[idx] : nil
    }

    // MARK: - Panel management

    private func ensureOverlayPanels() {
        let screens = NSScreen.screens
        if overlayPanels.count != screens.count {
            rebuildOverlayPanels()
        }
    }

    private func rebuildOverlayPanels() {
        overlayPanels.forEach { $0.orderOut(nil) }
        overlayPanels.removeAll()
        overlayViews.removeAll()
        let screens = NSScreen.screens
        for screen in screens {
            let panel = OnboardingOverlayPanel(frame: screen.frame)
            let view = OnboardingOverlayView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.autoresizingMask = [.width, .height]
            panel.contentView = view
            overlayPanels.append(panel)
            overlayViews.append(view)
        }
    }

    private func updateCoachContent(step: OnboardingStep, progress: (Int, Int)) {
        let title = OnboardingL10n.string(step.titleKey)
        let message = OnboardingL10n.string(step.messageKey)
        // The real action is the primary path, but the card always offers a way
        // forward so a step can never trap the user when its event cannot happen.
        let showsNext = true
        let showsBack = progress.0 > 1
        coachView.configure(
            stepIndex: progress.0,
            stepCount: progress.1,
            title: title,
            message: message,
            showsBack: showsBack,
            showsNext: showsNext
        )
    }

    // MARK: - Tracking tick

    private func startTracking() {
        guard tickTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshNow(animated: false)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    private func stopTracking() {
        // Only run the tick while a highlight is active.
        if !isPresented || !hasHighlight {
            tickTimer?.invalidate()
            tickTimer = nil
        }
    }

    // MARK: - System dialogs

    /// Polls the app-modal / sheet state while presented. Timers added to `.common`
    /// keep firing inside AppKit's modal run loop, unlike the 1/60s target tracker
    /// which stops once the layout settles.
    private func startSystemDialogMonitoring() {
        guard systemDialogTimer == nil else { return }
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncWithSystemDialog() }
        }
        RunLoop.main.add(timer, forMode: .common)
        systemDialogTimer = timer
    }

    private func stopSystemDialogMonitoring() {
        systemDialogTimer?.invalidate()
        systemDialogTimer = nil
    }

    /// Hides the dim and coach card behind a system dialog; shows them again
    /// when the dialog goes away. No-op until the dialog state actually changes.
    private func syncWithSystemDialog() {
        applySystemDialogPresent(isSystemDialogOnScreen())
    }

    private func applySystemDialogPresent(_ present: Bool) {
        guard isPresented, present != isHiddenForSystemDialog else { return }
        isHiddenForSystemDialog = present
        if present {
            // Never cover a modal NSAlert/sheet that sits below `overlayLevel`.
            overlayPanels.forEach { $0.orderOut(nil) }
            coachPanel.orderOut(nil)
        } else {
            lastLayoutSignature = nil
            refreshNow(animated: false)
        }
    }

    // MARK: - Layout

    /// Recomputes the layout; writes to windows/layers only when the signature changed
    /// (or `force` is true, e.g. on present/update).
    private func refreshNow(animated: Bool) {
        guard isPresented, !isHiddenForSystemDialog else { return }
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }
        ensureOverlayPanels()
        guard overlayPanels.count == screens.count else { return }

        let window = highlightedWindow
        let windowFrame = window?.frame ?? .zero
        let appearance = window?.effectiveAppearance ?? NSApp.effectiveAppearance
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        // Follow the target window when it moves to another screen.
        if hasHighlight, let window {
            let movedIdx = OnboardingOverlayGeometry.screenIndex(forWindowFrame: window.frame, in: screens)
            if movedIdx != currentScreenIndex {
                currentScreenIndex = movedIdx
                lastLayoutSignature = nil
            }
        }
        let activeScreen = screens[min(max(0, currentScreenIndex), screens.count - 1)]

        let signature = LayoutSignature(
            windowFrame: windowFrame,
            rectInWindow: rectInWindow,
            screenFrame: activeScreen.frame,
            visibleFrame: activeScreen.visibleFrame,
            isDark: isDark,
            hasHighlight: hasHighlight
        )
        if let last = lastLayoutSignature, last == signature {
            stopTracking()
            return
        }
        lastLayoutSignature = signature

        // 1. Cut-out in overlay-local coordinates on the active screen.
        var cutOutLocal: NSRect?
        if hasHighlight, window != nil {
            cutOutLocal = OnboardingOverlayGeometry.cutOutRect(
                rectInWindow: rectInWindow,
                windowFrame: windowFrame,
                overlayFrame: activeScreen.frame
            )
        }

        // 2. Per-screen overlay panels.
        for (idx, panel) in overlayPanels.enumerated() {
            let screenFrame = screens[idx].frame
            if panel.frame != screenFrame {
                panel.setFrame(screenFrame, display: true)
            }
            let view = overlayViews[idx]
            view.applyAppearance(appearance: appearance)
            let cutForScreen: NSRect? = (idx == min(max(0, currentScreenIndex), screens.count - 1)) ? cutOutLocal : nil
            if animated {
                view.setCutOut(cutForScreen, reduceMotion: reduceMotion)
            } else {
                view.cutOutRect = cutForScreen
            }
            if isPresented && !panel.isVisible {
                panel.orderFrontRegardless()
                view.setVisible(true, reduceMotion: reduceMotion || !animated)
            }
            view.setVisible(true, reduceMotion: true)
        }

        // 3. Coach mark placement on the active screen.
        let cutOutScreen: NSRect? = {
            guard let local = cutOutLocal else { return nil }
            return NSRect(
                x: local.minX + activeScreen.frame.minX,
                y: local.minY + activeScreen.frame.minY,
                width: local.width,
                height: local.height
            )
        }()
        let cardSize = OnboardingOverlayGeometry.cardSize
        let pointer = OnboardingCoachMarkView.pointerLength
        // Leave room for the pointer nib when clustering the card against the visible frame.
        let paddedVisible = activeScreen.visibleFrame
        let origin = OnboardingOverlayGeometry.cardOrigin(
            cutOut: cutOutScreen,
            visibleFrame: paddedVisible,
            cardSize: cardSize
        )
        let side = OnboardingOverlayGeometry.cardSide(cutOut: cutOutScreen, cardOrigin: origin, cardSize: cardSize)
        let pointerSide = OnboardingCoachMarkView.pointerSide(for: side)

        // The card view is the card rect expanded only on the pointer side, where the nib is drawn.
        var viewFrame = NSRect(origin: origin, size: cardSize)
        switch pointerSide {
        case .top: viewFrame.size.height += pointer
        case .bottom: viewFrame.origin.y -= pointer; viewFrame.size.height += pointer
        case .left: viewFrame.origin.x -= pointer; viewFrame.size.width += pointer
        case .right: viewFrame.size.width += pointer
        case .none: break
        }
        // Keep the expanded view inside the visible frame.
        if viewFrame.maxX > activeScreen.visibleFrame.maxX { viewFrame.origin.x -= viewFrame.maxX - activeScreen.visibleFrame.maxX }
        if viewFrame.minX < activeScreen.visibleFrame.minX { viewFrame.origin.x = activeScreen.visibleFrame.minX }
        if viewFrame.maxY > activeScreen.visibleFrame.maxY { viewFrame.origin.y -= viewFrame.maxY - activeScreen.visibleFrame.maxY }
        if viewFrame.minY < activeScreen.visibleFrame.minY { viewFrame.origin.y = activeScreen.visibleFrame.minY }

        coachView.setPointerSide(pointerSide)
        if coachPanel.frame != viewFrame {
            coachPanel.setFrame(viewFrame, display: true)
        }
        if coachView.frame != NSRect(origin: .zero, size: viewFrame.size) {
            coachView.frame = NSRect(origin: .zero, size: viewFrame.size)
        }
        coachView.needsDisplay = true

        if !coachPanel.isVisible && isPresented {
            // Non-activating show; never steals focus.
            coachPanel.orderFrontRegardless()
        } else if coachPanel.isVisible && animated && !reduceMotion {
            coachPanel.alphaValue = 0
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = OnboardingOverlayStyle.fadeDuration(reduceMotion: false)
                coachPanel.animator().alphaValue = 1
            }
        } else {
            coachPanel.alphaValue = 1
        }
        stopTracking()
    }
}

// MARK: - Test hooks

@MainActor
extension OnboardingOverlayController {
    var debug_isPresented: Bool { isPresented }
    var debug_isTracking: Bool { tickTimer != nil }
    var debug_cutOutRect: NSRect? { highlightedWindow == nil ? nil : rectInWindow }
    var debug_highlightedWindow: NSWindow? { highlightedWindow }
    var debug_coachFrame: NSRect { coachPanel.frame }
    var debug_coachPanel: NSPanel { coachPanel }
    var debug_overlayPanels: [NSPanel] { overlayPanels }
    var debug_overlayViews: [OnboardingOverlayView] { overlayViews }
    var debug_coachView: OnboardingCoachMarkView { coachView }
    var debug_currentScreenIndex: Int { currentScreenIndex }
    var debug_isHiddenForSystemDialog: Bool { isHiddenForSystemDialog }
    func debug_refresh(animated: Bool) { refreshNow(animated: animated) }
    func debug_setSystemDialogProbe(_ probe: @escaping () -> Bool) { isSystemDialogOnScreen = probe }
    func debug_syncWithSystemDialog() { syncWithSystemDialog() }
    func debug_updateCoachContent(step: OnboardingStep, progress: (Int, Int)) { updateCoachContent(step: step, progress: progress) }
    func debug_invoke(_ action: OnboardingUserAction) {
        switch action {
        case .skip: coachView.performClick(on: "onboarding.action.skip")
        case .back: coachView.performClick(on: "onboarding.action.back")
        case .next: coachView.performClick(on: "onboarding.action.next")
        }
    }
}

/// Nonactivating panel hosting the interactive coach mark. Can take clicks/keyboard
/// for its buttons but never activates the app or becomes main.
final class OnboardingCoachMarkPanel: NSPanel {

    override var canBecomeMain: Bool { false }
    override var canBecomeKey: Bool { true }

    init() {
        super.init(
            contentRect: NSRect(origin: .zero, size: OnboardingOverlayGeometry.cardSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = OnboardingOverlayPanel.overlayLevel
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        ignoresMouseEvents = false
        isMovable = false
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        acceptsMouseMovedEvents = false
        // Take clicks/key without ever activating the app or stealing the target control's focus.
        becomesKeyOnlyIfNeeded = true
    }
}
