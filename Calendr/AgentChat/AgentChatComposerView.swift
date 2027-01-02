//
//  AgentChatComposerView.swift
//  Calendr
//
//  Auto-sizing native AppKit NSTextView chat composer integrated into a unified
//  Margin Liquid Glass card with drag-to-resize handle, single-slot send/stop/queue
//  button, permission mode toggle pill, Esc interrupt, Up/Down input history recall,
//  and per-conversation draft persistence.
//  Public macOS APIs only.
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Input History Navigation Helper

struct ComposerHistoryNavigator: Equatable, Sendable {
    private var snapshotHistory: [String] = []
    private var savedDraft: String = ""
    private var cursorIndex: Int?

    var isBrowsing: Bool { cursorIndex != nil }

    mutating func reset() {
        snapshotHistory = []
        savedDraft = ""
        cursorIndex = nil
    }

    /// Steps backward (`direction = -1`, ArrowUp) or forward (`direction = +1`, ArrowDown)
    /// through previously sent prompts while keeping the unsent draft at the end.
    mutating func step(direction: Int, currentText: String, history: [String]) -> String? {
        if cursorIndex == nil {
            guard direction < 0, !history.isEmpty else { return nil }
            snapshotHistory = history
            savedDraft = currentText
            let nextIdx = snapshotHistory.count - 1
            cursorIndex = nextIdx
            return snapshotHistory[nextIdx]
        }

        guard let currentIdx = cursorIndex else { return nil }
        let targetIdx = currentIdx + direction
        if targetIdx < 0 {
            return snapshotHistory.first
        }
        if targetIdx >= snapshotHistory.count {
            let restored = savedDraft
            reset()
            return restored
        }
        cursorIndex = targetIdx
        return snapshotHistory[targetIdx]
    }
}

// MARK: - Unified Composer Card

struct AgentChatComposerCard: View {
    @Bindable var coordinator: AgentChatCoordinator
    let theme: AgentChatThemeState

    @State private var draft = ""
    @State private var pendingAttachments: [ChatAttachmentMeta] = []
    @State private var selectedSlash: AgentComposerSlashSelection?
    @State private var selectedContexts: [AgentContextReference] = []
    @State private var showContextPopover = false
    @State private var wasMentionQueryActive = false
    @State private var menuSelectedIndex = 0
    @State private var menuDismissedForText: String?
    @State private var isDropTargeted = false
    @State private var measuredHeight: CGFloat = 32
    @State private var customHeight: CGFloat?
    @State private var dragStartHeight: CGFloat?
    @State private var isResizeHovered = false
    @State private var hasPushedResizeCursor = false
    @State private var isComposerFocused = false
    @State private var historyNavigator = ComposerHistoryNavigator()
    @State private var isApplyingHistoryStep = false
    @State private var loadedConversationID = ""
    @State private var externalTextRevision: UInt64 = 0
    @State private var focusRequestRevision: UInt64 = 0

    private let minAutoHeight: CGFloat = 32
    private let maxAutoHeight: CGFloat = 128
    private let minCustomHeight: CGFloat = 34
    private let maxCustomHeight: CGFloat = 240

