//
//  SettingsViewController.swift
//  Calendr
//
//  Created by Paker on 14/01/21.
//

import Cocoa
import KeyboardShortcuts
import RxSwift

enum SettingsTab: Int, CaseIterable {
    case general
    case appearance
    case calendars
    case keyboard
    case edgeDock
    case agentIntegration
    case guide
    case about
}

private final class SettingsDocumentView: NSView {
    override var isFlipped: Bool { true }
}

private final class SidebarTabButton: CursorButton {
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let trailingAccessory: NSView?
    private var isActive = false
    private var isHovered = false

    init(tab: SettingsTab, trailingAccessory: NSView? = nil, target: AnyObject?, action: Selector?) {
        self.trailingAccessory = trailingAccessory
        super.init(cursor: .pointingHand)
        self.tag = tab.rawValue
        self.target = target
        self.action = action
        isBordered = false
        title = ""
        wantsLayer = true
        layer?.cornerRadius = 8
        setAccessibilityLabel(tab.label)

        iconView.image = NSImage(systemSymbolName: tab.symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13.5, weight: .medium))
        iconView.imageScaling = .scaleNone
        iconView.size(equalTo: 18)

        titleLabel.stringValue = tab.label
        titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail

        var rowViews: [NSView] = [iconView, titleLabel, .spacer]
        if let trailingAccessory {
            rowViews.append(trailingAccessory)
        }
        let content = NSStackView(views: rowViews)
            .with(spacing: 8)
            .with(alignment: .centerY)
        addSubview(content)
        content.edges(equalTo: self, margins: .init(horizontal: 10, vertical: 0))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview else { return super.hitTest(point) }
        return bounds.contains(convert(point, from: superview)) ? self : nil
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        isHovered = true
        refreshAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        isHovered = false
        refreshAppearance()
    }

    func apply(isDark: Bool, active: Bool) {
        isActive = active
        let color = active ? MarginTheme.primaryText(isDark: isDark) : MarginTheme.secondaryText(isDark: isDark)
        iconView.contentTintColor = color
        titleLabel.textColor = color
        titleLabel.font = .systemFont(ofSize: 13, weight: active ? .semibold : .medium)
        let background: NSColor = if active {
            MarginTheme.selectedBackground(isDark: isDark)
        } else if isHovered {
            MarginTheme.nestedOverlay(isDark: isDark, alpha: 0.05)
        } else {
            .clear
        }
        MarginMotion.fill(layer, with: background, timing: MarginMotion.hover, animated: MarginMotion.canAnimate(in: self))
        setAccessibilitySelected(active)
    }

    private func refreshAppearance() {
        apply(isDark: MarginTheme.isDark(effectiveAppearance), active: isActive)
    }
}

final class SettingsViewController: NSViewController {
    private let settingsViewModel: SettingsViewModel
    private let calendarsViewModel: CalendarListViewModel
    private let notificationCenter: NotificationCenter
    private let autoUpdater: AutoUpdating
    private let agentIntegration: AgentIntegrationControlling?
    private let agentChatCoordinator: AgentChatCoordinator?
    private let calendarMirror: CalendarMirrorControlling?
    private let onboarding: OnboardingWiring?
    private let isFocusSessionActive: Observable<Bool>
    private let additionalRevealWindows: () -> [NSWindow]
    private let onOpenWorkspaceGuide: () -> Void
    private let onOpenRetroactiveLog: (() -> Void)?
    private let onShowWhatsNew: (() -> Void)?
    private let keyboard = Keyboard()
    private let disposeBag = DisposeBag()
    private let sidebar = NSStackView(.vertical)
    private let aboutUpdateIndicator = UpdateSidebarIndicatorView()
    private let heading = NSTextField(labelWithString: "")
    private let scrollView = NSScrollView()
    private let document = SettingsDocumentView()
    private var buttons: [SettingsTab: SidebarTabButton] = [:]
    private var selection: SettingsTab = .general
    private var displayed: NSViewController?

    var selectedTab: SettingsTab { selection }
    var displayedPage: NSViewController? { displayed }

