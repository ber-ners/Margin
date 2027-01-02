//
//  AgentChatPanelViewController.swift
//  Calendr
//
//  Native AppKit container hosting the SwiftUI leaf view for Margin's built-in
//  full-pane local CLI AI assistant workspace.
//  Public macOS APIs only.
//

import AppKit
import Observation
import RxSwift
import SwiftUI

@MainActor
@Observable
final class AgentChatPageUIState {
    var isHistorySidebarOpen = false
}

private final class NonDraggableContainerView: NSView {
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class NonDraggableHostingView<Content: View>: NSHostingView<Content> {
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class AgentChatPanelViewController: NSViewController {
    private let coordinator: AgentChatCoordinator
    private let themeState = AgentChatThemeState()
    private let uiState = AgentChatPageUIState()
    private let workspaceAppearance: Observable<WorkspaceAppearance>
    private let workspaceGlassOpacity: Observable<Int>
    private let usesExternalToolbarHeader: Bool
    private let disposeBag = DisposeBag()

    /// Compact top-left toolbar controls hosted alongside Workspace's top-right tools
    /// when `usesExternalToolbarHeader` is true.
    let headerAccessoryView: NSView = {
        let view = NonDraggableContainerView()
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.clear.cgColor
        view.layer?.zPosition = 11
        return view
    }()

    private var hostingView: NSHostingView<AgentChatPanelView>?
    private var headerHostingView: NonDraggableHostingView<AgentChatToolbarControlsView>?
    private var isExpanded: Bool
    private var isHostWindowVisible = true
    var onClose: (() -> Void)?
    var onRevealMarginEntry: ((MarginActionEntry) -> Void)?
    var onOpenAnalytics: ((AnalyticsPeriod) -> Void)?

    var isHostingViewMounted: Bool { hostingView != nil }
    var hostingSizingOptions: NSHostingSizingOptions? { hostingView?.sizingOptions }
    var isHistorySidebarOpen: Bool { uiState.isHistorySidebarOpen }

    init(
        coordinator: AgentChatCoordinator,
        workspaceAppearance: Observable<WorkspaceAppearance> = .just(.liquidGlass),
        workspaceGlassOpacity: Observable<Int> = .just(35),
        initiallyExpanded: Bool = true,
        usesExternalToolbarHeader: Bool = false
    ) {
        self.coordinator = coordinator
        self.workspaceAppearance = workspaceAppearance
        self.workspaceGlassOpacity = workspaceGlassOpacity
        self.isExpanded = initiallyExpanded
        self.usesExternalToolbarHeader = usesExternalToolbarHeader
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let container = AppearanceObservingView()
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.clear.cgColor

        container.onAppearanceChanged = { [weak self] in
            self?.syncTheme()
        }

        self.view = container
        if isExpanded && isHostWindowVisible {
            mountHostingViewIfNeeded()
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        workspaceAppearance
            .distinctUntilChanged()
            .observe(on: MainScheduler.instance)
            .subscribe(onNext: { [weak self] mode in
                self?.themeState.appearance = mode
                self?.syncTheme()
            })
            .disposed(by: disposeBag)

        workspaceGlassOpacity
            .distinctUntilChanged()
            .observe(on: MainScheduler.instance)
            .subscribe(onNext: { [weak self] opacity in
                self?.themeState.glassOpacity = opacity
                self?.syncTheme()
            })
            .disposed(by: disposeBag)

        syncTheme()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        isHostWindowVisible = true
        syncTheme()
        syncHostingAndVisibility()
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        coordinator.setPanelVisible(false)
    }

    func setPanelExpanded(_ expanded: Bool) {
        guard isExpanded != expanded else { return }
        isExpanded = expanded
        syncHostingAndVisibility()
    }

    func setHostWindowVisible(_ visible: Bool) {
        guard isHostWindowVisible != visible else { return }
        isHostWindowVisible = visible
        syncHostingAndVisibility()
    }

    func toggleHistorySidebar() {
        uiState.isHistorySidebarOpen.toggle()
    }

    func setHistorySidebarOpen(_ open: Bool) {
        uiState.isHistorySidebarOpen = open
    }

    private func syncHostingAndVisibility() {
        let shouldShow = isExpanded && isHostWindowVisible
        coordinator.setPanelVisible(shouldShow)
        if shouldShow {
            if isViewLoaded {
                mountHostingViewIfNeeded()
                syncTheme()
            }
            coordinator.bootstrapIfNeeded()
            coordinator.refreshQuotaIfNeeded(force: false)
            coordinator.refreshMentionableEntities()
        } else {
            unmountHostingView()
        }
    }

    private func mountHostingViewIfNeeded() {
        guard hostingView == nil, isViewLoaded else { return }
        let rootView = AgentChatPanelView(
            coordinator: coordinator,
            theme: themeState,
            uiState: uiState,
            usesExternalToolbarHeader: usesExternalToolbarHeader,
            onClose: { [weak self] in self?.onClose?() },
            onRevealMarginEntry: { [weak self] entry in self?.onRevealMarginEntry?(entry) },
            onOpenAnalytics: { [weak self] period in self?.onOpenAnalytics?(period) }
        )
        let hosting = NSHostingView(rootView: rootView)
        hosting.safeAreaRegions = []
        // Full-pane container is edge-pinned via Auto Layout; disable intrinsic/min/max sizing
        // so inner ScrollView/text updates never re-trigger AppKit constraint passes & RootGeometry loops.
        hosting.sizingOptions = []
        hosting.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: view.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        hostingView = hosting

        if usesExternalToolbarHeader && headerHostingView == nil {
            let controlsView = AgentChatToolbarControlsView(
                coordinator: coordinator,
                theme: themeState,
                uiState: uiState,
                onClose: nil
            )
            let headerHosting = NonDraggableHostingView(rootView: controlsView)
            headerHosting.safeAreaRegions = []
            headerHosting.sizingOptions = [.intrinsicContentSize]
            headerHosting.translatesAutoresizingMaskIntoConstraints = false
            headerHosting.setContentHuggingPriority(.required, for: .horizontal)
            headerHosting.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            headerAccessoryView.addSubview(headerHosting)
            NSLayoutConstraint.activate([
                headerHosting.leadingAnchor.constraint(equalTo: headerAccessoryView.leadingAnchor),
                headerHosting.trailingAnchor.constraint(equalTo: headerAccessoryView.trailingAnchor),
                headerHosting.topAnchor.constraint(equalTo: headerAccessoryView.topAnchor),
                headerHosting.bottomAnchor.constraint(equalTo: headerAccessoryView.bottomAnchor)
            ])
            headerHostingView = headerHosting
        }
    }

    private func unmountHostingView() {
        if let hosting = hostingView {
            hosting.removeFromSuperview()
            hostingView = nil
        }
        if let headerHosting = headerHostingView {
            headerHosting.removeFromSuperview()
            headerHostingView = nil
        }
    }

    private func syncTheme() {
        let isDark = MarginTheme.isDark(view.effectiveAppearance)
        themeState.isDark = isDark
    }
}

// MARK: - Unified Top-Left Toolbar Controls

private struct AgentChatToolbarControlsView: View {
    @Bindable var coordinator: AgentChatCoordinator
    let theme: AgentChatThemeState
    @Bindable var uiState: AgentChatPageUIState
    let onClose: (() -> Void)?

    var body: some View {
        HStack(spacing: 6) {
            HeaderIconButton(
                systemName: "sidebar.leading",
                help: "\(Strings.AgentChat.toggleHistorySidebar) (⌘⇧L)",
                theme: theme,
                isActive: uiState.isHistorySidebarOpen
            ) {
                withAnimation(.easeOut(duration: 0.2)) {
                    uiState.isHistorySidebarOpen.toggle()
                }
            }
            .fixedSize()

            AgentConversationHeaderButton(coordinator: coordinator, theme: theme)
                .layoutPriority(0)

            HeaderIconButton(
                systemName: "square.and.pencil",
                help: Strings.AgentChat.newConversation,
                theme: theme
            ) {
                coordinator.createNewConversation()
            }
            .fixedSize()

            HeaderIconButton(
                systemName: "arrow.clockwise",
                help: Strings.AgentChat.rescanCLIs,
                theme: theme,
                isSpinning: coordinator.isDiscovering
            ) {
                coordinator.refreshInstalledCLIs(forceRefresh: true)
            }
            .fixedSize()

            if let onClose {
                HeaderIconButton(
                    systemName: "xmark",
                    help: Strings.AgentChat.closePanel,
                    theme: theme,
                    action: onClose
                )
                .fixedSize()
            }
        }
        .frame(height: 36)
        .ignoresSafeArea(.all)
    }
}

// MARK: - SwiftUI Leaf Views

private struct AgentChatPanelView: View {
    @Bindable var coordinator: AgentChatCoordinator
    let theme: AgentChatThemeState
    @Bindable var uiState: AgentChatPageUIState
    let usesExternalToolbarHeader: Bool
    let onClose: () -> Void
    let onRevealMarginEntry: (MarginActionEntry) -> Void
    let onOpenAnalytics: (AnalyticsPeriod) -> Void

    @State private var isPinnedToBottom = true
    @State private var forceScrollToken = 0
    @State private var paneWidth: CGFloat = 840
    @State private var emptyViewportHeight: CGFloat = 460

    private func genUIHandler(for item: ChatMessageItem) -> AgentGenUIActionHandler {
        AgentGenUIActionHandler(
            isBusy: coordinator.isBusy,
            persistedState: item.genUIState ?? AgentGenUIInteractionState(),
            onStateChange: { state in
                coordinator.updateGenUIState(itemID: item.id, state: state)
            },
            onSendPrompt: { prompt in
                coordinator.sendMessage(prompt)
            },
            onOpenAnalytics: onOpenAnalytics,
            onRevealTask: { uuid in
                onRevealMarginEntry(MarginActionEntry(
                    badge: "Task",
                    title: "",
                    targetKind: "task",
                    targetUUID: uuid.uuidString
                ))
            },
            onRevealEntity: { kind, uuid in
                let targetDate: Date? = (kind == .event)
                    ? coordinator.inspectNoteTargetForGenUI(kind: .event, id: uuid)?.startDate
                    : nil
                onRevealMarginEntry(MarginActionEntry(
                    badge: kind == .event ? "Event" : "Task",
                    title: "",
                    targetKind: kind == .event ? "event" : "task",
                    targetUUID: uuid.uuidString,
                    targetDate: targetDate
                ))
            },
            onToggleTaskCompletion: { uuid, completed in
                coordinator.toggleMarginTaskCompletion(taskID: uuid, completed: completed)
            },
            onAddInboxTask: { title in
                coordinator.addInboxTaskFromGenUI(title: title)
            },
            onListNoteTargets: {
                coordinator.listNoteTargetsForGenUI()
            },
            onInspectNoteTarget: { kind, id in
                coordinator.inspectNoteTargetForGenUI(kind: kind, id: id)
            },
            onApplyNotePreview: { request in
                coordinator.applyNotePreviewFromGenUI(request)
            },
            onUndoNoteOperation: { opID in
                coordinator.undoNoteOperationFromGenUI(operationID: opID)
            }
        )
    }

    private static let inlineSidebarThreshold: CGFloat = 740
    private static let inlineSidebarWidth: CGFloat = 232
    private static let overlaySidebarWidth: CGFloat = 248
    private static let readingMaxWidth: CGFloat = 720
    private static let composerMaxWidth: CGFloat = 744

    var body: some View {
        VStack(spacing: 0) {
            if !usesExternalToolbarHeader {
                HStack(spacing: 6) {
                    AgentChatToolbarControlsView(
                        coordinator: coordinator,
                        theme: theme,
                        uiState: uiState,
                        onClose: onClose
                    )
                    Spacer(minLength: 4)
                }
                .padding(.horizontal, 14)
                .frame(height: 52)
            }

            hairlineDivider

            let useInlineSidebar = paneWidth >= Self.inlineSidebarThreshold
            let chatColumnWidth = (uiState.isHistorySidebarOpen && useInlineSidebar)
                ? max(360, paneWidth - Self.inlineSidebarWidth - 1)
                : paneWidth

            ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                    if uiState.isHistorySidebarOpen && useInlineSidebar {
                        AgentConversationSidebarView(
                            coordinator: coordinator,
                            theme: theme,
                            isOverlay: false,
                            onConversationPicked: {},
                            onCollapse: {
                                withAnimation(.easeOut(duration: 0.2)) {
                                    uiState.isHistorySidebarOpen = false
                                }
                            }
                        )
                        .frame(width: Self.inlineSidebarWidth)
                        .transition(.move(edge: .leading).combined(with: .opacity))

                        Rectangle()
                            .fill(theme.hairline)
                            .frame(width: 1)
                    }

                    mainChatColumn(availableWidth: chatColumnWidth)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                if uiState.isHistorySidebarOpen && !useInlineSidebar {
                    theme.historyOverlayScrim
                        .ignoresSafeArea()
                        .onTapGesture {
                            withAnimation(.easeOut(duration: 0.2)) {
                                uiState.isHistorySidebarOpen = false
                            }
                        }
                        .transition(.opacity)

                    AgentConversationSidebarView(
                        coordinator: coordinator,
                        theme: theme,
                        isOverlay: true,
                        onConversationPicked: {
                            withAnimation(.easeOut(duration: 0.2)) {
                                uiState.isHistorySidebarOpen = false
                            }
                        },
                        onCollapse: {
                            withAnimation(.easeOut(duration: 0.2)) {
                                uiState.isHistorySidebarOpen = false
                            }
                        }
                    )
                    .frame(width: min(Self.overlaySidebarWidth, max(210, paneWidth - 64)))
                    .overlay(alignment: .trailing) {
                        Rectangle().fill(theme.elevatedHairline).frame(width: 1)
                    }
                    .shadow(color: Color.black.opacity(theme.isDark ? 0.36 : 0.16), radius: 16, x: 4, y: 0)
                    .transition(.move(edge: .leading))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width.rounded()
            } action: { _, newWidth in
                if newWidth > 0, abs(paneWidth - newWidth) >= 2 {
                    paneWidth = newWidth
                }
            }
            .animation(.easeOut(duration: 0.2), value: uiState.isHistorySidebarOpen)
            .animation(.easeOut(duration: 0.18), value: useInlineSidebar)
        }
        .background(theme.panelBacking)
        .environment(\.openURL, OpenURLAction { url in
            guard AgentInlineMarkdown.isSafeExternalURL(url) else {
                return .discarded
            }
            NSWorkspace.shared.open(url)
            return .handled
        })
    }

    @ViewBuilder
    private func mainChatColumn(availableWidth: CGFloat) -> some View {
        VStack(spacing: 0) {
            if !coordinator.hasInstalledCLIs && !coordinator.isDiscovering && coordinator.items.isEmpty {
                noCLIEmptyState
            } else if coordinator.items.isEmpty {
                starterEmptyState(availableWidth: availableWidth)
            } else {
                messageList(availableWidth: availableWidth)
            }

            VStack(spacing: 0) {
                AgentChatActionBannersView(coordinator: coordinator, theme: theme)
                AgentChatComposerCard(coordinator: coordinator, theme: theme)
            }
            .frame(maxWidth: Self.composerMaxWidth)
            .padding(.horizontal, availableWidth >= 640 ? 18 : 4)
            .padding(.bottom, 6)
            .frame(maxWidth: .infinity)
        }
    }

    private var hairlineDivider: some View {
        Rectangle()
            .fill(theme.hairline)
            .frame(height: 1)
    }

    // MARK: - Empty States

    private var noCLIEmptyState: some View {
        VStack(spacing: 14) {
            Spacer()
            ZStack {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(theme.surfaceCard)
                    .frame(width: 56, height: 56)
                    .overlay(
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .strokeBorder(theme.rimGradient(), lineWidth: 1)
                    )
                Image(systemName: "terminal")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(theme.secondaryText)
            }
            Text(Strings.AgentChat.noCLITitle)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(theme.primaryText)
            Text(Strings.AgentChat.noCLISubtitle)
                .font(.system(size: 12.5))
                .foregroundStyle(theme.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)

            Button(Strings.AgentChat.rescanCLIs) {
                coordinator.refreshInstalledCLIs(forceRefresh: true)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .padding(.top, 2)
            Spacer()
        }
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func starterEmptyState(availableWidth: CGFloat) -> some View {
        let useGrid = availableWidth >= 560

        return ScrollView {
            VStack(spacing: 18) {
                Spacer(minLength: 24)

                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color.accentColor.opacity(theme.isDark ? 0.24 : 0.16),
                                    Color.accentColor.opacity(theme.isDark ? 0.10 : 0.08)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 54, height: 54)
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Color.accentColor.opacity(0.32), lineWidth: 1)
                        )
                    Image(systemName: "sparkles")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                }

                VStack(spacing: 6) {
                    Text(Strings.AgentChat.emptyTitle)
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(theme.primaryText)
                    Text(Strings.AgentChat.emptySubtitle)
                        .font(.system(size: 12.5))
                        .foregroundStyle(theme.secondaryText)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 440)
                }

                if useGrid {
                    HStack(alignment: .top, spacing: 10) {
                        StarterPromptCard(
                            icon: "calendar.badge.clock",
                            title: Strings.AgentChat.starterPlanDayTitle,
                            prompt: Strings.AgentChat.starterPlanDay,
                            compact: false,
                            theme: theme
                        ) {
                            coordinator.sendMessage(Strings.AgentChat.starterPlanDay)
                        }
                        StarterPromptCard(
                            icon: "tray.full",
                            title: Strings.AgentChat.starterOrganizeInboxTitle,
                            prompt: Strings.AgentChat.starterOrganizeInbox,
                            compact: false,
                            theme: theme
                        ) {
                            coordinator.sendMessage(Strings.AgentChat.starterOrganizeInbox)
                        }
                        StarterPromptCard(
                            icon: "chart.bar.xaxis",
                            title: Strings.AgentChat.starterWeeklyFocusTitle,
                            prompt: Strings.AgentChat.starterWeeklyFocus,
                            compact: false,
                            theme: theme
                        ) {
                            coordinator.sendMessage(Strings.AgentChat.starterWeeklyFocus)
                        }
                    }
                    .frame(maxWidth: Self.readingMaxWidth)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
                } else {
                    VStack(spacing: 8) {
                        StarterPromptCard(
                            icon: "calendar.badge.clock",
                            title: Strings.AgentChat.starterPlanDayTitle,
                            prompt: Strings.AgentChat.starterPlanDay,
                            compact: true,
                            theme: theme
                        ) {
                            coordinator.sendMessage(Strings.AgentChat.starterPlanDay)
                        }
                        StarterPromptCard(
                            icon: "tray.full",
                            title: Strings.AgentChat.starterOrganizeInboxTitle,
                            prompt: Strings.AgentChat.starterOrganizeInbox,
                            compact: true,
                            theme: theme
                        ) {
                            coordinator.sendMessage(Strings.AgentChat.starterOrganizeInbox)
                        }
                        StarterPromptCard(
                            icon: "chart.bar.xaxis",
                            title: Strings.AgentChat.starterWeeklyFocusTitle,
                            prompt: Strings.AgentChat.starterWeeklyFocus,
                            compact: true,
                            theme: theme
                        ) {
                            coordinator.sendMessage(Strings.AgentChat.starterWeeklyFocus)
                        }
                    }
                    .frame(maxWidth: 460)
                    .padding(.top, 6)
                }

                Spacer(minLength: 20)
            }
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity, minHeight: max(320, emptyViewportHeight))
        }
        .scrollBounceBehavior(.basedOnSize)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height.rounded()
        } action: { _, newHeight in
            if newHeight > 0, abs(emptyViewportHeight - newHeight) >= 2 {
                emptyViewportHeight = newHeight
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Message Stream

    private func messageList(availableWidth: CGFloat) -> some View {
        let sidePad = max(availableWidth >= 640 ? 28 : 16, ((availableWidth - Self.readingMaxWidth) / 2).rounded(.down))

        return ScrollViewReader { proxy in
            ZStack(alignment: .bottomTrailing) {
                ScrollView {
                    // Messages are already paginated (80 recent + 60/page) and per-turn traces
                    // are collapsed into one pill; VStack avoids macOS SwiftUI LazyLayoutViewCache
                    // prefetch/AllItemsPhaseMutation infinite layout loops with selectable text.
                    VStack(alignment: .leading, spacing: 12) {
                        if coordinator.hasOlderMessages {
                            HStack {
                                Spacer()
                                Button {
                                    coordinator.loadOlderMessages()
                                } label: {
                                    Text(Strings.AgentChat.loadOlderMessages)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(theme.secondaryText)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 4)
                                        .background(theme.pillBackground, in: Capsule())
                                        .overlay(Capsule().strokeBorder(theme.hairline, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                                Spacer()
                            }
                        }

                        let themeVersion = theme.version
                        let displayEntries = AgentDisplayStreamBuilder.project(
                            coordinator.items,
                            isTurnBusy: coordinator.isBusy
                        )
                        ForEach(displayEntries) { entry in
                            switch entry {
                            case .traceGroup(_, let traceItems, let isLive):
                                AgentTurnTraceCardView(
                                    items: traceItems,
                                    isLive: isLive,
                                    theme: theme,
                                    themeVersion: themeVersion
                                )
                                .equatable()
                                .id(entry.id)

                            case .single(let item):
                                MessageRowView(
                                    item: item,
                                    isLastItem: item.id == coordinator.items.last?.id,
                                    isTurnBusy: coordinator.isBusy,
                                    theme: theme,
                                    themeVersion: themeVersion,
                                    genUIHandler: genUIHandler(for: item),
                                    canRegenerate: !coordinator.isBusy,
                                    onAnswer: { askID, reply in
                                        coordinator.answerAsk(askID: askID, reply: reply)
                                    },
                                    onRegenerate: {
                                        coordinator.regenerateFrom(assistantItemID: item.id)
                                    },
                                    onEditResend: { text in
                                        coordinator.requestEditAndResend(text)
                                    },
                                    onApplyMarginPreview: { indices in
                                        coordinator.applyMarginPreviewCard(itemID: item.id, selectedOpIndices: indices)
                                    },
                                    onDismissMarginPreview: {
                                        coordinator.dismissMarginPreviewCard(itemID: item.id)
                                    },
                                    onUndoMarginAction: {
                                        coordinator.undoMarginActionCard(itemID: item.id)
                                    },
                                    onRevealMarginEntry: onRevealMarginEntry
                                )
                                .equatable()
                                .id(item.id)
                            }
                        }

                        if !coordinator.isBusy,
                           let last = coordinator.items.last,
                           last.kind == .assistant {
                            let chips = AgentQuickReplyExtractor.extract(from: last.text)
                            if !chips.isEmpty {
                                QuickRepliesBar(options: chips, theme: theme) { replyText in
                                    coordinator.sendMessage(replyText)
                                }
                            }
                        }

                        if !coordinator.activePlanSteps.isEmpty, coordinator.isBusy {
                            PlanProgressCard(steps: coordinator.activePlanSteps, theme: theme)
                        }

                        Color.clear
                            .frame(height: 2)
                            .id("scroll-bottom-anchor")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, sidePad)
                    .padding(.vertical, 16)
                }
                .onScrollGeometryChange(for: Bool.self) { geo in
                    let maxOffset = max(0, geo.contentSize.height - geo.containerSize.height)
                    let distanceFromBottom = maxOffset - geo.contentOffset.y
                    return distanceFromBottom <= 80
                } action: { _, nearBottom in
                    if isPinnedToBottom != nearBottom {
                        isPinnedToBottom = nearBottom
                    }
                }
                .onChange(of: coordinator.items.count) { _, _ in
                    // Always scroll when a brand-new user message was just sent.
                    if coordinator.items.last?.kind == .user {
                        isPinnedToBottom = true
                    }
                    if isPinnedToBottom {
                        scrollToBottom(proxy)
                    }
                }
                .onChange(of: coordinator.items.last?.text) { _, _ in
                    if isPinnedToBottom {
                        scrollToBottom(proxy, animated: false)
                    }
                }
                .onChange(of: coordinator.isBusy) { _, _ in
                    if isPinnedToBottom {
                        scrollToBottom(proxy)
                    }
                }
                .onChange(of: forceScrollToken) { _, _ in
                    isPinnedToBottom = true
                    scrollToBottom(proxy)
                }

                if !isPinnedToBottom {
                    Button {
                        forceScrollToken += 1
                    } label: {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(theme.primaryText)
                            .frame(width: 28, height: 28)
                            .background(theme.popoverSurface, in: Circle())
                            .overlay(Circle().strokeBorder(theme.elevatedHairline, lineWidth: 1))
                            .shadow(color: Color.black.opacity(0.18), radius: 5, y: 2)
                    }
                    .buttonStyle(.plain)
                    .help(Strings.AgentChat.scrollToBottom)
                    .padding(.trailing, 20)
                    .padding(.bottom, 12)
                    .transition(.opacity.combined(with: .scale(scale: 0.88)))
                }
            }
            .animation(.easeOut(duration: 0.16), value: isPinnedToBottom)
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool = true) {
        let action = {
            proxy.scrollTo("scroll-bottom-anchor", anchor: .bottom)
        }
        if animated {
            withAnimation(.easeOut(duration: 0.16), action)
        } else {
            action()
        }
    }
}

// MARK: - Isolated Action Banners & Turn Status Container

/// Isolated `@Bindable` subview so frequent `statusBanner` / `activeStepSummary` /
/// `turnStartedAt` / banner mutations do NOT invalidate `AgentChatPanelView.body`
/// or re-project the entire message `VStack`.
private struct AgentChatActionBannersView: View {
    @Bindable var coordinator: AgentChatCoordinator
    let theme: AgentChatThemeState

    var body: some View {
        VStack(spacing: 6) {
            if let pending = coordinator.pendingSwitchBanner {
                bannerPill(icon: "arrow.triangle.2.circlepath", text: pending, buttonTitle: nil, action: nil)
            }
            if let authProvider = coordinator.authRequiredProvider {
                bannerPill(
                    icon: "person.crop.circle.badge.exclamationmark",
                    text: "\(authProvider.displayName): \(Strings.AgentChat.errorAuthRequired)",
                    buttonTitle: Strings.AgentChat.signInAction
                ) {
                    coordinator.triggerLoginForAuthError()
                }
            }
            if let dueAt = coordinator.activeLimitWaitDueAt {
                let countdown = AgentQuotaMath.shortResetCountdown(resetAt: dueAt)
                let label = countdown.isEmpty ? Strings.AgentChat.errorRateLimit : Strings.AgentChat.limitWaitingBanner(countdown)
                bannerPill(
                    icon: "clock.arrow.2.circlepath",
                    text: label,
                    buttonTitle: Strings.AgentChat.limitCancelWait
                ) {
                    coordinator.cancelLimitWait()
                }
            }
            if let fallback = coordinator.rateLimitFallbackProvider {
                bannerPill(
                    icon: "bolt.horizontal.circle",
                    text: Strings.AgentChat.errorRateLimit,
                    buttonTitle: Strings.AgentChat.switchAndContinue(fallback.displayName)
                ) {
                    coordinator.switchToRateLimitFallbackAndContinue()
                }
            }
            if coordinator.isStuck {
                stuckBanner
            }
            AgentChatTurnStatusContainer(coordinator: coordinator, theme: theme)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, hasBanner || coordinator.isBusy ? 6 : 0)
    }

    private var stuckBanner: some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 12))
                .foregroundStyle(theme.warningAccent)
            Text(Strings.AgentChat.stuckNotice)
                .font(.system(size: 11.5))
                .foregroundStyle(theme.primaryText)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button(Strings.AgentChat.gracefulStop) {
                coordinator.stopCurrentTurn()
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            Button(Strings.AgentChat.resetSession) {
                coordinator.forceResetSession()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(theme.warningFill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(theme.warningBorder, lineWidth: 1)
        )
    }

    private var hasBanner: Bool {
        coordinator.pendingSwitchBanner != nil
            || coordinator.authRequiredProvider != nil
            || coordinator.activeLimitWaitDueAt != nil
            || coordinator.rateLimitFallbackProvider != nil
            || coordinator.isStuck
    }

    private func bannerPill(
        icon: String,
        text: String,
        buttonTitle: String?,
        action: (() -> Void)?
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12))
                .foregroundStyle(theme.warningAccent)
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(theme.primaryText)
                .lineLimit(2)
            Spacer(minLength: 4)
            if let buttonTitle, let action {
                Button(buttonTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(theme.warningFill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(theme.warningBorder, lineWidth: 1)
        )
    }
}

/// Further isolates per-step `activeStepSummary` / `statusBanner` updates and replaces
/// the 1Hz `TimelineView` + 60Hz `ProgressView` spinner with a static pill during `.asking`.
private struct AgentChatTurnStatusContainer: View {
    @Bindable var coordinator: AgentChatCoordinator
    let theme: AgentChatThemeState

    var body: some View {
        if coordinator.phase == .asking {
            let label = coordinator.statusBanner ?? Strings.AgentChat.permissionTitle
            HStack(spacing: 7) {
                Image(systemName: "questionmark.circle")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 12, height: 12)
                Text(label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theme.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5.5)
            .background(theme.surfaceCard, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(theme.hairline, lineWidth: 1)
            )
        } else if coordinator.isBusy {
            ActiveTurnStatusBar(
                startedAt: coordinator.turnStartedAt,
                label: coordinator.activeStepSummary ?? coordinator.statusBanner ?? Strings.AgentChat.thinking,
                theme: theme
            )
        }
    }
}

// MARK: - Header & Starter Components

private struct HeaderIconButton: View {
    let systemName: String
    let help: String
    let theme: AgentChatThemeState
    var isActive: Bool = false
    var isSpinning: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle((isActive || isHovered) ? theme.primaryText : theme.secondaryText)
                .frame(width: 28, height: 28)
                .background(
                    isActive
                        ? theme.pillActiveBackground
                        : (isHovered ? theme.pillHoverBackground : Color.clear),
                    in: Circle()
                )
                .overlay(
                    Circle()
                        .strokeBorder((isActive || isHovered) ? theme.hairline : Color.clear, lineWidth: 1)
                )
                .contentShape(Circle())
                .opacity(isSpinning ? 0.55 : 1)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(help)
    }
}

private struct StarterPromptCard: View {
    let icon: String
    let title: String
    let prompt: String
    let compact: Bool
    let theme: AgentChatThemeState
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Group {
                if compact {
                    HStack(spacing: 10) {
                        Image(systemName: icon)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 28, height: 28)
                            .background(
                                Color.accentColor.opacity(theme.isDark ? 0.14 : 0.10),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                            )
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(theme.primaryText)
                            Text(prompt)
                                .font(.system(size: 11.5))
                                .foregroundStyle(theme.secondaryText)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(isHovered ? theme.primaryText : theme.subtleText)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Image(systemName: icon)
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(Color.accentColor)
                                .frame(width: 30, height: 30)
                                .background(
                                    Color.accentColor.opacity(theme.isDark ? 0.15 : 0.10),
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                )
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(isHovered ? theme.primaryText : theme.subtleText)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text(title)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(theme.primaryText)
                            Text(prompt)
                                .font(.system(size: 11.5))
                                .foregroundStyle(theme.secondaryText)
                                .multilineTextAlignment(.leading)
                                .lineLimit(3)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Spacer(minLength: 0)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, minHeight: 132, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            .background(
                isHovered ? theme.surfaceCardHover : theme.surfaceCard,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(theme.rimGradient(hovered: isHovered), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

private struct PlanProgressCard: View {
    let steps: [AgentPlanStep]
    let theme: AgentChatThemeState

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: "list.bullet.clipboard")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text(Strings.AgentChat.planHeader)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.secondaryText)
            }
            ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: iconFor(status: step.status))
                        .font(.system(size: 10))
                        .foregroundStyle(colorFor(status: step.status))
                        .padding(.top, 2)
                    Text(step.title)
                        .font(.system(size: 11.5))
                        .foregroundStyle(step.status == "completed" ? theme.secondaryText : theme.primaryText)
                        .strikethrough(step.status == "completed", color: theme.subtleText)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surfaceCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(theme.hairline, lineWidth: 1)
        )
    }

    private func iconFor(status: String) -> String {
        switch status.lowercased() {
        case "completed", "done": return "checkmark.circle.fill"
        case "in_progress", "running": return "circle.inset.filled"
        default: return "circle"
        }
    }

    private func colorFor(status: String) -> Color {
        switch status.lowercased() {
        case "completed", "done": return theme.healthyGreen
        case "in_progress", "running": return Color.accentColor
        default: return theme.subtleText
        }
    }
}

// MARK: - Message Row

private struct MessageRowView: View, Equatable {
    let item: ChatMessageItem
    let isLastItem: Bool
    let isTurnBusy: Bool
    let theme: AgentChatThemeState
    let themeVersion: AgentChatThemeVersion
    let genUIHandler: AgentGenUIActionHandler
    let canRegenerate: Bool
    let onAnswer: (String, AskReply) -> Void
    let onRegenerate: () -> Void
    let onEditResend: (String) -> Void
    let onApplyMarginPreview: (Set<Int>?) -> Void
    let onDismissMarginPreview: () -> Void
    let onUndoMarginAction: () -> Void
    let onRevealMarginEntry: (MarginActionEntry) -> Void

    nonisolated static func == (lhs: MessageRowView, rhs: MessageRowView) -> Bool {
        lhs.item == rhs.item
            && lhs.isLastItem == rhs.isLastItem
            && lhs.isTurnBusy == rhs.isTurnBusy
            && lhs.canRegenerate == rhs.canRegenerate
            && lhs.themeVersion == rhs.themeVersion
    }

    @State private var isHovered = false
    @State private var copied = false

    var body: some View {
        switch item.kind {
        case .user:
            VStack(alignment: .trailing, spacing: 4) {
                if !item.attachments.isEmpty {
                    UserAttachmentGallery(attachments: item.attachments, theme: theme)
                }
                if !item.text.isEmpty {
                    HStack {
                        Spacer(minLength: 64)
                        Text(item.text)
                            .font(.system(size: 12.5))
                            .foregroundStyle(theme.primaryText)
                            .textSelection(.enabled)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8)
                            .background(theme.userBubbleFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(theme.userBubbleBorder, lineWidth: 1)
                            )
                    }
                }

                HStack(spacing: 6) {
                    Spacer()
                    if isHovered || copied {
                        messageActionButton(
                            icon: copied ? "checkmark" : "doc.on.doc",
                            tint: copied ? theme.healthyGreen : theme.secondaryText,
                            help: copied ? Strings.AgentChat.copiedAction : Strings.AgentChat.copyAction
                        ) {
                            copyToPasteboard(item.text)
                            flashCopied()
                        }
                        messageActionButton(
                            icon: "pencil",
                            tint: theme.secondaryText,
                            help: Strings.AgentChat.editResendAction
                        ) {
                            onEditResend(item.text)
                        }
                    }
                    Text(Self.formatTimestamp(item.timestamp))
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundStyle(theme.subtleText)
                }
                .padding(.trailing, 4)
            }
            .onHover { isHovered = $0 }

        case .assistant:
            VStack(alignment: .leading, spacing: 6) {
                AgentMarkdownView(
                    text: item.text,
                    theme: theme,
                    themeVersion: themeVersion,
                    genUIHandler: genUIHandler,
                    isStreaming: isLastItem && isTurnBusy
                )
                .equatable()
                .padding(.vertical, 2)

                HStack(spacing: 6) {
                    if let provider = item.provider {
                        Text(provider.displayName)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(theme.subtleText)
                        Text("·")
                            .font(.system(size: 9.5))
                            .foregroundStyle(theme.subtleText.opacity(0.6))
                    }
                    Text(Self.formatTimestamp(item.timestamp))
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundStyle(theme.subtleText)
                    if isHovered || copied {
                        messageActionButton(
                            icon: copied ? "checkmark" : "doc.on.doc",
                            tint: copied ? theme.healthyGreen : theme.secondaryText,
                            help: copied ? Strings.AgentChat.copiedAction : Strings.AgentChat.copyAction
                        ) {
                            copyToPasteboard(item.text)
                            flashCopied()
                        }
                        if canRegenerate {
                            messageActionButton(
                                icon: "arrow.clockwise",
                                tint: theme.secondaryText,
                                help: Strings.AgentChat.regenerateAction
                            ) {
                                onRegenerate()
                            }
                        }
                    }
                    Spacer()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onHover { isHovered = $0 }

        case .thinking:
            ThinkingCardView(
                item: item,
                isActiveStreaming: isLastItem && isTurnBusy,
                theme: theme
            )

        case .tools:
            ToolStepsCardView(item: item, isLive: isLastItem && isTurnBusy, theme: theme)

        case .note:
            HStack {
                Spacer()
                Text(item.text)
                    .font(.system(size: 11))
                    .foregroundStyle(theme.secondaryText)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(theme.pillBackground, in: Capsule())
                    .overlay(Capsule().strokeBorder(theme.hairline, lineWidth: 1))
                Spacer()
            }

        case .ask:
            if let card = item.askCard {
                AskCardView(card: card, theme: theme) { reply in
                    onAnswer(card.id, reply)
                }
            }

        case .marginAction:
            if let card = item.marginActionCard {
                MarginActionCardView(
                    card: card,
                    theme: theme,
                    isTurnBusy: isTurnBusy,
                    onApplyPreview: onApplyMarginPreview,
                    onDismissPreview: onDismissMarginPreview,
                    onUndoOperation: onUndoMarginAction,
                    onRevealEntry: onRevealMarginEntry
                )
            }

        case .genUI:
            if let blocks = item.genUIBlocks, !blocks.isEmpty {
                AgentGenUIBlockStackView(blocks: blocks, theme: theme, handler: genUIHandler)
            }
        }
    }

    private func messageActionButton(icon: String, tint: Color, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 20, height: 18)
                .background(theme.pillBackground, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func flashCopied() {
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            copied = false
        }
    }

    private static let sameDayTimestampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let sameYearTimestampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "M/d HH:mm"
        return f
    }()

    private static let fullTimestampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy/M/d HH:mm"
        return f
    }()

    private static func formatTimestamp(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            return sameDayTimestampFormatter.string(from: date)
        }
        if cal.component(.year, from: date) == cal.component(.year, from: Date()) {
            return sameYearTimestampFormatter.string(from: date)
        }
        return fullTimestampFormatter.string(from: date)
    }
}

