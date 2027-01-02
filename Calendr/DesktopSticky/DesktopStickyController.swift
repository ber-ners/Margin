//
//  DesktopStickyController.swift
//  Calendr
//
//  Manages the lifecycle, multi-screen position clamping, settings persistence,
//  and live data binding of Margin's native Desktop Sticky widget.
//  Public macOS APIs only.
//

import AppKit
import RxSwift

final class DesktopStickyController: NSObject {

    var onOpenWorkspace: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onOpenRetroactiveLog: (() -> Void)?

    private let viewModel: DesktopStickyViewModel
    private let settingsViewModel: SettingsViewModel
    private let localStorage: LocalStorageProvider
    private let notificationCenter: NotificationCenter
    private let disposeBag = DisposeBag()

    private var panel: DesktopStickyPanel?
    private var contentView: DesktopStickyContentView?
    private let isPanelVisibleProvider: (NSWindow) -> Bool
    private var isPanelOccluded = false
    private var pendingSnapshot: DesktopStickySnapshot?

    var stickyPanelForTesting: DesktopStickyPanel? { panel }
    var stickyContentViewForTesting: DesktopStickyContentView? { contentView }
    var isOccludedForTesting: Bool { isPanelOccluded }
    var hasPendingSnapshotForTesting: Bool { pendingSnapshot != nil }

    init(
        dataProvider: WorkspaceDataProviding,
        focusStore: FocusStoring,
        pomodoroTimer: PomodoroTimer,
        dateProvider: DateProviding,
        settingsViewModel: SettingsViewModel,
        localStorage: LocalStorageProvider,
        notificationCenter: NotificationCenter = .default,
        scheduler: SchedulerType = MainScheduler.instance,
        isPanelVisibleProvider: @escaping (NSWindow) -> Bool = { $0.isVisible && $0.occlusionState.contains(.visible) }
    ) {
        self.settingsViewModel = settingsViewModel
        self.localStorage = localStorage
        self.notificationCenter = notificationCenter
        self.isPanelVisibleProvider = isPanelVisibleProvider
        self.viewModel = DesktopStickyViewModel(
            dataProvider: dataProvider,
            focusStore: focusStore,
            pomodoroTimer: pomodoroTimer,
            dateProvider: dateProvider,
            dailyGoalMinutes: settingsViewModel.desktopStickyDailyGoalMinutes,
            showLunar: settingsViewModel.edgeDockShowLunar,
            isEnabled: settingsViewModel.desktopStickyEnabled,
            scheduler: scheduler
        )
        super.init()
        bind()
    }

    deinit {
        stop()
    }

    func stop() {
        notificationCenter.removeObserver(self)
        panel?.orderOut(nil)
        panel = nil
        contentView = nil
        isPanelOccluded = false
        pendingSnapshot = nil
    }