    init(
        settingsViewModel: SettingsViewModel,
        calendarsViewModel: CalendarListViewModel,
        notificationCenter: NotificationCenter,
        autoUpdater: AutoUpdating,
        agentIntegration: AgentIntegrationControlling? = nil,
        agentChatCoordinator: AgentChatCoordinator? = nil,
        calendarMirror: CalendarMirrorControlling? = nil,
        onboarding: OnboardingWiring? = nil,
        isFocusSessionActive: Observable<Bool> = .just(false),
        additionalRevealWindows: @escaping () -> [NSWindow] = { [] },
        onOpenWorkspaceGuide: @escaping () -> Void,
        onOpenRetroactiveLog: (() -> Void)? = nil,
        onShowWhatsNew: (() -> Void)? = nil
    ) {
        self.notificationCenter = notificationCenter
        self.settingsViewModel = settingsViewModel
        self.calendarsViewModel = calendarsViewModel
        self.autoUpdater = autoUpdater
        self.agentIntegration = agentIntegration
        self.agentChatCoordinator = agentChatCoordinator
        self.calendarMirror = calendarMirror
        self.onboarding = onboarding
        self.isFocusSessionActive = isFocusSessionActive
        self.additionalRevealWindows = additionalRevealWindows
        self.onOpenWorkspaceGuide = onOpenWorkspaceGuide
        self.onOpenRetroactiveLog = onOpenRetroactiveLog
        self.onShowWhatsNew = onShowWhatsNew
        super.init(nibName: nil, bundle: nil)
        title = Strings.Settings.title
        preferredContentSize = NSSize(width: 780, height: 560)
    }

    private func makePage(for tab: SettingsTab) -> NSViewController {
        switch tab {
        case .general:
            GeneralSettingsViewController(viewModel: settingsViewModel)
        case .appearance:
            AppearanceViewController(
                viewModel: settingsViewModel,
                additionalRevealWindows: additionalRevealWindows
            )
        case .calendars:
            CalendarListViewController(viewModel: calendarsViewModel, source: .settings, calendarMirror: calendarMirror)
        case .keyboard:
            KeyboardViewController()
        case .edgeDock:
            EdgeDockSettingsViewController(
                viewModel: settingsViewModel,
                onOpenRetroactiveLog: onOpenRetroactiveLog
            )
        case .agentIntegration:
            AgentIntegrationSettingsViewController(
                viewModel: settingsViewModel,
                controller: agentIntegration,
                agentChatCoordinator: agentChatCoordinator
            )
        case .guide:
            OnboardingSettingsViewController(
                onOpenWorkspaceGuide: onOpenWorkspaceGuide,
                isWorkspaceStarterRunning: onboarding?.isWorkspaceStarterRunning ?? .just(false)
            )
        case .about:
            AboutViewController(
                autoUpdater: autoUpdater,
                settingsViewModel: settingsViewModel,
                isFocusSessionActive: isFocusSessionActive,
                onShowWhatsNew: onShowWhatsNew
            )
        }
    }

