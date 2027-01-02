//
//  AgentSlashAndContext.swift
//  Calendr
//
//  Slash commands (/clear, /today, /plan, /inbox, /summary, /resume, /undo),
//  local SKILL.md discovery, and Margin @context mention pills (global buckets +
//  specific tasks/events) + floating keyboard-navigable menus for the built-in
//  AI assistant composer.
//  Public macOS APIs only.
//

import Foundation
import SwiftUI

// MARK: - Slash Commands & Local Skills

enum AgentComposerSlashSelection: Equatable, Sendable {
    case builtin(String)
    case skill(String)

    var name: String {
        switch self {
        case .builtin(let name), .skill(let name): return name
        }
    }

    var isBuiltin: Bool {
        if case .builtin = self { return true }
        return false
    }
}

struct AgentSlashCommandItem: Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    let description: String
    let isBuiltin: Bool
    let aliases: [String]
    let acceptsArguments: Bool

    init(
        name: String,
        description: String,
        isBuiltin: Bool,
        aliases: [String] = [],
        acceptsArguments: Bool? = nil
    ) {
        self.id = "\(isBuiltin ? "builtin" : "skill"):\(name)"
        self.name = name
        self.description = description
        self.isBuiltin = isBuiltin
        self.aliases = aliases
        self.acceptsArguments = acceptsArguments ?? !isBuiltin
    }

    static var builtins: [AgentSlashCommandItem] {
        [
            AgentSlashCommandItem(
                name: "clear",
                description: Strings.AgentChat.slashClearDesc,
                isBuiltin: true,
                aliases: ["new", "reset"]
            ),
            AgentSlashCommandItem(
                name: "today",
                description: Strings.AgentChat.slashTodayDesc,
                isBuiltin: true,
                aliases: ["schedule", "day"]
            ),
            AgentSlashCommandItem(
                name: "plan",
                description: Strings.AgentChat.slashPlanDesc,
                isBuiltin: true,
                aliases: ["timeblock"]
            ),
            AgentSlashCommandItem(
                name: "inbox",
                description: Strings.AgentChat.slashInboxDesc,
                isBuiltin: true,
                aliases: ["unscheduled", "tasks", "triage"]
            ),
            AgentSlashCommandItem(
                name: "summary",
                description: Strings.AgentChat.slashSummaryDesc,
                isBuiltin: true,
                aliases: ["qa", "note", "memo", "save-qa"],
                acceptsArguments: true
            ),
            AgentSlashCommandItem(
                name: "resume",
                description: Strings.AgentChat.slashResumeDesc,
                isBuiltin: true,
                aliases: ["continue", "pickup", "recover"],
                acceptsArguments: true
            ),
            AgentSlashCommandItem(
                name: "undo",
                description: Strings.AgentChat.slashUndoDesc,
                isBuiltin: true,
                aliases: ["revert"]
            )
        ]
    }
}

enum AgentSkillDiscovery {
    static func defaultRoots(homeURL: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        [
            homeURL.appendingPathComponent(".agents/skills", isDirectory: true),
            homeURL.appendingPathComponent(".claude/skills", isDirectory: true),
            homeURL.appendingPathComponent(".codex/skills", isDirectory: true),
            homeURL.appendingPathComponent(".codebuddy/skills", isDirectory: true),
            homeURL.appendingPathComponent(".gemini/config/skills", isDirectory: true),
            homeURL.appendingPathComponent(".gemini/skills", isDirectory: true)
        ]
    }

    private static let maxSkillFileBytes = 64 * 1024

    static func discoverSkills(
        roots: [URL] = defaultRoots(),
        fileManager: FileManager = .default
    ) -> [AgentSlashCommandItem] {
        var seen = Set<String>()
        var out: [AgentSlashCommandItem] = []

        for root in roots {
            guard let entries = try? fileManager.contentsOfDirectory(atPath: root.path) else { continue }
            for entry in entries.sorted() where !entry.hasPrefix(".") {
                let skillDir = root.appendingPathComponent(entry, isDirectory: true)
                let skillFile = skillDir.appendingPathComponent("SKILL.md")
                guard let values = try? skillFile.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                      values.isRegularFile == true,
                      (values.fileSize ?? 0) <= maxSkillFileBytes,
                      let data = try? Data(contentsOf: skillFile),
                      data.count <= maxSkillFileBytes,
                      let text = String(data: data, encoding: .utf8) else { continue }
                let parsed = parseSkillFrontmatter(text, fallbackName: entry)
                let key = parsed.name.lowercased()
                guard seen.insert(key).inserted else { continue }
                out.append(AgentSlashCommandItem(
                    name: parsed.name,
                    description: parsed.description,
                    isBuiltin: false
                ))
            }
        }
        return out
    }