    var body: some View {
        VStack(spacing: 6) {
            if !coordinator.queuedMessages.isEmpty {
                queuedMessagesBar
            }

            activeFloatingMenu

            VStack(spacing: 0) {
                resizeHandle
                composerCardBox
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 2)
        .padding(.bottom, 10)
        .onAppear {
            syncDraftForConversation(coordinator.activeConversationID)
            consumeContextHandoffIfNeeded()
        }
        .onChange(of: coordinator.activeConversationID) { _, nextID in
            syncDraftForConversation(nextID)
        }
        .onChange(of: coordinator.composerDraftInjection?.id) { _, _ in
            guard let injected = coordinator.composerDraftInjection else { return }
            historyNavigator.reset()
            draft = injected.text
            externalTextRevision &+= 1
            coordinator.composerDraftInjection = nil
        }
        .onChange(of: coordinator.composerContextHandoff?.id) { _, _ in
            consumeContextHandoffIfNeeded()
        }
        .onChange(of: draft) { _, newValue in
            guard loadedConversationID == coordinator.activeConversationID else { return }
            if !isApplyingHistoryStep, historyNavigator.isBrowsing {
                historyNavigator.reset()
            }
            if menuDismissedForText != newValue {
                menuDismissedForText = nil
                menuSelectedIndex = 0
            }
            let mentionActive = AgentContextMentionKind.extractQuery(from: newValue) != nil
            if mentionActive && !wasMentionQueryActive {
                coordinator.refreshMentionableEntities()
            }
            wasMentionQueryActive = mentionActive
            coordinator.saveDraftForActiveConversation(newValue, attachments: pendingAttachments)
        }
        .onChange(of: showContextPopover) { _, open in
            if open {
                coordinator.refreshMentionableEntities()
            }
        }
        .onChange(of: pendingAttachments) { _, newAtts in
            guard loadedConversationID == coordinator.activeConversationID else { return }
            coordinator.saveDraftForActiveConversation(draft, attachments: newAtts)
        }
        .onChange(of: selectedSlash) { _, newSlash in
            guard loadedConversationID == coordinator.activeConversationID else { return }
            coordinator.composerSelectedSlash = newSlash
        }
        .onChange(of: selectedContexts) { _, newContexts in
            guard loadedConversationID == coordinator.activeConversationID else { return }
            coordinator.composerSelectedContexts = newContexts
        }
    }

    private var activeSlashItems: [AgentSlashCommandItem] {
        guard menuDismissedForText != draft,
              let query = AgentSlashMatcher.extractQuery(from: draft) else {
            return []
        }
        return AgentSlashMatcher.match(query: query, skills: coordinator.discoveredSkills)
    }

    private var activeContextItems: [AgentContextReference] {
        guard menuDismissedForText != draft,
              activeSlashItems.isEmpty,
              let query = AgentContextMentionKind.extractQuery(from: draft) else {
            return []
        }
        return AgentContextMentionMatcher.match(query: query, entities: coordinator.mentionableEntities)
    }

    @ViewBuilder
    private var activeFloatingMenu: some View {
        let slash = activeSlashItems
        if !slash.isEmpty {
            let visibleCount = min(slash.count, SlashCommandMenuView.maxVisibleItems)
            let safeIdx = min(menuSelectedIndex, max(0, visibleCount - 1))
            SlashCommandMenuView(items: slash, selectedIndex: safeIdx, theme: theme) { item in
                pickSlashCommand(item)
            }
        } else {
            let ctxs = activeContextItems
            if !ctxs.isEmpty {
                let visibleCount = min(ctxs.count, AgentContextMentionMatcher.maxVisibleItems)
                let safeIdx = min(menuSelectedIndex, max(0, visibleCount - 1))
                ContextMentionMenuView(items: ctxs, selectedIndex: safeIdx, theme: theme) { ctx in
                    pickContextMention(ctx, stripFromDraft: true)
                }
            }
        }
    }

    private var composerCardBox: some View {
        let bgColor = isComposerFocused ? theme.composerFocusedSurface : theme.composerSurface
        let borderColor: Color = isDropTargeted
            ? Color.accentColor
            : (isComposerFocused ? Color.accentColor.opacity(0.45) : theme.hairline)
        let borderStyle = StrokeStyle(lineWidth: isDropTargeted ? 1.5 : 1, dash: isDropTargeted ? [5, 3] : [])

        return VStack(spacing: 4) {
            if selectedSlash != nil || !selectedContexts.isEmpty {
                ComposerActiveTagsBar(
                    selectedSlash: selectedSlash,
                    selectedContexts: selectedContexts,
                    theme: theme,
                    onRemoveSlash: { selectedSlash = nil },
                    onRemoveContext: { ctx in selectedContexts.removeAll { $0 == ctx } }
                )
            }
            if !pendingAttachments.isEmpty {
                ComposerAttachmentStrip(attachments: pendingAttachments, theme: theme) { id in
                    if let removed = pendingAttachments.first(where: { $0.id == id }) {
                        coordinator.removePendingAttachmentFile(path: removed.path)
                    }
                    pendingAttachments.removeAll { $0.id == id }
                }
            }
            editorRegion
            bottomToolbar
        }
        .background(bgColor, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(borderColor, style: borderStyle)
        )
        .overlay { dropOverlay }
        .onDrop(of: [.fileURL, .image], isTargeted: $isDropTargeted) { providers in
            handleDroppedProviders(providers)
        }
    }

    private var editorPlaceholder: String {
        if selectedSlash == .builtin("summary") {
            return Strings.AgentChat.slashSummaryPlaceholder
        }
        if selectedSlash == .builtin("resume") {
            return Strings.AgentChat.slashResumePlaceholder
        }
        return Strings.AgentChat.inputPlaceholder
    }

    private var editorRegion: some View {
        ZStack(alignment: .topLeading) {
            if draft.isEmpty {
                Text(editorPlaceholder)
                    .font(.system(size: 12.5))
                    .foregroundStyle(theme.subtleText)
                    .padding(.leading, 11)
                    .padding(.top, 7)
                    .allowsHitTesting(false)
            }

            AutoSizingChatTextView(
                text: $draft,
                externalTextRevision: externalTextRevision,
                focusRequestRevision: focusRequestRevision,
                conversationID: coordinator.activeConversationID,
                isDark: theme.isDark,
                minHeight: minAutoHeight,
                maxHeight: customHeight ?? maxAutoHeight,
                isCustomHeight: customHeight != nil,
                onMeasuredHeightChange: { height in
                    let clamped = max(minAutoHeight, min(maxAutoHeight, height))
                    if abs(measuredHeight - clamped) > 0.5 {
                        measuredHeight = clamped
                    }
                },
                onFocusChange: { focused in
                    if isComposerFocused != focused {
                        withAnimation(.easeOut(duration: 0.14)) {
                            isComposerFocused = focused
                        }
                    }
                },
                onSubmit: submitDraft,
                onEscape: handleEscape,
                onHistoryStep: handleHistoryStep,
                onPasteAttachments: handlePasteboardAttachments,
                onMenuKey: handleMenuKey,
                onBackspaceAtStart: handleBackspaceAtStart
            )
            .frame(height: activeEditorHeight)
        }
    }

    private var bottomToolbar: some View {
        HStack(spacing: 5) {
            Button(action: openFilePicker) {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.secondaryText)
                    .frame(width: 22, height: 22)
                    .background(theme.pillBackground, in: Circle())
                    .overlay(Circle().strokeBorder(theme.hairline, lineWidth: 1))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help(Strings.AgentChat.attachFiles)

            Button {
                showContextPopover.toggle()
            } label: {
                Text("@")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(selectedContexts.isEmpty ? theme.secondaryText : Color.accentColor)
                    .frame(width: 22, height: 22)
                    .background(
                        selectedContexts.isEmpty ? theme.pillBackground : Color.accentColor.opacity(0.14),
                        in: Circle()
                    )
                    .overlay(
                        Circle().strokeBorder(
                            selectedContexts.isEmpty ? theme.hairline : Color.accentColor.opacity(0.35),
                            lineWidth: 1
                        )
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help(Strings.AgentChat.contextTriggerHelp)
            .popover(isPresented: $showContextPopover, arrowEdge: .top) {
                ContextMentionPopoverView(entities: coordinator.mentionableEntities, theme: theme) { ctx in
                    pickContextMention(ctx, stripFromDraft: false)
                    showContextPopover = false
                }
            }

            AgentModelTriggerPill(coordinator: coordinator, theme: theme)
                .layoutPriority(1)

            PermissionModePill(
                askBeforeAct: coordinator.askBeforeAct,
                theme: theme
            ) {
                coordinator.setAskBeforeAct(!coordinator.askBeforeAct)
            }
            .fixedSize()

            Spacer(minLength: 2)

            primaryActionButton
                .fixedSize()
                .layoutPriority(2)
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 7)
        .padding(.top, 2)
    }

    @ViewBuilder
    private var dropOverlay: some View {
        if isDropTargeted {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color.accentColor.opacity(0.1))
                .overlay(
                    HStack(spacing: 6) {
                        Image(systemName: "paperclip")
                        Text(Strings.AgentChat.dropFilesHint)
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                )
                .allowsHitTesting(false)
        }
    }

    private var activeEditorHeight: CGFloat {
        if let customHeight {
            return max(minCustomHeight, min(maxCustomHeight, customHeight))
        }
        return max(minAutoHeight, min(maxAutoHeight, measuredHeight))
    }

    private var hasDraft: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !pendingAttachments.isEmpty
            || selectedSlash != nil
            || !selectedContexts.isEmpty
    }

    private var canSend: Bool {
        coordinator.hasInstalledCLIs && hasDraft
    }

    // MARK: - Drag Resize Handle

    private var resizeHandle: some View {
        ZStack {
            Color.clear
                .frame(height: 10)
                .contentShape(Rectangle())
            Capsule()
                .fill(isResizeHovered || dragStartHeight != nil ? theme.elevatedHairline : theme.hairline.opacity(0.55))
                .frame(width: isResizeHovered || dragStartHeight != nil ? 34 : 24, height: 3)
                .animation(.easeOut(duration: 0.14), value: isResizeHovered)
        }
        .onHover { hovering in
            isResizeHovered = hovering
            if hovering {
                if !hasPushedResizeCursor {
                    hasPushedResizeCursor = true
                    NSCursor.resizeUpDown.push()
                }
            } else if hasPushedResizeCursor {
                hasPushedResizeCursor = false
                NSCursor.pop()
            }
        }
        .onDisappear {
            if hasPushedResizeCursor {
                hasPushedResizeCursor = false
                NSCursor.pop()
            }
        }
        .onTapGesture(count: 2) {
            withAnimation(.easeOut(duration: 0.16)) {
                customHeight = nil
            }
        }
        .gesture(
            DragGesture(minimumDistance: 2)
                .onChanged { value in
                    if dragStartHeight == nil {
                        dragStartHeight = activeEditorHeight
                    }
                    let base = dragStartHeight ?? activeEditorHeight
                    let proposed = base - value.translation.height
                    customHeight = max(minCustomHeight, min(maxCustomHeight, proposed))
                }
                .onEnded { _ in
                    dragStartHeight = nil
                }
        )
    }

    // MARK: - Queued Messages Strip

    private var queuedMessagesBar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: "text.badge.plus")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text(Strings.AgentChat.queuedCount(coordinator.queuedMessages.count))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(theme.secondaryText)
                Spacer()
            }
            ForEach(Array(coordinator.queuedMessages.enumerated()), id: \.offset) { index, _ in
                HStack(spacing: 6) {
                    Text(coordinator.queuedDisplayLabel(at: index))
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.primaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    Button {
                        coordinator.removeQueuedMessage(at: index)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(theme.secondaryText)
                            .frame(width: 18, height: 18)
                            .background(theme.pillBackground, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help(Strings.AgentChat.queueCancel)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(theme.surfaceCard, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(theme.hairline, lineWidth: 1)
                )
            }
        }
    }

    // MARK: - Single-Slot Primary Action Button

    @ViewBuilder
    private var primaryActionButton: some View {
        if coordinator.isBusy && !hasDraft {
            Button {
                coordinator.stopCurrentTurn()
            } label: {
                ZStack {
                    Circle()
                        .fill(theme.stopButtonFill)
                        .frame(width: 26, height: 26)
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .fill(Color.white)
                        .frame(width: 9, height: 9)
                }
            }
            .buttonStyle(.plain)
            .help(Strings.AgentChat.stopAction)
        } else {
            let active = canSend
            Button(action: submitDraft) {
                ZStack {
                    Circle()
                        .fill(active ? Color.accentColor : theme.pillBackground)
                        .frame(width: 26, height: 26)
                        .overlay(
                            Circle()
                                .strokeBorder(active ? Color.clear : theme.hairline, lineWidth: 1)
                        )
                    Image(systemName: coordinator.isBusy ? "arrow.up.to.line" : "arrow.up")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(active ? Color.white : theme.subtleText)
                }
            }
            .buttonStyle(.plain)
            .disabled(!active)
            .help(coordinator.isBusy ? Strings.AgentChat.queueSendAction : Strings.AgentChat.sendAction)
        }
    }

    // MARK: - Actions

    private func syncDraftForConversation(_ conversationID: String) {
        loadedConversationID = conversationID
        historyNavigator.reset()
        let saved = coordinator.loadDraftPayloadForActiveConversation()
        let savedText = saved?.text ?? ""
        let savedAtts = saved?.attachments ?? []
        if draft != savedText {
            draft = savedText
        }
        externalTextRevision &+= 1
        if pendingAttachments != savedAtts {
            pendingAttachments = savedAtts
        }
        selectedSlash = coordinator.composerSelectedSlash
        selectedContexts = coordinator.composerSelectedContexts
    }

    private func consumeContextHandoffIfNeeded() {
        guard let handoff = coordinator.composerContextHandoff else { return }
        coordinator.composerContextHandoff = nil
        let ref = AgentContextReference.entity(handoff.entity)
        if !selectedContexts.contains(ref) {
            selectedContexts.append(ref)
        }
        if let slash = handoff.slash {
            selectedSlash = slash
        }
        if let text = handoff.draftText {
            historyNavigator.reset()
            draft = text
            externalTextRevision &+= 1
        }
        focusRequestRevision &+= 1
    }

    private func submitDraft() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let atts = pendingAttachments
        let slash = selectedSlash
        let contexts = selectedContexts
        guard (!text.isEmpty || !atts.isEmpty || slash != nil || !contexts.isEmpty), coordinator.hasInstalledCLIs else { return }
        draft = ""
        externalTextRevision &+= 1
        pendingAttachments = []
        selectedSlash = nil
        selectedContexts = []
        coordinator.composerSelectedSlash = nil
        coordinator.composerSelectedContexts = []
        historyNavigator.reset()
        coordinator.sendMessage(text, attachments: atts, slashSelection: slash, contexts: contexts)
    }

