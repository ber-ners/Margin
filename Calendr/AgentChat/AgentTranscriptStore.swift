//
//  AgentTranscriptStore.swift
//  Calendr
//
//  Provider-agnostic local chat history (JSONL per conversation) and handoff
//  summary builder so switching between Claude, Codex, and Antigravity keeps
//  full context without relying on any vendor's private session files.
//  Public macOS APIs only.
//

import Foundation

enum ChatItemKind: String, Codable, Equatable, Sendable {
    case user
    case assistant
    case thinking
    case tools
    case ask
    case note
}

struct ChatToolStep: Codable, Equatable, Identifiable, Sendable {
    let id: String
    var title: String
    var detail: String?
    var status: ToolStepStatus
    var outputSummary: String?
    let startedAt: Date
    var finishedAt: Date?

    init(
        id: String = UUID().uuidString,
        title: String,
        detail: String? = nil,
        status: ToolStepStatus = .completed,
        outputSummary: String? = nil,
        startedAt: Date = Date(),
        finishedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.status = status
        self.outputSummary = outputSummary
        self.startedAt = startedAt
        self.finishedAt = finishedAt
    }

    var durationSeconds: TimeInterval? {
        guard let finishedAt else { return nil }
        return max(0, finishedAt.timeIntervalSince(startedAt))
    }
}

struct ChatMessageItem: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let kind: ChatItemKind
    var text: String
    var toolLabels: [String]
    var toolSteps: [ChatToolStep]
    var toolCount: Int
    var askCard: AskCard?
    var messageKey: Int?
    let timestamp: Date
    var provider: AgentProviderKind?

    init(
        id: String,
        kind: ChatItemKind,
        text: String,
        toolLabels: [String] = [],
        toolSteps: [ChatToolStep] = [],
        toolCount: Int = 0,
        askCard: AskCard? = nil,
        messageKey: Int? = nil,
        timestamp: Date = Date(),
        provider: AgentProviderKind? = nil
    ) {
        self.id = id
        self.kind = kind
        self.text = text
        self.toolLabels = toolLabels
        self.toolSteps = toolSteps
        self.toolCount = toolCount
        self.askCard = askCard
        self.messageKey = messageKey
        self.timestamp = timestamp
        self.provider = provider
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, text, toolLabels, toolSteps, toolCount, askCard, messageKey, timestamp, provider
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = try c.decode(ChatItemKind.self, forKey: .kind)
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        toolLabels = try c.decodeIfPresent([String].self, forKey: .toolLabels) ?? []
        toolSteps = try c.decodeIfPresent([ChatToolStep].self, forKey: .toolSteps) ?? []
        toolCount = try c.decodeIfPresent(Int.self, forKey: .toolCount) ?? max(toolSteps.count, toolLabels.count)
        askCard = try c.decodeIfPresent(AskCard.self, forKey: .askCard)
        messageKey = try c.decodeIfPresent(Int.self, forKey: .messageKey)
        timestamp = try c.decodeIfPresent(Date.self, forKey: .timestamp) ?? Date()
        provider = try c.decodeIfPresent(AgentProviderKind.self, forKey: .provider)
    }

    static func user(_ text: String, at date: Date = Date()) -> ChatMessageItem {
        ChatMessageItem(
            id: UUID().uuidString,
            kind: .user,
            text: text,
            timestamp: date
        )
    }

    static func assistant(_ text: String, key: Int, provider: AgentProviderKind, at date: Date = Date()) -> ChatMessageItem {
        ChatMessageItem(
            id: UUID().uuidString,
            kind: .assistant,
            text: text,
            messageKey: key,
            timestamp: date,
            provider: provider
        )
    }

    static func thinking(_ text: String, key: Int, provider: AgentProviderKind, at date: Date = Date()) -> ChatMessageItem {
        ChatMessageItem(
            id: UUID().uuidString,
            kind: .thinking,
            text: text,
            messageKey: key,
            timestamp: date,
            provider: provider
        )
    }

    static func tools(firstLabel: String, provider: AgentProviderKind, at date: Date = Date()) -> ChatMessageItem {
        let step = ChatToolStep(title: firstLabel, status: .completed, startedAt: date, finishedAt: date)
        return ChatMessageItem(
            id: UUID().uuidString,
            kind: .tools,
            text: "",
            toolLabels: [firstLabel],
            toolSteps: [step],
            toolCount: 1,
            timestamp: date,
            provider: provider
        )
    }

    static func tools(firstStep: ChatToolStep, provider: AgentProviderKind, at date: Date = Date()) -> ChatMessageItem {
        ChatMessageItem(
            id: UUID().uuidString,
            kind: .tools,
            text: "",
            toolLabels: [firstStep.title],
            toolSteps: [firstStep],
            toolCount: 1,
            timestamp: date,
            provider: provider
        )
    }

    static func ask(_ card: AskCard, provider: AgentProviderKind, at date: Date = Date()) -> ChatMessageItem {
        ChatMessageItem(
            id: "ask-\(card.id)",
            kind: .ask,
            text: card.title,
            askCard: card,
            timestamp: date,
            provider: provider
        )
    }

    static func note(_ text: String, at date: Date = Date()) -> ChatMessageItem {
        ChatMessageItem(
            id: UUID().uuidString,
            kind: .note,
            text: text,
            timestamp: date
        )
    }
}