    static func sanitizedSkillSlug(_ raw: String, fallback: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.range(of: #"^[A-Za-z0-9._:-]{1,64}$"#, options: .regularExpression) != nil {
            return trimmed
        }
        let cleanFallback = fallback.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"[^A-Za-z0-9._:-]"#, with: "-", options: .regularExpression)
        return cleanFallback.isEmpty ? "skill" : String(cleanFallback.prefix(64))
    }

    static func parseSkillFrontmatter(_ markdown: String, fallbackName: String) -> (name: String, description: String) {
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var rawName = fallbackName
        var desc = ""

        if lines.first?.trimmingCharacters(in: .whitespaces) == "---" {
            for line in lines.dropFirst() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed == "---" { break }
                if let val = extractYAMLValue(line: trimmed, key: "name"), !val.isEmpty {
                    rawName = val
                } else if let val = extractYAMLValue(line: trimmed, key: "description"), !val.isEmpty {
                    desc = val
                }
            }
        }
        let name = sanitizedSkillSlug(rawName, fallback: fallbackName)
        if desc.count > 110 {
            desc = String(desc.prefix(109)) + "…"
        }
        return (name, desc)
    }

    private static func extractYAMLValue(line: String, key: String) -> String? {
        let prefix = "\(key):"
        guard line.lowercased().hasPrefix(prefix) else { return nil }
        var val = String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        if (val.hasPrefix("\"") && val.hasSuffix("\"")) || (val.hasPrefix("'") && val.hasSuffix("'")) {
            val = String(val.dropFirst().dropLast())
        }
        return val.trimmingCharacters(in: .whitespaces)
    }
}

enum AgentSlashMatcher {
    /// Extracts query if the input begins with `/token` (single leading slash command token).
    static func extractQuery(from text: String) -> String? {
        guard text.hasPrefix("/") else { return nil }
        let rest = String(text.dropFirst())
        if rest.contains(where: { $0.isWhitespace || $0 == "/" }) { return nil }
        return rest.lowercased()
    }

    static func match(query: String, skills: [AgentSlashCommandItem]) -> [AgentSlashCommandItem] {
        let all = AgentSlashCommandItem.builtins + skills
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return all }

        let scored: [(Int, AgentSlashCommandItem)] = all.compactMap { item in
            let n = item.name.lowercased()
            let aliases = item.aliases.map { $0.lowercased() }
            if n == q { return (0, item) }
            if aliases.contains(q) { return (1, item) }
            if n.hasPrefix(q) { return (2, item) }
            if aliases.contains(where: { $0.hasPrefix(q) }) { return (3, item) }
            if n.contains(q) { return (4, item) }
            if item.description.lowercased().contains(q) { return (5, item) }
            return nil
        }
        return scored.sorted { $0.0 < $1.0 }.map(\.1)
    }

    /// Parses a leading built-in slash command (e.g. `/summary` or `/summary target task`)
    /// so direct typing behaves identically to picking the command from the `/` menu.
    static func parseLeadingBuiltin(
        from text: String,
        skills: [AgentSlashCommandItem] = []
    ) -> (command: AgentSlashCommandItem, arguments: String)? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else { return nil }
        let afterSlash = trimmed.dropFirst()
        guard !afterSlash.isEmpty else { return nil }
        let tokenEnd = afterSlash.firstIndex(where: \.isWhitespace) ?? afterSlash.endIndex
        let token = String(afterSlash[..<tokenEnd]).lowercased()
        let remainder = String(afterSlash[tokenEnd...]).trimmingCharacters(in: .whitespacesAndNewlines)

        let matched: AgentSlashCommandItem? = {
            if let exact = AgentSlashCommandItem.builtins.first(where: { $0.name.lowercased() == token }) {
                return exact
            }
            let hasSkillWithSameName = skills.contains { $0.name.lowercased() == token }
            guard !hasSkillWithSameName else { return nil }
            return AgentSlashCommandItem.builtins.first {
                $0.aliases.contains(where: { $0.lowercased() == token })
            }
        }()

        guard let builtin = matched else { return nil }
        if !builtin.acceptsArguments && !remainder.isEmpty {
            return nil
        }
        return (builtin, remainder)
    }
}