    deinit {
        notificationCenter.removeObserver(self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        let root = AppearanceObservingView(frame: NSRect(origin: .zero, size: preferredContentSize))
        root.wantsLayer = true
        root.onAppearanceChanged = { [weak self] in self?.updateColors() }
        view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        sidebar.wantsLayer = true
        sidebar.layer?.cornerRadius = 14
        sidebar.layer?.borderWidth = 1
        sidebar.edgeInsets = .init(10)
        sidebar.spacing = 4
        sidebar.alignment = .leading
        view.addSubview(sidebar)

        // Keep the window from auto-shrinking below its minimum width when a
        // page with less intrinsic width (e.g. Guide) becomes the document.
        // Without this, AppKit decreases the frame to the new fitting width
        // and the fixed sidebar leaves almost nothing for the right column.
        view.width(greaterThanOrEqualTo: 660)

        sidebar.leading(equalTo: view, constant: 12)
        sidebar.top(equalTo: view, constant: 12)
        sidebar.bottom(equalTo: view, constant: -12)
        sidebar.width(greaterThanOrEqualTo: 166)
        // Required: with a low priority this competes with the content's
        // horizontal compression resistance and a tall page (Guide) can blow
        // the sidebar up to most of the window, squeezing the right column.
        sidebar.width(equalTo: 166)

        for tab in SettingsTab.allCases {
            if tab == .about {
                let spacer = NSView.spacer
                sidebar.addArrangedSubview(spacer)
                spacer.width(equalTo: 1)
            }
            let button = SidebarTabButton(
                tab: tab,
                trailingAccessory: tab == .about ? aboutUpdateIndicator : nil,
                target: self,
                action: #selector(choose(_:))
            )
            button.height(equalTo: 36)
            sidebar.addArrangedSubview(button)
            button.width(equalTo: sidebar, constant: -20)
            buttons[tab] = button
        }

        Observable
            .combineLatest(autoUpdater.status, autoUpdater.downloadProgress, autoUpdater.releaseDetails)
            .map(UpdatePresentationState.make(status:progress:details:))
            .distinctUntilChanged()
            .observe(on: MainScheduler.instance)
            .bind { [weak self] state in
                guard let self else { return }
                self.aboutUpdateIndicator.update(
                    state: state,
                    animated: MarginMotion.canAnimate(in: self.aboutUpdateIndicator)
                )
            }
            .disposed(by: disposeBag)

        heading.font = .systemFont(ofSize: 23, weight: .bold)
        view.addSubview(heading)
        heading.top(equalTo: view, constant: 22)
        heading.leading(equalTo: sidebar.trailingAnchor, constant: 24)
        heading.trailing(lessThanOrEqualTo: view, constant: -24)

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.scrollerStyle = .overlay
        scrollView.autohidesScrollers = true
        scrollView.wantsLayer = true
        view.addSubview(scrollView)
        scrollView.leading(equalTo: heading.leadingAnchor)
        scrollView.top(equalTo: heading.bottomAnchor, constant: 16)
        scrollView.trailing(equalTo: view, constant: -12)
        scrollView.bottom(equalTo: view, constant: -12)
        scrollView.documentView = document.forAutoLayout()
        let clip = scrollView.contentView
        document.top(equalTo: clip)
        document.leading(equalTo: clip)
        document.width(greaterThanOrEqualTo: clip.widthAnchor)
        document.width(equalTo: clip.widthAnchor, priority: .defaultLow)

        keyboard.listen(in: self) { [weak self] event, key in
            guard let self, let window = self.view.window, window.attachedSheet == nil else {
                return event
            }
            switch key {
            case .command(.char("w")):
                window.performClose(nil)
                return nil
            case .escape:
                if window.firstResponder is NSTextView || window.firstResponder is KeyboardShortcuts.RecorderCocoa {
                    return event
                }
                window.performClose(nil)
                return nil
            default:
                return event
            }
        }
        select(selection)
    }

    @objc private func choose(_ sender: NSButton) {
        if let tab = SettingsTab(rawValue: sender.tag) { select(tab) }
    }

    func select(_ tab: SettingsTab) {
        if isViewLoaded, displayed != nil, selection == tab { return }
        selection = tab
        guard isViewLoaded else { return }
        let hadDisplayed = displayed != nil
        view.window?.makeFirstResponder(nil)
        displayed?.view.removeFromSuperview()
        displayed?.removeFromParent()
        displayed = nil

        let page = makePage(for: tab)
        displayed = page
        addChild(page)
        heading.stringValue = tab.label
        document.addSubview(page.view)
        page.view.edges(equalTo: document, margins: .init(bottom: 16, right: 12))
        if hadDisplayed, MarginMotion.canAnimate(in: scrollView) {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = MarginMotion.hover.duration
            fade.timingFunction = MarginMotion.hover.mediaTiming
            scrollView.layer?.add(fade, forKey: "tabSwitch")
        }
        updateColors()
        view.layoutSubtreeIfNeeded()
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    func releaseDisplayedPage() {
        view.window?.makeFirstResponder(nil)
        displayed?.view.removeFromSuperview()
        displayed?.removeFromParent()
        displayed = nil
    }

    private func updateColors() {
        let dark = MarginTheme.isDark(view.effectiveAppearance)
        view.layer?.backgroundColor = MarginTheme.canvasBackground(isDark: dark).cgColor
        sidebar.layer?.backgroundColor = MarginTheme.sidebarBackground(isDark: dark).cgColor
        sidebar.layer?.borderColor = MarginTheme.hairlineColor(isDark: dark).cgColor
        heading.textColor = MarginTheme.primaryText(isDark: dark)
        for (tab, button) in buttons {
            button.apply(isDark: dark, active: tab == selection)
        }
    }

    func setPresented(_ presented: Bool) {
        settingsViewModel.toggleIsPresented.onNext(presented)
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        setPresented(true)
        settingsViewModel.windowDidBecomeKey()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        if let window = view.window {
            window.contentMinSize = NSSize(width: 660, height: 410)
            window.styleMask.insert(.resizable)
            notificationCenter.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: window)
            notificationCenter.addObserver(
                self, selector: #selector(becameKey(_:)), name: NSWindow.didBecomeKeyNotification, object: window
            )
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func becameKey(_ notification: Notification) {
        settingsViewModel.windowDidBecomeKey()
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        notificationCenter.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
        setPresented(false)
    }
}

private extension SettingsTab {
    var label: String {
        switch self {
        case .general: Strings.Settings.Tab.general
        case .appearance: Strings.Settings.Tab.appearance
        case .calendars: Strings.Settings.Tab.calendars
        case .keyboard: Strings.Settings.Tab.keyboard
        case .edgeDock: Strings.Settings.Tab.edgeDock
        case .agentIntegration: Strings.Settings.Tab.agentIntegration
        case .guide: OnboardingL10n.string("settings.tab.guide")
        case .about: Strings.Settings.Tab.about
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "circle.lefthalf.filled"
        case .calendars: "calendar"
        case .keyboard: "keyboard"
        case .edgeDock: "rectangle.rightthird.inset.filled"
        case .agentIntegration: "terminal"
        case .guide: "sparkles"
        case .about: "info.circle"
        }
    }
}