    private func pickSlashCommand(_ item: AgentSlashCommandItem) {
        draft = ""
        externalTextRevision &+= 1
        menuSelectedIndex = 0
        menuDismissedForText = nil
        if item.isBuiltin && !item.acceptsArguments {
            coordinator.executeBuiltinSlashCommand(item.name)
        } else {
            selectedSlash = item.isBuiltin ? .builtin(item.name) : .skill(item.name)
            focusRequestRevision &+= 1
        }
    }

    private func pickContextMention(_ ctx: AgentContextReference, stripFromDraft: Bool) {
        if stripFromDraft {
            draft = AgentContextMentionKind.removingTrailingQuery(from: draft)
            externalTextRevision &+= 1
        }
        menuSelectedIndex = 0
        menuDismissedForText = nil
        if !selectedContexts.contains(ctx) {
            selectedContexts.append(ctx)
        }
        focusRequestRevision &+= 1
    }

    private func handleMenuKey(_ action: ComposerMenuKeyAction) -> Bool {
        let slash = activeSlashItems
        if !slash.isEmpty {
            let count = min(slash.count, SlashCommandMenuView.maxVisibleItems)
            switch action {
            case .up:
                menuSelectedIndex = (menuSelectedIndex - 1 + count) % count
            case .down:
                menuSelectedIndex = (menuSelectedIndex + 1) % count
            case .confirm:
                pickSlashCommand(slash[min(menuSelectedIndex, count - 1)])
            case .dismiss:
                menuDismissedForText = draft
            }
            return true
        }
        let ctxs = activeContextItems
        if !ctxs.isEmpty {
            let count = min(ctxs.count, AgentContextMentionMatcher.maxVisibleItems)
            switch action {
            case .up:
                menuSelectedIndex = (menuSelectedIndex - 1 + count) % count
            case .down:
                menuSelectedIndex = (menuSelectedIndex + 1) % count
            case .confirm:
                pickContextMention(ctxs[min(menuSelectedIndex, count - 1)], stripFromDraft: true)
            case .dismiss:
                menuDismissedForText = draft
            }
            return true
        }
        return false
    }