// MARK: - Margin @Context Mentions

enum AgentContextMentionKind: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case today
    case inbox
    case focus
    case lists

    var id: String { rawValue }

    var iconName: String {
        switch self {
        case .today: return "calendar"
        case .inbox: return "tray"
        case .focus: return "flame"
        case .lists: return "checklist"
        }
    }

    var displayTitle: String {
        switch self {
        case .today: return Strings.AgentChat.contextToday
        case .inbox: return Strings.AgentChat.contextInbox
        case .focus: return Strings.AgentChat.contextFocus
        case .lists: return Strings.AgentChat.contextLists
        }
    }

    static func extractQuery(from text: String) -> String? {
        guard let atIdx = text.lastIndex(of: "@") else { return nil }
        // Only trigger `@` at start of string or right after whitespace.
        if atIdx > text.startIndex {
            let prev = text[text.index(before: atIdx)]
            guard prev.isWhitespace else { return nil }
        }
        let after = String(text[text.index(after: atIdx)...])
        if after.contains(where: \.isWhitespace) { return nil }
        return after.lowercased()
    }

    static func removingTrailingQuery(from text: String) -> String {
        guard let atIdx = text.lastIndex(of: "@") else { return text }
        let prefix = String(text[..<atIdx])
        return prefix.trimmingCharacters(in: .whitespaces)
    }

    static func match(query: String) -> [AgentContextMentionKind] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return Array(allCases) }
        return allCases.filter {
            $0.rawValue.contains(q) || $0.displayTitle.lowercased().contains(q)
        }
    }
}

enum AgentMentionEntityKind: String, Codable, Equatable, Hashable, Sendable {
    case task
    case event

    var iconName: String {
        switch self {
        case .task: return "checkmark.circle"
        case .event: return "calendar"
        }
    }

    var badgeTitle: String {
        switch self {
        case .task: return Strings.AgentChat.entityKindTask
        case .event: return Strings.AgentChat.entityKindEvent
        }
    }
}

struct AgentMentionEntity: Codable, Equatable, Identifiable, Hashable, Sendable {
    let kind: AgentMentionEntityKind
    let id: UUID
    let title: String
    let colorHex: String?
    let subtitle: String?
    let hasNotes: Bool
    let isCompleted: Bool

    init(
        kind: AgentMentionEntityKind,
        id: UUID,
        title: String,
        colorHex: String? = nil,
        subtitle: String? = nil,
        hasNotes: Bool = false,
        isCompleted: Bool = false
    ) {
        self.kind = kind
        self.id = id
        self.title = title
        self.colorHex = colorHex
        self.subtitle = subtitle
        self.hasNotes = hasNotes
        self.isCompleted = isCompleted
    }

    var compositeID: String { "\(kind.rawValue):\(id.uuidString)" }
}

enum AgentContextReference: Codable, Equatable, Identifiable, Hashable, Sendable {
    case bucket(AgentContextMentionKind)
    case entity(AgentMentionEntity)

    var id: String {
        switch self {
        case .bucket(let kind): return "bucket:\(kind.rawValue)"
        case .entity(let entity): return "entity:\(entity.compositeID)"
        }
    }

    var displayTitle: String {
        switch self {
        case .bucket(let kind): return kind.displayTitle
        case .entity(let entity): return entity.title
        }
    }

    var iconName: String {
        switch self {
        case .bucket(let kind): return kind.iconName
        case .entity(let entity): return entity.kind.iconName
        }
    }

    var colorHex: String? {
        switch self {
        case .bucket: return nil
        case .entity(let entity): return entity.colorHex
        }
    }

    var subtitle: String? {
        switch self {
        case .bucket(let kind): return "@\(kind.rawValue)"
        case .entity(let entity): return entity.subtitle
        }
    }

    var hasNotes: Bool {
        switch self {
        case .bucket: return false
        case .entity(let entity): return entity.hasNotes
        }
    }

    var entityValue: AgentMentionEntity? {
        if case .entity(let entity) = self { return entity }
        return nil
    }

