//
//  AgentChatPanelViewController.swift
//  Calendr
//
//  Native AppKit container hosting the SwiftUI leaf view for Margin's built-in
//  local CLI AI assistant sidebar.
//  Public macOS APIs only.
//

import AppKit
import RxSwift
import SwiftUI

final class AgentChatPanelViewController: NSViewController {
    private let coordinator: AgentChatCoordinator
    private let themeState = AgentChatThemeState()
    private let workspaceAppearance: Observable<WorkspaceAppearance>
    private let workspaceGlassOpacity: Observable<Int>
    private let disposeBag = DisposeBag()
    private let divider = NSView()
    private var hostingView: NSHostingView<AgentChatPanelView>?
    private var isExpanded: Bool
    private var isHostWindowVisible = true
    var onClose: (() -> Void)?
    var onRevealMarginEntry: ((MarginActionEntry) -> Void)?

    var isHostingViewMounted: Bool { hostingView != nil }

    init(
        coordinator: AgentChatCoordinator,
        workspaceAppearance: Observable<WorkspaceAppearance> = .just(.liquidGlass),
        workspaceGlassOpacity: Observable<Int> = .just(35),
        initiallyExpanded: Bool = true
    ) {
        self.coordinator = coordinator
        self.workspaceAppearance = workspaceAppearance
        self.workspaceGlassOpacity = workspaceGlassOpacity
        self.isExpanded = initiallyExpanded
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

        divider.wantsLayer = true
        divider.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(divider)

        NSLayoutConstraint.activate([
            divider.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            divider.topAnchor.constraint(equalTo: container.topAnchor),
            divider.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1)
        ])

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
        } else {
            unmountHostingView()
        }
    }

    private func mountHostingViewIfNeeded() {
        guard hostingView == nil, isViewLoaded else { return }
        let rootView = AgentChatPanelView(
            coordinator: coordinator,
            theme: themeState,
            onClose: { [weak self] in self?.onClose?() },
            onRevealMarginEntry: { [weak self] entry in self?.onRevealMarginEntry?(entry) }
        )
        let hosting = NSHostingView(rootView: rootView)
        hosting.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            hosting.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: view.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        hostingView = hosting
    }

    private func unmountHostingView() {
        guard let hosting = hostingView else { return }
        hosting.removeFromSuperview()
        hostingView = nil
    }

    private func syncTheme() {
        let isDark = MarginTheme.isDark(view.effectiveAppearance)
        themeState.isDark = isDark
        divider.layer?.backgroundColor = MarginTheme.hairlineColor(isDark: isDark).cgColor
    }
}

// MARK: - SwiftUI Leaf Views

private struct AgentChatPanelView: View {
    @Bindable var coordinator: AgentChatCoordinator
    let theme: AgentChatThemeState
    let onClose: () -> Void
    let onRevealMarginEntry: (MarginActionEntry) -> Void

    @State private var isPinnedToBottom = true
    @State private var forceScrollToken = 0

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            hairlineDivider

            if !coordinator.hasInstalledCLIs && !coordinator.isDiscovering && coordinator.items.isEmpty {
                noCLIEmptyState
            } else if coordinator.items.isEmpty {
                starterEmptyState
            } else {
                messageList
            }

            actionBanners
            AgentChatComposerCard(coordinator: coordinator, theme: theme)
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