    private func handleBackspaceAtStart() -> Bool {
        if let _ = selectedContexts.popLast() {
            return true
        }
        if selectedSlash != nil {
            selectedSlash = nil
            return true
        }
        return false
    }

    private func openFilePicker() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.image, .pdf, .plainText, .json, .sourceCode, .data]
        guard panel.runModal() == .OK else { return }
        let added = coordinator.attachFromURLs(panel.urls)
        pendingAttachments.append(contentsOf: added)
    }

    private func handlePasteboardAttachments(_ pasteboard: NSPasteboard) -> Bool {
        let added = coordinator.attachFromPasteboard(pasteboard)
        guard !added.isEmpty else { return false }
        pendingAttachments.append(contentsOf: added)
        return true
    }

    private func handleDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                accepted = true
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    let url: URL?
                    if let data = item as? Data {
                        url = URL(dataRepresentation: data, relativeTo: nil)
                    } else if let u = item as? URL {
                        url = u
                    } else {
                        url = nil
                    }
                    guard let url else { return }
                    DispatchQueue.main.async {
                        let added = coordinator.attachFromURLs([url])
                        pendingAttachments.append(contentsOf: added)
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                accepted = true
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    guard let data else { return }
                    DispatchQueue.main.async {
                        if let added = coordinator.attachImageData(data, suggestedName: provider.suggestedName) {
                            pendingAttachments.append(added)
                        }
                    }
                }
            }
        }
        return accepted
    }

    private func handleEscape() {
        if coordinator.isBusy {
            coordinator.stopCurrentTurn()
        }
    }

    private func handleHistoryStep(_ direction: Int) -> Bool {
        guard let recalled = historyNavigator.step(
            direction: direction,
            currentText: draft,
            history: coordinator.inputHistory
        ) else {
            return false
        }
        isApplyingHistoryStep = true
        draft = recalled
        externalTextRevision &+= 1
        DispatchQueue.main.async {
            isApplyingHistoryStep = false
        }
        return true
    }
}