    var bucketValue: AgentContextMentionKind? {
        if case .bucket(let kind) = self { return kind }
        return nil
    }
}

enum AgentContextMentionMatcher {
    static let maxVisibleItems = 12

    static func match(query: String, entities: [AgentMentionEntity]) -> [AgentContextReference] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty {
            let buckets = AgentContextMentionKind.allCases.map(AgentContextReference.bucket)
            let topEntities = entities.prefix(max(0, maxVisibleItems - buckets.count)).map(AgentContextReference.entity)
            return buckets + topEntities
        }

        var scored: [(Int, Int, AgentContextReference)] = []
        var order = 0

        for bucket in AgentContextMentionKind.allCases {
            let raw = bucket.rawValue.lowercased()
            let title = bucket.displayTitle.lowercased()
            if raw == q || title == q {
                scored.append((0, order, .bucket(bucket)))
            } else if raw.hasPrefix(q) || title.hasPrefix(q) {
                scored.append((1, order, .bucket(bucket)))
            } else if raw.contains(q) || title.contains(q) {
                scored.append((2, order, .bucket(bucket)))
            }
            order += 1
        }

        for entity in entities {
            let title = entity.title.lowercased()
            let sub = entity.subtitle?.lowercased() ?? ""
            let kindLabel = entity.kind.badgeTitle.lowercased()
            let completionPenalty = entity.isCompleted ? 1 : 0
            if title == q {
                scored.append((0 + completionPenalty, order, .entity(entity)))
            } else if title.hasPrefix(q) {
                scored.append((1 + completionPenalty, order, .entity(entity)))
            } else if title.contains(q) {
                scored.append((2 + completionPenalty, order, .entity(entity)))
            } else if !sub.isEmpty && sub.contains(q) {
                scored.append((3 + completionPenalty, order, .entity(entity)))
            } else if kindLabel.contains(q) || entity.kind.rawValue.contains(q) {
                scored.append((4 + completionPenalty, order, .entity(entity)))
            }
            order += 1
        }

        return scored
            .sorted { lhs, rhs in
                if lhs.0 != rhs.0 { return lhs.0 < rhs.0 }
                return lhs.1 < rhs.1
            }
            .prefix(maxVisibleItems)
            .map(\.2)
    }
}

// MARK: - Floating Menus & Selected Chips UI

struct ComposerActiveTagsBar: View {
    let selectedSlash: AgentComposerSlashSelection?
    let selectedContexts: [AgentContextReference]
    let theme: AgentChatThemeState
    let onRemoveSlash: () -> Void
    let onRemoveContext: (AgentContextReference) -> Void

    var body: some View {
        FlowWrapHStack(spacing: 5) {
            if let slash = selectedSlash {
                HStack(spacing: 4) {
                    Text("/\(slash.name)")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color.accentColor)
                    Button(action: onRemoveSlash) {
                        Image(systemName: "xmark")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(theme.secondaryText)
                    }
                    .buttonStyle(.plain)
                    .help(slash.isBuiltin ? Strings.AgentChat.commandBadgeRemove : Strings.AgentChat.skillBadgeRemove)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color.accentColor.opacity(0.14), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.32), lineWidth: 1))
            }

            ForEach(selectedContexts) { ctx in
                HStack(spacing: 4) {
                    if let entity = ctx.entityValue {
                        Circle()
                            .fill(agentGenUIColor(hex: entity.colorHex, fallbackTone: .accent, theme: theme))
                            .frame(width: 6, height: 6)
                        Image(systemName: entity.kind.iconName)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(theme.secondaryText)
                    } else {
                        Image(systemName: ctx.iconName)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                    Text(ctx.displayTitle)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(theme.primaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 180, alignment: .leading)
                    if ctx.hasNotes {
                        Image(systemName: "doc.text")
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundStyle(theme.subtleText)
                    }
                    Button {
                        onRemoveContext(ctx)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(theme.secondaryText)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(theme.pillBackground, in: Capsule())
                .overlay(Capsule().strokeBorder(theme.elevatedHairline, lineWidth: 1))
            }
        }
        .padding(.horizontal, 9)
        .padding(.top, 6)
    }
}

struct SlashCommandMenuView: View {
    static let maxVisibleItems = 12

