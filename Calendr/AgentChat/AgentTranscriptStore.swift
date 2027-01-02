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
import UniformTypeIdentifiers

enum ChatItemKind: String, Codable, Equatable, Sendable {
    case user
    case assistant
    case thinking
    case tools
    case ask
    case note
    case marginAction
    case genUI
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

struct ChatAttachmentMeta: Codable, Equatable, Identifiable, Sendable {
    let id: String
    var name: String
    var path: String
    var kind: String // "image", "pdf", "file"

    init(id: String = UUID().uuidString, name: String, path: String, kind: String = "file") {
        self.id = id
        self.name = name
        self.path = path
        self.kind = kind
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
    var attachments: [ChatAttachmentMeta]
    var operationID: String?
    var thinkingDurationSeconds: Double?
    var marginActionCard: MarginActionCardData?
    var genUIBlocks: [AgentGenUIBlock]?
    var genUIState: AgentGenUIInteractionState?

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
        provider: AgentProviderKind? = nil,
        attachments: [ChatAttachmentMeta] = [],
        operationID: String? = nil,
        thinkingDurationSeconds: Double? = nil,
        marginActionCard: MarginActionCardData? = nil,
        genUIBlocks: [AgentGenUIBlock]? = nil,
        genUIState: AgentGenUIInteractionState? = nil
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
        self.attachments = attachments
        self.operationID = operationID
        self.thinkingDurationSeconds = thinkingDurationSeconds
        self.marginActionCard = marginActionCard
        self.genUIBlocks = genUIBlocks
        self.genUIState = genUIState
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, text, toolLabels, toolSteps, toolCount, askCard, messageKey, timestamp, provider, attachments, operationID, thinkingDurationSeconds, marginActionCard, genUIBlocks, genUIState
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
        attachments = try c.decodeIfPresent([ChatAttachmentMeta].self, forKey: .attachments) ?? []
        operationID = try c.decodeIfPresent(String.self, forKey: .operationID)
        thinkingDurationSeconds = try c.decodeIfPresent(Double.self, forKey: .thinkingDurationSeconds)
        marginActionCard = try c.decodeIfPresent(MarginActionCardData.self, forKey: .marginActionCard)
        genUIBlocks = try c.decodeIfPresent([AgentGenUIBlock].self, forKey: .genUIBlocks)
        genUIState = try c.decodeIfPresent(AgentGenUIInteractionState.self, forKey: .genUIState)
    }