// MARK: - Attachment Preview Strip

private struct ComposerAttachmentStrip: View {
    let attachments: [ChatAttachmentMeta]
    let theme: AgentChatThemeState
    let onRemove: (String) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(attachments) { att in
                    ZStack(alignment: .topTrailing) {
                        if att.kind == "image" {
                            AgentAsyncThumbnailView(
                                path: att.path,
                                size: 48,
                                cornerRadius: 8,
                                strokeColor: theme.hairline,
                                placeholderColor: theme.surfaceCard
                            )
                        } else {
                            VStack(spacing: 2) {
                                Text(fileExtBadge(att.name))
                                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                                    .foregroundStyle(Color.accentColor)
                                Text(att.name)
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(theme.secondaryText)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .padding(.horizontal, 6)
                            .frame(width: 74, height: 48)
                            .background(theme.surfaceCard, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(theme.hairline, lineWidth: 1)
                            )
                        }

                        Button {
                            onRemove(att.id)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(theme.primaryText, theme.popoverSurface)
                        }
                        .buttonStyle(.plain)
                        .offset(x: 4, y: -4)
                        .help(Strings.AgentChat.removeAttachment)
                    }
                    .padding(.top, 5)
                    .padding(.trailing, 4)
                }
            }
            .padding(.horizontal, 9)
        }
    }

    private func fileExtBadge(_ name: String) -> String {
        let ext = (name as NSString).pathExtension.uppercased()
        return (!ext.isEmpty && ext.count <= 5) ? ext : "FILE"
    }
}

// MARK: - Permission Mode Toggle Pill

private struct PermissionModePill: View {
    let askBeforeAct: Bool
    let theme: AgentChatThemeState
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: askBeforeAct ? "checkmark.shield.fill" : "bolt.shield")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(askBeforeAct ? theme.warningAccent : theme.secondaryText)
                .frame(width: 24, height: 22)
                .background(
                    askBeforeAct
                        ? theme.warningFill
                        : (isHovered ? theme.pillHoverBackground : theme.pillBackground),
                    in: Capsule()
                )
                .overlay(
                    Capsule()
                        .strokeBorder(
                            askBeforeAct ? theme.warningBorder : theme.hairline,
                            lineWidth: 1
                        )
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("\(askBeforeAct ? Strings.AgentChat.permissionAsk : Strings.AgentChat.permissionAuto) — \(askBeforeAct ? Strings.AgentChat.permissionAskHelp : Strings.AgentChat.permissionAutoHelp)")
    }
}

