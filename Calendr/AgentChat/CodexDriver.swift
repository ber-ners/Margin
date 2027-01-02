//
//  CodexDriver.swift
//  Calendr
//
//  Native Swift driver for OpenAI Codex CLI (`codex app-server`) via stdio
//  JSON-RPC. Supports thread/resume, mid-turn turn/steer, live model/effort
//  retuning, old & new approval schemas, and rate-limit events.
//  Public macOS APIs only.
//

import Foundation

actor CodexDriver: AgentDriver {
    nonisolated let kind: AgentProviderKind = .codex
    nonisolated let events: AsyncStream<AgentEvent>

    private let eventBuffer: CoalescingAgentEventBuffer
    private let config: AgentDriverConfig
    private let driverInstanceID = String(UUID().uuidString.prefix(8)).lowercased()
    private var rpc: JsonRpcClient?
    private(set) var nativeSessionID: String?

    private var currentModel: String?
    private var currentEffort: String?
    private var activeTurnID: String?
    private var endedTurnIDs = Set<String>()
    private var rateLimitFull = false
    private var messageCounter = 0
    private var streamedItemIDs = Set<String>()
    private var activeStreamMessageKey: [String: Int] = [:]
    private var streamedReasoningIDs = Set<String>()
    private var activeReasoningKey: [String: Int] = [:]

    private struct PendingAsk {
        let continuation: CheckedContinuation<JSONValue, Error>
        let buildReply: @Sendable (AskReply) throws -> JSONValue
    }
    private var pendingAsks: [String: PendingAsk] = [:]

    init(config: AgentDriverConfig) {
        self.config = config
        self.nativeSessionID = config.resumeSessionID
        self.currentModel = config.model
        self.currentEffort = config.effort
        let buffer = CoalescingAgentEventBuffer()
        self.eventBuffer = buffer
        self.events = buffer.stream
    }

    func start() async throws {
        let client = JsonRpcClient(
            includeJsonRpcField: false,
            onNotify: { [weak self] method, params in
                await self?.handleNotify(method: method, params: params)
            },
            onRequest: { [weak self] method, params, reqID in
                guard let self else { throw PosixProcessError.processNotRunning }
                return try await self.handleRequest(method: method, params: params, requestID: reqID)
            },
            onNonJSON: { [weak self] line in
                Task { await self?.emit(.log("Codex non-JSON: \(line.prefix(240))")) }
            },
            onExit: { [weak self] info in
                Task { await self?.handleExit(info) }
            }
        )

        try await client.start(
            executablePath: config.executablePath,
            arguments: ["app-server"],
            workingDirectory: config.workingDirectory,
            environment: config.environment
        )
        self.rpc = client

        _ = try await client.call(method: "initialize", params: [
            "clientInfo": .object([
                "name": .string("margin"),
                "title": .string("Margin"),
                "version": .string(BuildConfig.shortVersion)
            ])
        ])
        await client.notify(method: "initialized")

        var extra: [String: JSONValue] = [
            "cwd": .string(config.workingDirectory),
            "approvalPolicy": .string(config.askBeforeAct ? "untrusted" : "never"),
            "sandbox": .string(config.askBeforeAct ? "workspace-write" : "danger-full-access")
        ]
        if let currentModel, !currentModel.isEmpty {
            extra["model"] = .string(currentModel)
        }
        if !config.systemNotes.isEmpty {
            extra["developerInstructions"] = .string(config.systemNotes)
        }

        var response: JSONValue?
        if let resumeID = nativeSessionID, !resumeID.isEmpty {
            var resumeParams = extra
            resumeParams["threadId"] = .string(resumeID)
            do {
                response = try await client.call(method: "thread/resume", params: resumeParams)
            } catch {
                emit(.freshFallback("\(resumeID): \(error.localizedDescription)"))
            }
        }
        if response == nil {
            response = try await client.call(method: "thread/start", params: extra)
        }

        if let threadID = response?["thread"]?["id"]?.stringValue, !threadID.isEmpty {
            if threadID != nativeSessionID {
                nativeSessionID = threadID
                emit(.nativeSessionID(threadID))
            }
        }
    }

    func send(_ text: String) async throws {
        guard let rpc, let threadID = nativeSessionID else {
            throw PosixProcessError.processNotRunning
        }

        if let turnID = activeTurnID {
            do {
                _ = try await rpc.call(method: "turn/steer", params: [
                    "threadId": .string(threadID),
                    "expectedTurnId": .string(turnID),
                    "input": .array([.object(["type": .string("text"), "text": .string(text)])])
                ])
                return
            } catch {
                emit(.log("Codex steer fallback: \(error.localizedDescription)"))
                if activeTurnID != nil {
                    // Do not emit .turnPhase(.error) while the active turn is still running;
                    // doing so would prematurely tear down UI turn state and drain queued messages.
                    return
                }
            }
        }

        emit(.turnPhase(phase: .running))
        var params: [String: JSONValue] = [
            "threadId": .string(threadID),
            "input": .array([.object(["type": .string("text"), "text": .string(text)])])
        ]
        if let currentModel, !currentModel.isEmpty {
            params["model"] = .string(currentModel)
        }
        if let currentEffort, !currentEffort.isEmpty {
            params["effort"] = .string(currentEffort)
        }

        do {
            let result = try await rpc.call(method: "turn/start", params: params)
            if let startedID = result["turn"]?["id"]?.stringValue, !endedTurnIDs.contains(startedID) {
                activeTurnID = startedID
            }
        } catch {
            emit(.turnPhase(phase: .error, error: String(error.localizedDescription.prefix(300))))
        }
    }

    func answer(askID: String, reply: AskReply) async -> Bool {
        guard let pending = pendingAsks.removeValue(forKey: askID) else { return false }
        do {
            let response = try pending.buildReply(reply)
            pending.continuation.resume(returning: response)
        } catch {
            pending.continuation.resume(throwing: error)
        }
        emit(.askResolved(id: askID))
        return true
    }

    func answerWithFreeText(_ text: String) async -> Bool {
        return false
    }

    func retune(model: String?, effort: String?) async -> Bool {
        if let model { currentModel = model }
        currentEffort = effort
        return true
    }

    func interrupt() async {
        failAllPendingAsks(with: CancellationError(), notifyResolved: true)
        guard let rpc, let threadID = nativeSessionID, let turnID = activeTurnID else { return }
        _ = try? await rpc.call(method: "turn/interrupt", params: [
            "threadId": .string(threadID),
            "turnId": .string(turnID)
        ])
    }

    func close() async {
        failAllPendingAsks(with: PosixProcessError.processNotRunning, notifyResolved: false)
        await rpc?.close()
        rpc = nil
        eventBuffer.finish()
    }

    private func failAllPendingAsks(with error: Error, notifyResolved: Bool) {
        let asks = pendingAsks
        pendingAsks.removeAll()
        for (id, pending) in asks {
            pending.continuation.resume(throwing: error)
            if notifyResolved {
                emit(.askResolved(id: id))
            }
        }
    }

    // MARK: - RPC Handlers

    private func handleRequest(method: String, params: [String: JSONValue], requestID: JSONValue) async throws -> JSONValue {
        let askID = "codex-\(driverInstanceID)-\(requestID.compactJSONString)"

        if !config.askBeforeAct {
            if method == "item/commandExecution/requestApproval" || method == "item/fileChange/requestApproval" {
                return .object(["decision": .string("acceptForSession")])
            }
            if method == "execCommandApproval" || method == "applyPatchApproval" {
                return .object(["decision": .string("approved_for_session")])
            }
            if method == "item/permissions/requestApproval" {
                return .object([
                    "permissions": params["permissions"] ?? .object([:]),
                    "scope": .string("turn")
                ])
            }
        }

        let isLegacy = method == "execCommandApproval" || method == "applyPatchApproval"
        let isPermissions = method == "item/permissions/requestApproval"
        let isApproval = isLegacy || isPermissions
            || method == "item/commandExecution/requestApproval"
            || method == "item/fileChange/requestApproval"

        if isApproval {
            let isCmd = method == "execCommandApproval" || method == "item/commandExecution/requestApproval"
            let commandText: String
            if let arr = params["command"]?.arrayValue {
                commandText = arr.compactMap(\.stringValue).joined(separator: " ")
            } else {
                commandText = params["command"]?.stringValue ?? ""
            }
            let files = params["fileChanges"]?.objectValue?.keys.sorted().joined(separator: "\n") ?? ""
            let detail = [
                isCmd ? commandText : (files.isEmpty ? (params["grantRoot"]?.stringValue ?? "") : files),
                params["reason"]?.stringValue ?? "",
                isPermissions ? (params["permissions"]?.compactJSONString ?? "") : ""
            ].filter { !$0.isEmpty }.joined(separator: "\n")

            let card = AskCard(
                id: askID,
                kind: .permission,
                title: isPermissions ? Strings.AgentChat.permissionTitle : (isCmd ? Strings.AgentChat.runCommandTitle : Strings.AgentChat.editFilesTitle),
                detail: String(detail.prefix(2000)),
                options: [
                    AskOption(id: "allow", label: Strings.AgentChat.allow, kind: "allow_once"),
                    AskOption(id: "always", label: Strings.AgentChat.allowAlways, kind: "allow_always"),
                    AskOption(id: "deny", label: Strings.AgentChat.deny, kind: "reject_once")
                ]
            )
            let permissionsSnapshot = params["permissions"] ?? .object([:])
            return try await waitForAsk(card: card) { reply in
                if isPermissions {
                    let granted = (reply.optionID == "allow" || reply.optionID == "always") ? permissionsSnapshot : .object([:])
                    return .object([
                        "permissions": granted,
                        "scope": .string(reply.optionID == "always" ? "session" : "turn")
                    ])
                }
                let decision: String
                if isLegacy {
                    decision = reply.optionID == "allow" ? "approved" : (reply.optionID == "always" ? "approved_for_session" : "denied")
                } else {
                    decision = reply.optionID == "allow" ? "accept" : (reply.optionID == "always" ? "acceptForSession" : "decline")
                }
                return .object(["decision": .string(decision)])
            }
        }

        if method == "item/tool/requestUserInput" {
            let rawQuestions = params["questions"]?.arrayValue ?? []
            let parsed = Self.parseUserInputQuestions(rawQuestions)
            let questions = parsed.questions
            let rawQuestionIDs = parsed.rawQuestionIDs
            let card = AskCard(id: askID, kind: .question, title: Strings.AgentChat.questionTitle, questions: questions)
            return try await waitForAsk(card: card) { reply in
                var answers: [String: JSONValue] = [:]
                for (index, wireID) in rawQuestionIDs.enumerated() {
                    let picked = index < reply.answers.count ? reply.answers[index] : []
                    answers[wireID] = .object(["answers": .array(picked.map { .string($0) })])
                }
                return .object(["answers": .object(answers)])
            }
        }

        let card = AskCard(
            id: askID,
            kind: .other,
            title: method,
            detail: String(JSONValue.object(params).compactJSONString.prefix(1500)),
            options: [
                AskOption(id: "allow", label: Strings.AgentChat.allow),
                AskOption(id: "deny", label: Strings.AgentChat.deny)
            ]
        )
        let isElicit = method.localizedCaseInsensitiveContains("elicitation")
        return try await waitForAsk(card: card) { reply in
            if reply.optionID == "allow" {
                return isElicit ? .object(["action": .string("accept"), "content": .object([:])]) : .object([:])
            }
            if isElicit { return .object(["action": .string("decline")]) }
            throw JsonRpcError(code: -32000, message: "User declined", data: nil)
        }
    }

    private func waitForAsk(
        card: AskCard,
        buildReply: @escaping @Sendable (AskReply) throws -> JSONValue
    ) async throws -> JSONValue {
        if let existing = pendingAsks.removeValue(forKey: card.id) {
            existing.continuation.resume(throwing: CancellationError())
            emit(.askResolved(id: card.id))
        }
        return try await withCheckedThrowingContinuation { continuation in
            pendingAsks[card.id] = PendingAsk(continuation: continuation, buildReply: buildReply)
            emit(.ask(card))
        }
    }

    static func parseUserInputQuestions(_ rawQuestions: [JSONValue]) -> (questions: [AskQuestion], rawQuestionIDs: [String]) {
        var seenQuestionIDs = Set<String>()
        var questions: [AskQuestion] = []
        var rawQuestionIDs: [String] = []
        for (qIndex, q) in rawQuestions.enumerated() {
            let wireID = q["id"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let effectiveWireID = wireID.isEmpty ? "q-\(qIndex)" : wireID
            let uniqueQID = seenQuestionIDs.insert(effectiveWireID).inserted
                ? effectiveWireID
                : "\(effectiveWireID)#\(qIndex)"

            var seenOptionIDs = Set<String>()
            let opts: [AskOption] = (q["options"]?.arrayValue ?? []).enumerated().map { oIndex, o in
                let lbl = o["label"]?.stringValue ?? ""
                let baseOID = lbl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "opt-\(oIndex)" : lbl
                let uniqueOID = seenOptionIDs.insert(baseOID).inserted ? baseOID : "\(baseOID)#\(oIndex)"
                return AskOption(id: uniqueOID, label: lbl, description: o["description"]?.stringValue ?? "")
            }
            questions.append(AskQuestion(
                id: uniqueQID,
                header: q["header"]?.stringValue ?? "",
                question: q["question"]?.stringValue ?? "",
                multiSelect: false,
                options: opts
            ))
            rawQuestionIDs.append(effectiveWireID)
        }
        return (questions, rawQuestionIDs)
    }

    private func handleNotify(method: String, params: [String: JSONValue]) {
        if let threadID = params["threadId"]?.stringValue,
           let own = nativeSessionID, threadID != own {
            return
        }

        switch method {
        case "turn/started":
            if let tid = params["turn"]?["id"]?.stringValue, !endedTurnIDs.contains(tid) {
                activeTurnID = tid
            }
        case "item/agentMessage/delta":
            if let delta = params["delta"]?.stringValue, !delta.isEmpty {
                let itemID = params["itemId"]?.stringValue ?? "default"
                let key: Int
                if let existing = activeStreamMessageKey[itemID] {
                    key = existing
                } else {
                    messageCounter += 1
                    key = messageCounter
                    activeStreamMessageKey[itemID] = key
                }
                streamedItemIDs.insert(itemID)
                emit(.aiText(delta, append: true, messageKey: key))
            }
        case "item/reasoning/summaryTextDelta", "item/reasoning/textDelta":
            if let delta = params["delta"]?.stringValue, !delta.isEmpty {
                let itemID = params["itemId"]?.stringValue ?? "reasoning"
                let key: Int
                if let existing = activeReasoningKey[itemID] {
                    key = existing
                } else {
                    messageCounter += 1
                    key = messageCounter
                    activeReasoningKey[itemID] = key
                }
                streamedReasoningIDs.insert(itemID)
                emit(.thinking(delta, append: true, messageKey: key))
            }
        case "item/started":
            guard let item = params["item"]?.objectValue,
                  let type = item["type"]?.stringValue else { return }
            let itemID = item["id"]?.stringValue ?? UUID().uuidString
            if let startedStep = Self.toolStep(from: item, type: type, id: itemID, status: .running) {
                emit(.toolStep(startedStep))
            }
        case "item/completed":
            guard let item = params["item"]?.objectValue,
                  let type = item["type"]?.stringValue else { return }
            let itemID = item["id"]?.stringValue ?? ""
            switch type {
            case "reasoning":
                if !itemID.isEmpty, streamedReasoningIDs.remove(itemID) != nil {
                    activeReasoningKey.removeValue(forKey: itemID)
                    return
                }
                let summaryParts = (item["summary"]?.arrayValue ?? []).compactMap { $0["text"]?.stringValue ?? $0.stringValue }
                let text = (summaryParts.isEmpty ? (item["text"]?.stringValue ?? "") : summaryParts.joined(separator: "\n"))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    messageCounter += 1
                    emit(.thinking(text, append: false, messageKey: messageCounter))
                }
            case "agentMessage":
                if !itemID.isEmpty, streamedItemIDs.remove(itemID) != nil {
                    activeStreamMessageKey.removeValue(forKey: itemID)
                    return
                }
                if let text = item["text"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                    messageCounter += 1
                    emit(.aiText(text, append: false, messageKey: messageCounter))
                }
            case "commandExecution", "fileChange", "mcpToolCall", "webSearch":
                let statusRaw = (item["status"]?.stringValue ?? "").lowercased()
                let exitCode = item["exitCode"]?.intValue ?? 0
                let isFailed = statusRaw == "failed" || statusRaw == "declined" || exitCode != 0
                let stepID = itemID.isEmpty ? UUID().uuidString : itemID
                if let doneStep = Self.toolStep(from: item, type: type, id: stepID, status: isFailed ? .failed : .completed) {
                    emit(.toolStep(doneStep))
                }
            default:
                break
            }
        case "serverRequest/resolved":
            if let reqID = params["requestId"] {
                let askID = "codex-\(driverInstanceID)-\(reqID.compactJSONString)"
                if let pending = pendingAsks.removeValue(forKey: askID) {
                    pending.continuation.resume(throwing: CancellationError())
                    emit(.askResolved(id: askID))
                }
            }
        case "turn/completed":
            if let tid = params["turn"]?["id"]?.stringValue {
                endedTurnIDs.insert(tid)
            }
            activeTurnID = nil
            streamedItemIDs.removeAll()
            activeStreamMessageKey.removeAll()
            streamedReasoningIDs.removeAll()
            activeReasoningKey.removeAll()
            if let err = params["turn"]?["error"]?.objectValue {
                let msg = err["message"]?.stringValue ?? JSONValue.object(err).compactJSONString
                let isLimit = Self.isRateLimitError(err, rateLimitFull: rateLimitFull)
                emit(.turnPhase(phase: .error, error: String(msg.prefix(1000)), kind: isLimit ? .rateLimit : nil))
            } else {
                emit(.turnPhase(phase: .done))
            }
        case "error":
            if let err = params["error"]?.objectValue {
                let msg = err["message"]?.stringValue ?? "Codex error"
                if params["willRetry"]?.boolValue == true {
                    emit(.retrying(msg))
                } else {
                    let isLimit = Self.isRateLimitError(err, rateLimitFull: rateLimitFull)
                    emit(.turnPhase(phase: .error, error: msg, kind: isLimit ? .rateLimit : nil))
                }
            }
        case "account/rateLimits/updated":
            let limits = params["rateLimits"]?.objectValue ?? [:]
            let windows = limits.values.compactMap(\.objectValue)
            rateLimitFull = windows.contains { ($0["usedPercent"]?.doubleValue ?? 0) >= 100 }
            if let exhausted = windows.first(where: { ($0["usedPercent"]?.doubleValue ?? 0) >= 100 }),
               let resetsAt = exhausted["resetsAt"]?.doubleValue, resetsAt > 0 {
                emit(.rateLimitReset(Date(timeIntervalSince1970: resetsAt)))
            }
        default:
            if activeTurnID != nil {
                emit(.alive)
            }
        }
    }

    private func handleExit(_ info: ProcessExitInfo) {
        failAllPendingAsks(with: PosixProcessError.processNotRunning, notifyResolved: true)
        emit(.log("Codex exited: \(info.summaryLine)"))
        let errorText: String? = (info.exitCode ?? 0) != 0 ? info.summaryLine : info.spawnError
        emit(.exited(error: errorText))
        eventBuffer.finish()
    }

    private func emit(_ event: AgentEvent) {
        eventBuffer.yield(event)
    }

    private static func isRateLimitError(_ err: [String: JSONValue], rateLimitFull: Bool) -> Bool {
        if rateLimitFull { return true }
        guard let info = err["codexErrorInfo"] else { return false }
        if info.stringValue == "usageLimitExceeded" { return true }
        if let obj = info.objectValue, obj["usageLimitExceeded"] != nil { return true }
        return false
    }

    private static func toolStep(
        from item: [String: JSONValue],
        type: String,
        id: String,
        status: ToolStepStatus
    ) -> ToolStepUpdate? {
        switch type {
        case "commandExecution":
            let rawCmd = item["command"]?.stringValue ?? ""
            let cmd = shortCommand(rawCmd)
            let output = (item["aggregatedOutput"]?.stringValue ?? item["output"]?.stringValue ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return ToolStepUpdate(
                id: id,
                title: "Run \(cmd)",
                detail: rawCmd.isEmpty ? nil : String(rawCmd.prefix(300)),
                status: status,
                outputSummary: output.isEmpty ? nil : String(output.prefix(240))
            )
        case "fileChange":
            let names = (item["changes"]?.arrayValue ?? [])
                .compactMap { $0["path"]?.stringValue }
                .map { ($0 as NSString).lastPathComponent }
                .prefix(3)
                .joined(separator: ", ")
            return ToolStepUpdate(
                id: id,
                title: "Edit \(names.isEmpty ? "files" : names)",
                detail: names.isEmpty ? nil : names,
                status: status
            )
        case "mcpToolCall":
            let tool = item["tool"]?.stringValue ?? item["server"]?.stringValue ?? "tool"
            return ToolStepUpdate(id: id, title: tool, status: status)
        case "webSearch":
            let query = item["query"]?.stringValue ?? ""
            return ToolStepUpdate(
                id: id,
                title: "Search \(query.prefix(40))",
                detail: query.isEmpty ? nil : String(query.prefix(200)),
                status: status
            )
        default:
            return nil
        }
    }

    private static func shortCommand(_ raw: String) -> String {
        let stripped = raw.replacingOccurrences(
            of: #"^/bin/(?:zsh|bash|sh)\s+-l?c\s+'([\s\S]*)'$"#,
            with: "$1",
            options: .regularExpression
        )
        let compact = stripped
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return compact.count <= 40 ? compact : String(compact.prefix(39)) + "…"
    }
}