    let items: [AgentSlashCommandItem]
    let selectedIndex: Int
    let theme: AgentChatThemeState
    let onPick: (AgentSlashCommandItem) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(Array(items.prefix(Self.maxVisibleItems).enumerated()), id: \.element.id) { idx, item in
                        let isSelected = idx == selectedIndex
                        Button {
                            onPick(item)
                        } label: {
                            HStack(spacing: 8) {
                                Text("/\(item.name)")
                                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(item.isBuiltin ? Color.accentColor : theme.primaryText)
                                Text(item.description)
                                    .font(.system(size: 11))
                                    .foregroundStyle(theme.secondaryText)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Spacer(minLength: 4)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(
                                isSelected ? theme.pillActiveBackground : Color.clear,
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .id(idx)
                    }
                }
                .padding(5)
            }
            .onChange(of: selectedIndex) { _, nextIndex in
                withAnimation(.easeOut(duration: 0.1)) {
                    proxy.scrollTo(nextIndex, anchor: .center)
                }
            }
        }
        .frame(maxHeight: 200)
        .background(theme.popoverSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(theme.elevatedHairline, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.2), radius: 10, y: 4)
    }
}

struct ContextMentionMenuView: View {
    let items: [AgentContextReference]
    let selectedIndex: Int
    let theme: AgentChatThemeState
    var showChrome: Bool = true
    let onPick: (AgentContextReference) -> Void

    var body: some View {
        let list = ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(Array(items.prefix(AgentContextMentionMatcher.maxVisibleItems).enumerated()), id: \.element.id) { idx, ctx in
                        let isSelected = idx == selectedIndex
                        Button {
                            onPick(ctx)
                        } label: {
                            HStack(spacing: 8) {
                                if let entity = ctx.entityValue {
                                    Circle()
                                        .fill(agentGenUIColor(hex: entity.colorHex, fallbackTone: .accent, theme: theme))
                                        .frame(width: 7, height: 7)
                                    Image(systemName: entity.kind.iconName)
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(theme.secondaryText)
                                        .frame(width: 12)
                                } else {
                                    Image(systemName: ctx.iconName)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(Color.accentColor)
                                        .frame(width: 14)
                                }

                                Text(ctx.displayTitle)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(theme.primaryText)
                                    .lineLimit(1)
                                    .truncationMode(.tail)

                                if ctx.hasNotes {
                                    Image(systemName: "doc.text")
                                        .font(.system(size: 9.5, weight: .medium))
                                        .foregroundStyle(Color.accentColor.opacity(0.85))
                                }

                                Spacer(minLength: 4)

                                if let subtitle = ctx.subtitle, !subtitle.isEmpty {
                                    Text(subtitle)
                                        .font(.system(size: 10, design: ctx.entityValue == nil ? .monospaced : .default))
                                        .foregroundStyle(theme.subtleText)
                                        .lineLimit(1)
                                        .fixedSize()
                                }
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(
                                isSelected ? theme.pillActiveBackground : Color.clear,
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .id(idx)
                    }
                }
                .padding(5)
            }
            .onChange(of: selectedIndex) { _, nextIndex in
                guard nextIndex >= 0 else { return }
                withAnimation(.easeOut(duration: 0.1)) {
                    proxy.scrollTo(nextIndex, anchor: .center)
                }
            }
        }
        .frame(maxHeight: 240)

        if showChrome {
            list
                .background(theme.popoverSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(theme.elevatedHairline, lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.2), radius: 10, y: 4)
        } else {
            list
        }
    }
}

struct ContextMentionPopoverView: View {
    let entities: [AgentMentionEntity]
    let theme: AgentChatThemeState
    let onPick: (AgentContextReference) -> Void

    @State private var query = ""

    private var matched: [AgentContextReference] {
        AgentContextMentionMatcher.match(query: query, entities: entities)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theme.subtleText)
                TextField(Strings.AgentChat.contextSearchPlaceholder, text: $query)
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
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            Rectangle()
                .fill(theme.hairline)
                .frame(height: 1)

            if matched.isEmpty {
                Text(Strings.AgentChat.contextNoMatches)
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.subtleText)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
            } else {
                ContextMentionMenuView(
                    items: matched,
                    selectedIndex: -1,
                    theme: theme,
                    showChrome: false,
                    onPick: onPick
                )
            }
        }
        .frame(width: 280)
    }
}