// MARK: - Auto-Sizing AppKit NSTextView (Full IME, Focus, Esc & History Recall)

enum ComposerMenuKeyAction {
    case up, down, confirm, dismiss
}

private struct AutoSizingChatTextView: NSViewRepresentable {
    @Binding var text: String
    let externalTextRevision: UInt64
    let focusRequestRevision: UInt64
    let conversationID: String
    let isDark: Bool
    let minHeight: CGFloat
    let maxHeight: CGFloat
    let isCustomHeight: Bool
    let onMeasuredHeightChange: (CGFloat) -> Void
    let onFocusChange: (Bool) -> Void
    let onSubmit: () -> Void
    let onEscape: () -> Void
    let onHistoryStep: (Int) -> Bool
    let onPasteAttachments: (NSPasteboard) -> Bool
    let onMenuKey: (ComposerMenuKeyAction) -> Bool
    let onBackspaceAtStart: () -> Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = AutoSizingComposerScrollView(frame: NSRect(x: 0, y: 0, width: 280, height: minHeight))
        scrollView.drawsBackground = false
        scrollView.scrollerStyle = .overlay
        scrollView.hasVerticalScroller = isCustomHeight
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.onLayoutWidthChange = { [weak coordinator = context.coordinator] in
            coordinator?.scheduleHeightMeasure()
        }

        let textView = AutoSizingComposerNSTextView(frame: NSRect(x: 0, y: 0, width: 280, height: minHeight))
        textView.delegate = context.coordinator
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
        textView.textColor = MarginTheme.primaryText(isDark: isDark)
        textView.insertionPointColor = .controlAccentColor
        textView.textContainerInset = NSSize(width: 6, height: 7)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.minSize = NSSize(width: 0, height: minHeight)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 280, height: CGFloat.greatestFiniteMagnitude)
        textView.string = text

        context.coordinator.scrollView = scrollView
        context.coordinator.textView = textView
        context.coordinator.lastAppliedExternalRevision = externalTextRevision
        context.coordinator.lastAppliedFocusRevision = focusRequestRevision
        context.coordinator.lastConversationID = conversationID
        wireCallbacks(textView, coordinator: context.coordinator)

        scrollView.documentView = textView
        context.coordinator.scheduleHeightMeasure()
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.scrollView = scrollView
        if scrollView.scrollerStyle != .overlay {
            scrollView.scrollerStyle = .overlay
        }
        guard let textView = scrollView.documentView as? AutoSizingComposerNSTextView else { return }
        wireCallbacks(textView, coordinator: context.coordinator)

        let shouldShowScroller = isCustomHeight || context.coordinator.lastMeasuredContentHeight > maxHeight + 0.5
        if scrollView.hasVerticalScroller != shouldShowScroller {
            scrollView.hasVerticalScroller = shouldShowScroller
        }

        let desiredColor = MarginTheme.primaryText(isDark: isDark)
        if textView.textColor != desiredColor {
            textView.textColor = desiredColor
        }

        let conversationChanged = context.coordinator.lastConversationID != conversationID
        let externalChanged = context.coordinator.lastAppliedExternalRevision != externalTextRevision
        let focusRequested = context.coordinator.lastAppliedFocusRevision != focusRequestRevision
        if conversationChanged {
            context.coordinator.lastConversationID = conversationID
        }
        if externalChanged {
            context.coordinator.lastAppliedExternalRevision = externalTextRevision
        }
        if focusRequested {
            context.coordinator.lastAppliedFocusRevision = focusRequestRevision
        }

        // Only push SwiftUI's `text` back into `NSTextView` on explicit programmatic changes
        // (conversation switch, submit/clear, slash/context pick, draft injection, history recall)
        // so stale animation frames never overwrite active typing or wipe the undo stack.
        if (conversationChanged || externalChanged), !textView.hasMarkedText() {
            if textView.string != text {
                textView.string = text
                textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
                context.coordinator.scheduleHeightMeasure()
            }
            if conversationChanged || text.isEmpty {
                textView.resetUndoHistory()
            }
        }
        if focusRequested, let window = textView.window, window.firstResponder !== textView {
            window.makeFirstResponder(textView)
        }
    }

    private func wireCallbacks(_ textView: AutoSizingComposerNSTextView, coordinator: Coordinator) {
        textView.onSubmit = { [weak coordinator] in
            coordinator?.parent.onSubmit()
        }
        textView.onEscape = { [weak coordinator] in
            coordinator?.parent.onEscape()
        }
        textView.onFocusChange = { [weak coordinator] focused in
            coordinator?.parent.onFocusChange(focused)
        }
        textView.onHistoryStep = { [weak coordinator] step in
            guard let coordinator else { return false }
            let handled = coordinator.parent.onHistoryStep(step)
            if handled {
                coordinator.scheduleHeightMeasure()
            }
            return handled
        }
        textView.onPasteAttachments = { [weak coordinator] pasteboard in
            coordinator?.parent.onPasteAttachments(pasteboard) ?? false
        }
        textView.onMenuKey = { [weak coordinator] action in
            coordinator?.parent.onMenuKey(action) ?? false
        }
        textView.onBackspaceAtStart = { [weak coordinator] in
            coordinator?.parent.onBackspaceAtStart() ?? false
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: AutoSizingChatTextView
        weak var scrollView: NSScrollView?
        weak var textView: AutoSizingComposerNSTextView?
        var lastAppliedExternalRevision: UInt64 = 0
        var lastAppliedFocusRevision: UInt64 = 0
        var lastConversationID: String = ""
        private(set) var lastMeasuredContentHeight: CGFloat = 0
        private var lastReportedHeight: CGFloat = 0
        private var isHeightMeasurePending = false

        init(_ parent: AutoSizingChatTextView) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            if parent.text != tv.string {
                parent.text = tv.string
            }
            scheduleHeightMeasure()
        }

        func undoManager(for view: NSTextView) -> UndoManager? {
            (view as? AutoSizingComposerNSTextView)?.composerUndoManager
        }

        func scheduleHeightMeasure() {
            guard !isHeightMeasurePending else { return }
            isHeightMeasurePending = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.isHeightMeasurePending = false
                self.measureHeightNow()
            }
        }

        private func measureHeightNow() {
            guard let tv = textView,
                  let layoutManager = tv.layoutManager,
                  let textContainer = tv.textContainer else { return }
            layoutManager.ensureLayout(for: textContainer)
            let usedRect = layoutManager.usedRect(for: textContainer)
            let verticalInset = tv.textContainerInset.height * 2
            let measured = max(parent.minHeight, ceil(usedRect.height + verticalInset))
            lastMeasuredContentHeight = measured
            if let sv = scrollView {
                let shouldShowScroller = parent.isCustomHeight || measured > parent.maxHeight + 0.5
                if sv.hasVerticalScroller != shouldShowScroller {
                    sv.hasVerticalScroller = shouldShowScroller
                }
            }
            let clamped = min(parent.maxHeight, measured)
            if abs(clamped - lastReportedHeight) > 0.5 {
                lastReportedHeight = clamped
                parent.onMeasuredHeightChange(clamped)
            }
        }
    }
}

