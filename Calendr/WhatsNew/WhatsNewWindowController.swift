//
//  WhatsNewWindowController.swift
//  Calendr
//
//  Standalone non-modal window controller for Margin's native What's New
//  experience, synced with the user's Workspace appearance (Liquid Glass,
//  Translucent, or Solid) and dark/light mode.
//  Public macOS APIs only.
//

import AppKit
import RxSwift

final class WhatsNewWindowController: NSWindowController, NSWindowDelegate {

    let contentVC: WhatsNewViewController

    var onAction: ((WhatsNewAction) -> Void)?

    private let unifiedBackgroundView = NSVisualEffectView()
    private var unifiedLiquidGlassView: NSView?
    private let unifiedTintView = NSView()
    private var workspaceAppearance: WorkspaceAppearance = .glass
    private var workspaceGlassBlur: Int = 80
    private var workspaceGlassOpacity: Int = 35
    private var localKeyMonitor: Any?
    private let disposeBag = DisposeBag()

    init(
        releases: [WhatsNewRelease],
        initialVersion: String,
        appearanceSettings: AppearanceSettings
    ) {
        self.contentVC = WhatsNewViewController(releases: releases, initialVersion: initialVersion)

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: WhatsNewViewController.preferredSize),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = Strings.WhatsNew.windowTitle
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace]

        let rootContainer = AppearanceObservingView(frame: NSRect(origin: .zero, size: WhatsNewViewController.preferredSize))
        rootContainer.autoresizingMask = [.width, .height]

        let rootVC = NSViewController()
        rootVC.view = rootContainer
        rootVC.addChild(contentVC)
        contentVC.view.translatesAutoresizingMaskIntoConstraints = false
        rootContainer.addSubview(contentVC.view)
        NSLayoutConstraint.activate([
            contentVC.view.leadingAnchor.constraint(equalTo: rootContainer.leadingAnchor),
            contentVC.view.trailingAnchor.constraint(equalTo: rootContainer.trailingAnchor),
            contentVC.view.topAnchor.constraint(equalTo: rootContainer.topAnchor),
            contentVC.view.bottomAnchor.constraint(equalTo: rootContainer.bottomAnchor)
        ])

        window.contentViewController = rootVC
        window.setContentSize(WhatsNewViewController.preferredSize)
        window.center()

        super.init(window: window)
        window.delegate = self

        rootContainer.onAppearanceChanged = { [weak self] in
            self?.applyBackground()
        }

        installBackground(in: rootContainer, appearanceSettings: appearanceSettings)
        wireCallbacks()
        installKeyMonitor()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
        }
    }

    func showOrFocus(releases: [WhatsNewRelease], selectVersion: String?) {
        contentVC.update(releases: releases, selectVersion: selectVersion)
        guard let window else { return }
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        window.center()
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func wireCallbacks() {
        contentVC.onContinue = { [weak self] in
            self?.window?.performClose(nil)
        }
        contentVC.onAction = { [weak self] action in
            self?.onAction?(action)
        }
    }

    private func installBackground(in rootContainer: NSView, appearanceSettings: AppearanceSettings) {
        unifiedBackgroundView.blendingMode = .behindWindow
        unifiedBackgroundView.state = .active
        unifiedBackgroundView.autoresizingMask = [.width, .height]
        unifiedBackgroundView.frame = rootContainer.bounds
        rootContainer.addSubview(unifiedBackgroundView, positioned: .below, relativeTo: contentVC.view)

        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: rootContainer.bounds)
            glass.style = .clear
            glass.cornerRadius = 0
            glass.tintColor = nil
            glass.autoresizingMask = [.width, .height]
            glass.isHidden = true
            rootContainer.addSubview(glass, positioned: .above, relativeTo: unifiedBackgroundView)
            unifiedLiquidGlassView = glass
        }
        #endif

        unifiedTintView.wantsLayer = true
        unifiedTintView.autoresizingMask = [.width, .height]
        unifiedTintView.frame = rootContainer.bounds
        let anchor = unifiedLiquidGlassView ?? unifiedBackgroundView
        rootContainer.addSubview(unifiedTintView, positioned: .above, relativeTo: anchor)

        appearanceSettings.workspaceAppearance
            .distinctUntilChanged()
            .observe(on: MainScheduler.instance)
            .subscribe(onNext: { [weak self] mode in
                self?.workspaceAppearance = mode
                self?.applyBackground()
            })
            .disposed(by: disposeBag)

        appearanceSettings.workspaceGlassBlur
            .distinctUntilChanged()
            .observe(on: MainScheduler.instance)
            .subscribe(onNext: { [weak self] blur in
                self?.workspaceGlassBlur = blur
                self?.applyBackground()
            })
            .disposed(by: disposeBag)

        appearanceSettings.workspaceGlassOpacity
            .distinctUntilChanged()
            .observe(on: MainScheduler.instance)
            .subscribe(onNext: { [weak self] opacity in
                self?.workspaceGlassOpacity = opacity
                self?.applyBackground()
            })
            .disposed(by: disposeBag)

        applyBackground()
    }

    private func applyBackground() {
        guard let window else { return }
        let isDark = MarginTheme.isDark(window.effectiveAppearance)
        let blurAlpha = MarginTheme.glassBlurAlpha(workspaceGlassBlur)
        let opacity = workspaceGlassOpacity

        let tint: NSColor
        switch workspaceAppearance {
        case .liquidGlass:
            #if compiler(>=6.2)
            if #available(macOS 26.0, *), let glass = unifiedLiquidGlassView as? NSGlassEffectView {
                glass.isHidden = false
                glass.style = .clear
                // Keep a readable glaze in Liquid Glass mode for crisp marketing typography.
                glass.tintColor = MarginTheme.workspaceLiquidGlassTint(isDark: isDark, opacity: max(opacity, 45))
                unifiedBackgroundView.isHidden = true
                unifiedBackgroundView.alphaValue = 0
                tint = .clear
            } else {
                unifiedLiquidGlassView?.isHidden = true
                unifiedBackgroundView.isHidden = false
                unifiedBackgroundView.alphaValue = 0.90
                unifiedBackgroundView.material = .underWindowBackground
                tint = MarginTheme.workspaceLiquidGlassTint(isDark: isDark, opacity: max(opacity, 45)) ?? .clear
            }
            #else
            unifiedLiquidGlassView?.isHidden = true
            unifiedBackgroundView.isHidden = false
            unifiedBackgroundView.alphaValue = 0.90
            unifiedBackgroundView.material = .underWindowBackground
            tint = MarginTheme.workspaceLiquidGlassTint(isDark: isDark, opacity: max(opacity, 45)) ?? .clear
            #endif

        case .glass:
            unifiedLiquidGlassView?.isHidden = true
            unifiedBackgroundView.isHidden = blurAlpha <= 0 || opacity >= 100
            unifiedBackgroundView.alphaValue = max(0.75, blurAlpha)
            unifiedBackgroundView.material = MarginTheme.workspaceMaterial(isDark: isDark)
            tint = MarginTheme.canvasGlassTint(isDark: isDark, opacity: max(opacity, 60))

        case .opaque:
            unifiedLiquidGlassView?.isHidden = true
            unifiedBackgroundView.isHidden = true
            unifiedBackgroundView.alphaValue = 0
            tint = MarginTheme.canvasBackground(isDark: isDark)
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        unifiedTintView.layer?.backgroundColor = tint.cgColor
        CATransaction.commit()
    }

    private func installKeyMonitor() {
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let window, event.window === window else { return event }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let chars = event.charactersIgnoringModifiers?.lowercased()

            if (flags == .command && chars == "w") || (flags.isEmpty && event.keyCode == 53) { // ⌘W or Escape
                window.performClose(nil)
                return nil
            }
            return event
        }
    }
}
