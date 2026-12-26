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
    var onClose: (() -> Void)?

    init(
        coordinator: AgentChatCoordinator,
        workspaceAppearance: Observable<WorkspaceAppearance> = .just(.liquidGlass),
        workspaceGlassOpacity: Observable<Int> = .just(35)
    ) {
        self.coordinator = coordinator
        self.workspaceAppearance = workspaceAppearance
        self.workspaceGlassOpacity = workspaceGlassOpacity
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let rootView = AgentChatPanelView(
            coordinator: coordinator,
            theme: themeState,
            onClose: { [weak self] in self?.onClose?() }
        )
        let hosting = NSHostingView(rootView: rootView)
        hosting.translatesAutoresizingMaskIntoConstraints = false

        let container = AppearanceObservingView()
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.clear.cgColor
        container.addSubview(hosting)

        divider.wantsLayer = true
        divider.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(divider)

        NSLayoutConstraint.activate([
            divider.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            divider.topAnchor.constraint(equalTo: container.topAnchor),
            divider.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),

            hosting.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            hosting.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: container.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])

        container.onAppearanceChanged = { [weak self] in
            self?.syncTheme()
        }

        self.view = container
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
        syncTheme()
        coordinator.bootstrapIfNeeded()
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

    @State private var draft = ""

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
            composerArea
        }
        .background(theme.panelBacking)
    }

    private var hairlineDivider: some View {
        Rectangle()
            .fill(theme.hairline)
            .frame(height: 1)
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 6) {
            Menu {
                ForEach(coordinator.conversations) { conv in
                    Button {
                        coordinator.selectConversation(id: conv.id)
                    } label: {
                        HStack {
                            Text(conv.title)
                            if conv.id == coordinator.activeConversationID {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
                Divider()
                Button(Strings.AgentChat.newConversation) {
                    coordinator.createNewConversation()
                }
                if coordinator.conversations.count > 1 {
                    Button(Strings.AgentChat.deleteConversation, role: .destructive) {
                        coordinator.deleteConversation(id: coordinator.activeConversationID)
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.tint)
                    Text(activeTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.primaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize(horizontal: false, vertical: true)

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
        .padding(.horizontal, 14)
        .frame(height: 52)
    }

    private var activeTitle: String {
        coordinator.conversations.first(where: { $0.id == coordinator.activeConversationID })?.title
            ?? Strings.AgentChat.panelTitle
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
                        MessageRowView(item: item, theme: theme) { askID, reply in
                            coordinator.answerAsk(askID: askID, reply: reply)
                        }
                        .id(item.id)
                    }

                    if !coordinator.activePlanSteps.isEmpty, coordinator.isBusy {
                        PlanProgressCard(steps: coordinator.activePlanSteps, theme: theme)
                    }

                    if coordinator.isBusy {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                            Text(coordinator.statusBanner ?? Strings.AgentChat.thinking)
                                .font(.system(size: 11.5))
                                .foregroundStyle(theme.secondaryText)
                        }
                        .padding(.horizontal, 6)
                        .padding(.top, 2)
                        .id("busy-indicator")
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
            .onChange(of: coordinator.items.count) { _, _ in
                scrollToBottom(proxy)
            }
            .onChange(of: coordinator.items.last?.text) { _, _ in
                scrollToBottom(proxy)
            }
            .onChange(of: coordinator.isBusy) { _, _ in
                scrollToBottom(proxy)
            }
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.16)) {
            if coordinator.isBusy {
                proxy.scrollTo("busy-indicator", anchor: .bottom)
            } else if let lastID = coordinator.items.last?.id {
                proxy.scrollTo(lastID, anchor: .bottom)
            }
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
                bannerPill(
                    icon: "exclamationmark.triangle",
                    text: Strings.AgentChat.stuckNotice,
                    buttonTitle: Strings.AgentChat.resetSession
                ) {
                    coordinator.stopCurrentTurn()
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, hasBanner ? 6 : 0)
    }

    private var hasBanner: Bool {
        coordinator.pendingSwitchBanner != nil
            || coordinator.authRequiredProvider != nil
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

    // MARK: - Composer

    private var composerArea: some View {
        VStack(spacing: 8) {
            ZStack(alignment: .topLeading) {
                if draft.isEmpty {
                    Text(Strings.AgentChat.inputPlaceholder)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .padding(.top, 7)
                        .padding(.leading, 8)
                        .allowsHitTesting(false)
                }

                NativeChatComposerView(
                    text: $draft,
                    onSubmit: submitDraft
                )
                .frame(minHeight: 38, maxHeight: 100)
            }
            .padding(4)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
            )

            HStack(spacing: 6) {
                // Provider selector
                Menu {
                    ForEach(coordinator.discoveredCLIs) { cli in
                        Button {
                            coordinator.selectProvider(cli.kind)
                        } label: {
                            HStack {
                                Text(cli.kind.displayName)
                                if cli.kind == coordinator.selectedProvider {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(coordinator.hasInstalledCLIs ? Color.green : Color.secondary)
                            .frame(width: 6, height: 6)
                        Text(coordinator.selectedProvider.displayName)
                            .font(.system(size: 11.5, weight: .medium))
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 8.5))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                }
                .menuStyle(.borderlessButton)
                .disabled(!coordinator.hasInstalledCLIs)

                // Model selector
                if coordinator.availableModels.count > 1 {
                    Menu {
                        ForEach(coordinator.availableModels) { model in
                            Button {
                                coordinator.selectTune(model: model.id, effort: coordinator.selectedEffort)
                            } label: {
                                HStack {
                                    Text(model.name)
                                    if model.id == coordinator.selectedModel {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        Text(currentModelLabel)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.05), in: Capsule())
                    }
                    .menuStyle(.borderlessButton)
                }

                // Effort selector
                if !coordinator.availableEfforts.isEmpty {
                    Menu {
                        Button {
                            coordinator.selectTune(model: coordinator.selectedModel, effort: "")
                        } label: {
                            HStack {
                                Text(Strings.AgentChat.effortAuto)
                                if coordinator.selectedEffort.isEmpty { Image(systemName: "checkmark") }
                            }
                        }
                        ForEach(coordinator.availableEfforts, id: \.self) { level in
                            Button {
                                coordinator.selectTune(model: coordinator.selectedModel, effort: level)
                            } label: {
                                HStack {
                                    Text(level.capitalized)
                                    if coordinator.selectedEffort == level { Image(systemName: "checkmark") }
                                }
                            }
                        }
                    } label: {
                        Text(coordinator.selectedEffort.isEmpty ? Strings.AgentChat.effortAuto : coordinator.selectedEffort)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.05), in: Capsule())
                    }
                    .menuStyle(.borderlessButton)
                }

                Spacer(minLength: 4)

                if coordinator.isBusy {
                    Button {
                        coordinator.stopCurrentTurn()
                    } label: {
                        Image(systemName: "stop.circle.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(.red)
                    }
                    .buttonStyle(.plain)
                    .help(Strings.AgentChat.stopAction)
                }

                Button(action: submitDraft) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(canSend ? Color.accentColor : Color.secondary.opacity(0.4))
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .help(Strings.AgentChat.sendAction)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var canSend: Bool {
        coordinator.hasInstalledCLIs && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var currentModelLabel: String {
        coordinator.availableModels.first(where: { $0.id == coordinator.selectedModel })?.name
            ?? Strings.AgentChat.modelDefault
    }

    private func submitDraft() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, coordinator.hasInstalledCLIs else { return }
        draft = ""
        coordinator.sendMessage(text)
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
    let theme: AgentChatThemeState
    let onAnswer: (String, AskReply) -> Void

    @State private var toolsExpanded = false

    var body: some View {
        switch item.kind {
        case .user:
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

        case .assistant:
            VStack(alignment: .leading, spacing: 4) {
                if let provider = item.provider {
                    Text(provider.displayName)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(theme.subtleText)
                        .padding(.leading, 2)
                }
                markdownText(item.text)
                    .font(.system(size: 12.5))
                    .foregroundStyle(theme.primaryText)
                    .textSelection(.enabled)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(theme.assistantBubbleFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(theme.rimGradient(), lineWidth: 1)
                    )
            }
            .frame(maxWidth: .infinity, alignment: .leading)

        case .thinking:
            VStack(alignment: .leading, spacing: 4) {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { toolsExpanded.toggle() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: toolsExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                        Image(systemName: "brain")
                            .font(.system(size: 10))
                        Text(Strings.AgentChat.thinkingHeader)
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(theme.secondaryText)
                }
                .buttonStyle(.plain)

                if toolsExpanded {
                    Text(item.text)
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.secondaryText)
                        .textSelection(.enabled)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(theme.surfaceCard, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(theme.hairline, lineWidth: 1)
                        )
                }
            }
            .padding(.horizontal, 2)

        case .tools:
            VStack(alignment: .leading, spacing: 4) {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { toolsExpanded.toggle() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: toolsExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                        Text(Strings.AgentChat.toolsSummary(item.toolCount))
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(theme.secondaryText)
                }
                .buttonStyle(.plain)

                if toolsExpanded {
                    VStack(alignment: .leading, spacing: 4) {
                        if !item.toolSteps.isEmpty {
                            ForEach(item.toolSteps) { step in
                                HStack(spacing: 5) {
                                    toolStatusIcon(step.status)
                                    Text(step.title)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(theme.secondaryText)
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                }
                            }
                        } else {
                            ForEach(Array(item.toolLabels.enumerated()), id: \.offset) { _, label in
                                Text("• \(label)")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(theme.secondaryText)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                        }
                    }
                    .padding(.leading, 12)
                }
            }
            .padding(.horizontal, 2)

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

    private func markdownText(_ text: String) -> Text {
        if let attributed = try? AttributedString(
            markdown: text,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return Text(attributed)
        }
        return Text(text)
    }
}

// MARK: - Ask / Approval Card

private struct AskCardView: View {
    let card: AskCard
    let theme: AgentChatThemeState
    let onSubmit: (AskReply) -> Void

    @State private var selectedByQuestion: [Int: Set<String>] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: iconName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(card.isResolved ? Color.secondary : Color.accentColor)
                Text(card.title.isEmpty ? Strings.AgentChat.permissionTitle : card.title)
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                if card.isResolved {
                    Text(Strings.AgentChat.resolvedBadge)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }

            if !card.detail.isEmpty {
                ScrollView {
                    Text(card.detail)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 110)
            }

            if card.kind == .question, !card.questions.isEmpty {
                ForEach(Array(card.questions.enumerated()), id: \.element.id) { index, q in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(q.question)
                            .font(.system(size: 12, weight: .medium))
                        ForEach(q.options) { opt in
                            let chosen = selectedByQuestion[index]?.contains(opt.label) == true
                            Button {
                                toggleOption(opt.label, forQuestion: index, multi: q.multiSelect)
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 12))
                                        .foregroundStyle(chosen ? Color.accentColor : .secondary)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(opt.label).font(.system(size: 11.5))
                                        if !opt.description.isEmpty {
                                            Text(opt.description)
                                                .font(.system(size: 10.5))
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(
                                    (chosen ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04)),
                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                )
                            }
                            .buttonStyle(.plain)
                            .disabled(card.isResolved)
                        }
                    }
                }

                if !card.isResolved {
                    Button(Strings.AgentChat.submitAnswers) {
                        let answers = card.questions.indices.map { idx in
                            Array(selectedByQuestion[idx] ?? [])
                        }
                        onSubmit(AskReply(answers: answers))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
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
        }
        selectedByQuestion[index] = set
    }
}

// MARK: - Native AppKit Composer (Full IME + Keyboard Focus Support)

private struct NativeChatComposerView: NSViewRepresentable {
    @Binding var text: String
    let onSubmit: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = ComposerScrollView(frame: NSRect(x: 0, y: 0, width: 280, height: 38))
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        let textView = ComposerNSTextView(frame: NSRect(x: 0, y: 0, width: 280, height: 38))
        textView.delegate = context.coordinator
        textView.onSubmit = { [weak coordinator = context.coordinator] in
            coordinator?.parent.onSubmit()
        }
        textView.isEditable = true
        textView.isSelectable = true
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.usesFindBar = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.drawsBackground = false
        textView.font = .systemFont(ofSize: 12.5)
        textView.textColor = .labelColor
        textView.insertionPointColor = .controlAccentColor
        textView.textContainerInset = NSSize(width: 4, height: 6)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.minSize = NSSize(width: 0, height: 36)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 280, height: CGFloat.greatestFiniteMagnitude)
        textView.string = text

        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? ComposerNSTextView else { return }
        textView.onSubmit = { [weak coordinator = context.coordinator] in
            coordinator?.parent.onSubmit()
        }
        if !textView.hasMarkedText(), textView.string != text {
            textView.string = text
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NativeChatComposerView

        init(_ parent: NativeChatComposerView) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            if parent.text != textView.string {
                parent.text = textView.string
            }
        }
    }
}

private final class ComposerScrollView: NSScrollView {
    override func mouseDown(with event: NSEvent) {
        if let tv = documentView as? NSTextView {
            if !NSApp.isActive { NSApp.activate() }
            window?.makeKeyAndOrderFront(nil)
            window?.makeFirstResponder(tv)
        }
        super.mouseDown(with: event)
    }

    override func layout() {
        super.layout()
        if let tv = documentView as? NSTextView {
            let targetWidth = max(contentSize.width, 1)
            let targetHeight = max(contentSize.height, 36)
            if abs(tv.frame.width - targetWidth) > 0.5 {
                tv.frame.size.width = targetWidth
            }
            if tv.minSize.height != targetHeight {
                tv.minSize = NSSize(width: 0, height: targetHeight)
            }
        }
    }
}

private final class ComposerNSTextView: NSTextView {
    var onSubmit: (() -> Void)?

    override var acceptsFirstResponder: Bool { true }

    override func mouseDown(with event: NSEvent) {
        if !NSApp.isActive {
            NSApp.activate()
        }
        window?.makeKeyAndOrderFront(nil)
        if window?.firstResponder !== self {
            window?.makeFirstResponder(self)
        }
        super.mouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let isReturn = event.keyCode == 36 || event.keyCode == 76
        if isReturn && !hasMarkedText() && !flags.contains(.shift) && !flags.contains(.option) && !flags.contains(.control) && !flags.contains(.command) {
            onSubmit?()
            return
        }
        super.keyDown(with: event)
    }
}