final class AutoSizingComposerScrollView: NSScrollView {
    var onLayoutWidthChange: (() -> Void)?
    private var lastWidth: CGFloat = 0

    override var scrollerStyle: NSScroller.Style {
        get { .overlay }
        set { super.scrollerStyle = .overlay }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        super.scrollerStyle = .overlay
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        super.scrollerStyle = .overlay
    }

    override func mouseDown(with event: NSEvent) {
        if let tv = documentView as? NSTextView {
            if !NSApp.isActive { NSApp.activate() }
            window?.makeKeyAndOrderFront(nil)
            window?.makeFirstResponder(tv)
        }
        super.mouseDown(with: event)
    }

    override func layout() {
        // Update tv.minSize and width BEFORE super.layout() using exact overlay contentSize
        // so AppKit tiling never observes a stale taller minSize while auto-shrinking.
        if let tv = documentView as? NSTextView,
           bounds.width.isFinite, bounds.height.isFinite,
           bounds.width > 0, bounds.height > 0 {
            let expectedContent = NSScrollView.contentSize(
                forFrameSize: bounds.size,
                horizontalScrollerClass: nil,
                verticalScrollerClass: nil,
                borderType: borderType,
                controlSize: .regular,
                scrollerStyle: .overlay
            )
            let preTargetHeight = max(expectedContent.height, 32)
            let preTargetWidth = max(expectedContent.width, 1)
            if abs(tv.minSize.height - preTargetHeight) > 0.5 {
                tv.minSize = NSSize(width: 0, height: preTargetHeight)
            }
            if abs(tv.frame.width - preTargetWidth) > 0.5 {
                tv.frame.size.width = preTargetWidth
            }
        }
        super.layout()
        if let tv = documentView as? NSTextView {
            let targetWidth = max(contentSize.width, 1)
            let targetHeight = max(contentSize.height, 32)
            if abs(tv.minSize.height - targetHeight) > 0.5 {
                tv.minSize = NSSize(width: 0, height: targetHeight)
            }
            if abs(tv.frame.width - targetWidth) > 0.5 {
                tv.frame.size.width = targetWidth
            }
            if abs(targetWidth - lastWidth) > 0.5 {
                lastWidth = targetWidth
                onLayoutWidthChange?()
            }
        }
    }
}

private final class AutoSizingComposerNSTextView: NSTextView {
    /// Dedicated event-grouped undo manager isolated from `WorkspaceWindowController`'s
    /// `WorkspaceViewModel.undoManager` (which disables `groupsByEvent` for explicit calendar undo).
    let composerUndoManager = UndoManager()