struct AgentConversationMeta: Codable, Equatable, Identifiable, Sendable {
    let id: String
    var title: String
    var provider: AgentProviderKind
    var model: String
    var effort: String
    var nativeSessionID: String?
    var updatedAt: Date
}

final class AgentTranscriptStore: @unchecked Sendable {
    private let rootDirectory: URL
    private let sessionsDirectory: URL
    private let handoffsDirectory: URL
    private let indexURL: URL
    private let fileManager: FileManager
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let ioQueue = DispatchQueue(label: "io.github.ber-ners.Margin.agent.transcript")

    init(
        rootDirectory: URL = BuildConfig.dataRootURL.appendingPathComponent("agent-chat", isDirectory: true),
        fileManager: FileManager = .default
    ) {
        self.rootDirectory = rootDirectory
        self.sessionsDirectory = rootDirectory.appendingPathComponent("sessions", isDirectory: true)
        self.handoffsDirectory = rootDirectory.appendingPathComponent("handoffs", isDirectory: true)
        self.indexURL = rootDirectory.appendingPathComponent("conversations.json")
        self.fileManager = fileManager

        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .millisecondsSince1970
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .millisecondsSince1970
        self.decoder = dec
    }

    func loadConversations() -> [AgentConversationMeta] {
        ioQueue.sync {
            guard let data = try? Data(contentsOf: indexURL),
                  let items = try? decoder.decode([AgentConversationMeta].self, from: data) else {
                return []
            }
            return items.sorted { $0.updatedAt > $1.updatedAt }
        }
    }

    func saveConversations(_ list: [AgentConversationMeta]) {
        ioQueue.sync {
            try? fileManager.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
            if let data = try? encoder.encode(list) {
                try? data.write(to: indexURL, options: .atomic)
            }
        }
    }

    func loadItems(conversationID: String) -> [ChatMessageItem] {
        ioQueue.sync {
            let fileURL = sessionFileURL(for: conversationID)
            guard let text = try? String(contentsOf: fileURL, encoding: .utf8) else {
                return []
            }
            // Last entry for a given ID wins (supports resolved ask cards & growing tool groups).
            var order: [String] = []
            var byID: [String: ChatMessageItem] = [:]
            for line in text.split(whereSeparator: \.isNewline) {
                guard let lineData = String(line).data(using: .utf8),
                      var item = try? decoder.decode(ChatMessageItem.self, from: lineData) else {
                    continue
                }
                if item.kind == .ask, var card = item.askCard, !card.isResolved {
                    // Pending ask cards from a previous process can no longer be answered.
                    card.isResolved = true
                    item.askCard = card
                }
                if byID[item.id] == nil {
                    order.append(item.id)
                }
                byID[item.id] = item
            }
            return order.compactMap { byID[$0] }
        }
    }

    func saveItems(_ items: [ChatMessageItem], conversationID: String) {
        ioQueue.sync {
            try? fileManager.createDirectory(at: sessionsDirectory, withIntermediateDirectories: true)
            let fileURL = sessionFileURL(for: conversationID)
            var output = Data()
            for item in items.suffix(400) {
                if let encoded = try? encoder.encode(item) {
                    output.append(encoded)
                    output.append(0x0A)
                }
            }
            try? output.write(to: fileURL, options: .atomic)
        }
    }

    func deleteConversation(id: String) {
        ioQueue.sync {
            let fileURL = sessionFileURL(for: id)
            try? fileManager.removeItem(at: fileURL)
        }
    }

