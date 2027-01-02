//
//  AgentConversationListPopover.swift
//  Calendr
//
//  Searchable, time-grouped, pinnable conversation manager popover replacing
//  the minimal header dropdown Menu. Supports inline rename, pin/unpin,
//  clear messages, and two-step delete confirmation.
//  Public macOS APIs only.
//

import SwiftUI

struct AgentConversationSection: Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let conversations: [AgentConversationMeta]
}

enum AgentConversationGrouper {
    static func group(
        _ list: [AgentConversationMeta],
        query: String,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [AgentConversationSection] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered: [AgentConversationMeta]
        if trimmed.isEmpty {
            filtered = list
        } else {
            filtered = list.filter { conv in
                conv.title.lowercased().contains(trimmed)
                    || conv.lastPreview.lowercased().contains(trimmed)
                    || conv.provider.displayName.lowercased().contains(trimmed)
            }
        }

        let sorted = filtered.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
            return lhs.updatedAt > rhs.updatedAt
        }

        var pinned: [AgentConversationMeta] = []
        var today: [AgentConversationMeta] = []
        var thisWeek: [AgentConversationMeta] = []
        var earlier: [AgentConversationMeta] = []

        let weekCutoff = calendar.date(byAdding: .day, value: -7, to: now) ?? now.addingTimeInterval(-7 * 86_400)

        for conv in sorted {
            if conv.isPinned {
                pinned.append(conv)
            } else if calendar.isDate(conv.updatedAt, inSameDayAs: now) {
                today.append(conv)
            } else if conv.updatedAt >= weekCutoff {
                thisWeek.append(conv)
            } else {
                earlier.append(conv)
            }
        }

        var sections: [AgentConversationSection] = []
        if !pinned.isEmpty {
            sections.append(AgentConversationSection(id: "pinned", title: Strings.AgentChat.sectionPinned, conversations: pinned))
        }
        if !today.isEmpty {
            sections.append(AgentConversationSection(id: "today", title: Strings.AgentChat.sectionToday, conversations: today))
        }
        if !thisWeek.isEmpty {
            sections.append(AgentConversationSection(id: "week", title: Strings.AgentChat.sectionThisWeek, conversations: thisWeek))
        }
        if !earlier.isEmpty {
            sections.append(AgentConversationSection(id: "earlier", title: Strings.AgentChat.sectionEarlier, conversations: earlier))
        }
        return sections
    }
}

// MARK: - Header Trigger Button

struct AgentConversationHeaderButton: View {
    @Bindable var coordinator: AgentChatCoordinator
    let theme: AgentChatThemeState

    @State private var isPopoverOpen = false
    @State private var isHovered = false

    private var activeMeta: AgentConversationMeta? {
        coordinator.conversations.first(where: { $0.id == coordinator.activeConversationID })
    }