    private func bind() {
        Observable.combineLatest(
            settingsViewModel.desktopStickyEnabled.distinctUntilChanged(),
            settingsViewModel.desktopStickyStyle.distinctUntilChanged(),
            settingsViewModel.desktopStickyLayerMode.distinctUntilChanged(),
            settingsViewModel.desktopStickySize.distinctUntilChanged(),
            settingsViewModel.desktopStickyLocked.distinctUntilChanged(),
            settingsViewModel.desktopStickyOpacity.distinctUntilChanged(),
            settingsViewModel.appearanceMode.distinctUntilChanged()
        )
        .observe(on: MainScheduler.instance)
        .subscribe(onNext: { [weak self] enabled, style, layerMode, size, locked, opacity, appearanceMode in
            self?.syncWindow(
                enabled: enabled,
                style: style,
                layerMode: layerMode,
                size: size,
                locked: locked,
                opacity: opacity,
                appearanceMode: appearanceMode
            )
        })
        .disposed(by: disposeBag)

        viewModel.snapshot
            .observe(on: MainScheduler.instance)
            .subscribe(onNext: { [weak self] snapshot in
                self?.handleSnapshot(snapshot)
            })
            .disposed(by: disposeBag)

        notificationCenter.addObserver(
            self,
            selector: #selector(handleScreensChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    private func syncWindow(
        enabled: Bool,
        style: DesktopStickyStyle,
        layerMode: DesktopStickyLayerMode,
        size: DesktopStickySize,
        locked: Bool,
        opacity: Int,
        appearanceMode: AppearanceMode
    ) {
        guard enabled else {
            panel?.orderOut(nil)
            isPanelOccluded = false
            pendingSnapshot = nil
            return
        }

        let stickyPanel = ensurePanel(size: size)
        stickyPanel.isPositionLocked = locked
        stickyPanel.applyLayerMode(layerMode)
        stickyPanel.hasShadow = (style != .liquidGlass)
        stickyPanel.appearance = appearanceMode.appearance

        contentView?.applySettings(
            style: style,
            size: size,
            layerMode: layerMode,
            locked: locked,
            opacityPercent: opacity
        )

        let targetSize = size.frameSize
        guard let screen = targetScreen(for: stickyPanel.frame.origin) else { return }
        let currentOrigin = loadSavedOrigin(for: targetSize, on: screen)
        // Preserve top-left anchor when toggling between card sizes and persist the adjusted origin.
        let adjustedOrigin: CGPoint
        if stickyPanel.isVisible && stickyPanel.frame.size != targetSize {
            let oldTop = stickyPanel.frame.maxY
            let proposed = CGPoint(x: stickyPanel.frame.minX, y: oldTop - targetSize.height)
            adjustedOrigin = DesktopStickyPlacement.clampedOrigin(proposed, size: targetSize, in: screen.visibleFrame)
            saveOrigin(adjustedOrigin)
        } else {
            adjustedOrigin = DesktopStickyPlacement.clampedOrigin(currentOrigin, size: targetSize, in: screen.visibleFrame)
        }
        stickyPanel.setFrame(NSRect(origin: adjustedOrigin, size: targetSize), display: true)

        if !stickyPanel.isVisible {
            stickyPanel.orderFrontRegardless()
        }
        if !isPanelOccluded, let pending = pendingSnapshot {
            pendingSnapshot = nil
            contentView?.apply(snapshot: pending)
        }
    }

    private func handleSnapshot(_ snapshot: DesktopStickySnapshot) {
        guard let panel, panel.isVisible, !isPanelOccluded else {
            pendingSnapshot = snapshot
            return
        }
        pendingSnapshot = nil
        contentView?.apply(snapshot: snapshot)
    }

    @objc private func handlePanelOcclusionStateChanged(_ notification: Notification) {
        guard let panel else { return }
        let occluded = !isPanelVisibleProvider(panel)
        guard isPanelOccluded != occluded else { return }
        isPanelOccluded = occluded
        if !occluded, let pending = pendingSnapshot {
            pendingSnapshot = nil
            contentView?.apply(snapshot: pending)
        }
    }

    private func ensurePanel(size: DesktopStickySize) -> DesktopStickyPanel {
        if let panel { return panel }
        let newPanel = DesktopStickyPanel(size: size.frameSize)
        let content = DesktopStickyContentView(frame: NSRect(origin: .zero, size: size.frameSize))
        content.onTogglePomodoro = { [weak self] in self?.viewModel.togglePomodoro() }
        content.onFinishOrSkipPomodoro = { [weak self] in self?.viewModel.finishOrSkipPomodoro() }
        content.onStartOrSkipBreak = { [weak self] in self?.viewModel.startOrSkipBreak() }
        content.onOpenRetroactiveLog = { [weak self] in self?.onOpenRetroactiveLog?() }
        content.onToggleTask = { [weak self] id, done in self?.viewModel.toggleTaskCompleted(id: id, isCompleted: done) }
        content.onToggleTimeBlock = { [weak self] id, done in self?.viewModel.toggleTimeBlockCompleted(id: id, isCompleted: done) }
        content.onToggleStyle = { [weak self] in
            guard let self else { return }
            let next: DesktopStickyStyle = self.localStorage.desktopStickyStyle == DesktopStickyStyle.liquidGlass.rawValue
                ? .frosted
                : .liquidGlass
            self.settingsViewModel.desktopStickyStyleObserver.onNext(next)
        }
        content.onSelectSize = { [weak self] size in
            self?.settingsViewModel.desktopStickySizeObserver.onNext(size)
        }
        content.onCycleSize = { [weak self] in
            guard let self else { return }
            let current = DesktopStickySize(rawValue: self.localStorage.desktopStickySize) ?? .medium
            self.settingsViewModel.desktopStickySizeObserver.onNext(current.nextSize)
        }
        content.onToggleLayerMode = { [weak self] in
            guard let self else { return }
            let next: DesktopStickyLayerMode = self.localStorage.desktopStickyLayerMode == DesktopStickyLayerMode.desktop.rawValue ? .floating : .desktop
            self.settingsViewModel.desktopStickyLayerModeObserver.onNext(next)
        }
        content.onToggleLock = { [weak self] in
            guard let self else { return }
            self.settingsViewModel.toggleDesktopStickyLocked.onNext(!self.localStorage.desktopStickyLocked)
        }
        content.onOpenWorkspace = { [weak self] in self?.onOpenWorkspace?() }
        content.onOpenSettings = { [weak self] in self?.onOpenSettings?() }
        content.onHideSticky = { [weak self] in
            self?.settingsViewModel.toggleDesktopStickyEnabled.onNext(false)
        }

        newPanel.onOriginCommitted = { [weak self] origin in
            self?.saveOrigin(origin)
        }
        newPanel.contentView = content
        notificationCenter.addObserver(
            self,
            selector: #selector(handlePanelOcclusionStateChanged(_:)),
            name: NSWindow.didChangeOcclusionStateNotification,
            object: newPanel
        )
        panel = newPanel
        contentView = content
        return newPanel
    }

    private func targetScreen(for origin: CGPoint) -> NSScreen? {
        if let match = NSScreen.screens.first(where: { $0.frame.contains(origin) }) {
            return match
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    private func loadSavedOrigin(for size: CGSize, on screen: NSScreen) -> CGPoint {
        if localStorage.object(forKey: Prefs.desktopStickyOriginX) != nil,
           localStorage.object(forKey: Prefs.desktopStickyOriginY) != nil {
            let x = localStorage.double(forKey: Prefs.desktopStickyOriginX)
            let y = localStorage.double(forKey: Prefs.desktopStickyOriginY)
            return DesktopStickyPlacement.clampedOrigin(CGPoint(x: x, y: y), size: size, in: screen.visibleFrame)
        }
        return DesktopStickyPlacement.defaultOrigin(for: size, in: screen.visibleFrame)
    }

    private func saveOrigin(_ origin: CGPoint) {
        localStorage.set(Double(origin.x), forKey: Prefs.desktopStickyOriginX)
        localStorage.set(Double(origin.y), forKey: Prefs.desktopStickyOriginY)
    }

    @objc private func handleScreensChanged() {
        guard let panel, panel.isVisible, let screen = targetScreen(for: panel.frame.origin) else { return }
        let clamped = DesktopStickyPlacement.clampedOrigin(panel.frame.origin, size: panel.frame.size, in: screen.visibleFrame)
        panel.setFrameOrigin(clamped)
    }
}