// MARK: - User Bubble Attachment Gallery + Lightbox Preview

private struct UserAttachmentGallery: View {
    let attachments: [ChatAttachmentMeta]
    let theme: AgentChatThemeState

    @State private var previewImageURL: URL?

    private func revealAttachmentSafely(path: String) {
        guard AgentTranscriptStore.isPathInsideAttachments(path) else { return }
        let url = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        // Reveal in Finder instead of NSWorkspace.open so script/executable attachments are never launched on click.
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    var body: some View {
        HStack {
            Spacer(minLength: 32)
            FlowWrapHStack(spacing: 6) {
                ForEach(attachments) { att in
                    if att.kind == "image" {
                        Button {
                            previewImageURL = URL(fileURLWithPath: att.path)
                        } label: {
                            AgentAsyncThumbnailView(
                                path: att.path,
                                size: 72,
                                cornerRadius: 9,
                                strokeColor: theme.elevatedHairline,
                                placeholderColor: theme.surfaceCard
                            )
                        }
                        .buttonStyle(.plain)
                        .help(att.name)
                    } else {
                        Button {
                            revealAttachmentSafely(path: att.path)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: att.kind == "pdf" ? "doc.richtext" : "doc.text")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color.accentColor)
                                Text(att.name)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(theme.primaryText)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(theme.surfaceCard, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(theme.hairline, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .sheet(isPresented: Binding(
            get: { previewImageURL != nil },
            set: { if !$0 { previewImageURL = nil } }
        )) {
            if let url = previewImageURL, let image = NSImage(contentsOf: url) {
                VStack(spacing: 10) {
                    HStack {
                        Text(url.lastPathComponent)
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)
                        Spacer()
                        Button(Strings.About.close) { previewImageURL = nil }
                            .controlSize(.small)
                    }
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: 640, maxHeight: 520)
                }
                .padding(16)
                .frame(minWidth: 360, minHeight: 280)
            }
        }
    }
}

// MARK: - Ask / Approval Card

private struct AskCardView: View {
    let card: AskCard
    let theme: AgentChatThemeState
    let onSubmit: (AskReply) -> Void

    @State private var selectedByQuestion: [Int: Set<String>] = [:]
    @State private var otherTextByQuestion: [Int: String] = [:]

    private var isSingleOneTapQuestion: Bool {
        card.questions.count == 1 && card.questions[0].multiSelect == false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: iconName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(card.isResolved ? theme.subtleText : Color.accentColor)
                Text(card.title.isEmpty ? Strings.AgentChat.permissionTitle : card.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.primaryText)
                Spacer()
                if card.isResolved {
                    Text(Strings.AgentChat.resolvedBadge)
                        .font(.system(size: 10))
                        .foregroundStyle(theme.subtleText)
                }
            }

            if !card.detail.isEmpty {
                ScrollView {
                    Text(card.detail)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(theme.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 110)
            }

            if card.kind == .question, !card.questions.isEmpty {
                ForEach(Array(card.questions.enumerated()), id: \.offset) { index, q in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(q.question)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(theme.primaryText)
                        ForEach(Array(q.options.enumerated()), id: \.offset) { _, opt in
                            let chosen = selectedByQuestion[index]?.contains(opt.label) == true
                            Button {
                                if isSingleOneTapQuestion {
                                    onSubmit(AskReply(answers: [[opt.label]]))
                                } else {
                                    toggleOption(opt.label, forQuestion: index, multi: q.multiSelect)
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 12))
                                        .foregroundStyle(chosen ? Color.accentColor : theme.subtleText)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(opt.label)
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(theme.primaryText)
                                        if !opt.description.isEmpty {
                                            Text(opt.description)
                                                .font(.system(size: 10.5))
                                                .foregroundStyle(theme.secondaryText)
                                        }
                                    }
                                    Spacer()
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(
                                    (chosen ? Color.accentColor.opacity(0.14) : theme.surfaceCard),
                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .disabled(card.isResolved)
                        }

                        if !card.isResolved {
                            HStack(spacing: 6) {
                                TextField(
                                    Strings.AgentChat.otherOptionPlaceholder,
                                    text: Binding(
                                        get: { otherTextByQuestion[index] ?? "" },
                                        set: { newVal in
                                            otherTextByQuestion[index] = newVal
                                            if !q.multiSelect && !newVal.trimmingCharacters(in: .whitespaces).isEmpty {
                                                selectedByQuestion[index] = []
                                            }
                                        }
                                    )
                                )
                                .textFieldStyle(.plain)
                                .font(.system(size: 11.5))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(theme.composerSurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(theme.hairline, lineWidth: 1)
                                )
                                .onSubmit {
                                    if isSingleOneTapQuestion {
                                        let custom = (otherTextByQuestion[index] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                                        if !custom.isEmpty {
                                            onSubmit(AskReply(answers: [[custom]]))
                                        }
                                    } else if canSubmitAllQuestions {
                                        submitAllQuestions()
                                    }
                                }

                                if isSingleOneTapQuestion {
                                    let custom = (otherTextByQuestion[index] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                                    Button {
                                        guard !custom.isEmpty else { return }
                                        onSubmit(AskReply(answers: [[custom]]))
                                    } label: {
                                        Image(systemName: "arrow.up.circle.fill")
                                            .font(.system(size: 17))
                                            .foregroundStyle(custom.isEmpty ? theme.subtleText : Color.accentColor)
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(custom.isEmpty)
                                }
                            }
                        }
                    }
                }

                if !card.isResolved && !isSingleOneTapQuestion {
                    Button(Strings.AgentChat.submitAnswers) {
                        submitAllQuestions()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!canSubmitAllQuestions)
                }
            } else if !card.isResolved {
                HStack(spacing: 8) {
                    ForEach(Array(card.options.enumerated()), id: \.offset) { _, opt in
                        let isDeny = opt.id == "deny" || opt.kind == "reject_once"
                        if isDeny {
                            Button(opt.label) {
                                onSubmit(AskReply(optionID: opt.id))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        } else {
                            Button(opt.label) {
                                onSubmit(AskReply(optionID: opt.id))
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                }
            }
        }
        .padding(10)
        .background(theme.surfaceCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(card.isResolved ? theme.hairline : Color.accentColor.opacity(0.38), lineWidth: 1)
        )
    }

    private var iconName: String {
        switch card.kind {
        case .permission: return "hand.raised.fill"
        case .question: return "questionmark.circle.fill"
        case .plan: return "list.bullet.clipboard.fill"
        case .other: return "bolt.badge.a.fill"
        }
    }

    private func toggleOption(_ label: String, forQuestion index: Int, multi: Bool) {
        var set = selectedByQuestion[index] ?? []
        if multi {
            if set.contains(label) { set.remove(label) } else { set.insert(label) }
        } else {
            set = [label]
            otherTextByQuestion[index] = ""
        }
        selectedByQuestion[index] = set
    }

    private func answersForQuestion(_ index: Int) -> [String] {
        var result = Array(selectedByQuestion[index] ?? [])
        let custom = (otherTextByQuestion[index] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty {
            result.append(custom)
        }
        return result
    }

    private var canSubmitAllQuestions: Bool {
        card.questions.indices.allSatisfy { !answersForQuestion($0).isEmpty }
    }

    private func submitAllQuestions() {
        let answers = card.questions.indices.map { answersForQuestion($0) }
        onSubmit(AskReply(answers: answers))
    }
}