    var body: some View {
        Button {
            isPopoverOpen.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "sparkles")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .fixedSize()
                if activeMeta?.isPinned == true {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(theme.secondaryText)
                        .fixedSize()
                }
                Text(activeMeta?.title ?? Strings.AgentChat.panelTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.primaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(theme.subtleText)
                    .fixedSize()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                (isPopoverOpen || isHovered) ? theme.pillHoverBackground : Color.clear,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder((isPopoverOpen || isHovered) ? theme.hairline : Color.clear, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .popover(isPresented: $isPopoverOpen, arrowEdge: .bottom) {
            AgentConversationListPopoverView(
                coordinator: coordinator,
                theme: theme,
                onDismiss: { isPopoverOpen = false }
            )
        }
    }
}

// MARK: - Searchable Conversation List Popover

struct AgentConversationListPopoverView: View {
    @Bindable var coordinator: AgentChatCoordinator
    let theme: AgentChatThemeState
    let onDismiss: () -> Void

    var body: some View {
        AgentConversationListBody(
            coordinator: coordinator,
            theme: theme,
            showsNewChatButton: true,
            maxScrollHeight: 340,
            onSelectConversation: onDismiss,
            onCreateNewConversation: onDismiss
        )
        .frame(width: 316)
        .background(theme.popoverSurface)
    }
}

// MARK: - Collapsible In-Pane Conversation History Sidebar

struct AgentConversationSidebarView: View {
    @Bindable var coordinator: AgentChatCoordinator
    let theme: AgentChatThemeState
    var isOverlay: Bool = false
    let onConversationPicked: () -> Void
    let onCollapse: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(Strings.AgentChat.historySidebarTitle)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(theme.secondaryText)
                Spacer(minLength: 4)
                Button {
                    coordinator.createNewConversation()
                    onConversationPicked()
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.secondaryText)
                        .frame(width: 24, height: 24)
                        .background(theme.pillBackground, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(theme.hairline, lineWidth: 1)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(Strings.AgentChat.newConversation)

                if isOverlay {
                    Button(action: onCollapse) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(theme.secondaryText)
                            .frame(width: 24, height: 24)
                            .background(theme.pillBackground, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(theme.hairline, lineWidth: 1)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help(Strings.AgentChat.toggleHistorySidebar)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 11)
            .padding(.bottom, 6)

            AgentConversationListBody(
                coordinator: coordinator,
                theme: theme,
                showsNewChatButton: false,
                maxScrollHeight: nil,
                onSelectConversation: onConversationPicked,
                onCreateNewConversation: onConversationPicked
            )
        }
        .frame(maxHeight: .infinity)
        .background(isOverlay ? theme.historyOverlayBacking : theme.historySidebarBacking)
    }
}

// MARK: - Shared Searchable Conversation List Body

private struct AgentConversationListBody: View {
    @Bindable var coordinator: AgentChatCoordinator
    let theme: AgentChatThemeState
    let showsNewChatButton: Bool
    let maxScrollHeight: CGFloat?
    let onSelectConversation: () -> Void
    let onCreateNewConversation: () -> Void

    @State private var query = ""
    @State private var renamingID: String?
    @State private var renameDraft = ""
    @State private var pendingDeleteID: String?

    var body: some View {
        let sections = AgentConversationGrouper.group(coordinator.conversations, query: query)

        VStack(spacing: 0) {
            searchHeader
            Rectangle().fill(theme.hairline).frame(height: 1)

            if sections.isEmpty {
                VStack(spacing: 6) {
                    Spacer()
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 18))
                        .foregroundStyle(theme.subtleText)
                    Text(Strings.AgentChat.noMatchingConversations)
                        .font(.system(size: 12))
                        .foregroundStyle(theme.secondaryText)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
                .frame(minHeight: 160, maxHeight: maxScrollHeight ?? .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(sections) { section in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(section.title)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(theme.subtleText)
                                    .padding(.horizontal, 8)
                                    .padding(.top, 2)

                                ForEach(section.conversations) { conv in
                                    conversationRow(conv)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                }
                .frame(maxHeight: maxScrollHeight ?? .infinity)
            }
        }
    }

    private var searchHeader: some View {
        HStack(spacing: 7) {
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.subtleText)
                TextField(Strings.AgentChat.searchConversations, text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(theme.subtleText)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(theme.surfaceCard, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(theme.hairline, lineWidth: 1)
            )

            if showsNewChatButton {
                Button {
                    coordinator.createNewConversation()
                    onCreateNewConversation()
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.primaryText)
                        .frame(width: 26, height: 26)
                        .background(theme.pillBackground, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(theme.hairline, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .help(Strings.AgentChat.newConversation)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, showsNewChatButton ? 9 : 7)
    }

    @ViewBuilder
    private func conversationRow(_ conv: AgentConversationMeta) -> some View {
        let isActive = conv.id == coordinator.activeConversationID

        if pendingDeleteID == conv.id {
            HStack(spacing: 8) {
                Text(Strings.AgentChat.confirmDeleteTitle)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(theme.primaryText)
                Spacer()
                Button(Strings.AccessRequired.cancel) {
                    pendingDeleteID = nil
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                Button(Strings.AgentChat.deleteConversation, role: .destructive) {
                    pendingDeleteID = nil
                    coordinator.deleteConversation(id: conv.id)
                }
                .buttonStyle(.borderedProminent)
                .tint(theme.stopButtonFill)
                .controlSize(.mini)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(theme.warningFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(theme.warningBorder, lineWidth: 1)
            )
        } else if renamingID == conv.id {
            HStack(spacing: 6) {
                TextField(Strings.AgentChat.renameConversation, text: $renameDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(theme.composerSurface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(0.45), lineWidth: 1)
                    )
                    .onSubmit {
                        commitRename(id: conv.id)
                    }
                Button {
                    commitRename(id: conv.id)
                } label: {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(theme.healthyGreen)
                }
                .buttonStyle(.plain)
                Button {
                    renamingID = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(theme.subtleText)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(theme.pillBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else {
            ConversationListRowView(
                conversation: conv,
                isActive: isActive,
                canDelete: coordinator.conversations.count > 1,
                theme: theme,
                onSelect: {
                    coordinator.selectConversation(id: conv.id)
                    onSelectConversation()
                },
                onTogglePin: {
                    coordinator.togglePinConversation(id: conv.id)
                },
                onBeginRename: {
                    renameDraft = conv.title
                    renamingID = conv.id
                },
                onClear: {
                    coordinator.clearConversationMessages(id: conv.id)
                },
                onRequestDelete: {
                    pendingDeleteID = conv.id
                }
            )
        }
    }

    private func commitRename(id: String) {
        let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            coordinator.renameConversation(id: id, title: trimmed)
        }
        renamingID = nil
    }
}

private struct ConversationListRowView: View {
    let conversation: AgentConversationMeta
    let isActive: Bool
    let canDelete: Bool
    let theme: AgentChatThemeState
    let onSelect: () -> Void
    let onTogglePin: () -> Void
    let onBeginRename: () -> Void
    let onClear: () -> Void
    let onRequestDelete: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            Button(action: onSelect) {
                VStack(alignment: .leading, spacing: 2.5) {
                    HStack(spacing: 5) {
                        if conversation.isPinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 8.5))
                                .foregroundStyle(Color.accentColor)
                        }
                        Text(conversation.title)
                            .font(.system(size: 12, weight: isActive ? .semibold : .medium))
                            .foregroundStyle(theme.primaryText)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 4)
                        Text(conversation.provider.displayName)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(theme.subtleText)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(theme.pillBackground, in: Capsule())
                    }

                    if !conversation.lastPreview.isEmpty {
                        Text(conversation.lastPreview)
                            .font(.system(size: 10.5))
                            .foregroundStyle(theme.secondaryText)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isHovered {
                HStack(spacing: 3) {
                    rowActionButton(
                        icon: conversation.isPinned ? "pin.slash" : "pin",
                        help: conversation.isPinned ? Strings.AgentChat.unpinConversation : Strings.AgentChat.pinConversation,
                        action: onTogglePin
                    )
                    rowActionButton(
                        icon: "pencil",
                        help: Strings.AgentChat.renameConversation,
                        action: onBeginRename
                    )
                    if canDelete {
                        rowActionButton(
                            icon: "trash",
                            help: Strings.AgentChat.deleteConversation,
                            tint: theme.stopButtonFill,
                            action: onRequestDelete
                        )
                    }
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            isActive
                ? theme.pillActiveBackground
                : (isHovered ? theme.pillBackground : Color.clear),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .onHover { isHovered = $0 }
        .contextMenu {
            Button(conversation.isPinned ? Strings.AgentChat.unpinConversation : Strings.AgentChat.pinConversation, action: onTogglePin)
            Button(Strings.AgentChat.renameConversation, action: onBeginRename)
            Button(Strings.AgentChat.clearConversation, action: onClear)
            if canDelete {
                Divider()
                Button(Strings.AgentChat.deleteConversation, role: .destructive, action: onRequestDelete)
            }
        }
    }

    private func rowActionButton(icon: String, help: String, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(tint ?? theme.secondaryText)
                .frame(width: 20, height: 20)
                .background(theme.surfaceCard, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