    private var hairlineDivider: some View {
        Rectangle()
            .fill(theme.hairline)
            .frame(height: 1)
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 6) {
            AgentConversationHeaderButton(coordinator: coordinator, theme: theme)

            Spacer(minLength: 4)

            HeaderIconButton(
                systemName: "square.and.pencil",
                help: Strings.AgentChat.newConversation,
                theme: theme
            ) {
                coordinator.createNewConversation()
            }

            HeaderIconButton(
                systemName: "arrow.clockwise",
                help: Strings.AgentChat.rescanCLIs,
                theme: theme,
                isSpinning: coordinator.isDiscovering
            ) {
                coordinator.refreshInstalledCLIs(forceRefresh: true)
            }

            HeaderIconButton(
                systemName: "xmark",
                help: Strings.AgentChat.closePanel,
                theme: theme,
                action: onClose
            )
        }
        .padding(.horizontal, 12)
        .frame(height: 52)
    }

    // MARK: - Empty States

    private var noCLIEmptyState: some View {
        VStack(spacing: 12) {
            Spacer()
            ZStack {
                Circle()
                    .fill(theme.surfaceCard)
                    .frame(width: 52, height: 52)
                    .overlay(Circle().strokeBorder(theme.rimGradient(), lineWidth: 1))
                Image(systemName: "terminal")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(theme.secondaryText)
            }
            Text(Strings.AgentChat.noCLITitle)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(theme.primaryText)
            Text(Strings.AgentChat.noCLISubtitle)
                .font(.system(size: 12))
                .foregroundStyle(theme.secondaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)

            Button(Strings.AgentChat.rescanCLIs) {
                coordinator.refreshInstalledCLIs(forceRefresh: true)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var starterEmptyState: some View {
        VStack(spacing: 14) {
            Spacer()
            ZStack {
                Circle()
                    .fill(Color.accentColor.opacity(theme.isDark ? 0.16 : 0.12))
                    .frame(width: 48, height: 48)
                    .overlay(Circle().strokeBorder(Color.accentColor.opacity(0.28), lineWidth: 1))
                Image(systemName: "sparkles")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(Color.accentColor)
            }
            VStack(spacing: 5) {
                Text(Strings.AgentChat.emptyTitle)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(theme.primaryText)
                Text(Strings.AgentChat.emptySubtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.secondaryText)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 22)
            }

            VStack(spacing: 8) {
                StarterPromptCard(prompt: Strings.AgentChat.starterPlanDay, theme: theme) {
                    coordinator.sendMessage(Strings.AgentChat.starterPlanDay)
                }
                StarterPromptCard(prompt: Strings.AgentChat.starterOrganizeInbox, theme: theme) {
                    coordinator.sendMessage(Strings.AgentChat.starterOrganizeInbox)
                }
                StarterPromptCard(prompt: Strings.AgentChat.starterWeeklyFocus, theme: theme) {
                    coordinator.sendMessage(Strings.AgentChat.starterWeeklyFocus)
                }
            }
            .padding(.top, 4)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 16)
    }

    // MARK: - Message Stream

    private var messageList: some View {
        ScrollViewReader { proxy in
            ZStack(alignment: .bottomTrailing) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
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

                        ForEach(coordinator.items) { item in
                            MessageRowView(
                                item: item,
                                isLastItem: item.id == coordinator.items.last?.id,
                                isTurnBusy: coordinator.isBusy,
                                theme: theme,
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
                                onApplyMarginPreview: {
                                    coordinator.applyMarginPreviewCard(itemID: item.id)
                                },
                                onDismissMarginPreview: {
                                    coordinator.dismissMarginPreviewCard(itemID: item.id)
                                },
                                onUndoMarginAction: {
                                    coordinator.undoMarginActionCard(itemID: item.id)
                                },
                                onRevealMarginEntry: onRevealMarginEntry
                            )
                            .id(item.id)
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
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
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
                    .padding(.trailing, 14)
                    .padding(.bottom, 10)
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

    // MARK: - Action Banners

    @ViewBuilder
    private var actionBanners: some View {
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
            if coordinator.isBusy {
                ActiveTurnStatusBar(
                    startedAt: coordinator.turnStartedAt ?? Date(),
                    label: coordinator.activeStepSummary ?? coordinator.statusBanner ?? Strings.AgentChat.thinking,
                    theme: theme
                )
            }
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

// MARK: - Header & Starter Components

private struct HeaderIconButton: View {
    let systemName: String
    let help: String
    let theme: AgentChatThemeState
    var isSpinning: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(isHovered ? theme.primaryText : theme.secondaryText)
                .frame(width: 26, height: 26)
                .background(
                    isHovered ? theme.pillHoverBackground : Color.clear,
                    in: Circle()
                )
                .overlay(
                    Circle()
                        .strokeBorder(isHovered ? theme.hairline : Color.clear, lineWidth: 1)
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
    let prompt: String
    let theme: AgentChatThemeState
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(prompt)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.primaryText)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(isHovered ? theme.primaryText : theme.secondaryText)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                isHovered ? theme.surfaceCardHover : theme.surfaceCard,
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(theme.rimGradient(hovered: isHovered), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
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
            ForEach(steps) { step in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: iconFor(status: step.status))
                        .font(.system(size: 10))
                        .foregroundStyle(colorFor(status: step.status))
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

private struct MessageRowView: View {
    let item: ChatMessageItem
    let isLastItem: Bool
    let isTurnBusy: Bool
    let theme: AgentChatThemeState
    let canRegenerate: Bool
    let onAnswer: (String, AskReply) -> Void
    let onRegenerate: () -> Void
    let onEditResend: (String) -> Void
    let onApplyMarginPreview: () -> Void
    let onDismissMarginPreview: () -> Void
    let onUndoMarginAction: () -> Void
    let onRevealMarginEntry: (MarginActionEntry) -> Void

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
                        Spacer(minLength: 32)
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
            VStack(alignment: .leading, spacing: 4) {
                if let provider = item.provider {
                    Text(provider.displayName)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(theme.subtleText)
                        .padding(.leading, 2)
                }
                AgentMarkdownView(text: item.text, theme: theme)
                    .textSelection(.enabled)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 9)
                    .background(theme.assistantBubbleFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(theme.rimGradient(), lineWidth: 1)
                    )

                HStack(spacing: 6) {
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
                .padding(.leading, 4)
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
            ToolStepsCardView(item: item, theme: theme)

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
                    onApplyPreview: onApplyMarginPreview,
                    onDismissPreview: onDismissMarginPreview,
                    onUndoOperation: onUndoMarginAction,
                    onRevealEntry: onRevealMarginEntry
                )
            }
        }
    }

    @ViewBuilder
    private func toolStatusIcon(_ status: ToolStepStatus) -> some View {
        switch status {
        case .running:
            ProgressView()
                .controlSize(.mini)
                .scaleEffect(0.65)
                .frame(width: 11, height: 11)
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 10))
                .foregroundStyle(theme.healthyGreen)
        case .failed:
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 10))
                .foregroundStyle(theme.stopButtonFill)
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
                ForEach(Array(card.questions.enumerated()), id: \.element.id) { index, q in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(q.question)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(theme.primaryText)
                        ForEach(q.options) { opt in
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
                    ForEach(card.options) { opt in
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