    /// Generates handoff markdown files (and returns a concise prompt lead) when
    /// switching providers mid-conversation.
    func buildHandoffLead(
        conversationID: String,
        items: [ChatMessageItem],
        from fromProvider: AgentProviderKind,
        to toProvider: AgentProviderKind,
        maxInlineChars: Int = 8_000
    ) -> String {
        let turns = items.filter { ($0.kind == .user || $0.kind == .assistant) && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !turns.isEmpty else { return "" }

        let toolSteps = items
            .filter { $0.kind == .tools }
            .flatMap(\.toolLabels)
            .suffix(40)

        let formattedTurns = turns.map { item -> String in
            let speaker = item.kind == .user ? "User" : fromProvider.displayName
            return "**\(speaker)**: \(item.text)"
        }

        // Keep up to 40,000 chars for the handoff file and up to maxInlineChars for inline recap.
        let fileTranscript = Self.tailTranscript(formattedTurns, maxChars: 40_000)
        var markdownLines: [String] = [
            "# Handoff from \(fromProvider.displayName) to \(toProvider.displayName)",
            "",
            "Always verify current schedule/tasks via `marginctl` before modifying anything; live Margin data overrides any stale notes below.",
            ""
        ]
        if !toolSteps.isEmpty {
            markdownLines.append("## Recent actions by \(fromProvider.displayName)")
            markdownLines.append(contentsOf: toolSteps.map { "- \($0)" })
            markdownLines.append("")
        }
        markdownLines.append("## Recent conversation")
        markdownLines.append(fileTranscript.text)
        let markdown = markdownLines.joined(separator: "\n") + "\n"

        // Save handoff file on disk for long conversations so the new agent can read/grep it if needed.
        var savedPath: String?
        if markdown.count > maxInlineChars {
            ioQueue.sync {
                try? fileManager.createDirectory(at: handoffsDirectory, withIntermediateDirectories: true)
                let stamp = Int(Date().timeIntervalSince1970)
                let safe = conversationID.replacingOccurrences(of: #"[^\w.-]"#, with: "_", options: .regularExpression)
                let fileURL = handoffsDirectory.appendingPathComponent("\(safe)-\(stamp).md")
                if (try? markdown.write(to: fileURL, atomically: true, encoding: .utf8)) != nil {
                    savedPath = fileURL.path
                }
            }
        }

        let inline = Self.tailTranscript(formattedTurns, maxChars: maxInlineChars)
        var leadParts: [String] = [
            "[Context handoff: This conversation was previously handled by \(fromProvider.displayName) and is now handed off to you (\(toProvider.displayName)). Verify live Margin state via marginctl before making edits.]"
        ]
        if let savedPath, inline.kept < formattedTurns.count {
            leadParts.append("Full earlier handoff transcript saved at: \(savedPath)")
        }
        if !toolSteps.isEmpty {
            leadParts.append("Recent actions:\n" + toolSteps.suffix(12).map { "- \($0)" }.joined(separator: "\n"))
        }
        leadParts.append("Recent messages:\n\(inline.text)")
        return leadParts.joined(separator: "\n\n")
    }

    /// Builds a compact recap for automatic recovery when a vendor native session expires.
    static func buildRecoveryRecap(items: [ChatMessageItem], maxChars: Int = 6_000) -> String {
        let formatted = items.compactMap { item -> String? in
            guard item.kind == .user || item.kind == .assistant else { return nil }
            let trimmed = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let clipped = trimmed.count > 1200 ? String(trimmed.prefix(1200)) + "…" : trimmed
            return "\(item.kind == .user ? "User" : "Assistant"): \(clipped)"
        }
        let tail = tailTranscript(formatted, maxChars: maxChars)
        guard !tail.text.isEmpty else { return "" }
        return "[Previous CLI session expired; continuing in a fresh session. Recent conversation:]\n\n\(tail.text)"
    }

    private static func tailTranscript(_ lines: [String], maxChars: Int) -> (text: String, kept: Int) {
        var collected: [String] = []
        var total = 0
        for line in lines.reversed() {
            if total + line.count > maxChars && !collected.isEmpty { break }
            collected.append(line)
            total += line.count + 2
        }
        return (collected.reversed().joined(separator: "\n\n"), collected.count)
    }

    private func sessionFileURL(for conversationID: String) -> URL {
        let safe = conversationID.replacingOccurrences(of: #"[^\w.-]"#, with: "_", options: .regularExpression)
        return sessionsDirectory.appendingPathComponent("\(safe).jsonl")
    }
}