    static func user(_ text: String, attachments: [ChatAttachmentMeta] = [], at date: Date = Date()) -> ChatMessageItem {
        ChatMessageItem(
            id: UUID().uuidString,
            kind: .user,
            text: text,
            timestamp: date,
            attachments: attachments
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

    static func genUI(_ blocks: [AgentGenUIBlock], provider: AgentProviderKind?, at date: Date = Date()) -> ChatMessageItem {
        ChatMessageItem(
            id: UUID().uuidString,
            kind: .genUI,
            text: "",
            timestamp: date,
            provider: provider,
            genUIBlocks: blocks
        )
    }

    static func marginAction(_ card: MarginActionCardData, provider: AgentProviderKind?, at date: Date = Date()) -> ChatMessageItem {
        ChatMessageItem(
            id: "margin-action-\(card.id)",
            kind: .marginAction,
            text: card.title,
            timestamp: date,
            provider: provider,
            operationID: card.operationID,
            marginActionCard: card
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
    var isPinned: Bool
    var lastPreview: String

    init(
        id: String,
        title: String,
        provider: AgentProviderKind,
        model: String,
        effort: String,
        nativeSessionID: String?,
        updatedAt: Date,
        isPinned: Bool = false,
        lastPreview: String = ""
    ) {
        self.id = id
        self.title = title
        self.provider = provider
        self.model = model
        self.effort = effort
        self.nativeSessionID = nativeSessionID
        self.updatedAt = updatedAt
        self.isPinned = isPinned
        self.lastPreview = lastPreview
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, provider, model, effort, nativeSessionID, updatedAt, isPinned, lastPreview
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        provider = try c.decode(AgentProviderKind.self, forKey: .provider)
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? ""
        effort = try c.decodeIfPresent(String.self, forKey: .effort) ?? ""
        nativeSessionID = try c.decodeIfPresent(String.self, forKey: .nativeSessionID)
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        isPinned = try c.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        lastPreview = try c.decodeIfPresent(String.self, forKey: .lastPreview) ?? ""
    }
}

struct AgentDraftPayload: Codable, Equatable, Sendable {
    var text: String
    var attachments: [ChatAttachmentMeta]
    var updatedAt: Date

    init(text: String, attachments: [ChatAttachmentMeta] = [], updatedAt: Date = Date()) {
        self.text = text
        self.attachments = attachments
        self.updatedAt = updatedAt
    }

    var isEmpty: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && attachments.isEmpty
    }
}

struct TranscriptPage: Equatable, Sendable {
    let items: [ChatMessageItem]
    let totalCount: Int
    let hasMoreOlder: Bool
}

enum AgentAttachmentError: Error, LocalizedError, Equatable {
    case fileTooLarge(maxBytes: Int)
    case unreadableFile

    var errorDescription: String? {
        switch self {
        case .fileTooLarge: return Strings.AgentChat.attachmentTooLarge
        case .unreadableFile: return Strings.AgentChat.errorGeneric
        }
    }
}

final class AgentTranscriptStore: @unchecked Sendable {
    static let maxAttachmentBytes = 25 * 1024 * 1024
    private static let compactionAppendThreshold = 200
    private static let maxInputHistoryCount = 80
    private static let maxInputHistoryItemLength = 4_000

    private let rootDirectory: URL
    private let sessionsDirectory: URL
    private let handoffsDirectory: URL
    private let draftsDirectory: URL
    private let attachmentsDirectory: URL
    private let indexURL: URL
    private let inputHistoryURL: URL
    private let fileManager: FileManager
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let ioQueue = DispatchQueue(label: "io.github.ber-ners.Margin.agent.transcript")
    private var appendsSinceCompaction: [String: Int] = [:]
    private var writeVersionByConversation: [String: Int] = [:]

    init(
        rootDirectory: URL = BuildConfig.dataRootURL.appendingPathComponent("agent-chat", isDirectory: true),
        fileManager: FileManager = .default
    ) {
        self.rootDirectory = rootDirectory
        self.sessionsDirectory = rootDirectory.appendingPathComponent("sessions", isDirectory: true)
        self.handoffsDirectory = rootDirectory.appendingPathComponent("handoffs", isDirectory: true)
        self.draftsDirectory = rootDirectory.appendingPathComponent("drafts", isDirectory: true)
        self.attachmentsDirectory = rootDirectory.appendingPathComponent("attachments", isDirectory: true)
        self.indexURL = rootDirectory.appendingPathComponent("conversations.json")
        self.inputHistoryURL = rootDirectory.appendingPathComponent("input-history.json")
        self.fileManager = fileManager

        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .millisecondsSince1970
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .millisecondsSince1970
        self.decoder = dec
    }

    /// Blocks until all queued asynchronous appends finish writing to disk.
    func flush() {
        ioQueue.sync {}
    }

    func loadConversations() -> [AgentConversationMeta] {
        ioQueue.sync {
            guard let data = try? Data(contentsOf: indexURL),
                  let items = try? decoder.decode([AgentConversationMeta].self, from: data) else {
                return []
            }
            return items.sorted { lhs, rhs in
                if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
                return lhs.updatedAt > rhs.updatedAt
            }
        }
    }

    func saveConversations(_ list: [AgentConversationMeta]) {
        ioQueue.async { [self] in
            ensurePrivateDirectory(rootDirectory)
            if let data = try? encoder.encode(list) {
                writePrivateData(data, to: indexURL)
            }
        }
    }

    func loadItems(conversationID: String) -> [ChatMessageItem] {
        var loadedResult: (items: [ChatMessageItem], rawLineCount: Int) = ([], 0)
        var snapshotVersion = 0
        ioQueue.sync {
            loadedResult = loadAllItemsLocked(conversationID: conversationID)
            snapshotVersion = writeVersionByConversation[conversationID] ?? 0
        }
        scheduleCompactionIfNeeded(loadedResult, snapshotVersion: snapshotVersion, conversationID: conversationID)
        return loadedResult.items
    }

    func loadRecentItems(conversationID: String, limit: Int = 80) -> TranscriptPage {
        var loadedResult: (items: [ChatMessageItem], rawLineCount: Int) = ([], 0)
        var snapshotVersion = 0
        ioQueue.sync {
            loadedResult = loadAllItemsLocked(conversationID: conversationID)
            snapshotVersion = writeVersionByConversation[conversationID] ?? 0
        }
        scheduleCompactionIfNeeded(loadedResult, snapshotVersion: snapshotVersion, conversationID: conversationID)
        let all = loadedResult.items
        guard limit > 0, all.count > limit else {
            return TranscriptPage(items: all, totalCount: all.count, hasMoreOlder: false)
        }
        let slice = Array(all.suffix(limit))
        return TranscriptPage(items: slice, totalCount: all.count, hasMoreOlder: true)
    }

    func loadOlderItems(conversationID: String, alreadyLoadedFromEnd: Int, limit: Int = 60) -> TranscriptPage {
        ioQueue.sync {
            let all = loadAllItemsLocked(conversationID: conversationID).items
            let endIndex = max(0, all.count - max(0, alreadyLoadedFromEnd))
            guard endIndex > 0, limit > 0 else {
                return TranscriptPage(items: [], totalCount: all.count, hasMoreOlder: false)
            }
            let startIndex = max(0, endIndex - limit)
            let slice = Array(all[startIndex..<endIndex])
            return TranscriptPage(items: slice, totalCount: all.count, hasMoreOlder: startIndex > 0)
        }
    }

    /// Incrementally appends one item update line to the conversation JSONL file on the background
    /// IO queue, periodically compacting duplicate IDs without ever dropping older history.
    func appendItem(_ item: ChatMessageItem, conversationID: String) {
        ioQueue.async { [self] in
            appendItemLocked(item, conversationID: conversationID)
        }
    }

    func saveItems(_ items: [ChatMessageItem], conversationID: String) {
        ioQueue.sync {
            writeVersionByConversation[conversationID, default: 0] += 1
            writeAllItemsLocked(items, conversationID: conversationID)
            appendsSinceCompaction[conversationID] = 0
        }
    }

    func deleteConversation(id: String) {
        ioQueue.sync {
            writeVersionByConversation[id, default: 0] += 1
            try? fileManager.removeItem(at: sessionFileURL(for: id))
            try? fileManager.removeItem(at: draftFileURL(for: id))
            removeConversationArtifactsLocked(id: id)
            appendsSinceCompaction.removeValue(forKey: id)
        }
    }

    func clearConversationArtifacts(id: String) {
        ioQueue.sync {
            removeConversationArtifactsLocked(id: id)
        }
    }

    func removeAttachmentFile(path: String) {
        guard Self.isPathInsideAttachments(path, rootDirectory: rootDirectory) else { return }
        ioQueue.async { [self] in
            try? fileManager.removeItem(atPath: path)
        }
    }

    static func isPathInsideAttachments(
        _ path: String,
        rootDirectory: URL = BuildConfig.dataRootURL.appendingPathComponent("agent-chat", isDirectory: true)
    ) -> Bool {
        let base = rootDirectory.appendingPathComponent("attachments", isDirectory: true)
            .standardizedFileURL.resolvingSymlinksInPath().path
        let candidate = URL(fileURLWithPath: path)
            .standardizedFileURL.resolvingSymlinksInPath().path
        let prefix = base.hasSuffix("/") ? base : base + "/"
        return candidate.hasPrefix(prefix)
    }

    private func removeConversationArtifactsLocked(id: String) {
        try? fileManager.removeItem(at: attachmentFolderURL(for: id))
        let safePrefix = Self.sanitizedConversationID(id) + "-"
        if let files = try? fileManager.contentsOfDirectory(atPath: handoffsDirectory.path) {
            for name in files where name.hasPrefix(safePrefix) && name.hasSuffix(".md") {
                try? fileManager.removeItem(at: handoffsDirectory.appendingPathComponent(name))
            }
        }
    }

    // MARK: - Attachments

    func storeAttachment(data: Data, originalName: String, conversationID: String) throws -> ChatAttachmentMeta {
        guard data.count <= Self.maxAttachmentBytes else {
            throw AgentAttachmentError.fileTooLarge(maxBytes: Self.maxAttachmentBytes)
        }
        return try ioQueue.sync {
            let folder = attachmentFolderURL(for: conversationID)
            ensurePrivateDirectory(folder)
            let cleanName = Self.sanitizedFilename(originalName)
            let stamp = Self.attachmentTimestamp()
            let short = String(UUID().uuidString.prefix(6)).lowercased()
            let dest = folder.appendingPathComponent("\(stamp)-\(short)-\(cleanName)")
            try writePrivateDataThrowing(data, to: dest)
            return ChatAttachmentMeta(
                name: cleanName,
                path: dest.path,
                kind: Self.classifyAttachmentKind(filename: cleanName)
            )
        }
    }

    func storeAttachment(fileURL: URL, conversationID: String) throws -> ChatAttachmentMeta {
        let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values?.isRegularFile == true else {
            throw AgentAttachmentError.unreadableFile
        }
        if let size = values?.fileSize, size > Self.maxAttachmentBytes {
            throw AgentAttachmentError.fileTooLarge(maxBytes: Self.maxAttachmentBytes)
        }
        let data = try Data(contentsOf: fileURL)
        return try storeAttachment(data: data, originalName: fileURL.lastPathComponent, conversationID: conversationID)
    }

    static func classifyAttachmentKind(filename: String) -> String {
        let ext = (filename as NSString).pathExtension.lowercased()
        if let ut = UTType(filenameExtension: ext) {
            if ut.conforms(to: .image) { return "image" }
            if ut.conforms(to: .pdf) { return "pdf" }
        }
        if ["png", "jpg", "jpeg", "webp", "gif", "heic", "tiff", "bmp"].contains(ext) {
            return "image"
        }
        if ext == "pdf" { return "pdf" }
        return "file"
    }

    static func sanitizedConversationID(_ conversationID: String) -> String {
        let cleaned = conversationID.replacingOccurrences(of: #"[^A-Za-z0-9_-]"#, with: "_", options: .regularExpression)
        let trimmed = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        if trimmed.isEmpty { return "default" }
        return String(cleaned.prefix(128))
    }

    private func attachmentFolderURL(for conversationID: String) -> URL {
        attachmentsDirectory.appendingPathComponent(Self.sanitizedConversationID(conversationID), isDirectory: true)
    }

    private static func sanitizedFilename(_ raw: String) -> String {
        let base = (raw as NSString).lastPathComponent
        let cleaned = base.replacingOccurrences(of: #"[/\\\x00-\x1f]"#, with: "_", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "attachment.bin" : String(cleaned.prefix(120))
    }

    private static func attachmentTimestamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: Date())
    }

    // MARK: - Drafts & Input History

    func loadDraft(conversationID: String) -> AgentDraftPayload? {
        ioQueue.sync {
            let url = draftFileURL(for: conversationID)
            guard let data = try? Data(contentsOf: url),
                  let payload = try? decoder.decode(AgentDraftPayload.self, from: data),
                  !payload.isEmpty else {
                return nil
            }
            return payload
        }
    }

    func saveDraft(_ draft: AgentDraftPayload?, conversationID: String) {
        ioQueue.async { [self] in
            let url = draftFileURL(for: conversationID)
            guard let draft, !draft.isEmpty else {
                try? fileManager.removeItem(at: url)
                return
            }
            ensurePrivateDirectory(draftsDirectory)
            if let data = try? encoder.encode(draft) {
                writePrivateData(data, to: url)
            }
        }
    }

    func loadInputHistory() -> [String] {
        ioQueue.sync {
            guard let data = try? Data(contentsOf: inputHistoryURL),
                  let list = try? decoder.decode([String].self, from: data) else {
                return []
            }
            return list
        }
    }

    func recordInputHistory(_ rawText: String) {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= Self.maxInputHistoryItemLength else { return }
        ioQueue.async { [self] in
            var list: [String]
            if let data = try? Data(contentsOf: inputHistoryURL),
               let existing = try? decoder.decode([String].self, from: data) {
                list = existing
            } else {
                list = []
            }
            list.removeAll { $0 == trimmed }
            list.append(trimmed)
            if list.count > Self.maxInputHistoryCount {
                list = Array(list.suffix(Self.maxInputHistoryCount))
            }
            ensurePrivateDirectory(rootDirectory)
            if let data = try? encoder.encode(list) {
                writePrivateData(data, to: inputHistoryURL)
            }
        }
    }

    // MARK: - Internal JSONL Helpers

    private func loadAllItemsLocked(conversationID: String) -> (items: [ChatMessageItem], rawLineCount: Int) {
        let fileURL = sessionFileURL(for: conversationID)
        guard let fileData = try? Data(contentsOf: fileURL), !fileData.isEmpty else {
            return ([], 0)
        }
        // Last entry for a given ID wins (supports streaming updates, resolved ask cards & growing tool groups).
        var order: [String] = []
        var byID: [String: ChatMessageItem] = [:]
        var rawLines = 0
        for lineSlice in fileData.split(separator: 0x0A, omittingEmptySubsequences: true) {
            rawLines += 1
            guard var item = try? decoder.decode(ChatMessageItem.self, from: lineSlice) else {
                continue
            }
            if item.kind == .ask, var card = item.askCard, !card.isResolved {
                // Pending ask cards from a previous process can no longer be answered.
                card.isResolved = true
                item.askCard = card
            }
            if item.kind == .tools, item.toolSteps.contains(where: { $0.status == .running }) {
                // Tool steps left `.running` in a previous process are no longer executing;
                // finalize them on load so relaunching never renders stale spinning steps.
                for idx in item.toolSteps.indices where item.toolSteps[idx].status == .running {
                    item.toolSteps[idx].status = .completed
                    if item.toolSteps[idx].finishedAt == nil {
                        item.toolSteps[idx].finishedAt = item.timestamp
                    }
                }
            }
            if byID[item.id] == nil {
                order.append(item.id)
            }
            byID[item.id] = item
        }
        return (order.compactMap { byID[$0] }, rawLines)
    }

    private func needsCompaction(_ loaded: (items: [ChatMessageItem], rawLineCount: Int)) -> Bool {
        loaded.rawLineCount > max(200, loaded.items.count * 2)
    }

    private func scheduleCompactionIfNeeded(
        _ loaded: (items: [ChatMessageItem], rawLineCount: Int),
        snapshotVersion: Int,
        conversationID: String
    ) {
        guard needsCompaction(loaded) else { return }
        ioQueue.async { [self] in
            // Skip compaction if a newer write superseded this snapshot.
            guard (writeVersionByConversation[conversationID] ?? 0) == snapshotVersion else { return }
            writeAllItemsLocked(loaded.items, conversationID: conversationID)
            appendsSinceCompaction[conversationID] = 0
        }
    }

    private func compactIfNeededLocked(
        _ loaded: (items: [ChatMessageItem], rawLineCount: Int),
        conversationID: String
    ) {
        if needsCompaction(loaded) {
            writeAllItemsLocked(loaded.items, conversationID: conversationID)
            appendsSinceCompaction[conversationID] = 0
        }
    }

    private func appendItemLocked(_ item: ChatMessageItem, conversationID: String) {
        writeVersionByConversation[conversationID, default: 0] += 1
        ensurePrivateDirectory(sessionsDirectory)
        let fileURL = sessionFileURL(for: conversationID)
        guard var encoded = try? encoder.encode(item) else { return }
        encoded.append(0x0A)

        if !fileManager.fileExists(atPath: fileURL.path) {
            writePrivateData(encoded, to: fileURL)
            appendsSinceCompaction[conversationID] = 1
            return
        }

        do {
            let handle = try FileHandle(forWritingTo: fileURL)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: encoded)
        } catch {
            // Never overwrite an existing transcript with a single line on append failure.
            NSLog("AgentTranscriptStore failed to append to %@: %@", fileURL.lastPathComponent, error.localizedDescription)
            return
        }

        let count = (appendsSinceCompaction[conversationID] ?? 0) + 1
        appendsSinceCompaction[conversationID] = count
        if count >= Self.compactionAppendThreshold {
            let loaded = loadAllItemsLocked(conversationID: conversationID)
            compactIfNeededLocked(loaded, conversationID: conversationID)
            appendsSinceCompaction[conversationID] = 0
        }
    }

    private func writeAllItemsLocked(_ items: [ChatMessageItem], conversationID: String) {
        ensurePrivateDirectory(sessionsDirectory)
        let fileURL = sessionFileURL(for: conversationID)
        var output = Data()
        for item in items {
            if let encoded = try? encoder.encode(item) {
                output.append(encoded)
                output.append(0x0A)
            }
        }
        writePrivateData(output, to: fileURL)
    }

    private func ensurePrivateDirectory(_ url: URL) {
        try? fileManager.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }

    private func writePrivateData(_ data: Data, to url: URL) {
        try? writePrivateDataThrowing(data, to: url)
    }

    private func writePrivateDataThrowing(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
        try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func draftFileURL(for conversationID: String) -> URL {
        draftsDirectory.appendingPathComponent("\(Self.sanitizedConversationID(conversationID)).json")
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
                ensurePrivateDirectory(handoffsDirectory)
                let stamp = Int(Date().timeIntervalSince1970)
                let safe = Self.sanitizedConversationID(conversationID)
                let fileURL = handoffsDirectory.appendingPathComponent("\(safe)-\(stamp).md")
                if let data = markdown.data(using: .utf8), (try? writePrivateDataThrowing(data, to: fileURL)) != nil {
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
        sessionsDirectory.appendingPathComponent("\(Self.sanitizedConversationID(conversationID)).jsonl")
    }
}