    var onSubmit: (() -> Void)?
    var onEscape: (() -> Void)?
    var onFocusChange: ((Bool) -> Void)?
    var onHistoryStep: ((Int) -> Bool)?
    var onPasteAttachments: ((NSPasteboard) -> Bool)?
    var onMenuKey: ((ComposerMenuKeyAction) -> Bool)?
    var onBackspaceAtStart: (() -> Bool)?

    override var acceptsFirstResponder: Bool { true }
    override var undoManager: UndoManager? { composerUndoManager }

    func resetUndoHistory() {
        composerUndoManager.removeAllActions()
    }

    override func paste(_ sender: Any?) {
        let pb = NSPasteboard.general
        let hasFileURLs = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.isEmpty == false
        // Only intercept raw image/PDF pasteboard payloads when no plain text is present,
        // so copying rich text from Safari/Pages/Word (which includes a TIFF preview) pastes as text.
        let hasPlainText = pb.string(forType: .string)?.isEmpty == false
        let hasMediaOnly = !hasPlainText && (
            pb.data(forType: .png) != nil
                || pb.data(forType: NSPasteboard.PasteboardType("public.jpeg")) != nil
                || pb.data(forType: .tiff) != nil
                || pb.data(forType: .pdf) != nil
        )
        if (hasFileURLs || hasMediaOnly), onPasteAttachments?(pb) == true {
            return
        }
        super.paste(sender)
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { onFocusChange?(true) }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { onFocusChange?(false) }
        return ok
    }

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
        let noModifiers = flags.isEmpty

        // Slash / @context menu keyboard navigation takes priority when open.
        if !hasMarkedText() && noModifiers {
            if event.keyCode == 126, onMenuKey?(.up) == true { return }
            if event.keyCode == 125, onMenuKey?(.down) == true { return }
            if (event.keyCode == 36 || event.keyCode == 76 || event.keyCode == 48), onMenuKey?(.confirm) == true { return }
            if event.keyCode == 53, onMenuKey?(.dismiss) == true { return }
            if event.keyCode == 51 { // Backspace at start removes active skill/context chip
                let sel = selectedRange()
                if sel.location == 0 && sel.length == 0 && onBackspaceAtStart?() == true {
                    return
                }
            }
        }

        // Enter submits (unless composing IME text or holding Shift/Option/Control/Command).
        let isReturn = event.keyCode == 36 || event.keyCode == 76
        if isReturn && !hasMarkedText() && noModifiers {
            onSubmit?()
            return
        }

        // Escape interrupts active generation when not dismissing IME candidates.
        if event.keyCode == 53 && !hasMarkedText() && noModifiers {
            onEscape?()
            return
        }

        // ArrowUp (126) / ArrowDown (125) recall input history when caret is on the first/last line.
        if (event.keyCode == 126 || event.keyCode == 125) && !hasMarkedText() && noModifiers {
            let selection = selectedRange()
            if selection.length == 0 {
                let goingUp = event.keyCode == 126
                if (goingUp && isCaretOnFirstLine(selection.location))
                    || (!goingUp && isCaretOnLastLine(selection.location)) {
                    if onHistoryStep?(goingUp ? -1 : 1) == true {
                        return
                    }
                }
            }
        }

        super.keyDown(with: event)
    }

    private func isCaretOnFirstLine(_ location: Int) -> Bool {
        let ns = string as NSString
        guard ns.length > 0 else { return true }
        if location == 0 { return true }
        guard let lm = layoutManager, let tc = textContainer else {
            return !ns.substring(to: min(location, ns.length)).contains("\n")
        }
        lm.ensureLayout(for: tc)
        let glyphIndex = lm.glyphIndexForCharacter(at: min(location, max(0, ns.length - 1)))
        let lineRect = lm.lineFragmentUsedRect(forGlyphAt: glyphIndex, effectiveRange: nil)
        let firstRect = lm.lineFragmentUsedRect(forGlyphAt: 0, effectiveRange: nil)
        return abs(lineRect.minY - firstRect.minY) < 2
    }

    private func isCaretOnLastLine(_ location: Int) -> Bool {
        let ns = string as NSString
        guard ns.length > 0 else { return true }
        if location >= ns.length { return true }
        guard let lm = layoutManager, let tc = textContainer else {
            return !ns.substring(from: min(location, ns.length)).contains("\n")
        }
        lm.ensureLayout(for: tc)
        let glyphCount = lm.numberOfGlyphs
        guard glyphCount > 0 else { return true }
        let glyphIndex = min(lm.glyphIndexForCharacter(at: min(location, max(0, ns.length - 1))), glyphCount - 1)
        let lineRect = lm.lineFragmentUsedRect(forGlyphAt: glyphIndex, effectiveRange: nil)
        let lastRect = lm.lineFragmentUsedRect(forGlyphAt: glyphCount - 1, effectiveRange: nil)
        return abs(lineRect.minY - lastRect.minY) < 2
    }
}
